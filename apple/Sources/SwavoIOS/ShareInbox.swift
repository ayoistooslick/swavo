import Foundation

/// Shared App Group inbox between the SWAVO share extension and the SWAVO app.
/// The extension copies shared files into the group container and records their relative paths;
/// the app drains the inbox when it becomes active and sends them to a paired device.
public enum ShareInbox {
    public static let appGroup = "group.com.swavo.app"

    public static func containerURL() -> URL {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
            return url
        }
        // Simulator or unsigned builds without the app group entitlement still get a working
        // inbox inside the app/extension's shared temp area.
        let fallback = FileManager.default.temporaryDirectory.appendingPathComponent("swavo-share-fallback", isDirectory: true)
        try? FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
        return fallback
    }

    private static var indexURL: URL { containerURL().appendingPathComponent("share-inbox.json") }

    /// Records files that are already inside the container (paths relative to the container).
    public static func record(_ relativePaths: [String]) {
        guard !relativePaths.isEmpty else { return }
        let lock = NSLock()
        lock.lock()
        defer { lock.unlock() }
        let url = indexURL
        var list: [String] = []
        if let d = try? Data(contentsOf: url), let arr = (try? JSONSerialization.jsonObject(with: d)) as? [String] {
            list = arr
        }
        list.append(contentsOf: relativePaths)
        if let out = try? JSONSerialization.data(withJSONObject: list, options: []) {
            try? out.write(to: url, options: .atomic)
        }
    }

    /// Returns the absolute URLs of all queued files and clears the inbox.
    public static func takeAll() -> [URL] {
        let lock = NSLock()
        lock.lock()
        defer { lock.unlock() }
        let container = containerURL()
        let url = indexURL
        guard let d = try? Data(contentsOf: url), let list = (try? JSONSerialization.jsonObject(with: d)) as? [String] else {
            return []
        }
        try? FileManager.default.removeItem(at: url)
        var out: [URL] = []
        for rel in list {
            let f = container.appendingPathComponent(rel)
            if FileManager.default.fileExists(atPath: f.path) { out.append(f) }
        }
        return out
    }

    /// Copies files into the container (used when no device is paired yet) and records them.
    public static func storeCopies(_ files: [URL]) -> [URL] {
        let container = containerURL()
        let batch = container.appendingPathComponent("share-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
        var rels: [String] = []
        var out: [URL] = []
        for f in files {
            let target = batch.appendingPathComponent(f.lastPathComponent)
            if (try? FileManager.default.copyItem(at: f, to: target)) != nil {
                rels.append(target.path.replacingOccurrences(of: container.path + "/", with: ""))
                out.append(target)
            }
        }
        record(rels)
        return out
    }
}
