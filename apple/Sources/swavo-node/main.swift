import Foundation
import SwavoCore

/// swavo-node: a scriptable SWAVO node. Runs the same Swift core as the macOS and iOS apps.
/// The command set and JSON events match swavo-link-cli (Kotlin/JVM) and swavo-link-cli (.NET),
/// so the interop suite can drive any two of the three cores against each other.
///
/// Linux uses the OpenSSL TLS backend. Apple builds of this CLI are not shipped: the Apple
/// apps use Network.framework through SwavoNetworkTransport.

private let outLock = NSLock()

private func emit(_ obj: JObj) {
    outLock.lock()
    defer { outLock.unlock() }
    if let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
       let text = String(data: data, encoding: .utf8) {
        print(text)
        fflush(stdout)
    }
}

private func ev(_ name: String, _ fields: JObj = [:]) -> JObj {
    var o = fields
    o["event"] = name
    return o
}

private func peerJson(_ p: PeerRecord?) -> Any {
    guard let p = p else { return NSNull() }
    return ["deviceId": p.deviceId, "name": p.name, "platform": p.platform, "fingerprint": p.fingerprint]
}

private func transferJson(_ t: TransferRecord) -> JObj {
    return [
        "id": t.id, "direction": t.direction, "kind": t.kind, "peerId": t.peerId, "peerName": t.peerName,
        "status": t.status, "error": t.error, "done": t.doneCount, "total": t.items.count,
        "transferred": t.transferredBytes, "totalBytes": t.totalBytes,
        "items": t.items.map { it -> JObj in
            [
                "i": it.index, "name": it.name, "rel": it.relPath, "size": it.size, "status": it.status,
                "bytes": it.bytes, "path": it.path, "sha256": it.sha256, "error": it.error,
            ]
        },
    ]
}

/// CLI-only test hook: slows reads so tests can interrupt a transfer at a known point.
private final class ThrottledSource: TransferSource {
    private let inner: TransferSource
    private let delayMs: Int

    init(_ inner: TransferSource, _ delayMs: Int) {
        self.inner = inner
        self.delayMs = delayMs
    }

    var name: String { inner.name }
    var relPath: String { inner.relPath }
    var size: Int64 { inner.size }
    var mtime: Int64 { inner.mtime }
    var ref: String { inner.ref }

    func open(offset: Int64) throws -> SourceStream {
        let base = try inner.open(offset: offset)
        return ThrottledStream(base, delayMs)
    }
}

private final class ThrottledStream: SourceStream {
    private let base: SourceStream
    private let delayMs: Int

    init(_ base: SourceStream, _ delayMs: Int) {
        self.base = base
        self.delayMs = delayMs
    }

    func read(_ buffer: UnsafeMutablePointer<UInt8>, maxLength: Int) -> Int {
        let n = base.read(buffer, maxLength: maxLength)
        if n > 0 && delayMs > 0 { usleep(useconds_t(delayMs * 1000)) }
        return n
    }

    func close() { base.close() }
}

private final class CliListener: NodeListener {
    weak var node: SwavoNode?
    var verbose = false

    func onLog(_ line: String) {
        if verbose { emit(ev("log", ["msg": line])) }
    }

    func onPeersChanged(_ peers: [PeerRecord]) {
        emit(ev("peers", ["peers": peers.map { peerJson($0) }]))
    }

    func onPairingSession(_ session: PairingSession?) {
        if let s = session {
            emit(ev("pairing_session", ["active": true, "sessionId": s.sessionId, "code": s.code]))
        } else {
            emit(ev("pairing_session", ["active": false]))
        }
    }

    func onPairingAnnounce(_ device: DeviceInfo, _ address: String, _ port: Int, _ sessionId: String) {
        emit(ev("pairing_announce", ["device": device.toJson(), "address": address, "port": port, "sessionId": sessionId]))
    }

    func onPairingResult(_ ok: Bool, _ peer: PeerRecord?, _ error: String) {
        emit(ev("pairing_result", ["ok": ok, "peer": peerJson(peer), "error": error]))
    }

    func onPaired(_ peer: PeerRecord) {
        emit(ev("paired", ["peer": peerJson(peer)]))
    }

    func onConnection(_ peer: PeerRecord, _ connected: Bool) {
        emit(ev("connection", ["connected": connected, "peer": peerJson(peer)]))
    }

    func onTransfer(_ transfer: TransferRecord) {
        emit(ev("transfer", ["transfer": transferJson(transfer)]))
    }

    func onOffer(_ transfer: TransferRecord) {
        emit(ev("offer", ["id": transfer.id, "peerId": transfer.peerId, "kind": transfer.kind, "transfer": transferJson(transfer)]))
    }

    func onClipboard(_ entry: ClipEntry, _ incoming: Bool) {
        emit(ev("clipboard", [
            "direction": incoming ? "in" : "out", "id": entry.id, "text": entry.text,
            "from": entry.from, "ts": entry.ts,
        ]))
    }

    func onScreenshot(_ peerId: String, _ notice: ScreenshotNotice) {
        emit(ev("screenshot_notify", ["peerId": peerId, "id": notice.id, "name": notice.name, "size": notice.size, "mtime": notice.mtime]))
        if let n = node, n.settings.screenshotAutoAccept {
            let tid = n.requestScreenshot(peerId: peerId, notice: notice)
            emit(ev("pull_result", ["kind": "screenshot", "transferId": tid ?? NSNull()]))
        }
    }
}

private func tokenize(_ line: String) -> [String] {
    var out: [String] = []
    var cur = ""
    var inQuote = false
    for c in line {
        if c == "\"" {
            inQuote.toggle()
        } else if c.isWhitespace && !inQuote {
            if !cur.isEmpty {
                out.append(cur)
                cur = ""
            }
        } else {
            cur.append(c)
        }
    }
    if !cur.isEmpty { out.append(cur) }
    return out
}

private func makeTls() -> TlsProvider? {
    #if os(Linux)
    return OpenSSLTlsProvider()
    #else
    return nil
    #endif
}

private func run() {
    let args = Array(CommandLine.arguments.dropFirst())
    var opts: [String: String] = [:]
    var flags = Set<String>()
    let boolFlags: Set<String> = ["auto-accept", "auto-screenshot", "clipboard", "verbose"]
    var i = 0
    while i < args.count {
        let a = args[i]
        if a.hasPrefix("--") {
            let key = String(a.dropFirst(2))
            if boolFlags.contains(key) {
                flags.insert(key)
            } else if i + 1 < args.count {
                opts[key] = args[i + 1]
                i += 1
            }
        }
        i += 1
    }
    guard let tls = makeTls() else {
        FileHandle.standardError.write(Data("swavo-node needs the Linux OpenSSL backend. Apple apps use Network.framework.\n".utf8))
        exit(2)
    }
    let dir = URL(fileURLWithPath: opts["dir"] ?? ProcessInfo.processInfo.environment["SWAVO_CLI_DIR"] ?? "./swavo-node-data")
    let platform = opts["platform"] ?? "macos"
    let name = opts["name"] ?? (platform == "ios" ? "iPhone" : displayDefaultName(platform))
    let store = StateStore(dir)
    let listener = CliListener()
    let gallery: GalleryProvider? = opts["gallery-dir"].map { FsGallery(URL(fileURLWithPath: $0)) }
    let move: MoveProvider? = opts["move-dir"].map { FsMove(URL(fileURLWithPath: $0)) }
    let accounts: AccountProvider? = opts["accounts"].map { s in
        FsAccounts(s.split(separator: ",").map { GoogleAccount($0.trimmingCharacters(in: .whitespaces)) })
    }
    let node = SwavoNode(
        store: store, platform: platform, defaultName: name, listener: listener,
        gallery: gallery, move: move, accounts: accounts, tls: tls
    )
    listener.node = node
    listener.verbose = flags.contains("verbose")
    let throttleMs = Int(opts["throttle"] ?? "0") ?? 0

    node.updateSettings { s in
        if let d = opts["dest"] { s.destDir = URL(fileURLWithPath: d).standardizedFileURL.path }
        if let p = opts["listen"], let v = Int(p) { s.listenPort = v }
        if let p = opts["discovery"], let v = Int(p) { s.discoveryPort = v }
        if let d = opts["shot-dir"] { s.screenshotDir = URL(fileURLWithPath: d).standardizedFileURL.path }
        if accounts != nil { s.shareGoogleAccounts = true }
        if flags.contains("auto-accept") { s.autoAcceptFiles = true }
        if flags.contains("auto-screenshot") { s.screenshotAutoAccept = true }
        if flags.contains("clipboard") { s.clipboardEnabled = true }
    }
    node.start()
    emit(ev("hello", [
        "deviceId": node.identity.deviceId, "fingerprint": node.identity.fingerprint,
        "name": node.settings.deviceName, "platform": platform, "port": node.settings.listenPort,
        "dest": node.destRoot().path,
    ]))

    func firstPeer() -> String? {
        return node.connectedPeers().first ?? node.peers.first?.deviceId
    }

    while let line = readLine() {
        let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { continue }
        let tok = tokenize(t)
        let cmd = tok[0].lowercased()
        do {
            switch cmd {
            case "hello":
                emit(ev("hello", [
                    "deviceId": node.identity.deviceId, "fingerprint": node.identity.fingerprint,
                    "name": node.settings.deviceName, "platform": platform, "port": node.settings.listenPort,
                    "dest": node.destRoot().path,
                ]))
            case "status":
                emit(ev("status", [
                    "deviceId": node.identity.deviceId, "fingerprint": node.identity.fingerprint,
                    "platform": platform, "settings": node.settings.toJson(),
                    "peers": node.peers.map { peerJson($0) },
                    "connected": node.connectedPeers(),
                    "clipboardHistory": node.clipHistory.map { $0.toJson() },
                ]))
            case "nearby":
                emit(ev("nearby", ["devices": node.nearby().map { $0.toJson() }]))
            case "pair-host":
                _ = node.startPairing()
            case "pair-cancel":
                node.cancelPairing()
            case "pair-join":
                if tok.count < 5 {
                    emit(ev("error", ["msg": "pair-join <addr> <port> <session> <code>"]))
                } else {
                    let addr = tok[1]
                    let port = Int(tok[2]) ?? 0
                    let session = tok[3]
                    let code = tok[4]
                    let n = node
                    let th = Thread { _ = n.joinPairing(address: addr, port: port, sessionId: session, code: code) }
                    th.start()
                }
            case "send":
                if tok.count < 4 {
                    emit(ev("error", ["msg": "send <peerId|auto> <kind> <path>..."]))
                } else {
                    let peerId = tok[1] == "auto" ? firstPeer() : tok[1]
                    if let pid = peerId {
                        let raw = FileExpansion.expand(tok.dropFirst(3).map { URL(fileURLWithPath: $0) })
                        let sources: [TransferSource] = throttleMs > 0 ? raw.map { ThrottledSource($0, throttleMs) } : raw
                        if sources.isEmpty {
                            emit(ev("error", ["msg": "no files"]))
                        } else {
                            let rec = node.queueTransfer(peerId: pid, kind: tok[2], sources: sources)
                            emit(ev("queued", ["id": rec.id, "peerId": pid, "total": rec.items.count, "bytes": rec.totalBytes]))
                        }
                    } else {
                        emit(ev("error", ["msg": "no peer"]))
                    }
                }
            case "clip":
                let text = t.contains(" ") ? String(t.drop(while: { $0 != " " }).dropFirst()) : ""
                emit(ev("clip_send", ["ok": node.sendClipboard(text)]))
            case "gallery":
                let peer = firstPeer()
                let page = peer.flatMap { node.galleryList(peerId: $0, offset: tok.count > 1 ? (Int(tok[1]) ?? 0) : 0, limit: tok.count > 2 ? (Int(tok[2]) ?? 50) : 50, query: tok.count > 3 ? tok[3] : nil) }
                if let p = page {
                    emit(ev("gallery_page", ["page": p.toJson()]))
                } else {
                    emit(ev("error", ["msg": "gallery failed"]))
                }
            case "thumb":
                let peer = firstPeer()
                if tok.count < 3 || peer == nil {
                    emit(ev("error", ["msg": "thumb <mediaId> <outPath>"]))
                } else if let bytes = node.galleryThumb(peerId: peer!, mediaId: tok[1], px: tok.count > 3 ? (Int(tok[3]) ?? 256) : 256) {
                    let f = URL(fileURLWithPath: tok[2])
                    try bytes.write(to: f)
                    emit(ev("thumb", ["path": f.path, "bytes": bytes.count, "sha256": SwCrypto.sha256Hex(bytes)]))
                } else {
                    emit(ev("error", ["msg": "thumb failed"]))
                }
            case "move-cats":
                let peer = firstPeer()
                if let pid = peer, let cats = node.moveCategories(peerId: pid) {
                    emit(ev("move_cats", ["categories": cats.map { $0.toJson() }]))
                } else {
                    emit(ev("error", ["msg": "move-cats failed"]))
                }
            case "move-items":
                let peer = firstPeer()
                if tok.count >= 2, let pid = peer, let page = node.moveItems(peerId: pid, category: tok[1], offset: tok.count > 2 ? (Int(tok[2]) ?? 0) : 0, limit: tok.count > 3 ? (Int(tok[3]) ?? 100) : 100) {
                    emit(ev("move_items", ["page": page.toJson()]))
                } else {
                    emit(ev("error", ["msg": "move-items failed"]))
                }
            case "pull":
                let peer = firstPeer()
                if tok.count < 3 || peer == nil {
                    emit(ev("error", ["msg": "pull <kind> <cat:id>..."]))
                } else {
                    let refs: [MoveRef] = tok.dropFirst(2).map { r in
                        if let c = r.firstIndex(of: ":") {
                            return MoveRef(String(r[..<c]), String(r[r.index(after: c)...]))
                        }
                        return MoveRef(r, r)
                    }
                    let kind = tok[1]
                    let tid = node.pull(peerId: peer!, kind: kind, refs: refs)
                    emit(ev("pull_result", ["kind": kind, "transferId": tid ?? NSNull()]))
                }
            case "screenshot-request":
                let peer = firstPeer()
                if tok.count < 5 || peer == nil {
                    emit(ev("error", ["msg": "screenshot-request <id> <name> <size> <mtime>"]))
                } else {
                    let notice = ScreenshotNotice(tok[1], tok[2], Int64(tok[3]) ?? 0, Int64(tok[4]) ?? 0)
                    let tid = node.requestScreenshot(peerId: peer!, notice: notice)
                    emit(ev("pull_result", ["kind": "screenshot", "transferId": tid ?? NSNull()]))
                }
            case "screenshot-notify":
                if tok.count < 5 {
                    emit(ev("error", ["msg": "screenshot-notify <id> <name> <size> <mtime>"]))
                } else {
                    let notice = ScreenshotNotice(tok[1], tok[2], Int64(tok[3]) ?? 0, Int64(tok[4]) ?? 0)
                    emit(ev("screenshot_sent", ["ok": node.notifyScreenshot(notice)]))
                }
            case "accept":
                node.respondToOffer(tok.count > 1 ? tok[1] : "", accept: true)
            case "reject":
                node.respondToOffer(tok.count > 1 ? tok[1] : "", accept: false)
            case "cancel":
                node.cancelTransfer(tok.count > 1 ? tok[1] : "")
            case "retry":
                let rec = node.retryTransfer(tok.count > 1 ? tok[1] : "")
                emit(ev("queued", ["id": rec?.id ?? NSNull(), "retry": true]))
            case "revoke":
                let id = tok.count > 1 ? tok[1] : ""
                node.revokePeer(id)
                emit(ev("revoked", ["deviceId": id]))
            case "accounts":
                let peer = firstPeer()
                if let pid = peer, let list = node.googleAccounts(peerId: pid) {
                    emit(ev("accounts", ["accounts": list.map { $0.toJson() }]))
                } else {
                    emit(ev("accounts", ["accounts": NSNull()]))
                }
            case "transfers":
                emit(ev("transfers", ["transfers": node.transfers.map { transferJson($0) }]))
            case "clips":
                emit(ev("clips", ["clips": node.clipHistory.map { $0.toJson() }]))
            case "clear-clips":
                node.clearClipboardHistory()
                emit(ev("clips_cleared"))
            case "sleep":
                let ms = tok.count > 1 ? (Int(tok[1]) ?? 100) : 100
                usleep(useconds_t(ms * 1000))
            case "quit", "exit":
                node.stop()
                exit(0)
            default:
                emit(ev("error", ["msg": "unknown command: \(cmd)"]))
            }
        } catch {
            emit(ev("error", ["msg": error.localizedDescription]))
        }
    }
    node.stop()
    exit(0)
}

private func displayDefaultName(_ platform: String) -> String {
    switch platform {
    case "ios": return "iPhone"
    case "ipados": return "iPad"
    case "macos": return "Mac"
    case "windows": return "Windows PC"
    case "android": return "Android phone"
    default: return "SWAVO node"
    }
}

run()
