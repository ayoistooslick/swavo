import Foundation

/// The SWAVO events that can raise a notification. Mirrors docs/notifications.md and the C#/Kotlin copies.
public enum NotificationKind: String, CaseIterable, Sendable {
    case deviceDiscovered
    case deviceConnected
    case deviceDisconnected
    case pairingRequest
    case transferStarted
    case transferProgress
    case transferCompleted
    case transferFailed
    case clipboardSynced
    case connectionError
}

public enum NotificationPriority: Int, Sendable {
    case low = 0
    case normal = 1
    case high = 2
}

public struct NotificationAction: Equatable, Sendable {
    public let id: String
    public let title: String
    public init(_ id: String, _ title: String) {
        self.id = id
        self.title = title
    }
}

/// User preferences, stored as notifications.json (same keys as the C# and Kotlin apps).
public final class NotificationPrefs: Codable, @unchecked Sendable {
    public var devices: Bool = true
    public var pairingRequests: Bool = true
    public var transfers: Bool = true
    public var transferProgress: Bool = false
    public var clipboard: Bool = true
    public var errors: Bool = true
    public var showDetails: Bool = true
    public var sound: Bool = true

    public init() {}

    public func allows(_ kind: NotificationKind) -> Bool {
        switch kind {
        case .deviceDiscovered, .deviceConnected, .deviceDisconnected: return devices
        case .pairingRequest: return pairingRequests
        case .transferStarted, .transferCompleted: return transfers
        case .transferProgress: return transfers && transferProgress
        case .transferFailed: return transfers || errors
        case .clipboardSynced: return clipboard
        case .connectionError: return errors
        }
    }

    public func copy() -> NotificationPrefs {
        let p = NotificationPrefs()
        p.devices = devices; p.pairingRequests = pairingRequests; p.transfers = transfers
        p.transferProgress = transferProgress; p.clipboard = clipboard; p.errors = errors
        p.showDetails = showDetails; p.sound = sound
        return p
    }

    public static func load(from url: URL) -> NotificationPrefs {
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return NotificationPrefs() }
        let p = NotificationPrefs()
        if let v = obj["devices"] as? Bool { p.devices = v }
        if let v = obj["pairingRequests"] as? Bool { p.pairingRequests = v }
        if let v = obj["transfers"] as? Bool { p.transfers = v }
        if let v = obj["transferProgress"] as? Bool { p.transferProgress = v }
        if let v = obj["clipboard"] as? Bool { p.clipboard = v }
        if let v = obj["errors"] as? Bool { p.errors = v }
        if let v = obj["showDetails"] as? Bool { p.showDetails = v }
        if let v = obj["sound"] as? Bool { p.sound = v }
        return p
    }

    public func save(to url: URL) {
        let obj: [String: Any] = [
            "devices": devices, "pairingRequests": pairingRequests, "transfers": transfers,
            "transferProgress": transferProgress, "clipboard": clipboard, "errors": errors,
            "showDetails": showDetails, "sound": sound,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

/// Facts supplied by the app for one notification. Never put clipboard text or file names here.
public struct NotificationInput: Sendable {
    public var kind: NotificationKind
    public var subjectId: String
    public var peerName: String
    public var itemCount: Int
    public var bytes: Int64
    public var progress: Double
    public var errorReason: String
    public var direction: String
    public var transferKind: String

    public init(kind: NotificationKind, subjectId: String = "", peerName: String = "A device",
                itemCount: Int = 1, bytes: Int64 = 0, progress: Double = -1, errorReason: String = "",
                direction: String = "in", transferKind: String = "file") {
        self.kind = kind; self.subjectId = subjectId; self.peerName = peerName
        self.itemCount = itemCount; self.bytes = bytes; self.progress = progress
        self.errorReason = errorReason; self.direction = direction; self.transferKind = transferKind
    }
}

/// A ready-to-show notification, safe to hand to the operating system.
public struct SwavoNotification: Sendable, Identifiable {
    public let key: String
    public let group: String
    public let threadId: String
    public let kind: NotificationKind
    public let priority: NotificationPriority
    public let title: String
    public let body: String
    public let actions: [NotificationAction]
    public let deepLink: String
    public let createdAt: Int64
    public let dedupeMs: Int64
    public let silent: Bool
    public let isProgress: Bool
    public let progress: Double

    public var id: String { key }
}

public enum NotificationPolicy {
    public static let progressIntervalMs: Int64 = 3_000

    public static func build(_ input: NotificationInput, prefs: NotificationPrefs, nowMs: Int64) -> SwavoNotification? {
        guard prefs.allows(input.kind) else { return nil }
        let peer = clean(input.peerName)
        let rawSubject = input.subjectId.trimmingCharacters(in: .whitespacesAndNewlines)
        let subj = rawSubject.isEmpty ? "x" : String(rawSubject.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" })

        switch input.kind {
        case .deviceDiscovered:
            return SwavoNotification(
                key: "device-\(rawSubject.isEmpty ? "nearby" : subj)", group: "devices", threadId: "devices",
                kind: .deviceDiscovered, priority: .low, title: "Device nearby",
                body: "\(peer) is on your Wi-Fi. Open SWAVO to pair.",
                actions: [NotificationAction("open", "Open")], deepLink: "devices",
                createdAt: nowMs, dedupeMs: 60_000, silent: true, isProgress: false, progress: 0)
        case .deviceConnected:
            return SwavoNotification(
                key: "device-\(rawSubject.isEmpty ? "connected" : subj)", group: "devices", threadId: "devices",
                kind: .deviceConnected, priority: .low, title: "\(peer) connected",
                body: "Ready to send files and share clipboard.",
                actions: [NotificationAction("open", "Open")], deepLink: "devices",
                createdAt: nowMs, dedupeMs: 5_000, silent: true, isProgress: false, progress: 0)
        case .deviceDisconnected:
            return SwavoNotification(
                key: "device-\(rawSubject.isEmpty ? "disconnected" : subj)", group: "devices", threadId: "devices",
                kind: .deviceDisconnected, priority: .low, title: "\(peer) disconnected",
                body: "SWAVO reconnects when the device is back on your Wi-Fi.",
                actions: [NotificationAction("open", "Open")], deepLink: "devices",
                createdAt: nowMs, dedupeMs: 10_000, silent: true, isProgress: false, progress: 0)
        case .pairingRequest:
            return SwavoNotification(
                key: "pair-\(rawSubject.isEmpty ? "request" : subj)", group: "pairing", threadId: "pairing",
                kind: .pairingRequest, priority: .high, title: "Pairing request",
                body: "\(peer) wants to pair. Show your code or open SWAVO to answer.",
                actions: [NotificationAction("open", "Show code")], deepLink: "pairing",
                createdAt: nowMs, dedupeMs: 15_000, silent: false, isProgress: false, progress: 0)
        case .transferStarted:
            if input.direction == "in" {
                let what = prefs.showDetails ? describe(input) : "Files"
                return SwavoNotification(
                    key: "transfer-\(subj)-offer", group: "transfers", threadId: "transfers",
                    kind: .transferStarted, priority: .high, title: "Incoming files",
                    body: "\(peer) wants to send \(what).",
                    actions: [NotificationAction("accept", "Take it"), NotificationAction("decline", "No thanks")],
                    deepLink: "transfers", createdAt: nowMs, dedupeMs: 5_000, silent: false, isProgress: false, progress: 0)
            }
            return SwavoNotification(
                key: "transfer-\(subj)-start", group: "transfers", threadId: "transfers",
                kind: .transferStarted, priority: .low, title: "Sending to \(peer)",
                body: prefs.showDetails ? "Sending \(describe(input))." : "Transfer started.",
                actions: [NotificationAction("open", "Open")], deepLink: "transfers",
                createdAt: nowMs, dedupeMs: 2_000, silent: true, isProgress: false, progress: 0)
        case .transferProgress:
            let pct = Int((min(1, max(0, input.progress)) * 100).rounded())
            return SwavoNotification(
                key: "transfer-\(subj)-progress", group: "transfers", threadId: "transfers",
                kind: .transferProgress, priority: .low,
                title: input.direction == "out" ? "Sending to \(peer)" : "Receiving from \(peer)",
                body: prefs.showDetails ? "\(pct)% · \(describe(input))" : "\(pct)%",
                actions: [NotificationAction("open", "Open")], deepLink: "transfers",
                createdAt: nowMs, dedupeMs: progressIntervalMs, silent: true, isProgress: true,
                progress: min(1, max(0, input.progress)))
        case .transferCompleted:
            let done = prefs.showDetails ? describe(input) : "Items"
            let whereTo: String
            switch input.transferKind {
            case "screenshot": whereTo = "Saved to your screenshots folder."
            case "move": whereTo = "Arrived in SWAVO MOVE."
            case "gallery": whereTo = "Arrived in Gallery."
            default: whereTo = "Saved to your received folder."
            }
            return SwavoNotification(
                key: "transfer-\(subj)-done", group: "transfers", threadId: "transfers",
                kind: .transferCompleted, priority: .normal,
                title: input.direction == "out" ? "Sent to \(peer)" : "Transfer complete",
                body: input.direction == "out" ? "\(done) arrived with \(peer)." : "\(done) from \(peer). \(whereTo)",
                actions: [NotificationAction("open", input.direction == "out" ? "Open" : "Show files")],
                deepLink: "transfers", createdAt: nowMs, dedupeMs: 1_500, silent: !prefs.sound, isProgress: false, progress: 0)
        case .transferFailed:
            let reason = input.errorReason.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = reason.isEmpty ? "The transfer did not finish." : clean(reason)
            return SwavoNotification(
                key: "transfer-\(subj)-failed", group: "transfers", threadId: "transfers",
                kind: .transferFailed, priority: .high, title: "Transfer failed",
                body: input.direction == "out" ? "To \(peer): \(text) Open SWAVO to retry." : "From \(peer): \(text) Open SWAVO to retry.",
                actions: [NotificationAction("retry", "Open")], deepLink: "transfers",
                createdAt: nowMs, dedupeMs: 3_000, silent: false, isProgress: false, progress: 0)
        case .clipboardSynced:
            return SwavoNotification(
                key: "clip-\(subj)", group: "clipboard", threadId: "clipboard",
                kind: .clipboardSynced, priority: .low, title: "Clipboard synced",
                // Clipboard text is never placed in a system notification. See docs/notifications.md.
                body: "Text from \(peer) is on your clipboard.",
                actions: [NotificationAction("open", "Open")], deepLink: "clipboard",
                createdAt: nowMs, dedupeMs: 2_000, silent: true, isProgress: false, progress: 0)
        case .connectionError:
            return SwavoNotification(
                key: "error-\(rawSubject.isEmpty ? "conn" : subj)", group: "errors", threadId: "errors",
                kind: .connectionError, priority: .high, title: "Connection problem",
                body: "\(peer) could not connect. Check that both devices are on the same Wi-Fi network.",
                actions: [NotificationAction("open", "Open")], deepLink: "devices",
                createdAt: nowMs, dedupeMs: 30_000, silent: false, isProgress: false, progress: 0)
        }
    }

    private static func clean(_ text: String) -> String {
        let s = text.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        let clipped = String(s.prefix(60))
        return clipped.isEmpty ? "A device" : clipped
    }

    private static func bytesText(_ n: Int64) -> String {
        if n >= 1_000_000_000 { return String(format: "%.1f GB", Double(n) / 1e9) }
        if n >= 1_000_000 { return String(format: "%.1f MB", Double(n) / 1e6) }
        if n >= 1_000 { return String(format: "%.0f KB", Double(n) / 1e3) }
        return "\(n) B"
    }

    private static func describe(_ input: NotificationInput) -> String {
        let items = input.itemCount == 1 ? "1 item" : "\(input.itemCount) items"
        return input.bytes > 0 ? "\(items) · \(bytesText(input.bytes))" : items
    }
}

/// Manual pairing link, swavo://pair?h=host&p=port&s=session&c=code.
public struct PairingLink: Equatable, Sendable {
    public let host: String
    public let port: Int
    public let sessionId: String
    public let code: String

    public init?(host: String, port: String, sessionId: String, code: String) {
        let h = host.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard !h.isEmpty, h.count <= 255, !h.contains(where: { $0.isWhitespace }),
              let p = Int(port.trimmingCharacters(in: .whitespaces)), p >= 1, p <= 65535 else { return nil }
        let s = sessionId.trimmingCharacters(in: .whitespaces)
        guard s.count >= 8, s.count <= 128, !s.contains(where: { $0.isWhitespace }) else { return nil }
        let c = String(code.filter { $0.isNumber })
        guard c.count == 6 else { return nil }
        self.host = h; self.port = p; self.sessionId = s; self.code = c
    }

    public var uri: String {
        let h = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        var comps = URLComponents()
        comps.scheme = "swavo"
        comps.host = "pair"
        comps.queryItems = [
            URLQueryItem(name: "h", value: h), URLQueryItem(name: "p", value: String(port)),
            URLQueryItem(name: "s", value: sessionId), URLQueryItem(name: "c", value: code),
        ]
        return comps.string ?? ""
    }

    public static func parse(_ text: String) -> PairingLink? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comps = URLComponents(string: trimmed), comps.scheme?.lowercased() == "swavo",
              comps.host?.lowercased() == "pair" else { return nil }
        var q: [String: String] = [:]
        for item in comps.queryItems ?? [] {
            if let v = item.value { q[item.name.lowercased()] = v }
        }
        return PairingLink(host: q["h"] ?? "", port: q["p"] ?? "", sessionId: q["s"] ?? "", code: q["c"] ?? "")
    }
}
