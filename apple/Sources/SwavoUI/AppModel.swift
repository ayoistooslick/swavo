import Foundation
import Combine
import SwavoCore

/// A nearby device that announced an active pairing session.
public struct PairingAnnounceInfo: Identifiable {
    public let id = UUID()
    public let device: DeviceInfo
    public let address: String
    public let port: Int
    public let sessionId: String
}

/// A screenshot notice received from a paired peer.
public struct ScreenshotEvent: Identifiable {
    public let id = UUID()
    public let peerId: String
    public let peerName: String
    public let notice: ScreenshotNotice
}

/// Observable glue between the SwiftUI views and SwavoNode. All @Published mutations happen on
/// the main thread; node callbacks arrive on worker threads and are hopped over.
public final class AppModel: ObservableObject, NodeListener {
    public let node: SwavoNode

    @Published public private(set) var peers: [PeerRecord] = []
    @Published public private(set) var nearby: [NearbyDevice] = []
    @Published public private(set) var transfers: [TransferRecord] = []
    @Published public private(set) var offers: [TransferRecord] = []
    @Published public private(set) var clips: [ClipEntry] = []
    @Published public private(set) var pairing: PairingSession?
    @Published public var pairingAnnounce: PairingAnnounceInfo?
    @Published public var pairingMessage: String?
    @Published public var pairingFailed = false
    @Published public private(set) var connected: Set<String> = []
    @Published public private(set) var screenshots: [ScreenshotEvent] = []
    @Published public private(set) var running = false
    @Published public private(set) var rev = 0
    @Published public var lastError: String?

    /// Platform hooks. Set by the macOS / iOS app layer.
    public var onReadClipboard: (() -> String?)?
    public var onCopyText: ((String) -> Void)?
    public var onClipboardIncoming: ((ClipEntry) -> Void)?
    public var onScreenshotIncoming: ((String, ScreenshotNotice) -> Void)?
    public var onOfferIncoming: ((TransferRecord) -> Void)?
    public var onTransferFinished: ((TransferRecord) -> Void)?
    public var onPaired: ((PeerRecord) -> Void)?

    public init(node: SwavoNode) {
        self.node = node
        node.listener = self
        refreshAll()
    }

    private func ui(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }

    private func bg(_ block: @escaping () -> Void) {
        let t = Thread(block: block)
        t.name = "swavo-ui-task"
        t.start()
    }

    // ------------------------------------------------------------------ snapshots

    public func refreshAll() {
        nearby = node.nearby()
        peers = node.peerSnapshot()
        transfers = node.transferSnapshot()
        offers = node.pendingOffers()
        clips = node.clipSnapshot()
        pairing = node.currentPairing
        running = node.isRunning
        refreshConnection()
    }

    private func refreshConnection() {
        connected = Set(node.connectedPeers())
    }

    public func refreshNearby() {
        ui { self.nearby = self.node.nearby() }
    }

    private func refreshPeers() {
        peers = node.peerSnapshot()
        connected = Set(node.connectedPeers())
    }

    // ------------------------------------------------------------------ NodeListener

    public func onNearby(_ devices: [NearbyDevice]) {
        ui { self.nearby = devices }
    }

    public func onPeersChanged(_ peers: [PeerRecord]) {
        ui {
            self.peers = peers
            self.connected = Set(self.node.connectedPeers())
        }
    }

    public func onPairingSession(_ session: PairingSession?) {
        ui { self.pairing = session }
    }

    public func onPairingAnnounce(_ device: DeviceInfo, _ address: String, _ port: Int, _ sessionId: String) {
        ui {
            self.pairingAnnounce = PairingAnnounceInfo(device: device, address: address, port: port, sessionId: sessionId)
        }
    }

    public func onPairingResult(_ ok: Bool, _ peer: PeerRecord?, _ error: String) {
        ui {
            self.pairingFailed = !ok
            self.pairingMessage = ok ? "Paired with \(peer?.name ?? "device")" : "Pairing failed: \(error)"
            self.refreshPeers()
            if ok, let p = peer { self.onPaired?(p) }
        }
    }

    public func onPaired(_ peer: PeerRecord) {
        ui {
            self.refreshPeers()
            self.nearby = self.node.nearby()
        }
    }

    public func onConnection(_ peer: PeerRecord, _ connected: Bool) {
        ui { self.refreshConnection() }
    }

    public func onTransfer(_ transfer: TransferRecord) {
        ui {
            self.transfers = self.node.transferSnapshot()
            self.offers = self.node.pendingOffers()
            switch transfer.status {
            case TransferStatus.DONE, TransferStatus.FAILED, TransferStatus.PARTIAL, TransferStatus.CANCELLED:
                self.onTransferFinished?(transfer)
            default:
                break
            }
        }
    }

    public func onOffer(_ transfer: TransferRecord) {
        ui {
            self.offers = self.node.pendingOffers()
            self.transfers = self.node.transferSnapshot()
            self.onOfferIncoming?(transfer)
        }
    }

    public func onClipboard(_ entry: ClipEntry, _ incoming: Bool) {
        ui {
            self.clips = self.node.clipSnapshot()
            if incoming { self.onClipboardIncoming?(entry) }
        }
    }

    public func onScreenshot(_ peerId: String, _ notice: ScreenshotNotice) {
        ui {
            let name = self.peers.first { $0.deviceId == peerId }?.name ?? "device"
            self.screenshots.insert(ScreenshotEvent(peerId: peerId, peerName: name, notice: notice), at: 0)
            if self.screenshots.count > 100 { self.screenshots.removeLast() }
            self.onScreenshotIncoming?(peerId, notice)
        }
    }

    public func onLog(_ line: String) {
        let lower = line.lowercased()
        if lower.contains("cannot") || lower.contains("error") || lower.contains("failed") {
            ui { self.lastError = line }
        }
    }

    // ------------------------------------------------------------------ lifecycle

    public func start() {
        node.start()
        ui {
            self.running = self.node.isRunning
            self.refreshAll()
        }
    }

    public func stop() {
        node.stop()
        ui {
            self.running = false
            self.refreshConnection()
        }
    }

    public func restart() {
        bg {
            self.node.stop()
            self.node.start()
            self.ui {
                self.running = self.node.isRunning
                self.refreshAll()
            }
        }
    }

    // ------------------------------------------------------------------ pairing / peers

    public func startPairing() {
        let session = node.startPairing()
        ui {
            self.pairing = session
            self.pairingMessage = nil
        }
    }

    public func cancelPairing() {
        node.cancelPairing()
        ui {
            self.pairing = nil
            self.pairingMessage = nil
        }
    }

    /// Joins a pairing session announced by a nearby device with the 6-digit code it shows.
    public func joinPairing(address: String, port: Int, sessionId: String, code: String) {
        bg {
            let clean = code.trimmingCharacters(in: .whitespacesAndNewlines)
            let peer = self.node.joinPairing(address: address, port: port, sessionId: sessionId, code: clean)
            if peer == nil {
                self.ui {
                    self.pairingFailed = true
                    self.pairingMessage = "Pairing failed: check the code and that both devices are on the same network"
                }
            }
        }
    }

    public func revoke(_ peer: PeerRecord) {
        node.revokePeer(peer.deviceId)
        ui {
            self.refreshPeers()
            self.transfers = self.node.transferSnapshot()
        }
    }

    public func connect(_ peer: PeerRecord) {
        bg {
            _ = self.node.connectPeer(peer.deviceId)
            self.ui { self.refreshConnection() }
        }
    }

    // ------------------------------------------------------------------ transfers

    @discardableResult
    public func send(urls: [URL], to peerId: String, kind: String = "file") -> Bool {
        let sources = FileExpansion.expand(urls)
        if sources.isEmpty || peerId.isEmpty { return false }
        let rec = node.queueTransfer(peerId: peerId, kind: kind, sources: sources)
        ui {
            self.transfers = self.node.transferSnapshot()
            self.lastError = nil
            _ = rec
        }
        return true
    }

    public func accept(_ offer: TransferRecord) {
        node.respondToOffer(offer.id, accept: true)
        ui { self.offers = self.node.pendingOffers() }
    }

    public func reject(_ offer: TransferRecord) {
        node.respondToOffer(offer.id, accept: false)
        ui {
            self.offers = self.node.pendingOffers()
            self.transfers = self.node.transferSnapshot()
        }
    }

    public func cancel(_ transferId: String) {
        node.cancelTransfer(transferId)
        ui { self.transfers = self.node.transferSnapshot() }
    }

    public func retry(_ transferId: String) {
        _ = node.retryTransfer(transferId)
        ui { self.transfers = self.node.transferSnapshot() }
    }

    // ------------------------------------------------------------------ clipboard

    @discardableResult
    public func sendClipboard(_ text: String, to peerId: String? = nil) -> Bool {
        let ok = node.sendClipboard(text, peerId: peerId)
        ui {
            self.clips = self.node.clipSnapshot()
            if !ok { self.lastError = "Clipboard not sent (sync is off, filtered as sensitive, or no device is connected)" }
        }
        return ok
    }

    public func clearClipboardHistory() {
        node.clearClipboardHistory()
        ui { self.clips = [] }
    }

    // ------------------------------------------------------------------ gallery / move / screenshots

    public func loadGallery(peerId: String, offset: Int, limit: Int = 60, query: String, completion: @escaping (GalleryPage?) -> Void) {
        bg {
            let page = self.node.galleryList(peerId: peerId, offset: offset, limit: limit, query: query.isEmpty ? nil : query)
            DispatchQueue.main.async { completion(page) }
        }
    }

    public func loadThumb(peerId: String, mediaId: String, px: Int = 256, completion: @escaping (Data?) -> Void) {
        bg {
            let data = self.node.galleryThumb(peerId: peerId, mediaId: mediaId, px: px)
            DispatchQueue.main.async { completion(data) }
        }
    }

    public func pullGallery(peerId: String, ids: [String], completion: @escaping (String?) -> Void) {
        bg {
            let tid = self.node.pull(peerId: peerId, kind: "gallery", refs: ids.map { MoveRef("gallery", $0) })
            DispatchQueue.main.async {
                self.transfers = self.node.transferSnapshot()
                completion(tid)
            }
        }
    }

    public func loadMoveCategories(peerId: String, completion: @escaping ([MoveCategory]?) -> Void) {
        bg {
            let cats = self.node.moveCategories(peerId: peerId)
            DispatchQueue.main.async { completion(cats) }
        }
    }

    public func loadMoveItems(peerId: String, category: String, offset: Int, limit: Int = 100, completion: @escaping (MoveItemsPage?) -> Void) {
        bg {
            let page = self.node.moveItems(peerId: peerId, category: category, offset: offset, limit: limit)
            DispatchQueue.main.async { completion(page) }
        }
    }

    public func pullMove(peerId: String, refs: [MoveRef], completion: @escaping (String?) -> Void) {
        bg {
            let tid = self.node.pull(peerId: peerId, kind: "move", refs: refs)
            DispatchQueue.main.async {
                self.transfers = self.node.transferSnapshot()
                completion(tid)
            }
        }
    }

    @discardableResult
    public func requestScreenshot(peerId: String, notice: ScreenshotNotice) -> String? {
        let tid = node.requestScreenshot(peerId: peerId, notice: notice)
        ui {
            self.transfers = self.node.transferSnapshot()
            if tid == nil { self.lastError = "Screenshot request failed" }
        }
        return tid
    }

    @discardableResult
    public func notifyScreenshot(_ notice: ScreenshotNotice) -> Bool {
        let ok = node.notifyScreenshot(notice)
        if !ok { ui { self.lastError = "No connected device to notify about the screenshot" } }
        return ok
    }

    // ------------------------------------------------------------------ settings

    public func updateSettings(_ change: (Settings) -> Void) {
        node.updateSettings(change)
        ui {
            self.rev += 1
            self.nearby = self.node.nearby()
        }
    }

    public var destDir: URL { node.destRoot() }
    public var screenshotDir: URL { node.screenshotDir() }
    public var settings: Settings { node.settings }
}
