import Foundation

/// A readable file that can be offered to a peer. Streaming only: never loads a whole file.
public protocol TransferSource: AnyObject {
    var name: String { get }
    var relPath: String { get }
    var size: Int64 { get }
    var mtime: Int64 { get }
    /// Local reference (path or provider id) used to re-resolve the source for a retry.
    var ref: String { get }
    func open(offset: Int64) throws -> SourceStream
}

/// Synchronous reader over a transfer source (file, photo asset, ...).
public protocol SourceStream: AnyObject {
    /// Returns bytes read (>0), 0 at EOF, -1 on error.
    func read(_ buffer: UnsafeMutablePointer<UInt8>, maxLength: Int) -> Int
    func close()
}

/// A file on disk. Reloads size/mtime from the file each time, like FileSource.kt.
public final class FileSource: TransferSource {
    public let file: URL
    public let relPath: String

    public init(_ file: URL, _ relPath: String? = nil) {
        self.file = file
        self.relPath = relPath ?? file.lastPathComponent
    }

    public var name: String { file.lastPathComponent }
    public var size: Int64 {
        let v = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return Int64(v)
    }
    public var mtime: Int64 {
        let d = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
        return Int64(d.timeIntervalSince1970 * 1000)
    }
    public var ref: String { file.standardizedFileURL.path }

    public func open(offset: Int64) throws -> SourceStream {
        let h = try FileHandle(forReadingFrom: file)
        if offset > 0 { try h.seek(toOffset: UInt64(offset)) }
        return FileSourceStream(handle: h)
    }
}

/// Streams a file in chunks through a FileHandle. Never loads the whole file into memory.
public final class FileSourceStream: SourceStream {
    private let handle: FileHandle
    private var done = false
    private var open = true

    init(handle: FileHandle) {
        self.handle = handle
    }

    public func read(_ buffer: UnsafeMutablePointer<UInt8>, maxLength len: Int) -> Int {
        if done || !open { return -1 }
        if len <= 0 { return 0 }
        do {
            let data = try handle.read(upToCount: len) ?? Data()
            if data.isEmpty {
                done = true
                return 0
            }
            data.copyBytes(to: buffer, count: data.count)
            return data.count
        } catch {
            done = true
            return -1
        }
    }

    public func close() {
        if open {
            open = false
            try? handle.close()
        }
    }

    deinit {
        if open { try? handle.close() }
    }
}

/// Server-side galleries (photos apps on phones).
public protocol GalleryProvider: AnyObject {
    func list(offset: Int, limit: Int, query: String?) -> GalleryPage
    func thumb(mediaId: String, px: Int) -> Data?
    func resolve(ids: [String]) -> [TransferSource]
}

/// Server-side SWAVO MOVE categories.
public protocol MoveProvider: AnyObject {
    func categories() -> [MoveCategory]
    func items(category: String, offset: Int, limit: Int) -> MoveItemsPage
    func resolve(refs: [MoveRef]) -> [TransferSource]
}

/// Server-side account names the user authorised SWAVO to share.
public protocol AccountProvider: AnyObject {
    func googleAccounts() -> [GoogleAccount]
}

/// Expands files and directories into transfer sources with folder-relative paths.
/// Used for drag-and-drop and CLI sends on every platform.
public enum FileExpansion {
    public static func expand(_ paths: [URL]) -> [TransferSource] {
        var out: [TransferSource] = []
        let fm = FileManager.default
        for f in paths {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: f.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let root = f.lastPathComponent
                if let e = fm.enumerator(at: f, includingPropertiesForKeys: [.isRegularFileKey], options: []) {
                    var found: [URL] = []
                    for case let child as URL in e {
                        var reg: ObjCBool = false
                        if fm.fileExists(atPath: child.path, isDirectory: &reg), reg.boolValue { continue }
                        found.append(child)
                    }
                    found.sort { $0.path < $1.path }
                    for child in found {
                        let rel = child.path.replacingOccurrences(of: f.path + "/", with: "")
                        out.append(FileSource(child, root + "/" + rel))
                    }
                }
            } else {
                out.append(FileSource(f, f.lastPathComponent))
            }
        }
        return out
    }
}

// ------------------------------------------------------------------ folder-backed providers
// Used by the CLI node and tests to stand in for the photo library / Files app while
// exercising the real protocol. The Apple apps plug in real PhotoKit-backed providers.

public final class FsGallery: GalleryProvider {
    private let root: URL
    private let exts: [String: String] = [
        "jpg": "photo", "jpeg": "photo", "png": "photo", "gif": "photo", "webp": "photo", "heic": "photo",
        "mp4": "video", "mkv": "video", "webm": "video", "mov": "video",
    ]

    public init(_ root: URL) {
        self.root = root
    }

    private func all() -> [URL] {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: []) else { return [] }
        var out: [URL] = []
        for case let f as URL in e {
            if exts[f.pathExtension.lowercased()] != nil { out.append(f) }
        }
        out.sort { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
            return da > db
        }
        return out
    }

    public func list(offset: Int, limit: Int, query: String?) -> GalleryPage {
        var files = all()
        if let q = query, !q.trimmingCharacters(in: .whitespaces).isEmpty {
            files = files.filter { $0.lastPathComponent.lowercased().contains(q.lowercased()) }
        }
        let off = max(0, offset)
        let lim = min(500, max(1, limit))
        let page = Array(files.dropFirst(off).prefix(lim))
        return GalleryPage(files.count, page.map { f in
            let size = Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let mtime = Int64(((try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()).timeIntervalSince1970 * 1000)
            return GalleryItem(f.standardizedFileURL.path, f.lastPathComponent, exts[f.pathExtension.lowercased()] ?? "photo", size, mtime)
        })
    }

    public func thumb(mediaId: String, px: Int) -> Data? {
        let f = URL(fileURLWithPath: mediaId)
        guard let h = try? FileHandle(forReadingFrom: f) else { return nil }
        defer { try? h.close() }
        let data = (try? h.read(upToCount: 32_768)) ?? Data()
        return data.isEmpty ? nil : data
    }

    public func resolve(ids: [String]) -> [TransferSource] {
        return ids.compactMap { id in
            let f = URL(fileURLWithPath: id)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: f.path, isDirectory: &isDir), !isDir.boolValue {
                return FileSource(f, "Gallery/" + f.lastPathComponent)
            }
            return nil
        }
    }
}

public final class FsMove: MoveProvider {
    private let root: URL
    private let catDefs: [(String, String, Set<String>)] = [
        ("photos", "Photos", ["jpg", "jpeg", "png", "gif", "webp", "heic"]),
        ("videos", "Videos", ["mp4", "mkv", "webm", "mov", "3gp"]),
        ("documents", "Documents", ["pdf", "doc", "docx", "txt", "md", "xls", "xlsx", "ppt", "pptx", "odt"]),
        ("downloads", "Downloads", ["zip", "apk", "tar", "gz", "iso"]),
        ("audio", "Audio recordings", ["m4a", "amr", "ogg"]),
        ("music", "Music", ["mp3", "flac", "wav", "aac"]),
        ("other", "Other files", ["*"]),
    ]

    public init(_ root: URL) {
        self.root = root
    }

    private func classify(_ f: URL) -> String {
        let ext = f.pathExtension.lowercased()
        let parent = f.deletingLastPathComponent().lastPathComponent.lowercased()
        for (id, _, exts) in catDefs {
            if id == "other" { continue }
            if id == "audio" && parent.contains("record") { return "audio" }
            if id == "music" && !exts.contains(ext) { continue }
            if exts.contains(ext) { return id }
        }
        return "other"
    }

    private func filesFor(_ cat: String) -> [URL] {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: nil, options: []) else { return [] }
        var out: [URL] = []
        for case let f as URL in e {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: f.path, isDirectory: &isDir), isDir.boolValue { continue }
            if classify(f) == cat { out.append(f) }
        }
        out.sort { $0.standardizedFileURL.path < $1.standardizedFileURL.path }
        return out
    }

    private func title(_ cat: String) -> String {
        return catDefs.first(where: { $0.0 == cat })?.1 ?? cat
    }

    public func categories() -> [MoveCategory] {
        return catDefs.map { (id, _, _) in
            let fs = filesFor(id)
            let bytes = fs.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            return MoveCategory(id, title(id), fs.count, bytes)
        }
    }

    private func relFor(_ category: String, _ f: URL) -> String {
        let rootPath = root.standardizedFileURL.path
        var rel = f.standardizedFileURL.path
        if rel.hasPrefix(rootPath + "/") { rel = String(rel.dropFirst(rootPath.count + 1)) }
        else { rel = f.lastPathComponent }
        return title(category) + "/" + rel
    }

    public func items(category: String, offset: Int, limit: Int) -> MoveItemsPage {
        let fs = filesFor(category)
        let page = Array(fs.dropFirst(max(0, offset)).prefix(min(1000, max(1, limit))))
        return MoveItemsPage(fs.count, page.map { f in
            let size = Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let mtime = Int64(((try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()).timeIntervalSince1970 * 1000)
            return MoveItem(f.standardizedFileURL.path, f.lastPathComponent, relFor(category, f), size, mtime)
        })
    }

    public func resolve(refs: [MoveRef]) -> [TransferSource] {
        var out: [TransferSource] = []
        for r in refs {
            let f = URL(fileURLWithPath: r.id)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: f.path, isDirectory: &isDir), !isDir.boolValue {
                out.append(FileSource(f, relFor(r.category, f)))
            }
        }
        return out
    }
}

public final class FsAccounts: AccountProvider {
    private let accounts: [GoogleAccount]

    public init(_ accounts: [GoogleAccount]) {
        self.accounts = accounts
    }

    public func googleAccounts() -> [GoogleAccount] {
        return accounts
    }
}
