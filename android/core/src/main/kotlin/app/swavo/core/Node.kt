package app.swavo.core

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.SocketTimeoutException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Locale
import java.util.UUID
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import javax.net.ssl.SSLServerSocket
import javax.net.ssl.SSLSocket

interface NodeListener {
    fun onNearby(devices: List<NearbyDevice>) {}
    fun onPeersChanged(peers: List<PeerRecord>) {}
    fun onPairingSession(session: PairingSession?) {}
    fun onPairingAnnounce(device: DeviceInfo, address: String, port: Int, sessionId: String) {}
    fun onPairingResult(ok: Boolean, peer: PeerRecord?, error: String) {}
    fun onPaired(peer: PeerRecord) {}
    fun onConnection(peer: PeerRecord, connected: Boolean) {}
    fun onTransfer(transfer: TransferRecord) {}
    fun onOffer(transfer: TransferRecord) {}
    fun onClipboard(entry: ClipEntry, incoming: Boolean) {}
    fun onScreenshot(peerId: String, notice: ScreenshotNotice) {}
    fun onLog(line: String) {}
}

/**
 * One SWAVO node: identity, discovery, TLS listener, pairing, authenticated links, transfers,
 * clipboard, gallery and move services. The Android app and the JVM test CLI both use this class.
 * Mirror: windows/src/Swavo.Core/SwavoNode.cs.
 */
class SwavoNode(
    val store: StateStore,
    val platform: String,
    defaultName: String,
    private val listener: NodeListener? = null,
    var gallery: GalleryProvider? = null,
    var move: MoveProvider? = null,
    var accounts: AccountProvider? = null,
    var sourceResolver: ((String) -> TransferSource?)? = null,
) {
    var identity: Identity = store.loadIdentity(defaultName, platform)
    var settings: Settings = store.loadSettings().also { if (it.deviceName == "SWAVO device" || it.deviceName.isBlank()) it.deviceName = defaultName }
    val peers: MutableList<PeerRecord> = store.loadPeers()
    val transfers: MutableList<TransferRecord> = store.loadTransfers()
    val clipHistory: MutableList<ClipEntry> = store.loadClipboardHistory()
    val manifest: MutableList<ManifestEntry> = store.loadManifest()

    private val running = AtomicBoolean(false)
    private val scheduler: ScheduledExecutorService = Executors.newScheduledThreadPool(4) { r -> Thread(r, "swavo-sched").apply { isDaemon = true } }
    private val executor = Executors.newCachedThreadPool { r -> Thread(r, "swavo-work").apply { isDaemon = true } }

    private val links = ConcurrentHashMap<String, Link>()
    private val connecting = ConcurrentHashMap.newKeySet<String>()
    private val nearbyMap = ConcurrentHashMap<String, NearbyDevice>()
    private val pendingOffers = ConcurrentHashMap<String, PendingOffer>()
    private val expectedIncoming = ConcurrentHashMap.newKeySet<String>()
    private val requests = ConcurrentHashMap<String, CompletableFuture<JSONObject>>()
    private val sourceCache = ConcurrentHashMap<String, TransferSource>()

    @Volatile private var pairSession: PairingSession? = null
    @Volatile private var serverSocket: ServerSocket? = null
    @Volatile private var discoverySocket: DatagramSocket? = null
    private val stateLock = Any()

    enum class OutKind { FILE, MOVE, GALLERY, SCREENSHOT }

    class Ctl(val type: Int, val json: JSONObject)

    private class PendingOffer(val record: TransferRecord, val link: Link, val indexes: Set<Int>)

    class IncomingFile(val item: TransferItemState, val part: File, val target: File, val relForManifest: String) {
        var out: FileOutputStream? = null
        var digest: MessageDigest? = null
        var written: Long = 0L
    }

    inner class IncomingState(val record: TransferRecord) {
        val files = HashMap<Int, IncomingFile>()
        var lastNotify = 0L
        var aborted = false
    }

    inner class Link(val peer: PeerRecord, val conn: TlsConn, val client: Boolean) {
        val frames: FrameStream = conn.frames
        val outLock = java.util.concurrent.locks.ReentrantLock()
        val controlLock = Object()
        private val control = ArrayDeque<Ctl>()
        @Volatile var alive = true
        @Volatile var lastRead = System.currentTimeMillis()
        var activeIncoming: IncomingState? = null
        private var pinger: ScheduledFuture<*>? = null

        fun send(type: Int, payload: ByteArray) = frames.write(type, payload)
        fun sendJson(type: Int, obj: JSONObject) = frames.writeJson(type, obj)

        fun start() {
            Thread({ readLoop() }, "swavo-read-${peer.name}").apply { isDaemon = true; start() }
            pinger = scheduler.scheduleAtFixedRate({
                try {
                    if (!alive) return@scheduleAtFixedRate
                    if (System.currentTimeMillis() - lastRead > 35_000) { close(); return@scheduleAtFixedRate }
                    sendJson(Msg.PING, JSONObject().put("n", Crypto.randomHex(4)))
                } catch (_: Exception) {
                    close()
                }
            }, 8, 8, TimeUnit.SECONDS)
        }

        private fun readLoop() {
            try {
                while (alive) {
                    val f = frames.read() ?: break
                    lastRead = System.currentTimeMillis()
                    dispatch(f)
                }
            } catch (_: Exception) {
                // link dropped
            } finally {
                linkClosed(this)
            }
        }

        private fun dispatch(f: Frame) {
            when (f.type) {
                Msg.PING -> sendJson(Msg.PONG, JSONObject().put("n", frames.toJson(f).lng("n")))
                Msg.PONG -> {}
                Msg.OFFER -> handleOffer(this, frames.toJson(f))
                Msg.CHUNK -> handleChunk(this, f.payload)
                Msg.ITEM_DONE -> handleItemDone(this, frames.toJson(f))
                Msg.TRANSFER_DONE -> handleTransferDone(this, frames.toJson(f))
                Msg.CANCEL -> handleCancel(this, frames.toJson(f))
                Msg.GALLERY_LIST -> handleGalleryList(this, frames.toJson(f))
                Msg.THUMB_REQ -> handleThumbReq(this, frames.toJson(f))
                Msg.MOVE_CATS_REQ -> handleMoveCats(this, frames.toJson(f))
                Msg.MOVE_ITEMS_REQ -> handleMoveItems(this, frames.toJson(f))
                Msg.PULL_REQ -> handlePullReq(this, frames.toJson(f))
                Msg.ACCOUNTS_REQ -> handleAccountsReq(this, frames.toJson(f))
                Msg.CLIP_PUSH -> handleClipPush(this, frames.toJson(f))
                Msg.ACCEPT, Msg.REJECT, Msg.ITEM_RESULT, Msg.PULL_FAIL, Msg.PULL_OK, Msg.CLIP_ACK,
                Msg.SCREEN_NOTIFY, Msg.THUMB, Msg.THUMB_FAIL, Msg.GALLERY_PAGE, Msg.MOVE_CATS, Msg.MOVE_ITEMS, Msg.ACCOUNTS ->
                    handleControl(this, f.type, frames.toJson(f))
                else -> {} // unknown types are ignored so future versions can add messages
            }
        }

        fun awaitControl(timeoutMs: Long, pred: (Ctl) -> Boolean): Ctl? {
            val deadline = System.currentTimeMillis() + timeoutMs
            synchronized(controlLock) {
                while (true) {
                    val it = control.listIterator()
                    while (it.hasNext()) {
                        val c = it.next()
                        if (pred(c)) { it.remove(); return c }
                    }
                    val remain = deadline - System.currentTimeMillis()
                    if (remain <= 0) return null
                    try { controlLock.wait(minOf(remain, 400L)) } catch (_: InterruptedException) { return null }
                    // wake on close: loop re-checks timeout
                }
            }
        }

        fun route(c: Ctl) {
            synchronized(controlLock) {
                control.addLast(c)
                controlLock.notifyAll()
            }
        }

        fun close() {
            if (!alive) return
            alive = false
            pinger?.cancel(false)
            runCatching { frames.close() }
            runCatching { conn.close() }
            synchronized(controlLock) { controlLock.notifyAll() }
        }
    }

    // ------------------------------------------------------------------ lifecycle

    fun start() {
        if (!running.compareAndSet(false, true)) return
        try {
            val ctx = Tls.serverContext(identity)
            val ss = ctx.serverSocketFactory.createServerSocket() as SSLServerSocket
            ss.reuseAddress = true
            ss.bind(InetSocketAddress(settings.listenPort))
            serverSocket = ss
            safe { listener?.onLog("listening on ${settings.listenPort}") }
        } catch (e: Exception) {
            running.set(false)
            safe { listener?.onLog("cannot listen on ${settings.listenPort}: ${e.message}") }
            return
        }
        Thread({ acceptLoop() }, "swavo-accept").apply { isDaemon = true; start() }
        Thread({ discoveryLoop() }, "swavo-discovery").apply { isDaemon = true; start() }
        scheduler.scheduleAtFixedRate({ tick() }, 2, 2, TimeUnit.SECONDS)
        scheduler.execute { runCatching { broadcastAnnounce() } }
    }

    fun stop() {
        if (!running.compareAndSet(true, false)) return
        pairSession = null
        runCatching { serverSocket?.close() }
        runCatching { discoverySocket?.close() }
        links.values.toList().forEach { it.close() }
        links.clear()
        scheduler.shutdownNow()
        executor.shutdownNow()
    }

    fun isRunning() = running.get()

    private fun tick() {
        try {
            pairSession?.let { if (it.expired()) { pairSession = null; safe { listener?.onPairingSession(null) } } }
            peers.forEach { p -> if (!links.containsKey(p.deviceId)) maybeConnect(p) }
            for ((id, n) in nearbyMap) if (System.currentTimeMillis() - n.seenAt > 15_000) nearbyMap.remove(id)
            if (nearbyMap.isNotEmpty() || true) safe { listener?.onNearby(nearbyMap.values.sortedBy { it.device.name }) }
        } catch (_: Exception) {
        }
    }

    private fun acceptLoop() {
        val ss = serverSocket ?: return
        while (running.get()) {
            try {
                val s = ss.accept() as SSLSocket
                executor.execute { handleIncomingSocket(s) }
            } catch (e: Exception) {
                if (!running.get()) break
            }
        }
    }

    private fun handleIncomingSocket(ssl: SSLSocket) {
        var conn: TlsConn? = null
        try {
            conn = Tls.startServer(ssl)
            ssl.soTimeout = 10_000
            val f = conn.frames.read() ?: run { conn.close(); return }
            val hello = conn.frames.toJson(f)
            if (f.type != Msg.HELLO || hello.intg("v", 0) != PROTO_VERSION) {
                runCatching { conn.frames.writeJson(Msg.AUTH_FAIL, JSONObject().put("reason", "bad-hello")) }
                conn.close(); return
            }
            when (hello.str("mode")) {
                "pair" -> handlePairServer(conn, hello)
                "link" -> handleLinkServer(conn, hello)
                else -> conn.frames.writeJson(Msg.AUTH_FAIL, JSONObject().put("reason", "bad-mode"))
            }
        } catch (_: Exception) {
            runCatching { conn?.close() }
        }
    }

    // ------------------------------------------------------------------ pairing

    fun startPairing(): PairingSession {
        val session = PairingSession(UUID.randomUUID().toString(), String.format(Locale.US, "%06d", SecureRandom().nextInt(1_000_000)))
        pairSession = session
        safe { listener?.onPairingSession(session) }
        scheduler.execute { runCatching { broadcastAnnounce() } }
        return session
    }

    fun currentPairing(): PairingSession? = pairSession

    fun cancelPairing() {
        if (pairSession != null) {
            pairSession = null
            safe { listener?.onPairingSession(null) }
        }
    }

    private fun handlePairServer(conn: TlsConn, hello: JSONObject) {
        val session = pairSession
        val sessionId = hello.str("session")
        if (session == null || session.expired() || sessionId != session.sessionId) {
            runCatching { conn.frames.writeJson(Msg.AUTH_FAIL, JSONObject().put("reason", "no-session")) }
            conn.close(); return
        }
        val fpClient = conn.remoteFingerprint
        val fpServer = identity.fingerprint
        val code = session.code.toByteArray(Charsets.UTF_8)
        val clientProof = Crypto.hmacHex(code, "swavo-pair-v1|client|$sessionId|$fpClient|$fpServer|${hello.str("eph")}|${hello.str("nonce")}".toByteArray(Charsets.UTF_8))
        if (!Crypto.constEqStr(clientProof, hello.str("proof"))) {
            runCatching { conn.frames.writeJson(Msg.AUTH_FAIL, JSONObject().put("reason", "bad-code")) }
            safe { listener?.onPairingResult(false, null, "wrong code") }
            conn.close(); return
        }
        val eph = Crypto.ecKeyPair()
        val ephB64 = Crypto.b64(eph.public.encoded)
        val nonceS = Crypto.randomHex(16)
        val serverProof = Crypto.hmacHex(code, "swavo-pair-v1|server|$sessionId|$fpServer|$fpClient|$ephB64|$nonceS|${hello.str("eph")}|${hello.str("nonce")}".toByteArray(Charsets.UTF_8))
        val shared = Crypto.ecdh(eph.private, Crypto.publicKeyFromSpki(Crypto.unb64(hello.str("eph"))))
        val linkKey = Crypto.hkdf(shared, sessionId.toByteArray(Charsets.UTF_8), "swavo-link-v1".toByteArray(Charsets.UTF_8), 32)
        val peer = PeerRecord(
            hello.str("deviceId"), hello.str("name"), hello.str("platform"), fpClient, Crypto.hex(linkKey),
            System.currentTimeMillis(), conn.socket.inetAddress.hostAddress, hello.intg("port", LISTEN_PORT), System.currentTimeMillis(),
        )
        conn.frames.writeJson(
            Msg.HELLO,
            JSONObject().put("v", PROTO_VERSION).put("mode", "pair").put("session", sessionId)
                .put("deviceId", identity.deviceId).put("name", identity.name).put("platform", identity.platform)
                .put("eph", ephB64).put("nonce", nonceS).put("proof", serverProof).put("port", settings.listenPort),
        )
        runCatching { conn.frames.read() }
        pairSession = null
        safe { listener?.onPairingSession(null) }
        addOrUpdatePeer(peer)
        safe { listener?.onPairingResult(true, peer, "") }
        safe { listener?.onPaired(peer) }
        conn.close()
        executor.execute { maybeConnect(peer) }
    }

    /** Joins a pairing session started on another device. Blocking. */
    fun joinPairing(address: String, port: Int, sessionId: String, code: String): PeerRecord? {
        var conn: TlsConn? = null
        try {
            conn = Tls.connect(address, port, identity, 6000)
            val fpClient = identity.fingerprint
            val fpServer = conn.remoteFingerprint
            val eph = Crypto.ecKeyPair()
            val ephB64 = Crypto.b64(eph.public.encoded)
            val nonceC = Crypto.randomHex(16)
            val proof = Crypto.hmacHex(code.toByteArray(Charsets.UTF_8), "swavo-pair-v1|client|$sessionId|$fpClient|$fpServer|$ephB64|$nonceC".toByteArray(Charsets.UTF_8))
            conn.frames.writeJson(
                Msg.HELLO,
                JSONObject().put("v", PROTO_VERSION).put("mode", "pair").put("session", sessionId)
                    .put("deviceId", identity.deviceId).put("name", identity.name).put("platform", identity.platform)
                    .put("eph", ephB64).put("nonce", nonceC).put("proof", proof).put("port", settings.listenPort),
            )
            conn.socket.soTimeout = 8000
            val f = conn.frames.read() ?: throw IOException("no reply from host")
            val o = conn.frames.toJson(f)
            if (f.type == Msg.AUTH_FAIL) {
                val reason = o.str("reason", "failed")
                safe { listener?.onPairingResult(false, null, if (reason == "bad-code") "wrong code" else reason) }
                conn.close(); return null
            }
            if (f.type != Msg.HELLO || o.str("mode") != "pair") throw IOException("unexpected reply")
            val expected = Crypto.hmacHex(code.toByteArray(Charsets.UTF_8), "swavo-pair-v1|server|$sessionId|$fpServer|$fpClient|${o.str("eph")}|${o.str("nonce")}|$ephB64|$nonceC".toByteArray(Charsets.UTF_8))
            if (!Crypto.constEqStr(expected, o.str("proof"))) throw IOException("host failed verification")
            val shared = Crypto.ecdh(eph.private, Crypto.publicKeyFromSpki(Crypto.unb64(o.str("eph"))))
            val linkKey = Crypto.hkdf(shared, sessionId.toByteArray(Charsets.UTF_8), "swavo-link-v1".toByteArray(Charsets.UTF_8), 32)
            val peer = PeerRecord(
                o.str("deviceId"), o.str("name"), o.str("platform"), fpServer, Crypto.hex(linkKey),
                System.currentTimeMillis(), address, o.intg("port", port), System.currentTimeMillis(),
            )
            runCatching { conn.frames.writeJson(Msg.AUTH_OK, JSONObject()) }
            addOrUpdatePeer(peer)
            safe { listener?.onPairingResult(true, peer, "") }
            safe { listener?.onPaired(peer) }
            runCatching { conn.close() }
            executor.execute { maybeConnect(peer) }
            return peer
        } catch (e: Exception) {
            runCatching { conn?.close() }
            safe { listener?.onPairingResult(false, null, e.message ?: "failed") }
            return null
        }
    }

    private fun addOrUpdatePeer(peer: PeerRecord) {
        synchronized(stateLock) {
            peers.removeAll { it.deviceId == peer.deviceId }
            peers.add(peer)
            store.savePeers(peers)
        }
        safe { listener?.onPeersChanged(peers.toList()) }
    }

    fun revokePeer(deviceId: String) {
        // Removing the peer and grabbing its link happens under the state lock that onLinkReady also
        // uses, so a handshake finishing at the same moment cannot leave an orphan link behind.
        val toClose: Link?
        val removed: Boolean
        synchronized(stateLock) {
            removed = peers.removeAll { it.deviceId == deviceId }
            if (removed) store.savePeers(peers)
            toClose = links[deviceId]
        }
        toClose?.let { linkClosed(it) }
        if (removed) {
            safe { listener?.onPeersChanged(peers.toList()) }
            safe { listener?.onLog("revoked $deviceId") }
        }
    }

    // ------------------------------------------------------------------ links

    private fun handleLinkServer(conn: TlsConn, hello: JSONObject) {
        val deviceId = hello.str("deviceId")
        val peer = peers.firstOrNull { it.deviceId == deviceId }
        if (peer == null || !Crypto.constEqStr(peer.fingerprint, conn.remoteFingerprint)) {
            runCatching { conn.frames.writeJson(Msg.AUTH_FAIL, JSONObject().put("reason", "unknown-device")) }
            safe { listener?.onLog("rejected link from unknown device $deviceId") }
            conn.close(); return
        }
        val nonceC = hello.str("nonce")
        val nonceS = Crypto.randomHex(16)
        val key = Crypto.unhex(peer.linkKey)
        val transcript = "${conn.remoteFingerprint}|${identity.fingerprint}"
        val serverProof = Crypto.hmacHex(key, "swavo-auth-v1|server|$nonceC|$nonceS|$transcript".toByteArray(Charsets.UTF_8))
        conn.frames.writeJson(Msg.AUTH_CHALLENGE, JSONObject().put("nonce", nonceS).put("proof", serverProof))
        conn.socket.soTimeout = 8000
        val f = conn.frames.read()
        if (f == null || f.type != Msg.AUTH_PROOF) {
            runCatching { conn.frames.writeJson(Msg.AUTH_FAIL, JSONObject().put("reason", "bad-proof")) }
            conn.close(); return
        }
        conn.socket.soTimeout = 0
        val expected = Crypto.hmacHex(key, "swavo-auth-v1|client|$nonceC|$nonceS|$transcript".toByteArray(Charsets.UTF_8))
        if (!Crypto.constEqStr(expected, conn.frames.toJson(f).str("proof"))) {
            runCatching { conn.frames.writeJson(Msg.AUTH_FAIL, JSONObject().put("reason", "bad-proof")) }
            conn.close(); return
        }
        conn.frames.writeJson(Msg.AUTH_OK, JSONObject().put("deviceId", identity.deviceId).put("name", identity.name).put("platform", identity.platform))
        peer.name = hello.str("name", peer.name)
        peer.platform = hello.str("platform", peer.platform)
        peer.lastAddress = conn.socket.inetAddress.hostAddress
        peer.lastPort = hello.intg("port", peer.lastPort)
        peer.lastSeen = System.currentTimeMillis()
        store.savePeers(peers)
        onLinkReady(Link(peer, conn, false))
    }

    private fun handleLinkClient(peer: PeerRecord) {
        val address = peer.lastAddress ?: throw IOException("no address")
        val conn = Tls.connect(address, peer.lastPort, identity, 4000)
        if (!Crypto.constEqStr(conn.remoteFingerprint, peer.fingerprint)) {
            conn.close(); throw IOException("certificate mismatch")
        }
        val nonceC = Crypto.randomHex(16)
        conn.frames.writeJson(
            Msg.HELLO,
            JSONObject().put("v", PROTO_VERSION).put("mode", "link").put("deviceId", identity.deviceId)
                .put("name", identity.name).put("platform", identity.platform).put("nonce", nonceC).put("port", settings.listenPort),
        )
        conn.socket.soTimeout = 8000
        val f1 = conn.frames.read() ?: run { conn.close(); throw IOException("no challenge") }
        val o1 = conn.frames.toJson(f1)
        if (f1.type != Msg.AUTH_CHALLENGE) { conn.close(); throw IOException(o1.str("reason", "rejected")) }
        val nonceS = o1.str("nonce")
        val key = Crypto.unhex(peer.linkKey)
        val transcript = "${identity.fingerprint}|${peer.fingerprint}"
        val expectedS = Crypto.hmacHex(key, "swavo-auth-v1|server|$nonceC|$nonceS|$transcript".toByteArray(Charsets.UTF_8))
        if (!Crypto.constEqStr(expectedS, o1.str("proof"))) { conn.close(); throw IOException("server authentication failed") }
        val proofC = Crypto.hmacHex(key, "swavo-auth-v1|client|$nonceC|$nonceS|$transcript".toByteArray(Charsets.UTF_8))
        conn.frames.writeJson(Msg.AUTH_PROOF, JSONObject().put("proof", proofC))
        val f2 = conn.frames.read() ?: run { conn.close(); throw IOException("no auth result") }
        if (f2.type != Msg.AUTH_OK) { conn.close(); throw IOException(conn.frames.toJson(f2).str("reason", "rejected")) }
        conn.socket.soTimeout = 0
        peer.lastSeen = System.currentTimeMillis()
        store.savePeers(peers)
        onLinkReady(Link(peer, conn, true))
    }

    private fun maybeConnect(peer: PeerRecord) {
        if (!running.get() || links.containsKey(peer.deviceId)) return
        if (peer.lastAddress.isNullOrEmpty()) return
        // Only the device with the smaller id dials. That keeps two paired devices from opening
        // two links at the same moment and dropping both.
        if (identity.deviceId > peer.deviceId) return
        if (!connecting.add(peer.deviceId)) return
        executor.execute {
            try {
                if (running.get() && !links.containsKey(peer.deviceId)) handleLinkClient(peer)
            } catch (e: Exception) {
                safe { listener?.onLog("connect ${peer.name} failed: ${e.message}") }
            } finally {
                connecting.remove(peer.deviceId)
            }
        }
    }

    /** Tries one immediate connection attempt to a paired peer. Blocking, returns true when connected. */
    fun connectPeer(deviceId: String): Boolean {
        val peer = peers.firstOrNull { it.deviceId == deviceId } ?: return false
        if (links.containsKey(deviceId)) return true
        return try { handleLinkClient(peer); true } catch (_: Exception) { false }
    }

    private fun onLinkReady(newLink: Link) {
        var rejected = false
        synchronized(stateLock) {
            val known = peers.firstOrNull { it.deviceId == newLink.peer.deviceId }
            val existing = links[newLink.peer.deviceId]
            if (known == null || !Crypto.constEqStr(known.fingerprint, newLink.peer.fingerprint)) {
                rejected = true // revoked while the handshake was running
            } else if (existing != null && existing.alive && existing !== newLink) {
                rejected = true // duplicate link, keep the one that is already up
            } else {
                links[newLink.peer.deviceId] = newLink
                newLink.peer.lastSeen = System.currentTimeMillis()
                store.savePeers(peers)
            }
        }
        if (rejected) {
            newLink.close()
            safe { listener?.onLog("dropped link for ${newLink.peer.name}") }
            return
        }
        newLink.start()
        safe { listener?.onConnection(newLink.peer, true) }
        safe { listener?.onLog("connected: ${newLink.peer.name} (${if (newLink.client) "out" else "in"})") }
    }

    private fun linkClosed(link: Link) {
        if (!link.alive) return
        link.close()
        links.remove(link.peer.deviceId, link)
        val st = link.activeIncoming
        if (st != null) {
            abortIncomingFiles(st)
            link.activeIncoming = null
            st.record.status = TransferStatus.PAUSED
            persistTransfers()
            safe { listener?.onTransfer(st.record) }
        }
        safe { listener?.onConnection(link.peer, false) }
    }

    fun isConnected(peerId: String): Boolean = links[peerId]?.alive == true
    fun connectedPeers(): List<String> = links.keys.toList()

    private fun safe(block: () -> Unit) {
        try { block() } catch (e: Exception) { try { listener?.onLog("listener: $e") } catch (_: Exception) {} }
    }

    // ------------------------------------------------------------------ settings

    fun updateSettings(change: (Settings) -> Unit) {
        synchronized(stateLock) {
            change(settings)
            if (settings.deviceName.isBlank()) settings.deviceName = "SWAVO device"
            store.saveSettings(settings)
            identity = Identity(identity.deviceId, settings.deviceName, platform, identity.privateKey, identity.certDer)
        }
        scheduler.execute { runCatching { broadcastAnnounce() } }
    }

    fun destRoot(): File {
        val d = settings.destDir.ifEmpty { File(store.dir, "received").absolutePath }
        return File(d).also { it.mkdirs() }
    }

    fun screenshotDir(): File {
        val d = settings.screenshotDir.ifEmpty { File(destRoot(), "Screenshots").absolutePath }
        return File(d).also { it.mkdirs() }
    }

    // ------------------------------------------------------------------ discovery

    private fun announceJson(): JSONObject = JSONObject()
        .put("swavo", "swavo").put("v", PROTO_VERSION).put("t", "announce")
        .put("deviceId", identity.deviceId).put("name", identity.name).put("platform", identity.platform)
        .put("port", settings.listenPort).put("pairing", pairSession?.sessionId ?: "")

    private fun discoveryLoop() {
        try {
            val sock = DatagramSocket(null)
            sock.reuseAddress = true
            sock.broadcast = true
            sock.bind(InetSocketAddress(settings.discoveryPort))
            discoverySocket = sock
            sock.soTimeout = 1000
            scheduler.scheduleAtFixedRate({
                runCatching { sendAnnounce(sock) }
            }, 0, 2, TimeUnit.SECONDS)
            val buf = ByteArray(8192)
            while (running.get()) {
                val p = DatagramPacket(buf, buf.size)
                try {
                    sock.receive(p)
                    handleDatagram(p, sock)
                } catch (_: SocketTimeoutException) {
                } catch (e: Exception) {
                    if (!running.get()) break
                }
            }
        } catch (e: Exception) {
            safe { listener?.onLog("discovery stopped: ${e.message}") }
        }
    }

    private fun sendAnnounce(sock: DatagramSocket) {
        val bytes = announceJson().toString().toByteArray(Charsets.UTF_8)
        val targets = LinkedHashSet<InetAddress>()
        runCatching {
            for (ni in NetworkInterface.getNetworkInterfaces()) {
                if (!ni.isUp || ni.isLoopback) continue
                for (ia in ni.interfaceAddresses) ia.broadcast?.let { targets.add(it) }
            }
        }
        targets.add(InetAddress.getByName("255.255.255.255"))
        for (addr in targets) {
            runCatching {
                sock.send(DatagramPacket(bytes, bytes.size, addr, settings.discoveryPort))
            }
        }
    }

    private fun broadcastAnnounce() {
        discoverySocket?.let { sendAnnounce(it) }
    }

    private fun handleDatagram(p: DatagramPacket, sock: DatagramSocket) {
        val text = String(p.data, p.offset, p.length, Charsets.UTF_8)
        val o = try { JSONObject(text) } catch (_: Exception) { return }
        if (o.str("swavo") != "swavo") return
        val deviceId = o.str("deviceId")
        if (deviceId.isEmpty() || deviceId == identity.deviceId) return
        val address = p.address.hostAddress ?: return
        if (o.str("t") == "probe") {
            val reply = announceJson().toString().toByteArray(Charsets.UTF_8)
            runCatching { sock.send(DatagramPacket(reply, reply.size, p.address, p.port)) }
            return
        }
        if (o.str("t") != "announce") return
        val device = DeviceInfo(deviceId, o.str("name"), o.str("platform"))
        val port = o.intg("port", LISTEN_PORT)
        val pairing = o.str("pairing").ifEmpty { null }
        val peer = peers.firstOrNull { it.deviceId == deviceId }
        if (peer != null) {
            val changed = peer.lastAddress != address || peer.lastPort != port
            peer.lastAddress = address
            peer.lastPort = port
            if (changed) store.savePeers(peers)
            if (!links.containsKey(deviceId)) maybeConnect(peer)
        }
        nearbyMap[deviceId] = NearbyDevice(device, address, port, pairing, peer != null, System.currentTimeMillis())
        if (pairing != null && peer == null) {
            safe { listener?.onPairingAnnounce(device, address, port, pairing) }
        }
    }

    fun nearby(): List<NearbyDevice> = nearbyMap.values.sortedBy { it.device.name }

    // ------------------------------------------------------------------ transfers: shared helpers

    private fun persistTransfers() {
        synchronized(stateLock) {
            while (transfers.size > 200) transfers.removeAt(0)
            store.saveTransfers(transfers)
        }
    }

    private fun findTransfer(id: String): TransferRecord? = synchronized(stateLock) { transfers.firstOrNull { it.id == id } }

    private fun addTransfer(record: TransferRecord) {
        synchronized(stateLock) {
            transfers.removeAll { it.id == record.id }
            transfers.add(record)
        }
        persistTransfers()
        safe { listener?.onTransfer(record) }
    }

    private fun targetFor(kind: String, rel: String, name: String): Pair<File, String> {
        return if (kind == "screenshot") {
            val root = screenshotDir().canonicalFile
            val t = File(root, Paths.safeSegment(name))
            if (!t.canonicalPath.startsWith(root.path + File.separator)) throw IOException("unsafe path")
            Pair(t, Paths.safeSegment(name))
        } else {
            val root = destRoot().canonicalFile
            val t = File(root, rel)
            if (!t.canonicalPath.startsWith(root.path + File.separator)) throw IOException("unsafe path")
            Pair(t, rel)
        }
    }

    private fun sourceFor(item: TransferItemState): TransferSource? {
        sourceCache[item.src]?.let { return it }
        if (item.src.isEmpty()) return null
        sourceResolver?.invoke(item.src)?.let { return it }
        val f = File(item.src)
        return if (f.isFile) FileSource(f, item.relPath) else null
    }

    // ------------------------------------------------------------------ transfers: sending

    /** Queues a transfer. [forcedId] is used for pulls so the receiver can auto-accept. */
    fun queueTransfer(peerId: String, kind: String, sources: List<TransferSource>, forcedId: String? = null): TransferRecord {
        val items = sources.mapIndexed { i, s ->
            TransferItemState(i, s.name, Paths.safeRel(s.relPath) ?: Paths.safeSegment(s.name), s.size, s.mtime).also { it.src = s.ref }
        }.toMutableList()
        val record = TransferRecord(
            forcedId ?: UUID.randomUUID().toString(), peerId,
            peers.firstOrNull { it.deviceId == peerId }?.name ?: "", "out", kind, System.currentTimeMillis(),
            TransferStatus.QUEUED, items = items,
        )
        sources.forEach { sourceCache[it.ref] = it }
        addTransfer(record)
        executor.execute { pumpOutgoing(record.id) }
        return record
    }

    private fun pumpOutgoing(transferId: String) {
        while (running.get()) {
            val record = findTransfer(transferId) ?: return
            if (record.status == TransferStatus.CANCELLED || record.status == TransferStatus.DONE ||
                record.status == TransferStatus.PARTIAL || record.status == TransferStatus.FAILED
            ) return
            val link = links[record.peerId]
            if (link == null || !link.alive) {
                if (record.status != TransferStatus.PAUSED && record.status != TransferStatus.QUEUED) {
                    record.status = TransferStatus.PAUSED
                    persistTransfers()
                    safe { listener?.onTransfer(record) }
                }
                try { Thread.sleep(150) } catch (_: InterruptedException) { return }
                continue
            }
            try {
                if (!link.outLock.tryLock(400, TimeUnit.MILLISECONDS)) continue
                try {
                    runOutgoing(link, record)
                } finally {
                    link.outLock.unlock()
                }
                if (record.status == TransferStatus.CANCELLED || record.status == TransferStatus.DONE ||
                    record.status == TransferStatus.PARTIAL || record.status == TransferStatus.FAILED
                ) return
            } catch (e: Exception) {
                if (record.status == TransferStatus.CANCELLED) { finishTransfer(record, TransferStatus.CANCELLED, "cancelled"); return }
                record.status = TransferStatus.PAUSED
                record.error = ""
                persistTransfers()
                safe { listener?.onTransfer(record) }
                try { Thread.sleep(250) } catch (_: InterruptedException) { return }
            }
        }
    }

    private fun runOutgoing(link: Link, record: TransferRecord) {
        val pending = record.items.filter { it.status != ItemStatus.DONE && it.status != ItemStatus.SKIPPED }
        if (pending.isEmpty()) {
            runCatching { link.sendJson(Msg.TRANSFER_DONE, JSONObject().put("id", record.id)) }
            finishTransfer(record, TransferStatus.DONE, "")
            return
        }
        val offer = JSONObject().put("id", record.id).put("kind", record.kind).put(
            "items",
            JSONArray().apply {
                for (it in pending) put(JSONObject().put("i", it.index).put("name", it.name).put("rel", it.relPath).put("size", it.size).put("mtime", it.mtime))
            },
        )
        link.sendJson(Msg.OFFER, offer)
        record.status = TransferStatus.ACTIVE
        record.error = ""
        persistTransfers()
        safe { listener?.onTransfer(record) }

        val resp = link.awaitControl(600_000L) { it.json.str("id") == record.id && (it.type == Msg.ACCEPT || it.type == Msg.REJECT) }
            ?: throw IOException("no answer to offer")
        if (resp.type == Msg.REJECT) {
            finishTransfer(record, TransferStatus.FAILED, resp.json.str("reason", "declined"))
            return
        }
        val accepts = HashMap<Int, JSONObject>()
        resp.json.arr("items").objects().forEach { accepts[it.intg("i")] = it }

        for (item in pending) {
            if (record.status == TransferStatus.CANCELLED) return
            val acc = accepts[item.index]
            if (acc == null) {
                item.status = ItemStatus.FAILED; item.error = "not accepted"; persistTransfers(); safe { listener?.onTransfer(record) }
                continue
            }
            if (acc.bool("skip")) {
                item.status = ItemStatus.SKIPPED; item.bytes = item.size; item.error = ""; persistTransfers(); safe { listener?.onTransfer(record) }
                continue
            }
            val src = sourceFor(item)
            if (src == null) {
                item.status = ItemStatus.FAILED; item.error = "source missing"; persistTransfers(); safe { listener?.onTransfer(record) }
                continue
            }
            val offset = acc.lng("offset").coerceIn(0L, item.size)
            item.status = ItemStatus.ACTIVE
            item.bytes = offset
            item.error = ""
            persistTransfers()
            safe { listener?.onTransfer(record) }
            val digest = MessageDigest.getInstance("SHA-256")
            var lastNotify = 0L
            src.open(0).use { full ->
                var pos = 0L
                if (offset > 0) {
                    val buf = ByteArray(CHUNK_SIZE)
                    while (pos < offset) {
                        val n = full.read(buf, 0, minOf(buf.size.toLong(), offset - pos).toInt())
                        if (n < 0) throw IOException("source shrank")
                        digest.update(buf, 0, n)
                        pos += n
                    }
                }
                val buf = ByteArray(CHUNK_SIZE)
                while (pos < item.size) {
                    if (record.status == TransferStatus.CANCELLED || !link.alive) throw IOException("cancelled")
                    val want = minOf(buf.size.toLong(), item.size - pos).toInt()
                    val n = full.read(buf, 0, want)
                    if (n < 0) throw IOException("source shrank")
                    digest.update(buf, 0, n)
                    val header = chunkHeader(record.id, item.index, pos)
                    val payload = ByteArray(header.size + n)
                    System.arraycopy(header, 0, payload, 0, header.size)
                    System.arraycopy(buf, 0, payload, header.size, n)
                    link.send(Msg.CHUNK, payload)
                    pos += n
                    item.bytes = pos
                    val now = System.currentTimeMillis()
                    if (now - lastNotify > 200) {
                        lastNotify = now
                        safe { listener?.onTransfer(record) }
                    }
                }
            }
            val sha = Crypto.hex(digest.digest())
            link.sendJson(Msg.ITEM_DONE, JSONObject().put("id", record.id).put("i", item.index).put("sha256", sha))
            val res = link.awaitControl(120_000L) { it.type == Msg.ITEM_RESULT && it.json.str("id") == record.id && it.json.intg("i") == item.index }
                ?: throw IOException("no item result")
            if (res.json.bool("ok")) {
                item.status = ItemStatus.DONE
                item.sha256 = res.json.str("sha256", sha)
                item.path = res.json.str("path")
                item.bytes = item.size
                item.error = ""
            } else {
                item.status = ItemStatus.FAILED
                item.error = res.json.str("error", "failed")
            }
            persistTransfers()
            safe { listener?.onTransfer(record) }
        }
        if (record.status == TransferStatus.CANCELLED) return
        runCatching { link.sendJson(Msg.TRANSFER_DONE, JSONObject().put("id", record.id)) }
        val allDone = record.items.all { it.status == ItemStatus.DONE || it.status == ItemStatus.SKIPPED }
        val status = when {
            allDone -> TransferStatus.DONE
            record.doneCount > 0 -> TransferStatus.PARTIAL
            else -> TransferStatus.FAILED
        }
        finishTransfer(record, status, if (status == TransferStatus.FAILED) record.items.firstOrNull { it.error.isNotEmpty() }?.error ?: "" else "")
    }

    private fun finishTransfer(record: TransferRecord, status: String, error: String) {
        record.status = status
        if (error.isNotEmpty()) record.error = error
        record.items.forEach { sourceCache.remove(it.src) }
        persistTransfers()
        safe { listener?.onTransfer(record) }
    }

    private fun chunkHeader(id: String, index: Int, offset: Long): ByteArray {
        val idBytes = id.toByteArray(Charsets.UTF_8)
        val out = ByteArray(2 + idBytes.size + 2 + 8)
        out[0] = ((idBytes.size ushr 8) and 0xff).toByte()
        out[1] = (idBytes.size and 0xff).toByte()
        System.arraycopy(idBytes, 0, out, 2, idBytes.size)
        var p = 2 + idBytes.size
        out[p] = ((index ushr 8) and 0xff).toByte(); out[p + 1] = (index and 0xff).toByte(); p += 2
        for (i in 0 until 8) out[p + i] = ((offset ushr (56 - 8 * i)) and 0xff).toByte()
        return out
    }

    fun cancelTransfer(id: String) {
        val record = findTransfer(id) ?: return
        if (record.status == TransferStatus.DONE || record.status == TransferStatus.CANCELLED) return
        record.status = TransferStatus.CANCELLED
        record.error = "cancelled"
        links[record.peerId]?.let { link -> runCatching { link.sendJson(Msg.CANCEL, JSONObject().put("id", id)) } }
        persistTransfers()
        safe { listener?.onTransfer(record) }
    }

    /** Retries the items that did not finish, as a new transfer. */
    fun retryTransfer(id: String): TransferRecord? {
        val old = findTransfer(id) ?: return null
        val failed = old.items.filter { it.status == ItemStatus.FAILED || it.status == ItemStatus.PENDING || it.status == ItemStatus.ACTIVE || it.status == ItemStatus.CANCELLED }
        if (failed.isEmpty()) return null
        val items = failed.mapIndexed { n, it -> it.copy(index = n, status = ItemStatus.PENDING, bytes = 0L, error = "", sha256 = "", path = "") }.toMutableList()
        val record = TransferRecord(UUID.randomUUID().toString(), old.peerId, old.peerName, "out", old.kind, System.currentTimeMillis(), TransferStatus.QUEUED, items = items)
        addTransfer(record)
        executor.execute { pumpOutgoing(record.id) }
        return record
    }

    // ------------------------------------------------------------------ transfers: receiving

    private fun handleOffer(link: Link, o: JSONObject) {
        val id = o.str("id")
        val kind = o.str("kind", "file")
        val offerItems = o.arr("items").objects()
        val existing = findTransfer(id)
        val record: TransferRecord
        val indexes = offerItems.map { it.intg("i") }.toSet()
        if (existing != null && existing.direction == "in") {
            record = existing
            record.kind = kind
            record.peerId = link.peer.deviceId
            record.peerName = link.peer.name
            record.error = ""
            for (it in offerItems) {
                val i = it.intg("i")
                val cur = record.items.firstOrNull { x -> x.index == i }
                if (cur == null) record.items.add(TransferItemState(i, it.str("name"), it.str("rel"), it.lng("size"), it.lng("mtime")))
                else { cur.name = it.str("name"); cur.relPath = it.str("rel"); cur.size = it.lng("size"); cur.mtime = it.lng("mtime") }
            }
            record.items.sortBy { it.index }
            persistTransfers()
            safe { listener?.onTransfer(record) }
        } else {
            record = TransferRecord(
                id, link.peer.deviceId, link.peer.name, "in", kind, System.currentTimeMillis(), TransferStatus.QUEUED,
                items = offerItems.map { TransferItemState(it.intg("i"), it.str("name"), it.str("rel"), it.lng("size"), it.lng("mtime")) }.toMutableList(),
            )
            addTransfer(record)
        }
        val auto = settings.autoAcceptFiles || expectedIncoming.remove(id)
        if (auto) {
            acceptIncoming(link, record, indexes)
        } else {
            pendingOffers[id] = PendingOffer(record, link, indexes)
            safe { listener?.onOffer(record) }
        }
    }

    /** Accept or decline an offer that is waiting for the user. */
    fun respondToOffer(id: String, accept: Boolean) {
        val p = pendingOffers.remove(id) ?: return
        if (!p.link.alive) return
        if (accept) acceptIncoming(p.link, p.record, p.indexes)
        else {
            runCatching { p.link.sendJson(Msg.REJECT, JSONObject().put("id", id).put("reason", "declined")) }
            p.record.status = TransferStatus.CANCELLED
            p.record.error = "declined"
            persistTransfers()
            safe { listener?.onTransfer(p.record) }
        }
    }

    fun pendingOffers(): List<TransferRecord> = pendingOffers.values.map { it.record }

    private fun acceptIncoming(link: Link, record: TransferRecord, indexes: Set<Int>) {
        try {
            val state = IncomingState(record)
            val acceptItems = JSONArray()
            val partialDir = File(destRoot(), ".swavo-partial/${record.id}")
            for (item in record.items) {
                if (item.index !in indexes) continue
                val rel = Paths.safeRel(item.relPath.ifEmpty { item.name }) ?: throw IOException("bad path")
                item.relPath = rel
                var (target, manifestRel) = targetFor(record.kind, rel, item.name)
                val same = target.exists() && target.length() == item.size && Math.abs(target.lastModified() - item.mtime) <= 2000
                val inManifest = target.exists() && manifest.any { it.rel == manifestRel && it.size == item.size && it.mtime == item.mtime }
                if (same || inManifest) {
                    item.status = ItemStatus.SKIPPED
                    item.bytes = item.size
                    item.path = target.absolutePath
                    acceptItems.put(JSONObject().put("i", item.index).put("skip", true))
                    continue
                }
                if (target.exists()) {
                    target = Paths.uniqueTarget(target.parentFile, target.name)
                    manifestRel = if (record.kind == "screenshot") target.name else target.absolutePath.removePrefix(destRoot().canonicalPath + File.separator).replace(File.separatorChar, '/')
                }
                if (!partialDir.exists()) partialDir.mkdirs()
                val part = File(partialDir, "${item.index}_${item.size}.part")
                if (part.exists() && part.length() > item.size) part.delete()
                val offset = if (part.exists()) part.length().coerceAtMost(item.size) else 0L
                item.status = ItemStatus.ACTIVE
                item.bytes = offset
                state.files[item.index] = IncomingFile(item, part, target, manifestRel).also { it.written = offset }
                acceptItems.put(JSONObject().put("i", item.index).put("offset", offset))
            }
            synchronized(link) {
                link.activeIncoming = state
            }
            record.status = TransferStatus.ACTIVE
            record.error = ""
            persistTransfers()
            safe { listener?.onTransfer(record) }
            link.sendJson(Msg.ACCEPT, JSONObject().put("id", record.id).put("items", acceptItems))
        } catch (e: Exception) {
            runCatching { link.sendJson(Msg.REJECT, JSONObject().put("id", record.id).put("reason", "cannot write: ${e.message}")) }
            record.status = TransferStatus.FAILED
            record.error = e.message ?: "cannot write"
            persistTransfers()
            safe { listener?.onTransfer(record) }
        }
    }

    private fun handleChunk(link: Link, payload: ByteArray) {
        if (payload.size < 12) return
        val state = link.activeIncoming ?: return
        if (state.aborted) return
        val idLen = ((payload[0].toInt() and 0xff) shl 8) or (payload[1].toInt() and 0xff)
        if (payload.size < 2 + idLen + 10) return
        val id = String(payload, 2, idLen, Charsets.UTF_8)
        if (id != state.record.id) return
        var p = 2 + idLen
        val index = ((payload[p].toInt() and 0xff) shl 8) or (payload[p + 1].toInt() and 0xff)
        p += 2
        var offset = 0L
        for (i in 0 until 8) offset = (offset shl 8) or (payload[p + i].toLong() and 0xff)
        p += 8
        val file = state.files[index] ?: return
        if (file.written != offset) {
            state.aborted = true
            file.item.status = ItemStatus.FAILED
            file.item.error = "stream out of sync"
            persistTransfers()
            safe { listener?.onTransfer(state.record) }
            return
        }
        try {
            if (file.out == null) {
                val digest = MessageDigest.getInstance("SHA-256")
                if (offset > 0 && file.part.exists()) {
                    file.part.inputStream().use { ins ->
                        val buf = ByteArray(CHUNK_SIZE)
                        var left = offset
                        while (left > 0) {
                            val n = ins.read(buf, 0, minOf(buf.size.toLong(), left).toInt())
                            if (n < 0) break
                            digest.update(buf, 0, n)
                            left -= n
                        }
                    }
                }
                file.digest = digest
                file.part.parentFile?.mkdirs()
                file.out = FileOutputStream(file.part, offset > 0)
            }
            val data = payload.copyOfRange(p, payload.size)
            file.out!!.write(data)
            file.digest!!.update(data)
            file.written += data.size
            file.item.bytes = file.written
            val now = System.currentTimeMillis()
            if (now - state.lastNotify > 200) {
                state.lastNotify = now
                persistTransfers()
                safe { listener?.onTransfer(state.record) }
            }
        } catch (e: Exception) {
            state.aborted = true
            file.item.status = ItemStatus.FAILED
            file.item.error = e.message ?: "write failed"
            runCatching { file.out?.close() }
            file.out = null
            persistTransfers()
            safe { listener?.onTransfer(state.record) }
        }
    }

    private fun handleItemDone(link: Link, o: JSONObject) {
        val id = o.str("id")
        val index = o.intg("i")
        val state = link.activeIncoming
        if (state == null || state.record.id != id) {
            runCatching { link.sendJson(Msg.ITEM_RESULT, JSONObject().put("id", id).put("i", index).put("ok", false).put("error", "no active transfer")) }
            return
        }
        val file = state.files[index]
        if (file == null) {
            link.sendJson(Msg.ITEM_RESULT, JSONObject().put("id", id).put("i", index).put("ok", false).put("error", "unknown item"))
            return
        }
        val item = file.item
        try {
            runCatching { file.out?.close() }
            file.out = null
            val computed = if (file.digest != null) Crypto.hex(file.digest!!.digest()) else sha256File(file.part)
            val expected = o.str("sha256")
            if (state.aborted || file.written != item.size || computed != expected) {
                runCatching { file.part.delete() }
                item.status = ItemStatus.FAILED
                item.error = if (state.aborted) item.error.ifEmpty { "write failed" } else "checksum mismatch"
                persistTransfers()
                safe { listener?.onTransfer(state.record) }
                link.sendJson(Msg.ITEM_RESULT, JSONObject().put("id", id).put("i", index).put("ok", false).put("error", item.error))
                return
            }
            val target = file.target
            target.parentFile?.mkdirs()
            if (target.exists()) target.delete()
            try {
                Files.move(file.part.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING)
            } catch (_: Exception) {
                file.part.copyTo(target, overwrite = true)
                file.part.delete()
            }
            target.setLastModified(item.mtime)
            item.status = ItemStatus.DONE
            item.bytes = item.size
            item.sha256 = computed
            item.path = target.absolutePath
            item.error = ""
            commonManifestAdd(computed, file.relForManifest, item.size, item.mtime)
            persistTransfers()
            safe { listener?.onTransfer(state.record) }
            link.sendJson(Msg.ITEM_RESULT, JSONObject().put("id", id).put("i", index).put("ok", true).put("sha256", computed).put("path", target.absolutePath))
        } catch (e: Exception) {
            item.status = ItemStatus.FAILED
            item.error = e.message ?: "finalise failed"
            persistTransfers()
            safe { listener?.onTransfer(state.record) }
            runCatching { link.sendJson(Msg.ITEM_RESULT, JSONObject().put("id", id).put("i", index).put("ok", false).put("error", item.error)) }
        }
    }

    private fun sha256File(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { ins ->
            val buf = ByteArray(CHUNK_SIZE)
            while (true) {
                val n = ins.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return Crypto.hex(md.digest())
    }

    private fun commonManifestAdd(sha: String, rel: String, size: Long, mtime: Long) {
        synchronized(stateLock) {
            manifest.removeAll { it.sha256 == sha && it.rel == rel }
            manifest.add(ManifestEntry(sha, rel, size, mtime, System.currentTimeMillis()))
            while (manifest.size > 5000) manifest.removeAt(0)
            store.saveManifest(manifest)
        }
    }

    private fun handleTransferDone(link: Link, o: JSONObject) {
        val id = o.str("id")
        val state = link.activeIncoming
        val record = if (state != null && state.record.id == id) state.record else findTransfer(id)?.takeIf { it.direction == "in" } ?: return
        if (state != null && state.record.id == id) {
            abortIncomingFiles(state)
            synchronized(link) { if (link.activeIncoming === state) link.activeIncoming = null }
            runCatching { File(destRoot(), ".swavo-partial/$id").deleteRecursively() }
        }
        val allDone = record.items.all { it.status == ItemStatus.DONE || it.status == ItemStatus.SKIPPED }
        record.status = when {
            allDone -> TransferStatus.DONE
            record.doneCount > 0 -> TransferStatus.PARTIAL
            else -> TransferStatus.FAILED
        }
        record.error = if (record.status == TransferStatus.DONE) "" else record.items.firstOrNull { it.error.isNotEmpty() }?.error ?: ""
        persistTransfers()
        safe { listener?.onTransfer(record) }
    }

    private fun handleCancel(link: Link, o: JSONObject) {
        val id = o.str("id")
        val state = link.activeIncoming
        if (state != null && state.record.id == id) {
            abortIncomingFiles(state)
            synchronized(link) { if (link.activeIncoming === state) link.activeIncoming = null }
            runCatching { File(destRoot(), ".swavo-partial/$id").deleteRecursively() }
            state.record.status = TransferStatus.CANCELLED
            state.record.error = "cancelled"
            state.record.items.forEach { if (it.status == ItemStatus.ACTIVE || it.status == ItemStatus.PENDING) it.status = ItemStatus.CANCELLED }
            persistTransfers()
            safe { listener?.onTransfer(state.record) }
            return
        }
        val record = findTransfer(id)
        if (record != null && record.direction == "out" && record.status != TransferStatus.DONE) {
            record.status = TransferStatus.CANCELLED
            record.error = "cancelled by peer"
            persistTransfers()
            safe { listener?.onTransfer(record) }
        }
        link.route(Ctl(Msg.CANCEL, o))
    }

    private fun abortIncomingFiles(state: IncomingState) {
        state.files.values.forEach { f -> runCatching { f.out?.close() }; f.out = null }
    }

    // ------------------------------------------------------------------ control messages / requests

    private fun handleControl(link: Link, type: Int, o: JSONObject) {
        if (o.has("reqId")) {
            requests.remove(o.str("reqId"))?.complete(o)
        }
        when (type) {
            Msg.SCREEN_NOTIFY -> {
                // Run on a worker thread: the listener will usually call requestScreenshot() straight away,
                // which waits for a reply that only this reader thread can deliver.
                val notice = ScreenshotNotice.from(o)
                val peerId = link.peer.deviceId
                executor.execute { safe { listener?.onScreenshot(peerId, notice) } }
            }
            Msg.CLIP_ACK -> {}
            Msg.PULL_OK, Msg.PULL_FAIL, Msg.THUMB, Msg.THUMB_FAIL, Msg.GALLERY_PAGE, Msg.MOVE_CATS, Msg.MOVE_ITEMS, Msg.ACCOUNTS -> {}
            else -> link.route(Ctl(type, o))
        }
    }

    private fun <T> request(link: Link?, type: Int, body: JSONObject, timeoutMs: Long, map: (JSONObject) -> T?): T? {
        if (link == null || !link.alive) return null
        val reqId = UUID.randomUUID().toString()
        val fut = CompletableFuture<JSONObject>()
        requests[reqId] = fut
        return try {
            link.sendJson(type, JSONObject(body.toString()).put("reqId", reqId))
            val resp = fut.get(timeoutMs, TimeUnit.MILLISECONDS)
            map(resp)
        } catch (_: Exception) {
            null
        } finally {
            requests.remove(reqId)
        }
    }

    fun galleryList(peerId: String, offset: Int, limit: Int, query: String? = null): GalleryPage? =
        request(links[peerId], Msg.GALLERY_LIST, JSONObject().put("offset", offset).put("limit", limit).put("query", query ?: ""), 10_000) { o ->
            if (o.has("error")) null else GalleryPage.from(o)
        }

    fun galleryThumb(peerId: String, mediaId: String, px: Int = 256): ByteArray? =
        request(links[peerId], Msg.THUMB_REQ, JSONObject().put("id", mediaId).put("px", px), 15_000) { o ->
            if (o.has("error")) null else runCatching { Crypto.unb64(o.str("data")) }.getOrNull()
        }

    fun moveCategories(peerId: String): List<MoveCategory>? =
        request(links[peerId], Msg.MOVE_CATS_REQ, JSONObject(), 10_000) { o ->
            if (o.has("error")) null else o.arr("categories").objects().map { MoveCategory.from(it) }
        }

    fun moveItems(peerId: String, category: String, offset: Int, limit: Int): MoveItemsPage? =
        request(links[peerId], Msg.MOVE_ITEMS_REQ, JSONObject().put("cat", category).put("offset", offset).put("limit", limit), 10_000) { o ->
            if (o.has("error")) null else MoveItemsPage.from(o)
        }

    /** Asks the peer to send files it holds (Move, Gallery, screenshot). The incoming transfer auto-accepts. */
    fun pull(peerId: String, kind: String, refs: List<MoveRef>): String? {
        val link = links[peerId] ?: return null
        val transferId = UUID.randomUUID().toString()
        expectedIncoming.add(transferId)
        val body = JSONObject().put("transferId", transferId).put("kind", kind)
            .put("refs", JSONArray().apply { refs.forEach { put(it.toJson()) } })
        val ok = request(link, Msg.PULL_REQ, body, 20_000) { o -> !o.has("error") && o.bool("ok", true) } ?: false
        if (!ok) expectedIncoming.remove(transferId)
        return if (ok) transferId else null
    }

    fun googleAccounts(peerId: String): List<GoogleAccount>? =
        request(links[peerId], Msg.ACCOUNTS_REQ, JSONObject(), 8_000) { o ->
            if (o.has("error")) null else o.arr("accounts").objects().map { GoogleAccount.from(it) }
        }

    // ------------------------------------------------------------------ server handlers

    private fun handleGalleryList(link: Link, o: JSONObject) {
        val reqId = o.str("reqId")
        val provider = gallery
        val page = if (provider == null) null else try { provider.list(o.intg("offset"), o.intg("limit", 50), o.str("query").ifEmpty { null }) } catch (_: Exception) { null }
        if (page == null) {
            link.sendJson(Msg.GALLERY_PAGE, JSONObject().put("reqId", reqId).put("error", "gallery unavailable").put("total", 0).put("items", JSONArray()))
        } else {
            link.sendJson(Msg.GALLERY_PAGE, page.toJson().put("reqId", reqId))
        }
    }

    private fun handleThumbReq(link: Link, o: JSONObject) {
        val reqId = o.str("reqId")
        val bytes = try { gallery?.thumb(o.str("id"), o.intg("px", 256)) } catch (_: Exception) { null }
        if (bytes == null) link.sendJson(Msg.THUMB_FAIL, JSONObject().put("reqId", reqId).put("error", "no thumbnail"))
        else link.sendJson(Msg.THUMB, JSONObject().put("reqId", reqId).put("data", Crypto.b64(bytes)))
    }

    private fun handleMoveCats(link: Link, o: JSONObject) {
        val reqId = o.str("reqId")
        val cats = try { move?.categories() } catch (_: Exception) { null }
        if (cats == null) link.sendJson(Msg.MOVE_CATS, JSONObject().put("reqId", reqId).put("error", "move unavailable"))
        else link.sendJson(Msg.MOVE_CATS, JSONObject().put("reqId", reqId).put("categories", JSONArray().apply { cats.forEach { put(it.toJson()) } }))
    }

    private fun handleMoveItems(link: Link, o: JSONObject) {
        val reqId = o.str("reqId")
        val page = try { move?.items(o.str("cat"), o.intg("offset"), o.intg("limit", 100)) } catch (_: Exception) { null }
        if (page == null) link.sendJson(Msg.MOVE_ITEMS, JSONObject().put("reqId", reqId).put("error", "move unavailable"))
        else link.sendJson(Msg.MOVE_ITEMS, page.toJson().put("reqId", reqId))
    }

    private fun handlePullReq(link: Link, o: JSONObject) {
        val reqId = o.str("reqId")
        val kind = o.str("kind", "file")
        val transferId = o.str("transferId", UUID.randomUUID().toString())
        try {
            val refs = o.arr("refs").objects().map { MoveRef.from(it) }
            val sources = when (kind) {
                "move" -> move?.resolve(refs) ?: emptyList()
                else -> gallery?.resolve(refs.map { it.id }) ?: emptyList()
            }
            if (sources.isEmpty()) {
                link.sendJson(Msg.PULL_FAIL, JSONObject().put("reqId", reqId).put("error", "nothing to send"))
                return
            }
            link.sendJson(Msg.PULL_OK, JSONObject().put("reqId", reqId).put("ok", true).put("transferId", transferId))
            queueTransfer(link.peer.deviceId, kind, sources, transferId)
        } catch (e: Exception) {
            link.sendJson(Msg.PULL_FAIL, JSONObject().put("reqId", reqId).put("error", e.message ?: "could not prepare"))
        }
    }

    private fun handleAccountsReq(link: Link, o: JSONObject) {
        val reqId = o.str("reqId")
        if (!settings.shareGoogleAccounts) {
            link.sendJson(Msg.ACCOUNTS, JSONObject().put("reqId", reqId).put("error", "not authorised"))
            return
        }
        val list = try { accounts?.googleAccounts() } catch (_: Exception) { null }
        if (list == null) link.sendJson(Msg.ACCOUNTS, JSONObject().put("reqId", reqId).put("error", "unavailable"))
        else link.sendJson(Msg.ACCOUNTS, JSONObject().put("reqId", reqId).put("accounts", JSONArray().apply { list.forEach { put(it.toJson()) } }))
    }

    // ------------------------------------------------------------------ clipboard

    fun sendClipboard(text: String, peerId: String? = null): Boolean {
        if (!settings.clipboardEnabled) return false
        if (text.isEmpty() || text.length > 200_000) return false
        if (ClipboardFilter.looksSensitive(text)) return false
        val targets = if (peerId != null) listOfNotNull(links[peerId]) else links.values.toList()
        if (targets.isEmpty()) return false
        val entry = ClipEntry(UUID.randomUUID().toString(), text, System.currentTimeMillis(), "this device", "out")
        var sent = false
        for (link in targets) {
            if (!link.alive) continue
            runCatching {
                link.sendJson(Msg.CLIP_PUSH, JSONObject().put("id", entry.id).put("text", entry.text).put("ts", entry.ts))
                sent = true
            }
        }
        if (sent) {
            if (settings.clipboardHistoryEnabled) {
                synchronized(stateLock) {
                    clipHistory.add(0, entry)
                    while (clipHistory.size > 60) clipHistory.removeAt(clipHistory.size - 1)
                    store.saveClipboardHistory(clipHistory)
                }
                safe { listener?.onClipboard(entry, false) }
            }
        }
        return sent
    }

    private fun handleClipPush(link: Link, o: JSONObject) {
        val id = o.str("id")
        val text = o.str("text")
        if (!settings.clipboardEnabled) {
            link.sendJson(Msg.CLIP_ACK, JSONObject().put("id", id).put("accepted", false).put("reason", "clipboard is off"))
            return
        }
        if (text.isEmpty() || text.length > 200_000 || ClipboardFilter.looksSensitive(text)) {
            link.sendJson(Msg.CLIP_ACK, JSONObject().put("id", id).put("accepted", false).put("reason", "filtered"))
            return
        }
        val entry = ClipEntry(id.ifEmpty { UUID.randomUUID().toString() }, text, o.lng("ts", System.currentTimeMillis()), link.peer.name, "in")
        if (settings.clipboardHistoryEnabled) {
            synchronized(stateLock) {
                if (clipHistory.none { it.id == entry.id }) {
                    clipHistory.add(0, entry)
                    while (clipHistory.size > 60) clipHistory.removeAt(clipHistory.size - 1)
                    store.saveClipboardHistory(clipHistory)
                }
            }
        }
        safe { listener?.onClipboard(entry, true) }
        link.sendJson(Msg.CLIP_ACK, JSONObject().put("id", id).put("accepted", true))
    }

    fun clearClipboardHistory() {
        synchronized(stateLock) {
            clipHistory.clear()
            store.saveClipboardHistory(clipHistory)
        }
    }

    // ------------------------------------------------------------------ screenshot notices

    fun notifyScreenshot(notice: ScreenshotNotice, peerId: String? = null): Boolean {
        val targets = if (peerId != null) listOfNotNull(links[peerId]) else links.values.toList()
        var sent = false
        for (link in targets) {
            if (!link.alive) continue
            runCatching { link.sendJson(Msg.SCREEN_NOTIFY, notice.toJson()); sent = true }
        }
        return sent
    }

    /** Asks a peer for a file it announced with SCREEN_NOTIFY. */
    fun requestScreenshot(peerId: String, notice: ScreenshotNotice): String? =
        pull(peerId, "screenshot", listOf(MoveRef("screenshot", notice.id)))
}
