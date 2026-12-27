import Foundation
import SwiftUI
import UIKit
import UserNotifications
import SwavoCore
import SwavoUI

/// Local notifications for SWAVO on iPhone and iPad.
final class IOSNotifier {
    private var allowed = false
    private var asked = false

    func requestIfNeeded() {
        guard !asked else { return }
        asked = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] granted, _ in
            self?.allowed = granted
        }
    }

    func post(_ title: String, _ body: String) {
        guard allowed else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }
}

/// iOS-side glue: clipboard bridging, notifications, share-extension inbox, file-open handling
/// and the limited background time iOS grants to finish active transfers.
final class IOSRuntime {
    static let shared = IOSRuntime()
    let notifier = IOSNotifier()
    private(set) var model: AppModel?
    private var booted = false
    private var bgTask: UIBackgroundTaskIdentifier = .invalid

    private init() {}

    func boot(model: AppModel) {
        self.model = model
        if booted { return }
        booted = true
        model.onReadClipboard = { UIPasteboard.general.string }
        model.onCopyText = { text in UIPasteboard.general.string = text }
        model.onClipboardIncoming = { [weak self] entry in
            // Writing the iOS clipboard needs no prompt. The read side is always user-initiated
            // because iOS shows a paste prompt for data copied in other apps.
            UIPasteboard.general.string = entry.text
            self?.notifier.post("Clipboard received", "\(entry.from): \(entry.text.prefix(90))")
        }
        model.onOfferIncoming = { [weak self] rec in
            self?.notifier.post("Incoming files", "\(rec.peerName) wants to send \(rec.items.count) item(s). Open SWAVO to accept.")
        }
        model.onTransferFinished = { [weak self] rec in
            if rec.status == TransferStatus.DONE {
                self?.notifier.post("Transfer complete", "\(rec.direction == "out" ? "Sent to" : "Received from") \(rec.peerName)")
            } else if rec.status == TransferStatus.FAILED {
                self?.notifier.post("Transfer failed", rec.error)
            }
            if let m = self?.model, !m.transfers.contains(where: { $0.status == TransferStatus.ACTIVE || $0.status == TransferStatus.QUEUED }) {
                DispatchQueue.main.async { self?.endBackgroundTask() }
            }
        }
        model.onScreenshotIncoming = { [weak self] _, notice in
            self?.notifier.post("Screenshot announced", "\(notice.name) is ready to request in Gallery")
        }
        model.onPaired = { [weak self] peer in
            self?.notifier.post("Paired", "SWAVO is now paired with \(peer.name)")
        }
    }

    func startIfNeeded(model: AppModel) {
        if !model.running { model.start() }
        notifier.requestIfNeeded()
        PhotosAccess.request()
    }

    func scenePhaseChanged(_ phase: ScenePhase, model: AppModel) {
        switch phase {
        case .active:
            endBackgroundTask()
            drainShareInbox(model: model)
        case .background:
            beginBackgroundTaskIfTransferring(model: model)
        default:
            break
        }
    }

    /// Files opened with "Open in SWAVO" (from the Files app or another app) are queued to the
    /// first connected or paired device.
    func handleOpen(_ url: URL, model: AppModel) {
        guard url.isFileURL else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("swavo-open-\(UUID().uuidString)-\(url.lastPathComponent)")
        do {
            try FileManager.default.copyItem(at: url, to: copy)
        } catch {
            return
        }
        sendShared([copy], model: model)
    }

    /// Drains files queued by the SWAVO share extension and sends them to a paired device.
    func drainShareInbox(model: AppModel) {
        let files = ShareInbox.takeAll()
        guard !files.isEmpty else { return }
        sendShared(files, model: model)
    }

    private func sendShared(_ files: [URL], model: AppModel) {
        let peer = model.peers.first { model.connected.contains($0.deviceId) } ?? model.peers.first
        guard let target = peer else {
            _ = ShareInbox.storeCopies(files)
            notifier.post("Shared with SWAVO", "Pair a device in SWAVO, then share again or use Send files in Devices.")
            return
        }
        let wasConnected = model.connected.contains(target.deviceId)
        if !wasConnected {
            model.connect(target)
        }
        let delay: Double = wasConnected ? 0 : 2.5
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            if model.send(urls: files, to: target.deviceId) {
                self.notifier.post("Shared with SWAVO", "Sending \(files.count) item(s) to \(target.name)")
            } else {
                self.notifier.post("Shared with SWAVO", "Could not queue the shared files")
            }
        }
    }

    // ------------------------------------------------------------------ background

    /// iOS does not allow long-running background network servers. While the app moves to the
    /// background with an active transfer, ask for the standard grace period so the sockets can
    /// finish; transfers resume when the app is opened again.
    private func beginBackgroundTaskIfTransferring(model: AppModel) {
        let active = model.transfers.contains { $0.status == TransferStatus.ACTIVE || $0.status == TransferStatus.QUEUED }
        guard active, bgTask == .invalid else { return }
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "SWAVO transfer") { [weak self] in
            self?.endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        if bgTask != .invalid {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
    }
}
