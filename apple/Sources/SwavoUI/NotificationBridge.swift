import Foundation
import UserNotifications
import SwavoCore

/// Delivers SWAVO notifications through the native UserNotifications framework on macOS, iOS
/// and iPadOS: real system banners, Notification Center entries, grouped threads and action
/// buttons. SWAVO only supplies title, body and actions from the shared NotificationPolicy; the
/// operating system draws the notification. It never carries clipboard text or file names.
public final class NotificationBridge: NSObject, UNUserNotificationCenterDelegate {
    public static let shared = NotificationBridge()
    public static let offerCategory = "SWAVO_OFFER"
    public static let openCategory = "SWAVO_OPEN"

    private let center = UNUserNotificationCenter.current()
    private var ready = false
    private var asked = false
    private let lock = NSLock()
    private var prefs = NotificationPrefs()

    /// Action id ("accept", "decline") and notification key, or "open".
    public var onAction: ((String, String) -> Void)?
    /// Deep link section from a tapped notification.
    public var onOpen: ((String) -> Void)?

    public override init() { super.init() }

    /// Sets up categories and the delegate. Needs a bundle identifier (always true in the apps).
    public func prepare() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        ready = true
        center.delegate = self
        let offer = UNNotificationCategory(
            identifier: Self.offerCategory,
            actions: [
                UNNotificationAction(identifier: "accept", title: "Take it", options: []),
                UNNotificationAction(identifier: "decline", title: "No thanks", options: []),
            ],
            intentIdentifiers: [],
            options: []
        )
        let open = UNNotificationCategory(identifier: Self.openCategory, actions: [], intentIdentifiers: [], options: [])
        center.setNotificationCategories([offer, open])
    }

    public func setPrefs(_ p: NotificationPrefs) {
        lock.lock()
        prefs = p.copy()
        lock.unlock()
    }

    public func requestAuthorizationIfNeeded() {
        guard ready, !asked else { return }
        asked = true
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// Shows a notification built by the shared policy. The same key replaces the earlier banner.
    public func show(_ n: SwavoNotification) {
        guard ready else { return }
        lock.lock()
        let p = prefs
        lock.unlock()
        let content = UNMutableNotificationContent()
        content.title = n.title
        content.body = n.body
        content.threadIdentifier = n.threadId
        content.userInfo = ["key": n.key, "deeplink": n.deepLink]
        content.categoryIdentifier = n.actions.contains(where: { $0.id == "accept" }) ? Self.offerCategory : Self.openCategory
        content.sound = (n.silent || !p.sound) ? nil : .default
        let req = UNNotificationRequest(identifier: n.key, content: content, trigger: nil)
        center.add(req, withCompletionHandler: nil)
    }

    public func close(_ key: String) {
        guard ready else { return }
        center.removeDeliveredNotifications(withIdentifiers: [key])
        center.removePendingNotificationRequests(withIdentifiers: [key])
    }

    public func closeAll() {
        guard ready else { return }
        center.removeAllDeliveredNotifications()
    }

    public func showTest() {
        guard ready else { return }
        lock.lock()
        let sound = prefs.sound
        lock.unlock()
        let content = UNMutableNotificationContent()
        content.title = "Notifications are on"
        content.body = "SWAVO will tell you when a device connects or a transfer lands."
        content.threadIdentifier = "test"
        content.userInfo = ["key": "test", "deeplink": "settings"]
        content.sound = sound ? .default : nil
        let req = UNNotificationRequest(identifier: "test-\(Int(Date().timeIntervalSince1970))", content: content, trigger: nil)
        center.add(req, withCompletionHandler: nil)
    }

    // MARK: - UNUserNotificationCenterDelegate

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        let key = info["key"] as? String ?? ""
        let link = info["deeplink"] as? String ?? "devices"
        let action = response.actionIdentifier
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if action == UNNotificationDefaultActionIdentifier || action == "open" || action == "retry" {
                self.onOpen?(link)
            } else if action == UNNotificationDismissActionIdentifier {
                // dismissed: nothing to do
            } else {
                self.onAction?(action, key)
            }
        }
        completionHandler()
    }
}
