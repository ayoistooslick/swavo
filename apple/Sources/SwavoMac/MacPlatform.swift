import AppKit
import UserNotifications
import SwavoCore

/// Local notifications for SWAVO events. Only active when running from an app bundle, because
/// UNUserNotificationCenter requires a bundle identifier.
final class MacNotifier {
    private let center = UNUserNotificationCenter.current()
    private var ready = false
    private var allowed = false

    init() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        ready = true
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
            self?.allowed = granted
        }
    }

    func post(_ title: String, _ body: String) {
        guard ready, allowed else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        center.add(req, withCompletionHandler: nil)
    }
}

/// Watches ~/Desktop for new macOS screenshots (files named "Screenshot …" / "Screen Shot …")
/// and announces them to paired devices with SCREEN_NOTIFY. Nothing is transferred until a
/// paired device requests it.
final class DesktopScreenshotWatcher {
    private let dir: URL
    private let onShot: (ScreenshotNotice) -> Void
    private let queue = DispatchQueue(label: "swavo.desktop-screenshots")
    private var source: DispatchSourceFileSystemObject?
    private var timer: DispatchSourceTimer?
    private var fd: Int32 = -1
    private var seen: Set<String> = []

    init(onShot: @escaping (ScreenshotNotice) -> Void) {
        self.dir = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
        self.onShot = onShot
        for f in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] {
            seen.insert(f)
        }
    }

    func start() {
        fd = open(dir.path, O_EVTONLY)
        if fd >= 0 {
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .rename], queue: queue)
            src.setEventHandler { [weak self] in self?.scan() }
            src.setCancelHandler { [weak self] in
                if let s = self, s.fd >= 0 {
                    close(s.fd)
                    s.fd = -1
                }
            }
            source = src
            src.resume()
        }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 3, repeating: 4)
        t.setEventHandler { [weak self] in self?.scan() }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
        source?.cancel()
        source = nil
    }

    private func scan() {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return }
        var found: [ScreenshotNotice] = []
        for n in names where !seen.contains(n) {
            seen.insert(n)
            let lower = n.lowercased()
            guard lower.hasSuffix(".png") || lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") || lower.hasSuffix(".heic") else { continue }
            guard lower.contains("screenshot") || lower.contains("screen shot") else { continue }
            let url = dir.appendingPathComponent(n)
            guard let attrs = try? fm.attributesOfItem(atPath: url.path) else { continue }
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            // Skip files that are still being written; the next scan picks them up.
            if size <= 0 { seen.remove(n); continue }
            let mtime = Int64(((attrs[.modificationDate] as? Date) ?? Date()).timeIntervalSince1970 * 1000)
            found.append(ScreenshotNotice(url.path, n, size, mtime))
        }
        for notice in found.sorted(by: { $0.mtime < $1.mtime }) {
            onShot(notice)
        }
    }
}

/// SWAVO MOVE for macOS: the user's standard folders, grouped into the same category ids the
/// other clients use (photos, videos, music, documents, downloads).
public final class MacMoveProvider: MoveProvider {
    private struct Cat {
        let id: String
        let title: String
        let dir: URL
        let exts: Set<String>
    }

    private let fm = FileManager.default
    private let cats: [Cat]

    public init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let defs: [(String, String, String, Set<String>)] = [
            ("photos", "Photos", "Pictures", ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "tiff", "bmp"]),
            ("videos", "Videos", "Movies", ["mp4", "mkv", "webm", "mov", "m4v", "avi", "3gp"]),
            ("music", "Music", "Music", ["mp3", "flac", "wav", "aac", "m4a", "ogg"]),
            ("documents", "Documents", "Documents", ["pdf", "doc", "docx", "txt", "md", "rtf", "odt", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "csv"]),
            ("downloads", "Downloads", "Downloads", ["zip", "tar", "gz", "dmg", "pkg", "iso", "apk", "7z", "rar"]),
        ]
        var out: [Cat] = []
        for d in defs {
            let url = home.appendingPathComponent(d.2)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                out.append(Cat(id: d.0, title: d.1, dir: url, exts: d.3))
            }
        }
        cats = out
    }

    private func files(_ cat: Cat) -> [URL] {
        guard let e = fm.enumerator(at: cat.dir, includingPropertiesForKeys: nil, options: []) else { return [] }
        var out: [URL] = []
        for case let f as URL in e {
            let name = f.lastPathComponent
            if name.hasPrefix(".") || name.hasSuffix(".app") || name.hasSuffix(".photoslibrary") ||
                name.hasSuffix(".musiclibrary") || name.hasSuffix(".tvlibrary") {
                e.skipDescendants()
                continue
            }
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: f.path, isDirectory: &isDir), isDir.boolValue { continue }
            if !cat.exts.contains(f.pathExtension.lowercased()) { continue }
            out.append(f)
            if out.count >= 3000 { break }
        }
        out.sort { $0.standardizedFileURL.path < $1.standardizedFileURL.path }
        return out
    }

    private func relFor(_ cat: Cat, _ f: URL) -> String {
        let root = cat.dir.standardizedFileURL.path
        var rel = f.standardizedFileURL.path
        if rel.hasPrefix(root + "/") { rel = String(rel.dropFirst(root.count + 1)) }
        else { rel = f.lastPathComponent }
        return "SWAVO MOVE/\(cat.title)/\(rel)"
    }

    public func categories() -> [MoveCategory] {
        return cats.map { cat in
            let fs = files(cat)
            let bytes = fs.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            return MoveCategory(cat.id, cat.title, fs.count, bytes)
        }
    }

    public func items(category: String, offset: Int, limit: Int) -> MoveItemsPage {
        guard let cat = cats.first(where: { $0.id == category }) else {
            return MoveItemsPage(0, [])
        }
        let fs = files(cat)
        let page = Array(fs.dropFirst(max(0, offset)).prefix(min(1000, max(1, limit))))
        return MoveItemsPage(fs.count, page.map { f in
            let size = Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let mtime = Int64(((try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()).timeIntervalSince1970 * 1000)
            return MoveItem(f.standardizedFileURL.path, f.lastPathComponent, relFor(cat, f), size, mtime)
        })
    }

    public func resolve(refs: [MoveRef]) -> [TransferSource] {
        var out: [TransferSource] = []
        for r in refs {
            let f = URL(fileURLWithPath: r.id)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: f.path, isDirectory: &isDir), !isDir.boolValue else { continue }
            let cat = cats.first { $0.id == r.category } ?? cats.first { r.id.hasPrefix($0.dir.standardizedFileURL.path + "/") }
            let rel = cat.map { relFor($0, f) } ?? "SWAVO MOVE/\(f.lastPathComponent)"
            out.append(FileSource(f, rel))
        }
        return out
    }
}
