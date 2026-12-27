import Foundation
import Crypto

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

public protocol NodeListener: AnyObject {
    func onNearby(_ devices: [NearbyDevice])
    func onPeersChanged(_ peers: [PeerRecord])
    func onPairingSession(_ session: PairingSession?)
    func onPairingAnnounce(_ device: DeviceInfo, _ address: String, _ port: Int, _ sessionId: String)
    func onPairingResult(_ ok: Bool, _ peer: PeerRecord?, _ error: String)
    func onPaired(_ peer: PeerRecord)
    func onConnection(_ peer: PeerRecord, _ connected: Bool)
    func onTransfer(_ transfer: TransferRecord)
    func onOffer(_ transfer: TransferRecord)
    func onClipboard(_ entry: ClipEntry, _ incoming: Bool)
    func onScreenshot(_ peerId: String, _ notice: ScreenshotNotice)
    func onLog(_ line: String)
}

public extension NodeListener {
    func onNearby(_ devices: [NearbyDevice]) {}
    func onPeersChanged(_ peers: [PeerRecord]) {}
    func onPairingSession(_ session: PairingSession?) {}
    func onPairingAnnounce(_ device: DeviceInfo, _ address: String, _ port: Int, _ sessionId: String) {}
    func onPairingResult(_ ok: Bool, _ peer: PeerRecord?, _ error: String) {}
    func onPaired(_ peer: PeerRecord) {}
    func onConnection(_ peer: PeerRecord, _ connected: Bool) {}
    func onTransfer(_ transfer: TransferRecord) {}
    func onOffer(_ transfer: TransferRecord) {}
    func onClipboard(_ entry: ClipEntry, _ incoming: Bool) {}
    func onScreenshot(_ peerId: String, _ notice: ScreenshotNotice) {}
    func onLog(_ line: String) {}
}

/// A TLS connection with its frame stream.
public final class TlsConn {
    public let tls: TlsConnection
    public let frames: FrameStream

    init(_ tls: TlsConnection) {
        self.tls = tls
        self.frames = FrameStream(tls)
    }

    public func close() {
        frames.close()
        tls.close()
    }
}

/// One SWAVO node: identity, discovery, TLS listener, pairing, authenticated links, transfers,
/// clipboard, gallery and MOVE services. Port of Node.kt / SwavoNode.cs; the three cores must
/// stay in step on the wire.
public final class SwavoNode {
    public let store: StateStore
    public let platform: String
    public let tls: TlsProvider
    public weak var listener: NodeListener?
    public var gallery: GalleryProvider?
    public var move: MoveProvider?
    public var accounts: AccountProvider?
    public var sourceResolver: ((String) -> TransferSource?)?

    public private(set) var identity: Identity
    public var settings: Settings
    public var peers: [PeerRecord]
    public var transfers: [TransferRecord]
    public var clipHistory: [ClipEntry]
    public var manifest: [ManifestEntry]

    private let stateLock = NSLock()
    private let linksLock = NSLock()
    private var links: [String: Link] = [:]
    private let connectingLock = NSLock()
    private var connecting = Set<String>()
    private let nearbyLock = NSLock()
    private var nearbyMap: [String: NearbyDevice] = [:]
    private let pendingLock = NSLock()
    private var pendingMap: [String: PendingOffer] = [:]
    private let expectedLock = NSLock()
    private var expectedIncoming = Set<String>()
    private let requestsLock = NSLock()
    private var requests: [String: Waiter] = [:]
    private let sourceCacheLock = NSLock()
    private var sourceCache: [String: TransferSource] = [:]

    private let pairLock = NSLock()
    private var _pairSession: PairingSession?
    private let runLock = NSLock()
    private var _running = false
    private let listenLock = NSLock()
    private var listenFd: Int32 = -1
    private var discoveryFd: Int32 = -1

    // ------------------------------------------------------------------ inner types

    public enum OutKind { case file, move, gallery, screenshot }

    public final class Ctl {
        public let type: Int
        public let json: JObj
        init(_ type: Int, _ json: JObj) {
            self.type = type
            self.json = json
        }
    }

    private final class PendingOffer {
        let record: TransferRecord
        let link: Link
        let indexes: Set<Int>
        init(_ record: TransferRecord, _ link: Link, _ indexes: Set<Int>) {
            self.record = record
            self.link = link
            self.indexes = indexes
        }
    }

    private final class Waiter {
        let cond = NSCondition()
        var response: JObj?
        var done = false
    }

    public final class IncomingFile {
        public let item: TransferItemState
        public let part: URL
        public var target: URL
        public var relForManifest: String
        var handle: FileHandle?
        var written: Int64 = 0

        init(_ item: TransferItemState, _ part: URL, _ target: URL, _ relForManifest: String) {
            self.item = item
            self.part = part
            self.target = target
            self.relForManifest = relForManifest
        }
    }

    public final class IncomingState {
        public let record: TransferRecord
        public var files: [Int: IncomingFile] = [:]
        var lastNotify: Int64 = 0
        var aborted = false

        init(_ record: TransferRecord) {
            self.record = record
        }
    }

    public final class Link {
        public let peer: PeerRecord
        public let conn: TlsConn
        public let client: Bool
        public let frames: FrameStream
        public let outLock = NSLock()
        public let stateLock = NSLock()
        public let controlLock = NSCondition()
        private let aliveLock = NSLock()
        private var _alive = true
        public var control: [Ctl] = []
        public var lastRead: Int64 = nowMs()
        public var activeIncoming: IncomingState?
        private unowned let node: SwavoNode

        init(_ node: SwavoNode, _ peer: PeerRecord, _ conn: TlsConn, _ client: Bool) {
            self.node = node
            self.peer = peer
            self.conn = conn
            self.client = client
            self.frames = conn.frames
        }

        public var alive: Bool {
            aliveLock.lock()
            defer { aliveLock.unlock() }
            return _alive
        }

        public func send(_ type: Int, _ payload: Data) throws {
            try frames.write(type, payload)
        }

        public func sendJson(_ type: Int, _ obj: JObj) throws {
            try frames.writeJson(type, obj)
        }

        func start() {
            node.spawn("swavo-read-\(peer.name)") { [weak self] in self?.readLoop() }
            node.spawn("swavo-ping-\(peer.name)") { [weak self] in self?.pingLoop() }
        }

        private func pingLoop() {
            while alive {
                for _ in 0..<8 {
                    if !alive { return }
                    usleep(1_000_000)
                }
                if !alive { return }
                if nowMs() - lastRead > 35_000 {
                    close()
                    return
                }
                do {
                    try sendJson(Msg.PING, ["n": SwCrypto.randomHex(4)])
                } catch {
                    close()
                    return
                }
            }
        }

        private func readLoop() {
            while alive {
                guard let f = frames.read() else { break }
                lastRead = nowMs()
                dispatch(f)
            }
            node.linkClosed(self)
        }

        private func dispatch(_ f: Frame) {
            switch f.type {
            case Msg.PING:
                let o = frames.json(f)
                try? sendJson(Msg.PONG, ["n": o["n"] ?? 0])
            case Msg.PONG:
                break
            case Msg.OFFER:
                node.handleOffer(self, frames.json(f))
            case Msg.CHUNK:
                node.handleChunk(self, f.payload)
            case Msg.ITEM_DONE:
                node.handleItemDone(self, frames.json(f))
            case Msg.TRANSFER_DONE:
                node.handleTransferDone(self, frames.json(f))
            case Msg.CANCEL:
                node.handleCancel(self, frames.json(f))
            case Msg.GALLERY_LIST:
                node.handleGalleryList(self, frames.json(f))
            case Msg.THUMB_REQ:
                node.handleThumbReq(self, frames.json(f))
            case Msg.MOVE_CATS_REQ:
                node.handleMoveCats(self, frames.json(f))
            case Msg.MOVE_ITEMS_REQ:
                node.handleMoveItems(self, frames.json(f))
            case Msg.PULL_REQ:
                node.handlePullReq(self, frames.json(f))
            case Msg.ACCOUNTS_REQ:
                node.handleAccountsReq(self, frames.json(f))
            case Msg.CLIP_PUSH:
                node.handleClipPush(self, frames.json(f))
            case Msg.ACCEPT, Msg.REJECT, Msg.ITEM_RESULT, Msg.PULL_FAIL, Msg.PULL_OK, Msg.CLIP_ACK,
                 Msg.SCREEN_NOTIFY, Msg.THUMB, Msg.THUMB_FAIL, Msg.GALLERY_PAGE, Msg.MOVE_CATS, Msg.MOVE_ITEMS, Msg.ACCOUNTS:
                node.handleControl(self, f.type, frames.json(f))
            default:
                break  // unknown types are ignored so future versions can add messages
            }
        }

        public func awaitControl(_ timeoutMs: Int, _ pred: (Ctl) -> Bool) -> Ctl? {
            let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
            controlLock.lock()
            defer { controlLock.unlock() }
            while true {
                if let idx = control.firstIndex(where: pred) {
                    let c = control.remove(at: idx)
                    return c
                }
                if !alive { return nil }
                let now = Date()
                if now >= deadline { return nil }
                _ = controlLock.wait(until: min(deadline, now.addingTimeInterval(0.4)))
            }
        }

        public func route(_ c: Ctl) {
            controlLock.lock()
            control.append(c)
            controlLock.signal()
            controlLock.unlock()
        }

        /// Returns true if this call actually closed the link.
        @discardableResult
        public func close() -> Bool {
            aliveLock.lock()
            if !_alive {
                aliveLock.unlock()
                return false
            }
            _alive = false
            aliveLock.unlock()
            frames.close()
            conn.close()
            controlLock.lock()
            controlLock.broadcast()
            controlLock.unlock()
            return true
        }
    }

    // ------------------------------------------------------------------ init

    public init(
        store: StateStore,
        platform: String,
        defaultName: String,
        listener: NodeListener? = nil,
        gallery: GalleryProvider? = nil,
        move: MoveProvider? = nil,
        accounts: AccountProvider? = nil,
        tls: TlsProvider,
        sourceResolver: ((String) -> TransferSource?)? = nil
    ) {
        self.store = store
        self.platform = platform
        self.tls = tls
        self.listener = listener
        self.gallery = gallery
        self.move = move
        self.accounts = accounts
        self.sourceResolver = sourceResolver
        self.identity = store.loadIdentity(defaultName: defaultName, platform: platform)
        self.settings = store.loadSettings()
        if settings.deviceName == "SWAVO device" || settings.deviceName.trimmingCharacters(in: .whitespaces).isEmpty {
            settings.deviceName = defaultName
        }
        if identity.name != settings.deviceName {
            self.identity = identity.withName(settings.deviceName)
        }
        self.peers = store.loadPeers()
        self.transfers = store.loadTransfers()
        self.clipHistory = store.loadClipboardHistory()
        self.manifest = store.loadManifest()
    }

    // ------------------------------------------------------------------ helpers

    func spawn(_ name: String, _ body: @escaping () -> Void) {
        let t = Thread { body() }
        t.name = name
        t.start()
    }

    func safe(_ block: () -> Void) {
        block()
    }

    // ------------------------------------------------------------------ lifecycle

    public var isRunning: Bool {
        runLock.lock()
        defer { runLock.unlock() }
        return _running
    }

    private func setRunning(_ v: Bool) -> Bool {
        runLock.lock()
        defer { runLock.unlock() }
        if _running == v { return false }
        _running = v
        return true
    }

    public func start() {
        guard setRunning(true) else { return }
        // A peer can drop a socket at any moment (revoke, cancel, crash). Without this, the
        // write to the dead socket raises SIGPIPE and kills the whole process on POSIX.
        signal(SIGPIPE, SIG_IGN)
        do {
            let l = try tls.listen(port: settings.listenPort, certPem: identity.certPem(), keyPem: identity.keyPem())
            listenLock.lock()
            listenerObj = l
            listenLock.unlock()
            safe { listener?.onLog("listening on \(settings.listenPort)") }
        } catch {
            _ = setRunning(false)
            safe { listener?.onLog("cannot listen on \(settings.listenPort): \(error.localizedDescription)") }
            return
        }
        spawn("swavo-accept") { [weak self] in self?.acceptLoop() }
        spawn("swavo-discovery") { [weak self] in self?.discoveryLoop() }
        spawn("swavo-tick") { [weak self] in self?.tickLoop() }
        spawn("swavo-announce") { [weak self] in self?.broadcastAnnounce() }
    }

    private var listenerObj: TlsListener?

    public func stop() {
        guard setRunning(false) else { return }
        pairLock.lock()
        _pairSession = nil
        pairLock.unlock()
        listenLock.lock()
        let l = listenerObj
        listenerObj = nil
        let dfd = discoveryFd
        discoveryFd = -1
        listenLock.unlock()
        l?.close()
        if dfd >= 0 { closeFd(dfd) }
        for link in allLinks() { link.close() }
        linksLock.lock()
        let ids = Array(links.keys)
        for id in ids { links.removeValue(forKey: id) }
        linksLock.unlock()
    }

    private func allLinks() -> [Link] {
        linksLock.lock()
        defer { linksLock.unlock() }
        return Array(links.values)
    }

    private func tickLoop() {
        while isRunning {
            for _ in 0..<20 {
                if !isRunning { return }
                usleep(100_000)
            }
            tick()
        }
    }

    private func tick() {
        pairLock.lock()
        if let ps = _pairSession, ps.expired() {
            _pairSession = nil
            pairLock.unlock()
            safe { listener?.onPairingSession(nil) }
        } else {
            pairLock.unlock()
        }
        stateLock.lock()
        let snapshot = peers
        stateLock.unlock()
        for p in snapshot where linkFor(p.deviceId) == nil {
            maybeConnect(p)
        }
        let cutoff = nowMs() - 15_000
        var sorted: [NearbyDevice] = []
        nearbyLock.lock()
        for (id, n) in nearbyMap where n.seenAt < cutoff {
            nearbyMap.removeValue(forKey: id)
        }
        sorted = Array(nearbyMap.values).sorted { $0.device.name < $1.device.name }
        nearbyLock.unlock()
        safe { listener?.onNearby(sorted) }
    }

    private func linkFor(_ deviceId: String) -> Link? {
        linksLock.lock()
        defer { linksLock.unlock() }
        if let l = links[deviceId], l.alive { return l }
        return nil
    }

    private func acceptLoop() {
        listenLock.lock()
        let l = listenerObj
        listenLock.unlock()
        guard let listener = l else { return }
        while isRunning {
            guard let tlsConn = listener.accept(10_000) else { break }
            spawn("swavo-in") { [weak self] in self?.handleIncoming(tlsConn) }
        }
    }

    private func handleIncoming(_ tlsConn: TlsConnection) {
        let conn = TlsConn(tlsConn)
        tlsConn.setReadTimeout(10_000)
        guard let f = conn.frames.read() else { conn.close(); return }
        let hello = conn.frames.json(f)
        if f.type != Msg.HELLO || jint(hello, "v") != PROTO_VERSION {
            try? conn.frames.writeJson(Msg.AUTH_FAIL, ["reason": "bad-hello"])
            conn.close()
            return
        }
        switch jstr(hello, "mode") {
        case "pair":
            handlePairServer(conn, hello)
        case "link":
            handleLinkServer(conn, hello)
        default:
            try? conn.frames.writeJson(Msg.AUTH_FAIL, ["reason": "bad-mode"])
            conn.close()
        }
    }

    // ------------------------------------------------------------------ pairing

    public func startPairing() -> PairingSession {
        let code = String(format: "%06d", Int.random(in: 0..<1_000_000))
        let session = PairingSession(UUID().uuidString.lowercased(), code)
        pairLock.lock()
        _pairSession = session
        pairLock.unlock()
        safe { listener?.onPairingSession(session) }
        spawn("swavo-announce") { [weak self] in self?.broadcastAnnounce() }
        return session
    }

    public var currentPairing: PairingSession? {
        pairLock.lock()
        defer { pairLock.unlock() }
        return _pairSession
    }

    public func cancelPairing() {
        pairLock.lock()
        let had = _pairSession != nil
        _pairSession = nil
        pairLock.unlock()
        if had { safe { listener?.onPairingSession(nil) } }
    }

    private func handlePairServer(_ conn: TlsConn, _ hello: JObj) {
        guard let session = currentPairing, !session.expired(), jstr(hello, "session") == session.sessionId else {
            try? conn.frames.writeJson(Msg.AUTH_FAIL, ["reason": "no-session"])
            conn.close()
            return
        }
        let fpClient = conn.tls.remoteFingerprint
        let fpServer = identity.fingerprint
        let code = Array(session.code.utf8)
        let ephHello = jstr(hello, "eph")
        let nonceHello = jstr(hello, "nonce")
        let clientProof = SwCrypto.hmacHex(key: Data(code), "swavo-pair-v1|client|\(session.sessionId)|\(fpClient)|\(fpServer)|\(ephHello)|\(nonceHello)")
        if !SwCrypto.constEqStr(clientProof, jstr(hello, "proof")) {
            try? conn.frames.writeJson(Msg.AUTH_FAIL, ["reason": "bad-code"])
            safe { listener?.onPairingResult(false, nil, "wrong code") }
            conn.close()
            return
        }
        let eph = P256Ephemeral()
        do {
            let ephB64 = SwCrypto.b64(eph.publicSpki)
            let nonceS = SwCrypto.randomHex(16)
            let serverProof = SwCrypto.hmacHex(key: Data(code), "swavo-pair-v1|server|\(session.sessionId)|\(fpServer)|\(fpClient)|\(ephB64)|\(nonceS)|\(ephHello)|\(nonceHello)")
            guard let peerSpki = SwCrypto.unb64(ephHello) else { throw SwError.message("bad ephemeral key") }
            let shared = try SwCrypto.ecdh(privateKey: eph.key, peerSpki: peerSpki)
            let linkKey = SwCrypto.hkdf(ikm: shared, salt: Data(session.sessionId.utf8), info: Data("swavo-link-v1".utf8), len: 32)
            let peer = PeerRecord(
                jstr(hello, "deviceId"), jstr(hello, "name"), jstr(hello, "platform"), fpClient,
                SwCrypto.hex(linkKey), nowMs(), conn.tls.remoteAddress, jint(hello, "port", LISTEN_PORT), nowMs()
            )
            let id = identity
            try conn.frames.writeJson(Msg.HELLO, [
                "v": PROTO_VERSION, "mode": "pair", "session": session.sessionId,
                "deviceId": id.deviceId, "name": id.name, "platform": id.platform,
                "eph": ephB64, "nonce": nonceS, "proof": serverProof, "port": settings.listenPort,
            ])
            _ = conn.frames.read()
            pairLock.lock()
            _pairSession = nil
            pairLock.unlock()
            safe { listener?.onPairingSession(nil) }
            addOrUpdatePeer(peer)
            safe { listener?.onPairingResult(true, peer, "") }
            safe { listener?.onPaired(peer) }
            conn.close()
            spawn("swavo-connect") { [weak self] in self?.maybeConnect(peer) }
        } catch {
            try? conn.frames.writeJson(Msg.AUTH_FAIL, ["reason": "bad-key"])
            conn.close()
        }
    }

    /// Joins a pairing session started on another device. Blocking.
    @discardableResult
    public func joinPairing(address: String, port: Int, sessionId: String, code: String) -> PeerRecord? {
        var tlsConn: TlsConnection? = nil
        do {
            let c = try tls.connect(host: address, port: port, certPem: identity.certPem(), keyPem: identity.keyPem(), timeoutMs: 6000)
            tlsConn = c
            let conn = TlsConn(c)
            let fpClient = identity.fingerprint
            let fpServer = c.remoteFingerprint
            let eph = P256Ephemeral()
            let ephB64 = SwCrypto.b64(eph.publicSpki)
            let nonceC = SwCrypto.randomHex(16)
            let proof = SwCrypto.hmacHex(key: Data(code.utf8), "swavo-pair-v1|client|\(sessionId)|\(fpClient)|\(fpServer)|\(ephB64)|\(nonceC)")
            let id = identity
            try conn.frames.writeJson(Msg.HELLO, [
                "v": PROTO_VERSION, "mode": "pair", "session": sessionId,
                "deviceId": id.deviceId, "name": id.name, "platform": id.platform,
                "eph": ephB64, "nonce": nonceC, "proof": proof, "port": settings.listenPort,
            ])
            c.setReadTimeout(8000)
            guard let f = conn.frames.read() else { throw SwError.message("no reply from host") }
            let o = conn.frames.json(f)
            if f.type == Msg.AUTH_FAIL {
                let reason = jstr(o, "reason", "failed")
                safe { listener?.onPairingResult(false, nil, reason == "bad-code" ? "wrong code" : reason) }
                conn.close()
                return nil
            }
            if f.type != Msg.HELLO || jstr(o, "mode") != "pair" { throw SwError.message("unexpected reply") }
            let ephS = jstr(o, "eph")
            let nonceS = jstr(o, "nonce")
            let expected = SwCrypto.hmacHex(key: Data(code.utf8), "swavo-pair-v1|server|\(sessionId)|\(fpServer)|\(fpClient)|\(ephS)|\(nonceS)|\(ephB64)|\(nonceC)")
            if !SwCrypto.constEqStr(expected, jstr(o, "proof")) { throw SwError.message("host failed verification") }
            guard let peerSpki = SwCrypto.unb64(ephS) else { throw SwError.message("bad ephemeral key") }
            let shared = try SwCrypto.ecdh(privateKey: eph.key, peerSpki: peerSpki)
            let linkKey = SwCrypto.hkdf(ikm: shared, salt: Data(sessionId.utf8), info: Data("swavo-link-v1".utf8), len: 32)
            let peer = PeerRecord(
                jstr(o, "deviceId"), jstr(o, "name"), jstr(o, "platform"), fpServer,
                SwCrypto.hex(linkKey), nowMs(), address, jint(o, "port", port), nowMs()
            )
            try? conn.frames.writeJson(Msg.AUTH_OK, [:])
            addOrUpdatePeer(peer)
            safe { listener?.onPairingResult(true, peer, "") }
            safe { listener?.onPaired(peer) }
            conn.close()
            spawn("swavo-connect") { [weak self] in self?.maybeConnect(peer) }
            return peer
        } catch {
            if let c = tlsConn { c.close() }
            safe { listener?.onPairingResult(false, nil, error.localizedDescription) }
            return nil
        }
    }

    private func addOrUpdatePeer(_ peer: PeerRecord) {
        stateLock.lock()
        peers.removeAll { $0.deviceId == peer.deviceId }
        peers.append(peer)
        store.savePeers(peers)
        let snapshot = peers
        stateLock.unlock()
        safe { listener?.onPeersChanged(snapshot) }
    }

    public func revokePeer(_ deviceId: String) {
        // Removing the peer and grabbing its link happens under the state lock that onLinkReady also
        // uses, so a handshake finishing at the same moment cannot leave an orphan link behind.
        stateLock.lock()
        let before = peers.count
        peers.removeAll { $0.deviceId == deviceId }
        let removed = peers.count != before
        if removed { store.savePeers(peers) }
        linksLock.lock()
        let toClose = links[deviceId]
        linksLock.unlock()
        let snapshot = peers
        stateLock.unlock()
        if let l = toClose { linkClosed(l) }
        if removed {
            safe { listener?.onPeersChanged(snapshot) }
            safe { listener?.onLog("revoked \(deviceId)") }
        }
    }

    // ------------------------------------------------------------------ links

    private func handleLinkServer(_ conn: TlsConn, _ hello: JObj) {
        let deviceId = jstr(hello, "deviceId")
        stateLock.lock()
        let snapshot = peers
        stateLock.unlock()
        let id = identity
        guard let peer = snapshot.first(where: { $0.deviceId == deviceId }),
              SwCrypto.constEqStr(peer.fingerprint, conn.tls.remoteFingerprint) else {
            try? conn.frames.writeJson(Msg.AUTH_FAIL, ["reason": "unknown-device"])
            safe { listener?.onLog("rejected link from unknown device \(deviceId)") }
            conn.close()
            return
        }
        let nonceC = jstr(hello, "nonce")
        let nonceS = SwCrypto.randomHex(16)
        guard let key = SwCrypto.unhex(peer.linkKey) else { conn.close(); return }
        let transcript = "\(conn.tls.remoteFingerprint)|\(id.fingerprint)"
        let serverProof = SwCrypto.hmacHex(key: key, "swavo-auth-v1|server|\(nonceC)|\(nonceS)|\(transcript)")
        try? conn.frames.writeJson(Msg.AUTH_CHALLENGE, ["nonce": nonceS, "proof": serverProof])
        conn.tls.setReadTimeout(8000)
        let f = conn.frames.read()
        if f == nil || f!.type != Msg.AUTH_PROOF {
            try? conn.frames.writeJson(Msg.AUTH_FAIL, ["reason": "bad-proof"])
            conn.close()
            return
        }
        conn.tls.setReadTimeout(0)
        let expected = SwCrypto.hmacHex(key: key, "swavo-auth-v1|client|\(nonceC)|\(nonceS)|\(transcript)")
        if !SwCrypto.constEqStr(expected, jstr(conn.frames.json(f!), "proof")) {
            try? conn.frames.writeJson(Msg.AUTH_FAIL, ["reason": "bad-proof"])
            conn.close()
            return
        }
        try? conn.frames.writeJson(Msg.AUTH_OK, ["deviceId": id.deviceId, "name": id.name, "platform": id.platform])
        stateLock.lock()
        peer.name = jstr(hello, "name", peer.name)
        peer.platform = jstr(hello, "platform", peer.platform)
        peer.lastAddress = conn.tls.remoteAddress
        peer.lastPort = jint(hello, "port", peer.lastPort)
        peer.lastSeen = nowMs()
        store.savePeers(peers)
        stateLock.unlock()
        onLinkReady(Link(self, peer, conn, false))
    }

    private func handleLinkClient(_ peer: PeerRecord) throws {
        guard let address = peer.lastAddress, !address.isEmpty else { throw SwError.message("no address") }
        let id = identity
        let c = try tls.connect(host: address, port: peer.lastPort, certPem: id.certPem(), keyPem: id.keyPem(), timeoutMs: 4000)
        let conn = TlsConn(c)
        if !SwCrypto.constEqStr(c.remoteFingerprint, peer.fingerprint) {
            conn.close()
            throw SwError.message("certificate mismatch")
        }
        let nonceC = SwCrypto.randomHex(16)
        try conn.frames.writeJson(Msg.HELLO, [
            "v": PROTO_VERSION, "mode": "link", "deviceId": id.deviceId, "name": id.name,
            "platform": id.platform, "nonce": nonceC, "port": settings.listenPort,
        ])
        c.setReadTimeout(8000)
        guard let f1 = conn.frames.read() else {
            conn.close()
            throw SwError.message("no challenge")
        }
        let o1 = conn.frames.json(f1)
        if f1.type != Msg.AUTH_CHALLENGE {
            conn.close()
            throw SwError.message(jstr(o1, "reason", "rejected"))
        }
        let nonceS = jstr(o1, "nonce")
        let key = SwCrypto.unhex(peer.linkKey) ?? Data()
        let transcript = "\(id.fingerprint)|\(peer.fingerprint)"
        let expectedS = SwCrypto.hmacHex(key: key, "swavo-auth-v1|server|\(nonceC)|\(nonceS)|\(transcript)")
        if !SwCrypto.constEqStr(expectedS, jstr(o1, "proof")) {
            conn.close()
            throw SwError.message("server authentication failed")
        }
        let proofC = SwCrypto.hmacHex(key: key, "swavo-auth-v1|client|\(nonceC)|\(nonceS)|\(transcript)")
        try conn.frames.writeJson(Msg.AUTH_PROOF, ["proof": proofC])
        guard let f2 = conn.frames.read() else {
            conn.close()
            throw SwError.message("no auth result")
        }
        if f2.type != Msg.AUTH_OK {
            conn.close()
            throw SwError.message(jstr(conn.frames.json(f2), "reason", "rejected"))
        }
        c.setReadTimeout(0)
        stateLock.lock()
        peer.lastSeen = nowMs()
        store.savePeers(peers)
        stateLock.unlock()
        onLinkReady(Link(self, peer, conn, true))
    }

    private func maybeConnect(_ peer: PeerRecord) {
        if !isRunning { return }
        if linkFor(peer.deviceId) != nil { return }
        guard let addr = peer.lastAddress, !addr.isEmpty else { return }
        // Only the device with the smaller id dials. That keeps two paired devices from opening
        // two links at the same moment and dropping both.
        if identity.deviceId > peer.deviceId { return }
        connectingLock.lock()
        let added = connecting.insert(peer.deviceId).inserted
        connectingLock.unlock()
        if !added { return }
        spawn("swavo-dial") { [weak self] in
            guard let self = self else { return }
            defer {
                self.connectingLock.lock()
                self.connecting.remove(peer.deviceId)
                self.connectingLock.unlock()
            }
            do {
                if self.isRunning && self.linkFor(peer.deviceId) == nil {
                    try self.handleLinkClient(peer)
                }
            } catch {
                self.safe { self.listener?.onLog("connect \(peer.name) failed: \(error.localizedDescription)") }
            }
        }
    }

    /// Tries one immediate connection attempt to a paired peer. Blocking, returns true when connected.
    public func connectPeer(_ deviceId: String) -> Bool {
        stateLock.lock()
        let peer = peers.first { $0.deviceId == deviceId }
        stateLock.unlock()
        guard let p = peer else { return false }
        if linkFor(deviceId) != nil { return true }
        do {
            try handleLinkClient(p)
            return true
        } catch {
            return false
        }
    }

    private func onLinkReady(_ newLink: Link) {
        var rejected = false
        stateLock.lock()
        let known = peers.first { $0.deviceId == newLink.peer.deviceId }
        linksLock.lock()
        let existing = links[newLink.peer.deviceId]
        if known == nil || !SwCrypto.constEqStr(known!.fingerprint, newLink.peer.fingerprint) {
            rejected = true  // revoked while the handshake was running
        } else if let e = existing, e.alive, e !== newLink {
            rejected = true  // duplicate link, keep the one that is already up
        } else {
            links[newLink.peer.deviceId] = newLink
            newLink.peer.lastSeen = nowMs()
            store.savePeers(peers)
        }
        linksLock.unlock()
        stateLock.unlock()
        if rejected {
            newLink.close()
            safe { listener?.onLog("dropped link for \(newLink.peer.name)") }
            return
        }
        newLink.start()
        safe { listener?.onConnection(newLink.peer, true) }
        safe { listener?.onLog("connected: \(newLink.peer.name) (\(newLink.client ? "out" : "in"))") }
    }

    func linkClosed(_ link: Link) {
        if !link.close() { return }
        linksLock.lock()
        if links[link.peer.deviceId] === link { links.removeValue(forKey: link.peer.deviceId) }
        linksLock.unlock()
        link.stateLock.lock()
        let st = link.activeIncoming
        link.activeIncoming = nil
        link.stateLock.unlock()
        if let st = st {
            abortIncomingFiles(st)
            st.record.status = TransferStatus.PAUSED
            persistTransfers()
            safe { listener?.onTransfer(st.record) }
        }
        safe { listener?.onConnection(link.peer, false) }
    }

    public func isConnected(_ peerId: String) -> Bool {
        return linkFor(peerId) != nil
    }

    public func connectedPeers() -> [String] {
        return allLinks().filter { $0.alive }.map { $0.peer.deviceId }
    }

    // ------------------------------------------------------------------ settings

    public func updateSettings(_ change: (Settings) -> Void) {
        stateLock.lock()
        change(settings)
        if settings.deviceName.trimmingCharacters(in: .whitespaces).isEmpty {
            settings.deviceName = "SWAVO device"
        }
        store.saveSettings(settings)
        identity = identity.withName(settings.deviceName)
        stateLock.unlock()
        spawn("swavo-announce") { [weak self] in self?.broadcastAnnounce() }
    }

    public func destRoot() -> URL {
        let d = settings.destDir.isEmpty ? store.dir.appendingPathComponent("received").path : settings.destDir
        let url = URL(fileURLWithPath: d)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public func screenshotDir() -> URL {
        let d = settings.screenshotDir.isEmpty ? destRoot().appendingPathComponent("Screenshots").path : settings.screenshotDir
        let url = URL(fileURLWithPath: d)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // ------------------------------------------------------------------ discovery

    private func announceDict() -> JObj {
        let id = identity
        return [
            "swavo": "swavo", "v": PROTO_VERSION, "t": "announce",
            "deviceId": id.deviceId, "name": id.name, "platform": id.platform,
            "port": settings.listenPort, "pairing": currentPairing?.sessionId ?? "",
        ]
    }

    private func discoveryLoop() {
        let fd = socket(AF_INET, sockStreamDgram, 0)
        if fd < 0 {
            safe { listener?.onLog("discovery stopped: cannot create socket") }
            return
        }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        #if canImport(Darwin)
        // Darwin needs SO_REUSEPORT before a second socket may bind the discovery port.
        // Linux only needs SO_REUSEADDR (and mixing in SO_REUSEPORT would break sharing the
        // port with the Kotlin and .NET nodes on the same host during interop tests).
        setsockopt(fd, SOL_SOCKET, swSO_REUSEPORT, &one, socklen_t(MemoryLayout<Int32>.size))
        #endif
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &one, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 0, tv_usec: 500_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(settings.discoveryPort).bigEndian)
        addr.sin_addr = in_addr(s_addr: in_addr_t(INADDR_ANY))
        #if canImport(Darwin)
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if bindResult != 0 {
            closeFd(fd)
            safe { listener?.onLog("discovery stopped: cannot bind \(settings.discoveryPort)") }
            return
        }
        listenLock.lock()
        discoveryFd = fd
        listenLock.unlock()

        var lastAnnounce: Int64 = 0
        var buf = [UInt8](repeating: 0, count: 8192)
        while isRunning {
            let now = nowMs()
            if now - lastAnnounce >= 2000 {
                lastAnnounce = now
                sendAnnounce(fd)
            }
            var from = sockaddr_in()
            var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    recvfrom(fd, &buf, buf.count, 0, sa, &fromLen)
                }
            }
            if n > 0 {
                handleDatagram(Array(buf[0..<n]), from: from)
            } else if n < 0 {
                let e = errno
                if e != EAGAIN && e != EWOULDBLOCK && e != EINTR && isRunning {
                    usleep(50_000)
                }
                if !isRunning { break }
            }
        }
        closeFd(fd)
    }

    private func sendAnnounce(_ fd: Int32) {
        let text = String(data: encodeJson(announceDict()), encoding: .utf8) ?? ""
        let bytes = Array(text.utf8)
        var targets = Set<String>()
        var ifaddr: UnsafeMutablePointer<ifaddrs>? = nil
        if getifaddrs(&ifaddr) == 0 {
            var cur = ifaddr
            while let c = cur {
                let flags = UInt32(c.pointee.ifa_flags)
                if (flags & UInt32(IFF_UP)) != 0 && (flags & UInt32(IFF_BROADCAST)) != 0,
                   let addrPtr = c.pointee.ifa_addr, let maskPtr = c.pointee.ifa_netmask,
                   Int32(addrPtr.pointee.sa_family) == AF_INET, Int32(maskPtr.pointee.sa_family) == AF_INET {
                    // Compute the subnet broadcast address from the interface address and netmask.
                    // (Same result as getifaddrs' ifu_broadaddr, with a portable code path.)
                    let sin = UnsafeRawPointer(addrPtr).assumingMemoryBound(to: sockaddr_in.self).pointee
                    let mask = UnsafeRawPointer(maskPtr).assumingMemoryBound(to: sockaddr_in.self).pointee
                    let ip = UInt32(bigEndian: sin.sin_addr.s_addr)
                    let m = UInt32(bigEndian: mask.sin_addr.s_addr)
                    let bc = (ip & m) | ~m
                    var host = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    var bcAddr = in_addr(s_addr: in_addr_t(bc.bigEndian))
                    if inet_ntop(AF_INET, &bcAddr, &host, socklen_t(host.count)) != nil {
                        let s = String(cString: host)
                        if !s.isEmpty { targets.insert(s) }
                    }
                }
                cur = c.pointee.ifa_next
            }
            freeifaddrs(ifaddr)
        }
        targets.insert("255.255.255.255")
        for t in targets {
            sendDatagram(fd, bytes, to: t, port: settings.discoveryPort)
        }
    }

    private func sendDatagram(_ fd: Int32, _ bytes: [UInt8], to host: String, port: Int) {
        var to = sockaddr_in()
        to.sin_family = sa_family_t(AF_INET)
        to.sin_port = in_port_t(UInt16(port).bigEndian)
        #if canImport(Darwin)
        to.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        if inet_pton(AF_INET, host, &to.sin_addr) != 1 { return }
        _ = withUnsafePointer(to: &to) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                sendto(fd, bytes, bytes.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    private func broadcastAnnounce() {
        listenLock.lock()
        let fd = discoveryFd
        listenLock.unlock()
        if fd >= 0 { sendAnnounce(fd) }
    }

    private func handleDatagram(_ bytes: [UInt8], from: sockaddr_in) {
        guard let o = decodeJson(Data(bytes)) else { return }
        if jstr(o, "swavo") != "swavo" { return }
        let deviceId = jstr(o, "deviceId")
        if deviceId.isEmpty || deviceId == identity.deviceId { return }
        var hostBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        var fromAddr = from.sin_addr
        guard inet_ntop(AF_INET, &fromAddr, &hostBuf, socklen_t(hostBuf.count)) != nil else { return }
        let address = String(cString: hostBuf)
        if jstr(o, "t") == "probe" {
            let replyText = String(data: encodeJson(announceDict()), encoding: .utf8) ?? ""
            listenLock.lock()
            let fd = discoveryFd
            listenLock.unlock()
            if fd >= 0 {
                var to = from
                to.sin_port = in_port_t(UInt16(from.sin_port).bigEndian)
                _ = withUnsafePointer(to: &to) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        sendto(fd, Array(replyText.utf8), replyText.utf8.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            return
        }
        if jstr(o, "t") != "announce" { return }
        let device = DeviceInfo(deviceId, jstr(o, "name"), jstr(o, "platform"))
        let port = jint(o, "port", LISTEN_PORT)
        let pairing = jstr(o, "pairing")
        stateLock.lock()
        let peer = peers.first { $0.deviceId == deviceId }
        var connectPeer: PeerRecord? = nil
        if let p = peer {
            let changed = p.lastAddress != address || p.lastPort != port
            p.lastAddress = address
            p.lastPort = port
            if changed { store.savePeers(peers) }
            if linkFor(deviceId) == nil { connectPeer = p }
        }
        let isPaired = peer != nil
        stateLock.unlock()
        if let p = connectPeer { maybeConnect(p) }
        nearbyLock.lock()
        nearbyMap[deviceId] = NearbyDevice(device, address, port, pairing.isEmpty ? nil : pairing, isPaired, nowMs())
        nearbyLock.unlock()
        if !pairing.isEmpty && !isPaired {
            safe { listener?.onPairingAnnounce(device, address, port, pairing) }
        }
    }

    public func nearby() -> [NearbyDevice] {
        nearbyLock.lock()
        defer { nearbyLock.unlock() }
        return nearbyMap.values.sorted { $0.device.name < $1.device.name }
    }

    // ------------------------------------------------------------------ transfers: shared helpers

    private func persistTransfers() {
        stateLock.lock()
        while transfers.count > 200 { transfers.removeFirst() }
        store.saveTransfers(transfers)
        stateLock.unlock()
    }

    private func findTransfer(_ id: String) -> TransferRecord? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return transfers.first { $0.id == id }
    }

    private func addTransfer(_ record: TransferRecord) {
        stateLock.lock()
        transfers.removeAll { $0.id == record.id }
        transfers.append(record)
        stateLock.unlock()
        persistTransfers()
        safe { listener?.onTransfer(record) }
    }

    private func targetFor(_ kind: String, _ rel: String, _ name: String) throws -> (URL, String) {
        if kind == "screenshot" {
            let root = screenshotDir().standardizedFileURL.resolvingSymlinksInPath()
            let seg = Paths.safeSegment(name)
            let t = root.appendingPathComponent(seg)
            if !t.path.hasPrefix(root.path + "/") { throw SwError.message("unsafe path") }
            return (t, seg)
        } else {
            let root = destRoot().standardizedFileURL.resolvingSymlinksInPath()
            let t = root.appendingPathComponent(rel)
            if !t.path.hasPrefix(root.path + "/") { throw SwError.message("unsafe path") }
            return (t, rel)
        }
    }

    private func sourceFor(_ item: TransferItemState) -> TransferSource? {
        if item.src.isEmpty { return nil }
        sourceCacheLock.lock()
        let cached = sourceCache[item.src]
        sourceCacheLock.unlock()
        if let c = cached { return c }
        if let s = sourceResolver?(item.src) { return s }
        let f = URL(fileURLWithPath: item.src)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: f.path, isDirectory: &isDir), !isDir.boolValue {
            return FileSource(f, item.relPath)
        }
        return nil
    }

    // ------------------------------------------------------------------ transfers: sending

    /// Queues a transfer. forcedId is used for pulls so the receiver can auto-accept.
    public func queueTransfer(peerId: String, kind: String, sources: [TransferSource], forcedId: String? = nil) -> TransferRecord {
        var items: [TransferItemState] = []
        for (i, s) in sources.enumerated() {
            let rel = Paths.safeRel(s.relPath) ?? Paths.safeSegment(s.name)
            let it = TransferItemState(i, s.name, rel, s.size, s.mtime)
            it.src = s.ref
            items.append(it)
            sourceCacheLock.lock()
            sourceCache[s.ref] = s
            sourceCacheLock.unlock()
        }
        stateLock.lock()
        let peerName = peers.first { $0.deviceId == peerId }?.name ?? ""
        stateLock.unlock()
        let record = TransferRecord(
            forcedId ?? UUID().uuidString.lowercased(), peerId, peerName, "out", kind, nowMs(),
            TransferStatus.QUEUED, "", items
        )
        addTransfer(record)
        spawn("swavo-send-\(record.id.prefix(8))") { [weak self] in self?.pumpOutgoing(record.id) }
        return record
    }

    private func pumpOutgoing(_ transferId: String) {
        safe { listener?.onLog("pump start \(transferId)") }
        while isRunning {
            guard let record = findTransfer(transferId) else { return }
            if record.status == TransferStatus.CANCELLED || record.status == TransferStatus.DONE ||
                record.status == TransferStatus.PARTIAL || record.status == TransferStatus.FAILED {
                return
            }
            guard let link = linkFor(record.peerId), link.alive else {
                if record.status != TransferStatus.PAUSED && record.status != TransferStatus.QUEUED {
                    record.status = TransferStatus.PAUSED
                    persistTransfers()
                    safe { listener?.onTransfer(record) }
                }
                usleep(150_000)
                continue
            }
            if !link.outLock.try() {
                usleep(120_000)
                continue
            }
            defer { link.outLock.unlock() }
            do {
                try runOutgoing(link, record)
                if record.status == TransferStatus.CANCELLED || record.status == TransferStatus.DONE ||
                    record.status == TransferStatus.PARTIAL || record.status == TransferStatus.FAILED {
                    return
                }
            } catch {
                if record.status == TransferStatus.CANCELLED {
                    finishTransfer(record, TransferStatus.CANCELLED, "cancelled")
                    return
                }
                safe { listener?.onLog("send \(transferId) paused: \(error.localizedDescription)") }
                record.status = TransferStatus.PAUSED
                record.error = ""
                persistTransfers()
                safe { listener?.onTransfer(record) }
                usleep(250_000)
            }
        }
    }

    private func runOutgoing(_ link: Link, _ record: TransferRecord) throws {
        let pending = record.items.filter { $0.status != ItemStatus.DONE && $0.status != ItemStatus.SKIPPED }
        if pending.isEmpty {
            try? link.sendJson(Msg.TRANSFER_DONE, ["id": record.id])
            finishTransfer(record, TransferStatus.DONE, "")
            return
        }
        let offerItems: [JObj] = pending.map {
            ["i": $0.index, "name": $0.name, "rel": $0.relPath, "size": $0.size, "mtime": $0.mtime]
        }
        try link.sendJson(Msg.OFFER, ["id": record.id, "kind": record.kind, "items": offerItems])
        record.status = TransferStatus.ACTIVE
        record.error = ""
        persistTransfers()
        safe { listener?.onTransfer(record) }

        guard let resp = link.awaitControl(600_000, { $0.json["id"] as? String == record.id && ($0.type == Msg.ACCEPT || $0.type == Msg.REJECT) }) else {
            throw SwError.message("no answer to offer")
        }
        if resp.type == Msg.REJECT {
            finishTransfer(record, TransferStatus.FAILED, jstr(resp.json, "reason", "declined"))
            return
        }
        var accepts: [Int: JObj] = [:]
        for a in jobjects(jarr(resp.json, "items")) {
            accepts[jint(a, "i")] = a
        }

        for item in pending {
            if record.status == TransferStatus.CANCELLED { return }
            guard let acc = accepts[item.index] else {
                item.status = ItemStatus.FAILED
                item.error = "not accepted"
                persistTransfers()
                safe { listener?.onTransfer(record) }
                continue
            }
            if jbool(acc, "skip") {
                item.status = ItemStatus.SKIPPED
                item.bytes = item.size
                item.error = ""
                persistTransfers()
                safe { listener?.onTransfer(record) }
                continue
            }
            guard let src = sourceFor(item) else {
                item.status = ItemStatus.FAILED
                item.error = "source missing"
                persistTransfers()
                safe { listener?.onTransfer(record) }
                continue
            }
            let offset = max(0, min(item.size, jlng(acc, "offset")))
            item.status = ItemStatus.ACTIVE
            item.bytes = offset
            item.error = ""
            persistTransfers()
            safe { listener?.onTransfer(record) }
            var pos = offset
            var lastNotify: Int64 = 0
            if offset < item.size {
                let ins = try src.open(offset: offset)
                defer { ins.close() }
                var buf = [UInt8](repeating: 0, count: CHUNK_SIZE)
                while pos < item.size {
                    if record.status == TransferStatus.CANCELLED || !link.alive { throw SwError.message("cancelled") }
                    let want = Int(min(Int64(CHUNK_SIZE), item.size - pos))
                    let n = ins.read(&buf, maxLength: want)
                    if n <= 0 { throw SwError.message("source shrank") }
                    var payload = chunkHeader(record.id, item.index, pos)
                    payload.append(contentsOf: buf[0..<n])
                    try link.send(Msg.CHUNK, payload)
                    pos += Int64(n)
                    item.bytes = pos
                    let now = nowMs()
                    if now - lastNotify > 200 {
                        lastNotify = now
                        safe { listener?.onTransfer(record) }
                    }
                }
            }
            let sha = try shaOfSource(src)
            try link.sendJson(Msg.ITEM_DONE, ["id": record.id, "i": item.index, "sha256": sha])
            guard let res = link.awaitControl(120_000, { $0.type == Msg.ITEM_RESULT && $0.json["id"] as? String == record.id && jint($0.json, "i") == item.index }) else {
                throw SwError.message("no item result")
            }
            if jbool(res.json, "ok") {
                item.status = ItemStatus.DONE
                item.sha256 = jstr(res.json, "sha256", sha)
                item.path = jstr(res.json, "path")
                item.bytes = item.size
                item.error = ""
            } else {
                item.status = ItemStatus.FAILED
                item.error = jstr(res.json, "error", "failed")
            }
            persistTransfers()
            safe { listener?.onTransfer(record) }
        }
        if record.status == TransferStatus.CANCELLED { return }
        try? link.sendJson(Msg.TRANSFER_DONE, ["id": record.id])
        let allDone = record.items.allSatisfy { $0.status == ItemStatus.DONE || $0.status == ItemStatus.SKIPPED }
        let status: String
        if allDone {
            status = TransferStatus.DONE
        } else if record.doneCount > 0 {
            status = TransferStatus.PARTIAL
        } else {
            status = TransferStatus.FAILED
        }
        let err = status == TransferStatus.FAILED ? (record.items.first { !$0.error.isEmpty }?.error ?? "") : ""
        finishTransfer(record, status, err)
    }

    private func shaOfSource(_ src: TransferSource) throws -> String {
        var h = Sha256Stream()
        let ins = try src.open(offset: 0)
        defer { ins.close() }
        var buf = [UInt8](repeating: 0, count: CHUNK_SIZE)
        while true {
            let n = ins.read(&buf, maxLength: CHUNK_SIZE)
            if n <= 0 { break }
            h.update(Data(buf[0..<n]))
        }
        return SwCrypto.hex(h.finalize())
    }

    private func finishTransfer(_ record: TransferRecord, _ status: String, _ error: String) {
        record.status = status
        if !error.isEmpty { record.error = error }
        sourceCacheLock.lock()
        for it in record.items { sourceCache.removeValue(forKey: it.src) }
        sourceCacheLock.unlock()
        persistTransfers()
        safe { listener?.onTransfer(record) }
    }

    private func chunkHeader(_ id: String, _ index: Int, _ offset: Int64) -> Data {
        let idBytes = Array(id.utf8)
        var out = Data(capacity: 2 + idBytes.count + 2 + 8)
        out.append(UInt8((idBytes.count >> 8) & 0xff))
        out.append(UInt8(idBytes.count & 0xff))
        out.append(contentsOf: idBytes)
        out.append(UInt8((index >> 8) & 0xff))
        out.append(UInt8(index & 0xff))
        // Big-endian u64 offset, same as chunkHeader() in Node.kt and SwavoNode.cs.
        let off = UInt64(bitPattern: offset)
        for i in 0..<8 {
            out.append(UInt8((off >> (56 - 8 * UInt64(i))) & 0xff))
        }
        return out
    }

    public func cancelTransfer(_ id: String) {
        guard let record = findTransfer(id) else { return }
        if record.status == TransferStatus.DONE || record.status == TransferStatus.CANCELLED { return }
        record.status = TransferStatus.CANCELLED
        record.error = "cancelled"
        linkFor(record.peerId)?.routeCall(Msg.CANCEL, ["id": id])
        persistTransfers()
        safe { listener?.onTransfer(record) }
    }

    /// Retries the items that did not finish, as a new transfer.
    public func retryTransfer(_ id: String) -> TransferRecord? {
        guard let old = findTransfer(id) else { return nil }
        let failed = old.items.filter {
            $0.status == ItemStatus.FAILED || $0.status == ItemStatus.PENDING ||
                $0.status == ItemStatus.ACTIVE || $0.status == ItemStatus.CANCELLED
        }
        if failed.isEmpty { return nil }
        var items: [TransferItemState] = []
        for (n, it) in failed.enumerated() {
            items.append(it.copy(index: n, reset: true))
        }
        let record = TransferRecord(UUID().uuidString.lowercased(), old.peerId, old.peerName, "out", old.kind, nowMs(), TransferStatus.QUEUED, "", items)
        addTransfer(record)
        spawn("swavo-send-\(record.id.prefix(8))") { [weak self] in self?.pumpOutgoing(record.id) }
        return record
    }

    // ------------------------------------------------------------------ transfers: receiving

    private func handleOffer(_ link: Link, _ o: JObj) {
        let id = jstr(o, "id")
        let kind = jstr(o, "kind", "file")
        let offerItems = jobjects(jarr(o, "items"))
        let indexes = Set(offerItems.map { jint($0, "i") })
        let record: TransferRecord
        if let existing = findTransfer(id), existing.direction == "in" {
            record = existing
            record.kind = kind
            record.peerId = link.peer.deviceId
            record.peerName = link.peer.name
            record.error = ""
            for it in offerItems {
                let i = jint(it, "i")
                if let cur = record.items.first(where: { $0.index == i }) {
                    cur.name = jstr(it, "name")
                    cur.relPath = jstr(it, "rel")
                    cur.size = jlng(it, "size")
                    cur.mtime = jlng(it, "mtime")
                } else {
                    record.items.append(TransferItemState(i, jstr(it, "name"), jstr(it, "rel"), jlng(it, "size"), jlng(it, "mtime")))
                }
            }
            record.items.sort { $0.index < $1.index }
            persistTransfers()
            safe { listener?.onTransfer(record) }
        } else {
            let items = offerItems.map { TransferItemState(jint($0, "i"), jstr($0, "name"), jstr($0, "rel"), jlng($0, "size"), jlng($0, "mtime")) }
            record = TransferRecord(id, link.peer.deviceId, link.peer.name, "in", kind, nowMs(), TransferStatus.QUEUED, "", items)
            addTransfer(record)
        }
        expectedLock.lock()
        let wasExpected = expectedIncoming.remove(id) != nil
        expectedLock.unlock()
        let auto = settings.autoAcceptFiles || wasExpected
        if auto {
            acceptIncoming(link, record, indexes)
        } else {
            pendingLock.lock()
            pendingMap[id] = PendingOffer(record, link, indexes)
            pendingLock.unlock()
            safe { listener?.onOffer(record) }
        }
    }

    /// Accept or decline an offer that is waiting for the user.
    public func respondToOffer(_ id: String, accept: Bool) {
        pendingLock.lock()
        let p = pendingMap.removeValue(forKey: id)
        pendingLock.unlock()
        guard let p = p, p.link.alive else { return }
        if accept {
            acceptIncoming(p.link, p.record, p.indexes)
        } else {
            try? p.link.sendJson(Msg.REJECT, ["id": id, "reason": "declined"])
            p.record.status = TransferStatus.CANCELLED
            p.record.error = "declined"
            persistTransfers()
            safe { listener?.onTransfer(p.record) }
        }
    }

    public func pendingOffers() -> [TransferRecord] {
        pendingLock.lock()
        defer { pendingLock.unlock() }
        return pendingMap.values.map { $0.record }
    }

    // Thread-safe snapshots for UI layers (the node mutates its lists on worker threads).
    public func transferSnapshot() -> [TransferRecord] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return transfers
    }

    public func peerSnapshot() -> [PeerRecord] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return peers
    }

    public func clipSnapshot() -> [ClipEntry] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return clipHistory
    }

    private func acceptIncoming(_ link: Link, _ record: TransferRecord, _ indexes: Set<Int>) {
        do {
            let state = IncomingState(record)
            var acceptItems: [JObj] = []
            let fm = FileManager.default
            let partialDir = destRoot().appendingPathComponent(".swavo-partial").appendingPathComponent(record.id)
            let destRootCanonical = destRoot().standardizedFileURL.resolvingSymlinksInPath().path
            for item in record.items {
                if !indexes.contains(item.index) { continue }
                guard let rel = Paths.safeRel(item.relPath.isEmpty ? item.name : item.relPath) else {
                    throw SwError.message("bad path")
                }
                item.relPath = rel
                var (target, manifestRel) = try targetFor(record.kind, rel, item.name)
                let targetAttrs = try? fm.attributesOfItem(atPath: target.path)
                let targetSize = (targetAttrs?[.size] as? NSNumber)?.int64Value ?? -1
                let targetMtime = Int64(((targetAttrs?[.modificationDate] as? Date) ?? Date.distantPast).timeIntervalSince1970 * 1000)
                let exists = fm.fileExists(atPath: target.path)
                let same = exists && targetSize == item.size && abs(targetMtime - item.mtime) <= 2000
                stateLock.lock()
                let inManifest = exists && manifest.contains { $0.rel == manifestRel && $0.size == item.size && $0.mtime == item.mtime }
                stateLock.unlock()
                if same || inManifest {
                    item.status = ItemStatus.SKIPPED
                    item.bytes = item.size
                    item.path = target.path
                    acceptItems.append(["i": item.index, "skip": true])
                    continue
                }
                if exists {
                    target = Paths.uniqueTarget(target.deletingLastPathComponent(), target.lastPathComponent)
                    if record.kind == "screenshot" {
                        manifestRel = target.lastPathComponent
                    } else if target.path.hasPrefix(destRootCanonical + "/") {
                        manifestRel = String(target.path.dropFirst(destRootCanonical.count + 1))
                    } else {
                        manifestRel = target.lastPathComponent
                    }
                }
                try fm.createDirectory(at: partialDir, withIntermediateDirectories: true)
                let part = partialDir.appendingPathComponent("\(item.index)_\(item.size).part")
                if let attrs = try? fm.attributesOfItem(atPath: part.path),
                   let partSize = (attrs[.size] as? NSNumber)?.int64Value, partSize > item.size {
                    try? fm.removeItem(at: part)
                }
                let partExists = fm.fileExists(atPath: part.path)
                var offset: Int64 = 0
                if partExists, let attrs = try? fm.attributesOfItem(atPath: part.path) {
                    offset = min(item.size, (attrs[.size] as? NSNumber)?.int64Value ?? 0)
                }
                item.status = ItemStatus.ACTIVE
                item.bytes = offset
                let inf = IncomingFile(item, part, target, manifestRel)
                inf.written = offset
                state.files[item.index] = inf
                acceptItems.append(["i": item.index, "offset": offset])
            }
            link.stateLock.lock()
            link.activeIncoming = state
            link.stateLock.unlock()
            record.status = TransferStatus.ACTIVE
            record.error = ""
            persistTransfers()
            safe { listener?.onTransfer(record) }
            try link.sendJson(Msg.ACCEPT, ["id": record.id, "items": acceptItems])
        } catch {
            try? link.sendJson(Msg.REJECT, ["id": record.id, "reason": "cannot write: \(error.localizedDescription)"])
            record.status = TransferStatus.FAILED
            record.error = error.localizedDescription
            persistTransfers()
            safe { listener?.onTransfer(record) }
        }
    }

    private func handleChunk(_ link: Link, _ payload: Data) {
        if payload.count < 12 { return }
        link.stateLock.lock()
        let state = link.activeIncoming
        link.stateLock.unlock()
        guard let state = state, !state.aborted else { return }
        let bytes = [UInt8](payload)
        let idLen = (Int(bytes[0]) << 8) | Int(bytes[1])
        if bytes.count < 2 + idLen + 10 { return }
        let id = String(decoding: bytes[2..<(2 + idLen)], as: UTF8.self)
        if id != state.record.id { return }
        var p = 2 + idLen
        let index = (Int(bytes[p]) << 8) | Int(bytes[p + 1])
        p += 2
        var offset: Int64 = 0
        for i in 0..<8 {
            offset = (offset << 8) | Int64(bytes[p + i])
        }
        p += 8
        guard let file = state.files[index] else { return }
        if file.written != offset {
            state.aborted = true
            file.item.status = ItemStatus.FAILED
            file.item.error = "stream out of sync"
            persistTransfers()
            safe { listener?.onTransfer(state.record) }
            return
        }
        do {
            if file.handle == nil {
                let fm = FileManager.default
                try fm.createDirectory(at: file.part.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !fm.fileExists(atPath: file.part.path) {
                    fm.createFile(atPath: file.part.path, contents: nil)
                }
                let h = try FileHandle(forWritingTo: file.part)
                try h.seek(toOffset: UInt64(offset))
                file.handle = h
            }
            let data = payload.subdata(in: p..<payload.count)
            try file.handle!.write(contentsOf: data)
            file.written += Int64(data.count)
            file.item.bytes = file.written
            let now = nowMs()
            if now - state.lastNotify > 200 {
                state.lastNotify = now
                persistTransfers()
                safe { listener?.onTransfer(state.record) }
            }
        } catch {
            state.aborted = true
            file.item.status = ItemStatus.FAILED
            file.item.error = error.localizedDescription
            try? file.handle?.close()
            file.handle = nil
            persistTransfers()
            safe { listener?.onTransfer(state.record) }
        }
    }

    private func handleItemDone(_ link: Link, _ o: JObj) {
        let id = jstr(o, "id")
        let index = jint(o, "i")
        link.stateLock.lock()
        let state = link.activeIncoming
        link.stateLock.unlock()
        guard let st = state, st.record.id == id else {
            try? link.sendJson(Msg.ITEM_RESULT, ["id": id, "i": index, "ok": false, "error": "no active transfer"])
            return
        }
        guard let file = st.files[index] else {
            try? link.sendJson(Msg.ITEM_RESULT, ["id": id, "i": index, "ok": false, "error": "unknown item"])
            return
        }
        let item = file.item
        do {
            try? file.handle?.close()
            file.handle = nil
            let fm = FileManager.default
            let computed = fm.fileExists(atPath: file.part.path) ? Sha256Stream.hexFile(file.part) : ""
            let expected = jstr(o, "sha256")
            if st.aborted || file.written != item.size || computed != expected {
                try? fm.removeItem(at: file.part)
                item.status = ItemStatus.FAILED
                item.error = st.aborted ? (item.error.isEmpty ? "write failed" : item.error) : "checksum mismatch"
                persistTransfers()
                safe { listener?.onTransfer(st.record) }
                try? link.sendJson(Msg.ITEM_RESULT, ["id": id, "i": index, "ok": false, "error": item.error])
                return
            }
            let target = file.target
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            do {
                try fm.moveItem(at: file.part, to: target)
            } catch {
                if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                try fm.copyItem(at: file.part, to: target)
                try? fm.removeItem(at: file.part)
            }
            try? fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(item.mtime) / 1000.0)], ofItemAtPath: target.path)
            item.status = ItemStatus.DONE
            item.bytes = item.size
            item.sha256 = computed
            item.path = target.path
            item.error = ""
            commonManifestAdd(computed, file.relForManifest, item.size, item.mtime)
            persistTransfers()
            safe { listener?.onTransfer(st.record) }
            try link.sendJson(Msg.ITEM_RESULT, ["id": id, "i": index, "ok": true, "sha256": computed, "path": target.path])
        } catch {
            item.status = ItemStatus.FAILED
            item.error = error.localizedDescription
            persistTransfers()
            safe { listener?.onTransfer(st.record) }
            try? link.sendJson(Msg.ITEM_RESULT, ["id": id, "i": index, "ok": false, "error": item.error])
        }
    }

    private func commonManifestAdd(_ sha: String, _ rel: String, _ size: Int64, _ mtime: Int64) {
        stateLock.lock()
        manifest.removeAll { $0.sha256 == sha && $0.rel == rel }
        manifest.append(ManifestEntry(sha, rel, size, mtime, nowMs()))
        while manifest.count > 5000 { manifest.removeFirst() }
        store.saveManifest(manifest)
        stateLock.unlock()
    }

    private func handleTransferDone(_ link: Link, _ o: JObj) {
        let id = jstr(o, "id")
        link.stateLock.lock()
        let state = link.activeIncoming
        if let st = state, st.record.id == id {
            link.activeIncoming = nil
        }
        link.stateLock.unlock()
        var record: TransferRecord? = nil
        if let st = state, st.record.id == id {
            abortIncomingFiles(st)
            try? FileManager.default.removeItem(at: destRoot().appendingPathComponent(".swavo-partial").appendingPathComponent(id))
            record = st.record
        } else if let f = findTransfer(id), f.direction == "in" {
            record = f
        }
        guard let rec = record else { return }
        let allDone = rec.items.allSatisfy { $0.status == ItemStatus.DONE || $0.status == ItemStatus.SKIPPED }
        if allDone {
            rec.status = TransferStatus.DONE
            rec.error = ""
        } else if rec.doneCount > 0 {
            rec.status = TransferStatus.PARTIAL
            rec.error = rec.items.first { !$0.error.isEmpty }?.error ?? ""
        } else {
            rec.status = TransferStatus.FAILED
            rec.error = rec.items.first { !$0.error.isEmpty }?.error ?? ""
        }
        persistTransfers()
        safe { listener?.onTransfer(rec) }
    }

    private func handleCancel(_ link: Link, _ o: JObj) {
        let id = jstr(o, "id")
        link.stateLock.lock()
        let state = link.activeIncoming
        if let st = state, st.record.id == id {
            link.activeIncoming = nil
        }
        link.stateLock.unlock()
        if let st = state, st.record.id == id {
            abortIncomingFiles(st)
            try? FileManager.default.removeItem(at: destRoot().appendingPathComponent(".swavo-partial").appendingPathComponent(id))
            st.record.status = TransferStatus.CANCELLED
            st.record.error = "cancelled"
            for it in st.record.items where it.status == ItemStatus.ACTIVE || it.status == ItemStatus.PENDING {
                it.status = ItemStatus.CANCELLED
            }
            persistTransfers()
            safe { listener?.onTransfer(st.record) }
            return
        }
        if let record = findTransfer(id), record.direction == "out", record.status != TransferStatus.DONE {
            record.status = TransferStatus.CANCELLED
            record.error = "cancelled by peer"
            persistTransfers()
            safe { listener?.onTransfer(record) }
        }
        link.route(Ctl(Msg.CANCEL, o))
    }

    private func abortIncomingFiles(_ state: IncomingState) {
        for f in state.files.values {
            try? f.handle?.close()
            f.handle = nil
        }
    }

    // ------------------------------------------------------------------ control messages / requests

    private func handleControl(_ link: Link, _ type: Int, _ o: JObj) {
        if let reqId = o["reqId"] as? String {
            completeRequest(reqId, o)
        }
        switch type {
        case Msg.SCREEN_NOTIFY:
            // Run on a worker thread: the listener will usually call requestScreenshot() straight away,
            // which waits for a reply that only this reader thread can deliver.
            let notice = ScreenshotNotice.from(o)
            let peerId = link.peer.deviceId
            spawn("swavo-shot") { [weak self] in
                self?.safe { self?.listener?.onScreenshot(peerId, notice) }
            }
        case Msg.CLIP_ACK, Msg.PULL_OK, Msg.PULL_FAIL, Msg.THUMB, Msg.THUMB_FAIL, Msg.GALLERY_PAGE,
             Msg.MOVE_CATS, Msg.MOVE_ITEMS, Msg.ACCOUNTS:
            break
        default:
            link.route(Ctl(type, o))
        }
    }

    private func completeRequest(_ reqId: String, _ o: JObj) {
        requestsLock.lock()
        let w = requests.removeValue(forKey: reqId)
        requestsLock.unlock()
        guard let waiter = w else { return }
        waiter.cond.lock()
        waiter.response = o
        waiter.done = true
        waiter.cond.signal()
        waiter.cond.unlock()
    }

    private func request<T>(_ link: Link?, _ type: Int, _ body: JObj, _ timeoutMs: Int, _ map: (JObj) -> T?) -> T? {
        guard let link = link, link.alive else { return nil }
        let reqId = UUID().uuidString.lowercased()
        let waiter = Waiter()
        requestsLock.lock()
        requests[reqId] = waiter
        requestsLock.unlock()
        defer {
            requestsLock.lock()
            requests.removeValue(forKey: reqId)
            requestsLock.unlock()
        }
        var payload = body
        payload["reqId"] = reqId
        do {
            try link.sendJson(type, payload)
        } catch {
            return nil
        }
        waiter.cond.lock()
        let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
        while !waiter.done && Date() < deadline {
            _ = waiter.cond.wait(until: min(deadline, Date().addingTimeInterval(0.3)))
        }
        let resp = waiter.response
        waiter.cond.unlock()
        guard let r = resp else { return nil }
        return map(r)
    }

    public func galleryList(peerId: String, offset: Int, limit: Int, query: String? = nil) -> GalleryPage? {
        return request(linkFor(peerId), Msg.GALLERY_LIST, ["offset": offset, "limit": limit, "query": query ?? ""], 10_000) { o in
            if o["error"] != nil { return nil }
            return GalleryPage.from(o)
        }
    }

    public func galleryThumb(peerId: String, mediaId: String, px: Int = 256) -> Data? {
        return request(linkFor(peerId), Msg.THUMB_REQ, ["id": mediaId, "px": px], 15_000) { o in
            if o["error"] != nil { return nil }
            return SwCrypto.unb64(jstr(o, "data"))
        }
    }

    public func moveCategories(peerId: String) -> [MoveCategory]? {
        return request(linkFor(peerId), Msg.MOVE_CATS_REQ, [:], 10_000) { o in
            if o["error"] != nil { return nil }
            return jobjects(jarr(o, "categories")).map { MoveCategory.from($0) }
        }
    }

    public func moveItems(peerId: String, category: String, offset: Int, limit: Int) -> MoveItemsPage? {
        return request(linkFor(peerId), Msg.MOVE_ITEMS_REQ, ["cat": category, "offset": offset, "limit": limit], 10_000) { o in
            if o["error"] != nil { return nil }
            return MoveItemsPage.from(o)
        }
    }

    /// Asks the peer to send files it holds (MOVE, gallery, screenshot). The incoming transfer auto-accepts.
    public func pull(peerId: String, kind: String, refs: [MoveRef]) -> String? {
        guard let link = linkFor(peerId) else { return nil }
        let transferId = UUID().uuidString.lowercased()
        expectedLock.lock()
        expectedIncoming.insert(transferId)
        expectedLock.unlock()
        let body: JObj = ["transferId": transferId, "kind": kind, "refs": refs.map { $0.toJson() }]
        let ok = request(link, Msg.PULL_REQ, body, 20_000) { o -> Bool? in
            if o["error"] != nil { return false }
            return jbool(o, "ok", true)
        } ?? false
        if !ok {
            expectedLock.lock()
            expectedIncoming.remove(transferId)
            expectedLock.unlock()
        }
        return ok ? transferId : nil
    }

    public func googleAccounts(peerId: String) -> [GoogleAccount]? {
        return request(linkFor(peerId), Msg.ACCOUNTS_REQ, [:], 8_000) { o in
            if o["error"] != nil { return nil }
            return jobjects(jarr(o, "accounts")).map { GoogleAccount.from($0) }
        }
    }

    // ------------------------------------------------------------------ server handlers

    private func handleGalleryList(_ link: Link, _ o: JObj) {
        let reqId = jstr(o, "reqId")
        let q = jstr(o, "query")
        var page: GalleryPage? = nil
        if let provider = gallery {
            page = provider.list(offset: jint(o, "offset"), limit: jint(o, "limit", 50), query: q.isEmpty ? nil : q)
        }
        if let page = page {
            var json = page.toJson()
            json["reqId"] = reqId
            try? link.sendJson(Msg.GALLERY_PAGE, json)
        } else {
            try? link.sendJson(Msg.GALLERY_PAGE, ["reqId": reqId, "error": "gallery unavailable", "total": 0, "items": []])
        }
    }

    private func handleThumbReq(_ link: Link, _ o: JObj) {
        let reqId = jstr(o, "reqId")
        let bytes = gallery?.thumb(mediaId: jstr(o, "id"), px: jint(o, "px", 256))
        if let b = bytes {
            try? link.sendJson(Msg.THUMB, ["reqId": reqId, "data": SwCrypto.b64(b)])
        } else {
            try? link.sendJson(Msg.THUMB_FAIL, ["reqId": reqId, "error": "no thumbnail"])
        }
    }

    private func handleMoveCats(_ link: Link, _ o: JObj) {
        let reqId = jstr(o, "reqId")
        if let cats = move?.categories() {
            try? link.sendJson(Msg.MOVE_CATS, ["reqId": reqId, "categories": cats.map { $0.toJson() }])
        } else {
            try? link.sendJson(Msg.MOVE_CATS, ["reqId": reqId, "error": "move unavailable"])
        }
    }

    private func handleMoveItems(_ link: Link, _ o: JObj) {
        let reqId = jstr(o, "reqId")
        if let page = move?.items(category: jstr(o, "cat"), offset: jint(o, "offset"), limit: jint(o, "limit", 100)) {
            var json = page.toJson()
            json["reqId"] = reqId
            try? link.sendJson(Msg.MOVE_ITEMS, json)
        } else {
            try? link.sendJson(Msg.MOVE_ITEMS, ["reqId": reqId, "error": "move unavailable"])
        }
    }

    private func handlePullReq(_ link: Link, _ o: JObj) {
        let reqId = jstr(o, "reqId")
        let kind = jstr(o, "kind", "file")
        let transferId = jstr(o, "transferId", UUID().uuidString.lowercased())
        let refs = jobjects(jarr(o, "refs")).map { MoveRef.from($0) }
        var sources: [TransferSource] = []
        if kind == "move" {
            sources = move?.resolve(refs: refs) ?? []
        } else {
            sources = gallery?.resolve(ids: refs.map { $0.id }) ?? []
        }
        if sources.isEmpty {
            try? link.sendJson(Msg.PULL_FAIL, ["reqId": reqId, "error": "nothing to send"])
            return
        }
        try? link.sendJson(Msg.PULL_OK, ["reqId": reqId, "ok": true, "transferId": transferId])
        _ = queueTransfer(peerId: link.peer.deviceId, kind: kind, sources: sources, forcedId: transferId)
    }

    private func handleAccountsReq(_ link: Link, _ o: JObj) {
        let reqId = jstr(o, "reqId")
        if !settings.shareGoogleAccounts {
            try? link.sendJson(Msg.ACCOUNTS, ["reqId": reqId, "error": "not authorised"])
            return
        }
        if let list = accounts?.googleAccounts() {
            try? link.sendJson(Msg.ACCOUNTS, ["reqId": reqId, "accounts": list.map { $0.toJson() }])
        } else {
            try? link.sendJson(Msg.ACCOUNTS, ["reqId": reqId, "error": "unavailable"])
        }
    }

    // ------------------------------------------------------------------ clipboard

    @discardableResult
    public func sendClipboard(_ text: String, peerId: String? = nil) -> Bool {
        if !settings.clipboardEnabled { return false }
        if text.isEmpty || text.count > 200_000 { return false }
        if ClipboardFilter.looksSensitive(text) { return false }
        let targets: [Link]
        if let pid = peerId {
            targets = linkFor(pid).map { [$0] } ?? []
        } else {
            targets = allLinks().filter { $0.alive }
        }
        if targets.isEmpty { return false }
        let entry = ClipEntry(UUID().uuidString.lowercased(), text, nowMs(), "this device", "out")
        var sent = false
        for link in targets where link.alive {
            do {
                try link.sendJson(Msg.CLIP_PUSH, ["id": entry.id, "text": entry.text, "ts": entry.ts])
                sent = true
            } catch {
                // ignore, try the next link
            }
        }
        if sent && settings.clipboardHistoryEnabled {
            stateLock.lock()
            clipHistory.insert(entry, at: 0)
            while clipHistory.count > 60 { clipHistory.removeLast() }
            store.saveClipboardHistory(clipHistory)
            stateLock.unlock()
            safe { listener?.onClipboard(entry, false) }
        }
        return sent
    }

    private func handleClipPush(_ link: Link, _ o: JObj) {
        let id = jstr(o, "id")
        let text = jstr(o, "text")
        if !settings.clipboardEnabled {
            try? link.sendJson(Msg.CLIP_ACK, ["id": id, "accepted": false, "reason": "clipboard is off"])
            return
        }
        if text.isEmpty || text.count > 200_000 || ClipboardFilter.looksSensitive(text) {
            try? link.sendJson(Msg.CLIP_ACK, ["id": id, "accepted": false, "reason": "filtered"])
            return
        }
        let entry = ClipEntry(id.isEmpty ? UUID().uuidString.lowercased() : id, text, jlng(o, "ts", nowMs()), link.peer.name, "in")
        if settings.clipboardHistoryEnabled {
            stateLock.lock()
            if !clipHistory.contains(where: { $0.id == entry.id }) {
                clipHistory.insert(entry, at: 0)
                while clipHistory.count > 60 { clipHistory.removeLast() }
                store.saveClipboardHistory(clipHistory)
            }
            stateLock.unlock()
        }
        safe { listener?.onClipboard(entry, true) }
        try? link.sendJson(Msg.CLIP_ACK, ["id": id, "accepted": true])
    }

    public func clearClipboardHistory() {
        stateLock.lock()
        clipHistory.removeAll()
        store.saveClipboardHistory(clipHistory)
        stateLock.unlock()
    }

    // ------------------------------------------------------------------ screenshot notices

    @discardableResult
    public func notifyScreenshot(_ notice: ScreenshotNotice, peerId: String? = nil) -> Bool {
        let targets: [Link]
        if let pid = peerId {
            targets = linkFor(pid).map { [$0] } ?? []
        } else {
            targets = allLinks().filter { $0.alive }
        }
        var sent = false
        for link in targets where link.alive {
            do {
                try link.sendJson(Msg.SCREEN_NOTIFY, notice.toJson())
                sent = true
            } catch {
                // ignore
            }
        }
        return sent
    }

    /// Asks a peer for a file it announced with SCREEN_NOTIFY.
    public func requestScreenshot(peerId: String, notice: ScreenshotNotice) -> String? {
        return pull(peerId: peerId, kind: "screenshot", refs: [MoveRef("screenshot", notice.id)])
    }
}

extension SwavoNode.Link {
    /// Sends a JSON frame and ignores failures (used for best-effort notices such as CANCEL).
    func routeCall(_ type: Int, _ obj: JObj) {
        try? sendJson(type, obj)
    }
}

// ------------------------------------------------------------------ platform constants

#if canImport(Glibc)
let sockStreamDgram: Int32 = Int32(SOCK_DGRAM.rawValue)
let swSO_REUSEPORT: Int32 = 15
private func closeFd(_ fd: Int32) { _ = Glibc.close(fd) }
#else
let sockStreamDgram: Int32 = SOCK_DGRAM
let swSO_REUSEPORT: Int32 = SO_REUSEPORT
private func closeFd(_ fd: Int32) { _ = Darwin.close(fd) }
#endif

/// Ephemeral P-256 key for pairing (ECDH). Public part goes on the wire as SPKI base64.
final class P256Ephemeral {
    let key: P256.KeyAgreement.PrivateKey
    let publicSpki: Data

    init() {
        let k = P256.KeyAgreement.PrivateKey()
        self.key = k
        self.publicSpki = k.publicKey.derRepresentation
    }
}
