import Foundation

// SWAVO protocol v1 constants and wire/state models.
// Mirror: android/core/.../Model.kt and windows/src/Swavo.Core/Model.cs.

public let PROTO_VERSION = 1
public let DISCOVERY_PORT = 47821
public let LISTEN_PORT = 47822
public let CHUNK_SIZE = 128 * 1024
public let MAX_FRAME = 16 * 1024 * 1024
public let DISCOVERY_MAGIC = "swavo-discovery"
public let VERSION_NAME = "2.0.0"

/// Message types on the SWAVO link protocol. Never reuse a number.
public enum Msg {
    public static let HELLO = 0x01
    public static let AUTH_CHALLENGE = 0x02
    public static let AUTH_PROOF = 0x03
    public static let AUTH_OK = 0x04
    public static let AUTH_FAIL = 0x05
    public static let PING = 0x06
    public static let PONG = 0x07

    public static let OFFER = 0x10
    public static let ACCEPT = 0x11
    public static let REJECT = 0x12
    public static let CHUNK = 0x13
    public static let ITEM_DONE = 0x14
    public static let ITEM_RESULT = 0x15
    public static let TRANSFER_DONE = 0x16
    public static let CANCEL = 0x17

    public static let GALLERY_LIST = 0x1A
    public static let GALLERY_PAGE = 0x1B
    public static let THUMB_REQ = 0x1C
    public static let THUMB = 0x1D
    public static let THUMB_FAIL = 0x1E

    public static let CLIP_PUSH = 0x20
    public static let CLIP_ACK = 0x21
    public static let SCREEN_NOTIFY = 0x24

    public static let MOVE_CATS_REQ = 0x40
    public static let MOVE_CATS = 0x41
    public static let MOVE_ITEMS_REQ = 0x42
    public static let MOVE_ITEMS = 0x43
    public static let PULL_REQ = 0x44
    public static let PULL_FAIL = 0x45
    public static let PULL_OK = 0x46

    public static let ACCOUNTS_REQ = 0x60
    public static let ACCOUNTS = 0x61
}

public typealias JObj = [String: Any]
public typealias JArr = [Any]

/// JSON helpers that behave like org.json's opt* methods used by the Kotlin core.
public func jstr(_ o: JObj?, _ key: String, _ def: String = "") -> String {
    guard let v = o?[key], !(v is NSNull) else { return def }
    if let s = v as? String { return s }
    if let n = v as? NSNumber { return n.stringValue }
    return def
}

public func jint(_ o: JObj?, _ key: String, _ def: Int = 0) -> Int {
    guard let v = o?[key], !(v is NSNull) else { return def }
    if let n = v as? NSNumber { return n.intValue }
    if let s = v as? String, let i = Int(s) { return i }
    return def
}

public func jlng(_ o: JObj?, _ key: String, _ def: Int64 = 0) -> Int64 {
    guard let v = o?[key], !(v is NSNull) else { return def }
    if let n = v as? NSNumber { return n.int64Value }
    if let s = v as? String, let i = Int64(s) { return i }
    return def
}

public func jbool(_ o: JObj?, _ key: String, _ def: Bool = false) -> Bool {
    guard let v = o?[key], !(v is NSNull) else { return def }
    if let n = v as? NSNumber { return n.boolValue }
    if let s = v as? String { return s == "true" }
    return def
}

public func jobj(_ o: JObj?, _ key: String) -> JObj? {
    guard let v = o?[key], !(v is NSNull) else { return nil }
    return v as? JObj
}

public func jarr(_ o: JObj?, _ key: String) -> JArr {
    guard let v = o?[key], !(v is NSNull) else { return [] }
    return (v as? JArr) ?? []
}

public func jobjects(_ a: JArr) -> [JObj] {
    return a.compactMap { $0 as? JObj }
}

public func nowMs() -> Int64 {
    return Int64(Date().timeIntervalSince1970 * 1000)
}

public func encodeJson(_ obj: Any) -> Data {
    return (try? JSONSerialization.data(withJSONObject: obj, options: [])) ?? Data()
}

public func decodeJson(_ data: Data) -> JObj? {
    return (try? JSONSerialization.jsonObject(with: data, options: [])) as? JObj
}

public func decodeJson(_ text: String) -> JObj? {
    guard let d = text.data(using: .utf8) else { return nil }
    return decodeJson(d)
}

// ------------------------------------------------------------------ models

public final class DeviceInfo {
    public let deviceId: String
    public let name: String
    public let platform: String

    public init(_ deviceId: String, _ name: String, _ platform: String) {
        self.deviceId = deviceId
        self.name = name
        self.platform = platform
    }

    public func toJson() -> JObj {
        return ["deviceId": deviceId, "name": name, "platform": platform]
    }

    public static func from(_ o: JObj) -> DeviceInfo {
        return DeviceInfo(jstr(o, "deviceId"), jstr(o, "name"), jstr(o, "platform"))
    }
}

public final class PeerRecord {
    public let deviceId: String
    public var name: String
    public var platform: String
    public var fingerprint: String
    public var linkKey: String
    public var pairedAt: Int64
    public var lastAddress: String?
    public var lastPort: Int
    public var lastSeen: Int64

    public init(
        _ deviceId: String, _ name: String, _ platform: String, _ fingerprint: String, _ linkKey: String,
        _ pairedAt: Int64, _ lastAddress: String? = nil, _ lastPort: Int = LISTEN_PORT, _ lastSeen: Int64 = 0
    ) {
        self.deviceId = deviceId
        self.name = name
        self.platform = platform
        self.fingerprint = fingerprint
        self.linkKey = linkKey
        self.pairedAt = pairedAt
        self.lastAddress = lastAddress
        self.lastPort = lastPort
        self.lastSeen = lastSeen
    }

    public func toJson() -> JObj {
        return [
            "deviceId": deviceId, "name": name, "platform": platform, "fingerprint": fingerprint,
            "linkKey": linkKey, "pairedAt": pairedAt, "lastAddress": lastAddress ?? "",
            "lastPort": lastPort, "lastSeen": lastSeen,
        ]
    }

    public func deviceInfo() -> DeviceInfo {
        return DeviceInfo(deviceId, name, platform)
    }

    public static func from(_ o: JObj) -> PeerRecord {
        let addr = jstr(o, "lastAddress")
        return PeerRecord(
            jstr(o, "deviceId"), jstr(o, "name"), jstr(o, "platform"), jstr(o, "fingerprint"),
            jstr(o, "linkKey"), jlng(o, "pairedAt"), addr.isEmpty ? nil : addr,
            jint(o, "lastPort", LISTEN_PORT), jlng(o, "lastSeen")
        )
    }
}

public struct NearbyDevice {
    public let device: DeviceInfo
    public let address: String
    public let port: Int
    public let pairingSession: String?
    public let paired: Bool
    public let seenAt: Int64

    public init(_ device: DeviceInfo, _ address: String, _ port: Int, _ pairingSession: String? = nil, _ paired: Bool = false, _ seenAt: Int64 = nowMs()) {
        self.device = device
        self.address = address
        self.port = port
        self.pairingSession = pairingSession
        self.paired = paired
        self.seenAt = seenAt
    }

    public func toJson() -> JObj {
        return [
            "device": device.toJson(), "address": address, "port": port,
            "pairing": pairingSession ?? "", "paired": paired,
        ]
    }
}

public struct PairingSession {
    public let sessionId: String
    public let code: String
    public let createdAt: Int64
    public let expiresAt: Int64

    public init(_ sessionId: String, _ code: String, _ createdAt: Int64 = nowMs(), _ expiresAt: Int64? = nil) {
        self.sessionId = sessionId
        self.code = code
        self.createdAt = createdAt
        self.expiresAt = expiresAt ?? (createdAt + 120_000)
    }

    public func expired(_ now: Int64 = nowMs()) -> Bool {
        return now > expiresAt
    }
}

public final class Settings {
    public var deviceName: String = "SWAVO device"
    public var destDir: String = ""
    public var clipboardEnabled: Bool = false
    public var clipboardHistoryEnabled: Bool = true
    public var autoAcceptFiles: Bool = false
    public var screenshotAutoAccept: Bool = false
    public var screenshotDir: String = ""
    public var discoveryPort: Int = DISCOVERY_PORT
    public var listenPort: Int = LISTEN_PORT
    public var shareGoogleAccounts: Bool = false

    public init() {}

    public func toJson() -> JObj {
        return [
            "deviceName": deviceName, "destDir": destDir, "clipboardEnabled": clipboardEnabled,
            "clipboardHistoryEnabled": clipboardHistoryEnabled, "autoAcceptFiles": autoAcceptFiles,
            "screenshotAutoAccept": screenshotAutoAccept, "screenshotDir": screenshotDir,
            "discoveryPort": discoveryPort, "listenPort": listenPort, "shareGoogleAccounts": shareGoogleAccounts,
        ]
    }

    public func copyFrom(_ o: JObj) {
        deviceName = jstr(o, "deviceName", deviceName)
        destDir = jstr(o, "destDir", destDir)
        clipboardEnabled = jbool(o, "clipboardEnabled", clipboardEnabled)
        clipboardHistoryEnabled = jbool(o, "clipboardHistoryEnabled", clipboardHistoryEnabled)
        autoAcceptFiles = jbool(o, "autoAcceptFiles", autoAcceptFiles)
        screenshotAutoAccept = jbool(o, "screenshotAutoAccept", screenshotAutoAccept)
        screenshotDir = jstr(o, "screenshotDir", screenshotDir)
        discoveryPort = jint(o, "discoveryPort", discoveryPort)
        listenPort = jint(o, "listenPort", listenPort)
        shareGoogleAccounts = jbool(o, "shareGoogleAccounts", shareGoogleAccounts)
    }

    public func copy() -> Settings {
        let s = Settings()
        s.copyFrom(toJson())
        return s
    }
}

public enum TransferStatus {
    public static let QUEUED = "queued"
    public static let ACTIVE = "active"
    public static let PAUSED = "paused"
    public static let DONE = "done"
    public static let PARTIAL = "partial"
    public static let FAILED = "failed"
    public static let CANCELLED = "cancelled"
    public static let SKIPPED = "skipped"
}

public enum ItemStatus {
    public static let PENDING = "pending"
    public static let ACTIVE = "active"
    public static let DONE = "done"
    public static let FAILED = "failed"
    public static let SKIPPED = "skipped"
    public static let CANCELLED = "cancelled"
}

public final class TransferItemState {
    public let index: Int
    public var name: String
    public var relPath: String
    public var size: Int64
    public var mtime: Int64
    public var status: String
    public var bytes: Int64
    public var sha256: String
    public var error: String
    public var path: String
    /// Local source reference (path or provider id). Never sent to the peer.
    public var src: String

    public init(
        _ index: Int, _ name: String, _ relPath: String, _ size: Int64, _ mtime: Int64,
        _ status: String = ItemStatus.PENDING, _ bytes: Int64 = 0, _ sha256: String = "",
        _ error: String = "", _ path: String = "", _ src: String = ""
    ) {
        self.index = index
        self.name = name
        self.relPath = relPath
        self.size = size
        self.mtime = mtime
        self.status = status
        self.bytes = bytes
        self.sha256 = sha256
        self.error = error
        self.path = path
        self.src = src
    }

    public func toJson() -> JObj {
        return [
            "i": index, "name": name, "rel": relPath, "size": size, "mtime": mtime,
            "status": status, "bytes": bytes, "sha256": sha256, "error": error, "path": path, "src": src,
        ]
    }

    public static func from(_ o: JObj) -> TransferItemState {
        return TransferItemState(
            jint(o, "i"), jstr(o, "name"), jstr(o, "rel"), jlng(o, "size"), jlng(o, "mtime"),
            jstr(o, "status", ItemStatus.PENDING), jlng(o, "bytes"), jstr(o, "sha256"),
            jstr(o, "error"), jstr(o, "path"), jstr(o, "src")
        )
    }

    public func copy(index: Int, reset: Bool) -> TransferItemState {
        if !reset {
            return TransferItemState(index, name, relPath, size, mtime, status, bytes, sha256, error, path, src)
        }
        return TransferItemState(index, name, relPath, size, mtime, ItemStatus.PENDING, 0, "", "", "", src)
    }
}

public final class TransferRecord {
    public let id: String
    public var peerId: String
    public var peerName: String
    public var direction: String  // "out" | "in"
    public var kind: String  // "file" | "move" | "share" | "screenshot" | "gallery" | "incoming"
    public var createdAt: Int64
    public var status: String
    public var error: String
    public var items: [TransferItemState]

    public init(
        _ id: String, _ peerId: String, _ peerName: String, _ direction: String, _ kind: String,
        _ createdAt: Int64, _ status: String = TransferStatus.QUEUED, _ error: String = "",
        _ items: [TransferItemState] = []
    ) {
        self.id = id
        self.peerId = peerId
        self.peerName = peerName
        self.direction = direction
        self.kind = kind
        self.createdAt = createdAt
        self.status = status
        self.error = error
        self.items = items
    }

    public var totalBytes: Int64 { items.reduce(Int64(0)) { $0 + $1.size } }
    public var transferredBytes: Int64 {
        items.reduce(Int64(0)) { $0 + ($1.status == ItemStatus.DONE ? $1.size : $1.bytes) }
    }
    public var doneCount: Int { items.filter { $0.status == ItemStatus.DONE || $0.status == ItemStatus.SKIPPED }.count }
    public var failedCount: Int { items.filter { $0.status == ItemStatus.FAILED }.count }

    public func toJson() -> JObj {
        return [
            "id": id, "peerId": peerId, "peerName": peerName, "direction": direction, "kind": kind,
            "createdAt": createdAt, "status": status, "error": error,
            "items": items.map { $0.toJson() },
        ]
    }

    public static func from(_ o: JObj) -> TransferRecord {
        return TransferRecord(
            jstr(o, "id"), jstr(o, "peerId"), jstr(o, "peerName"), jstr(o, "direction"), jstr(o, "kind"),
            jlng(o, "createdAt"), jstr(o, "status", TransferStatus.QUEUED), jstr(o, "error"),
            jobjects(jarr(o, "items")).map { TransferItemState.from($0) }
        )
    }
}

public struct ClipEntry {
    public let id: String
    public let text: String
    public let ts: Int64
    public let from: String
    public let direction: String  // "in" | "out"

    public init(_ id: String, _ text: String, _ ts: Int64, _ from: String, _ direction: String) {
        self.id = id
        self.text = text
        self.ts = ts
        self.from = from
        self.direction = direction
    }

    public func toJson() -> JObj {
        return ["id": id, "text": text, "ts": ts, "from": from, "direction": direction]
    }

    public static func from(_ o: JObj) -> ClipEntry {
        return ClipEntry(jstr(o, "id"), jstr(o, "text"), jlng(o, "ts"), jstr(o, "from"), jstr(o, "direction"))
    }
}

public struct GalleryItem {
    public let id: String
    public let name: String
    public let kind: String  // "photo" | "video"
    public let size: Int64
    public let mtime: Int64
    public let width: Int
    public let height: Int
    public let durationMs: Int64

    public init(_ id: String, _ name: String, _ kind: String, _ size: Int64, _ mtime: Int64, _ width: Int = 0, _ height: Int = 0, _ durationMs: Int64 = 0) {
        self.id = id
        self.name = name
        self.kind = kind
        self.size = size
        self.mtime = mtime
        self.width = width
        self.height = height
        self.durationMs = durationMs
    }

    public func toJson() -> JObj {
        return [
            "id": id, "name": name, "kind": kind, "size": size, "mtime": mtime,
            "width": width, "height": height, "durationMs": durationMs,
        ]
    }

    public static func from(_ o: JObj) -> GalleryItem {
        return GalleryItem(
            jstr(o, "id"), jstr(o, "name"), jstr(o, "kind"), jlng(o, "size"), jlng(o, "mtime"),
            jint(o, "width"), jint(o, "height"), jlng(o, "durationMs")
        )
    }
}

public struct GalleryPage {
    public let total: Int
    public let items: [GalleryItem]

    public init(_ total: Int, _ items: [GalleryItem]) {
        self.total = total
        self.items = items
    }

    public func toJson() -> JObj {
        return ["total": total, "items": items.map { $0.toJson() }]
    }

    public static func from(_ o: JObj) -> GalleryPage {
        return GalleryPage(jint(o, "total"), jobjects(jarr(o, "items")).map { GalleryItem.from($0) })
    }
}

public struct MoveCategory {
    public let id: String
    public let title: String
    public let count: Int
    public let bytes: Int64

    public init(_ id: String, _ title: String, _ count: Int, _ bytes: Int64) {
        self.id = id
        self.title = title
        self.count = count
        self.bytes = bytes
    }

    public func toJson() -> JObj {
        return ["id": id, "title": title, "count": count, "bytes": bytes]
    }

    public static func from(_ o: JObj) -> MoveCategory {
        return MoveCategory(jstr(o, "id"), jstr(o, "title"), jint(o, "count"), jlng(o, "bytes"))
    }
}

public struct MoveItem {
    public let id: String
    public let name: String
    public let relPath: String
    public let size: Int64
    public let mtime: Int64

    public init(_ id: String, _ name: String, _ relPath: String, _ size: Int64, _ mtime: Int64) {
        self.id = id
        self.name = name
        self.relPath = relPath
        self.size = size
        self.mtime = mtime
    }

    public func toJson() -> JObj {
        return ["id": id, "name": name, "rel": relPath, "size": size, "mtime": mtime]
    }

    public static func from(_ o: JObj) -> MoveItem {
        return MoveItem(jstr(o, "id"), jstr(o, "name"), jstr(o, "rel"), jlng(o, "size"), jlng(o, "mtime"))
    }
}

public struct MoveItemsPage {
    public let total: Int
    public let items: [MoveItem]

    public init(_ total: Int, _ items: [MoveItem]) {
        self.total = total
        self.items = items
    }

    public func toJson() -> JObj {
        return ["total": total, "items": items.map { $0.toJson() }]
    }

    public static func from(_ o: JObj) -> MoveItemsPage {
        return MoveItemsPage(jint(o, "total"), jobjects(jarr(o, "items")).map { MoveItem.from($0) })
    }
}

public struct MoveRef {
    public let category: String
    public let id: String

    public init(_ category: String, _ id: String) {
        self.category = category
        self.id = id
    }

    public func toJson() -> JObj {
        return ["cat": category, "id": id]
    }

    public static func from(_ o: JObj) -> MoveRef {
        return MoveRef(jstr(o, "cat"), jstr(o, "id"))
    }
}

public struct GoogleAccount {
    public let email: String
    public let displayName: String

    public init(_ email: String, _ displayName: String = "") {
        self.email = email
        self.displayName = displayName
    }

    public func toJson() -> JObj {
        return ["email": email, "name": displayName]
    }

    public static func from(_ o: JObj) -> GoogleAccount {
        return GoogleAccount(jstr(o, "email"), jstr(o, "name"))
    }
}

public struct ScreenshotNotice {
    public let id: String
    public let name: String
    public let size: Int64
    public let mtime: Int64

    public init(_ id: String, _ name: String, _ size: Int64, _ mtime: Int64) {
        self.id = id
        self.name = name
        self.size = size
        self.mtime = mtime
    }

    public func toJson() -> JObj {
        return ["id": id, "name": name, "size": size, "mtime": mtime]
    }

    public static func from(_ o: JObj) -> ScreenshotNotice {
        return ScreenshotNotice(jstr(o, "id"), jstr(o, "name"), jlng(o, "size"), jlng(o, "mtime"))
    }
}

/// Normalises a relative path from a peer and makes it safe to write on every supported OS.
public enum Paths {
    private static let illegal = CharacterSet(charactersIn: "<>:\"|?*\u{00}")
        .union(CharacterSet(charactersIn: Unicode.Scalar(0x01)!...Unicode.Scalar(0x1f)!))
    private static let reserved: Set<String> = [
        "CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
        "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9",
    ]

    public static func safeSegment(_ raw: String) -> String {
        var s = String(raw.unicodeScalars.map { illegal.contains($0) ? "_" : String($0) }.joined())
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix(".") || s.hasSuffix(" ") { s.removeLast() }
        if s.isEmpty { s = "file" }
        let base = s.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? s
        if reserved.contains(base.uppercased()) { s = "_" + s }
        if s.count > 180 {
            if let dot = s.lastIndex(of: "."), dot != s.startIndex {
                let ext = String(s[dot...])
                let head = String(s[..<dot])
                let keep = max(1, 180 - ext.count)
                s = String(head.prefix(keep)) + ext
            } else {
                s = String(s.prefix(180))
            }
        }
        return s
    }

    /// Returns a clean relative path with '/' separators, or nil if the path is unusable.
    public static func safeRel(_ raw: String) -> String? {
        let parts = raw.replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && $0 != "." }
        if parts.isEmpty { return nil }
        var clean: [String] = []
        for p in parts {
            if p == ".." { return nil }
            let scalars = Array(p.unicodeScalars)
            if scalars.count >= 2, scalars[1] == ":", scalars[0].properties.isAlphabetic { return nil }
            clean.append(safeSegment(p))
        }
        return clean.joined(separator: "/")
    }

    /// Picks a free filename if target exists: "name (2).ext".
    public static func uniqueTarget(_ dir: URL, _ name: String) -> URL {
        let fm = FileManager.default
        var f = dir.appendingPathComponent(name)
        if !fm.fileExists(atPath: f.path) { return f }
        let ext = (name as NSString).pathExtension
        let base = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
        var n = 2
        while true {
            let candidate = "\(base) (\(n))\(ext.isEmpty ? "" : "." + ext)"
            f = dir.appendingPathComponent(candidate)
            if !fm.fileExists(atPath: f.path) { return f }
            n += 1
        }
    }
}

/// Filters clipboard text that should never leave the device on its own.
public enum ClipboardFilter {
    private static let secretWords = [
        "password", "passwd", "passphrase", "one-time code", "one time code", "verification code",
        "recovery code", "backup code", "seed phrase", "private key", "cvv", "security code", "2fa code",
    ]

    public static func looksSensitive(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return false }
        if t.count >= 4 && t.count <= 8 && t.allSatisfy({ $0.isASCII && $0.isNumber }) { return true }
        let lower = t.lowercased()
        for label in ["code", "otp", "pin", "password", "passcode"] {
            if lower.hasPrefix(label) {
                let rest = lower.dropFirst(label.count).trimmingCharacters(in: .whitespaces)
                let stripped = rest.hasPrefix(":") || rest.hasPrefix("=") ? rest.dropFirst().trimmingCharacters(in: .whitespaces) : rest
                if stripped.count >= 4 && stripped.count <= 10 && stripped.allSatisfy({ $0.isASCII && $0.isNumber }) {
                    return true
                }
            }
        }
        if t.count <= 400 {
            if secretWords.contains(where: { lower.contains($0) }) { return true }
        }
        return false
    }
}
