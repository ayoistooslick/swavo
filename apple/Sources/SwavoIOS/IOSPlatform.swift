import Foundation
import UIKit
import Photos
import SwavoCore

/// PhotoKit access helper. SWAVO only reads assets the user authorises; nothing is uploaded
/// anywhere and nothing is fetched from this device until a paired device asks and the user
/// picked the items in the gallery / MOVE screens.
public enum PhotosAccess {
    public static func status() -> PHAuthorizationStatus {
        return PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    public static func allowed() -> Bool {
        let s = status()
        return s == .authorized || s == .limited
    }

    public static func request(_ completion: ((PHAuthorizationStatus) -> Void)? = nil) {
        let s = status()
        if s == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { newStatus in
                DispatchQueue.main.async { completion?(newStatus) }
            }
        } else {
            DispatchQueue.main.async { completion?(s) }
        }
    }
}

/// PhotoKit asset helpers shared by the gallery and MOVE providers.
public enum PhotoSupport {
    public static func filename(_ asset: PHAsset) -> String {
        if let r = PHAssetResource.assetResources(for: asset).first, !r.originalFilename.isEmpty {
            return r.originalFilename
        }
        let ext = asset.mediaType == .video ? "mov" : "jpg"
        return "media-\(asset.localIdentifier.replacingOccurrences(of: "/", with: "_").prefix(12)).\(ext)"
    }

    public static func kind(_ asset: PHAsset) -> String {
        return asset.mediaType == .video ? "video" : "photo"
    }

    public static func asset(id: String) -> PHAsset? {
        let clean = id.hasPrefix("ph:") ? String(id.dropFirst(3)) : id
        return PHAsset.fetchAssets(withLocalIdentifiers: [clean], options: nil).firstObject
    }

    /// Exports the original photo/video bytes to a temporary file. PhotoKit is asynchronous, so
    /// this blocks the calling transfer thread (never the UI) until the file is ready.
    public static func export(_ asset: PHAsset) -> URL? {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let res = resources.first(where: { $0.type == .photo || $0.type == .video || $0.type == .fullSizePhoto }) ?? resources.first else {
            return nil
        }
        let name = Paths.safeSegment(res.originalFilename.isEmpty ? filename(asset) : res.originalFilename)
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("swavo-export", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent(name)
        let opts = PHAssetResourceRequestOptions()
        opts.isNetworkAccessAllowed = true
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        PHAssetResourceManager.default().writeData(for: res, toFile: out, options: opts) { error in
            ok = error == nil
            sem.signal()
        }
        if sem.wait(timeout: .now() + 180) == .timedOut { return nil }
        return ok && FileManager.default.fileExists(atPath: out.path) ? out : nil
    }

    /// Renders a thumbnail for a gallery item. Synchronous request, bounded to the requested px.
    public static func thumbnail(_ asset: PHAsset, px: Int) -> Data? {
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .fastFormat
        opts.resizeMode = .fast
        opts.isNetworkAccessAllowed = false
        opts.isSynchronous = true
        let size = CGFloat(max(32, min(1024, px)))
        var image: UIImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: size, height: size), contentMode: .aspectFill, options: opts) { img, _ in
            image = img
        }
        return image?.jpegData(compressionQuality: 0.72)
    }

    public static func mtime(_ asset: PHAsset) -> Int64 {
        let d = asset.creationDate ?? asset.modificationDate ?? Date()
        return Int64(d.timeIntervalSince1970 * 1000)
    }
}

/// The iPhone/iPad gallery: photos and videos from PhotoKit, sorted newest first.
public final class PhotosGallery: GalleryProvider {
    private let lock = NSLock()
    private var cache: [String: PHAsset] = [:]

    public init() {}

    private func remember(_ assets: [PHAsset]) {
        lock.lock()
        for a in assets { cache[a.localIdentifier] = a }
        lock.unlock()
    }

    private func asset(for id: String) -> PHAsset? {
        lock.lock()
        let hit = cache[id]
        lock.unlock()
        if let h = hit { return h }
        return PhotoSupport.asset(id: id)
    }

    public func list(offset: Int, limit: Int, query: String?) -> GalleryPage {
        guard PhotosAccess.allowed() else { return GalleryPage(0, []) }
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opts.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        let fetched = PHAsset.fetchAssets(with: opts)
        var assets: [PHAsset] = []
        assets.reserveCapacity(fetched.count)
        fetched.enumerateObjects { a, _, _ in assets.append(a) }
        if let q = query?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty {
            let lower = q.lowercased()
            assets = assets.filter { PhotoSupport.filename($0).lowercased().contains(lower) }
        }
        let off = max(0, offset)
        let lim = min(500, max(1, limit))
        let page = Array(assets.dropFirst(off).prefix(lim))
        remember(page)
        let items: [GalleryItem] = page.map { a in
            GalleryItem(
                a.localIdentifier, PhotoSupport.filename(a), PhotoSupport.kind(a),
                0, PhotoSupport.mtime(a), a.pixelWidth, a.pixelHeight,
                a.mediaType == .video ? Int64(a.duration * 1000) : 0
            )
        }
        return GalleryPage(assets.count, items)
    }

    public func thumb(mediaId: String, px: Int) -> Data? {
        guard PhotosAccess.allowed(), let a = asset(for: mediaId) else { return nil }
        return PhotoSupport.thumbnail(a, px: px)
    }

    public func resolve(ids: [String]) -> [TransferSource] {
        guard PhotosAccess.allowed() else { return [] }
        var out: [TransferSource] = []
        for id in ids {
            guard let a = asset(for: id), let file = PhotoSupport.export(a) else { continue }
            out.append(FileSource(file, "Gallery/\(PhotoSupport.filename(a))"))
        }
        return out
    }
}

/// SWAVO MOVE on iPhone and iPad: Photos (PhotoKit), Videos (PhotoKit) and Documents (files in
/// the app's Documents folder, visible in the Files app).
public final class PhotosMove: MoveProvider {
    private let fm = FileManager.default

    public init() {}

    private var docsRoot: URL {
        let base = fm.urls(for: .documentDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let docs = base.appendingPathComponent("SWAVO Files", isDirectory: true)
        try? fm.createDirectory(at: docs, withIntermediateDirectories: true)
        return docs
    }

    private func fetchAssets(_ mediaType: PHAssetMediaType) -> [PHAsset] {
        guard PhotosAccess.allowed() else { return [] }
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let fetched = PHAsset.fetchAssets(with: mediaType, options: opts)
        var out: [PHAsset] = []
        out.reserveCapacity(fetched.count)
        fetched.enumerateObjects { a, _, _ in out.append(a) }
        return out
    }

    private func docFiles() -> [URL] {
        let root = docsRoot
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: nil, options: []) else { return [] }
        var out: [URL] = []
        for case let f as URL in e {
            if f.lastPathComponent.hasPrefix(".") {
                e.skipDescendants()
                continue
            }
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: f.path, isDirectory: &isDir), isDir.boolValue { continue }
            out.append(f)
        }
        out.sort { $0.standardizedFileURL.path < $1.standardizedFileURL.path }
        return out
    }

    public func categories() -> [MoveCategory] {
        let photos = fetchAssets(.image).count
        let videos = fetchAssets(.video).count
        let docs = docFiles()
        let docBytes = docs.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return [
            MoveCategory("photos", "Photos", photos, 0),
            MoveCategory("videos", "Videos", videos, 0),
            MoveCategory("documents", "Documents", docs.count, docBytes),
        ]
    }

    public func items(category: String, offset: Int, limit: Int) -> MoveItemsPage {
        let off = max(0, offset)
        let lim = min(1000, max(1, limit))
        if category == "photos" || category == "videos" {
            let assets = fetchAssets(category == "videos" ? .video : .image)
            let page = Array(assets.dropFirst(off).prefix(lim))
            let title = category == "videos" ? "Videos" : "Photos"
            let items: [MoveItem] = page.map { a in
                MoveItem("ph:" + a.localIdentifier, PhotoSupport.filename(a), "\(title)/\(PhotoSupport.filename(a))", 0, PhotoSupport.mtime(a))
            }
            return MoveItemsPage(assets.count, items)
        }
        if category == "documents" {
            let files = docFiles()
            let root = docsRoot.standardizedFileURL.path
            let page = Array(files.dropFirst(off).prefix(lim))
            let items: [MoveItem] = page.map { f in
                let path = f.standardizedFileURL.path
                let rel = path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : f.lastPathComponent
                let size = Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                let mtime = Int64(((try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()).timeIntervalSince1970 * 1000)
                return MoveItem(path, f.lastPathComponent, "Documents/\(rel)", size, mtime)
            }
            return MoveItemsPage(files.count, items)
        }
        return MoveItemsPage(0, [])
    }

    public func resolve(refs: [MoveRef]) -> [TransferSource] {
        var out: [TransferSource] = []
        let root = docsRoot.standardizedFileURL.path
        for r in refs {
            if r.id.hasPrefix("ph:") {
                guard PhotosAccess.allowed(), let a = PhotoSupport.asset(id: r.id), let file = PhotoSupport.export(a) else { continue }
                let folder = a.mediaType == .video ? "Videos" : "Photos"
                out.append(FileSource(file, "\(folder)/\(PhotoSupport.filename(a))"))
                continue
            }
            let f = URL(fileURLWithPath: r.id)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: f.path, isDirectory: &isDir), !isDir.boolValue else { continue }
            let path = f.standardizedFileURL.path
            let rel = path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : f.lastPathComponent
            out.append(FileSource(f, "Documents/\(rel)"))
        }
        return out
    }
}
