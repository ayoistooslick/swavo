import Foundation

public struct ManifestEntry {
    public let sha256: String
    public let rel: String
    public let size: Int64
    public let mtime: Int64
    public let at: Int64

    public init(_ sha256: String, _ rel: String, _ size: Int64, _ mtime: Int64, _ at: Int64) {
        self.sha256 = sha256
        self.rel = rel
        self.size = size
        self.mtime = mtime
        self.at = at
    }

    public func toJson() -> JObj {
        return ["sha256": sha256, "rel": rel, "size": size, "mtime": mtime, "at": at]
    }

    public static func from(_ o: JObj) -> ManifestEntry {
        return ManifestEntry(jstr(o, "sha256"), jstr(o, "rel"), jlng(o, "size"), jlng(o, "mtime"), jlng(o, "at"))
    }
}

/// Local persistent state. Same file names and fields as the Kotlin and C# stores, so a state
/// folder can be inspected with the same expectations on every platform.
public final class StateStore {
    public let dir: URL
    private let lock = NSLock()

    public init(_ dir: URL) {
        self.dir = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func readJson(_ name: String) -> JObj? {
        let f = dir.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: f) else { return nil }
        return decodeJson(data)
    }

    private func writeJson(_ name: String, _ obj: JObj) {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: []) else { return }
        let dst = dir.appendingPathComponent(name)
        let tmp = dir.appendingPathComponent("\(name).tmp")
        do {
            try data.write(to: tmp)
            if FileManager.default.fileExists(atPath: dst.path) {
                _ = try FileManager.default.replaceItemAt(dst, withItemAt: tmp)
            } else {
                try FileManager.default.moveItem(at: tmp, to: dst)
            }
        } catch {
            try? data.write(to: dst)
            try? FileManager.default.removeItem(at: tmp)
        }
    }

    public func loadIdentity(defaultName: String, platform: String) -> Identity {
        if let o = readJson("identity.json"),
           let pk = SwCrypto.unb64(jstr(o, "privateKey")),
           let cert = SwCrypto.unb64(jstr(o, "cert")),
           let id = try? Identity(deviceId: jstr(o, "deviceId"), name: defaultName, platform: platform, privateKeyPkcs8: pk, certDer: cert),
           !id.deviceId.isEmpty {
            return id
        }
        let newId = try! Identity.generate(deviceId: UUID().uuidString.lowercased(), name: defaultName, platform: platform)
        saveIdentity(newId)
        return newId
    }

    public func saveIdentity(_ id: Identity) {
        writeJson("identity.json", [
            "deviceId": id.deviceId,
            "platform": id.platform,
            "privateKey": SwCrypto.b64(id.privateKeyPkcs8),
            "cert": SwCrypto.b64(id.certDer),
        ])
    }

    public func loadSettings() -> Settings {
        let s = Settings()
        if let o = readJson("settings.json") { s.copyFrom(o) }
        return s
    }

    public func saveSettings(_ s: Settings) {
        writeJson("settings.json", s.toJson())
    }

    public func loadPeers() -> [PeerRecord] {
        return jobjects(jarr(readJson("peers.json"), "peers")).map { PeerRecord.from($0) }
    }

    public func savePeers(_ peers: [PeerRecord]) {
        writeJson("peers.json", ["peers": peers.map { $0.toJson() }])
    }

    public func loadTransfers() -> [TransferRecord] {
        return jobjects(jarr(readJson("transfers.json"), "transfers")).map { TransferRecord.from($0) }
    }

    public func saveTransfers(_ transfers: [TransferRecord]) {
        writeJson("transfers.json", ["transfers": transfers.map { $0.toJson() }])
    }

    public func loadClipboardHistory() -> [ClipEntry] {
        return jobjects(jarr(readJson("clipboard.json"), "clips")).map { ClipEntry.from($0) }
    }

    public func saveClipboardHistory(_ clips: [ClipEntry]) {
        writeJson("clipboard.json", ["clips": clips.map { $0.toJson() }])
    }

    public func loadManifest() -> [ManifestEntry] {
        return jobjects(jarr(readJson("manifest.json"), "entries")).map { ManifestEntry.from($0) }
    }

    public func saveManifest(_ entries: [ManifestEntry]) {
        writeJson("manifest.json", ["entries": entries.map { $0.toJson() }])
    }
}
