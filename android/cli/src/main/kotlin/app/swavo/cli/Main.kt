package app.swavo.cli

import app.swavo.core.AccountProvider
import app.swavo.core.ClipEntry
import app.swavo.core.Crypto
import app.swavo.core.DeviceInfo
import app.swavo.core.FileExpansion
import app.swavo.core.FileSource
import app.swavo.core.FsAccounts
import app.swavo.core.FsGallery
import app.swavo.core.FsMove
import app.swavo.core.GalleryItem
import app.swavo.core.GalleryPage
import app.swavo.core.GalleryProvider
import app.swavo.core.GoogleAccount
import app.swavo.core.MoveCategory
import app.swavo.core.MoveItem
import app.swavo.core.MoveItemsPage
import app.swavo.core.MoveProvider
import app.swavo.core.MoveRef
import app.swavo.core.NodeListener
import app.swavo.core.PairingSession
import app.swavo.core.PeerRecord
import app.swavo.core.ScreenshotNotice
import app.swavo.core.SwavoNode
import app.swavo.core.TransferRecord
import app.swavo.core.TransferSource
import app.swavo.core.StateStore
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Locale
import java.util.concurrent.CountDownLatch
import kotlin.system.exitProcess

/**
 * swavo-link-cli: a scriptable SWAVO node. It runs the same core as the Android app and is used
 * to exercise the protocol, the CLI on the other side (C#) and the interop test suite.
 */

private val outLock = Any()
private fun emit(o: JSONObject) {
    synchronized(outLock) {
        println(o.toString())
        System.out.flush()
    }
}

private fun ev(name: String, build: JSONObject.() -> Unit = {}) = JSONObject().put("event", name).apply(build)

private fun peerJson(p: PeerRecord?): Any = if (p == null) JSONObject.NULL else JSONObject()
    .put("deviceId", p.deviceId).put("name", p.name).put("platform", p.platform).put("fingerprint", p.fingerprint)

private fun transferJson(t: TransferRecord): JSONObject = JSONObject()
    .put("id", t.id).put("direction", t.direction).put("kind", t.kind).put("peerId", t.peerId).put("peerName", t.peerName)
    .put("status", t.status).put("error", t.error).put("done", t.doneCount).put("total", t.items.size)
    .put("transferred", t.transferredBytes).put("totalBytes", t.totalBytes)
    .put("items", JSONArray().apply {
        for (it in t.items) put(
            JSONObject().put("i", it.index).put("name", it.name).put("rel", it.relPath).put("size", it.size)
                .put("status", it.status).put("bytes", it.bytes).put("path", it.path).put("sha256", it.sha256).put("error", it.error),
        )
    })

/** CLI-only test hook: slows reads so tests can interrupt a transfer at a known point. */
class ThrottledSource(private val inner: TransferSource, private val delayMs: Long) : TransferSource {
    override val name get() = inner.name
    override val relPath get() = inner.relPath
    override val size get() = inner.size
    override val mtime get() = inner.mtime
    override val ref get() = inner.ref
    override fun open(offset: Long): java.io.InputStream {
        val base = inner.open(offset)
        return object : java.io.FilterInputStream(base) {
            override fun read(b: ByteArray, off: Int, len: Int): Int {
                val n = super.read(b, off, len)
                if (n > 0 && delayMs > 0) Thread.sleep(delayMs)
                return n
            }
        }
    }
}

// ------------------------------------------------------------------ listener

class CliListener : NodeListener {
    lateinit var node: SwavoNode
    var verbose = false

    override fun onLog(line: String) { if (verbose) emit(ev("log").put("msg", line)) }

    override fun onNearby(devices: List<app.swavo.core.NearbyDevice>) {}

    override fun onPeersChanged(peers: List<PeerRecord>) {
        emit(ev("peers").put("peers", JSONArray().apply { peers.forEach { put(peerJson(it)) } }))
    }

    override fun onPairingSession(session: PairingSession?) {
        if (session == null) emit(ev("pairing_session").put("active", false))
        else emit(ev("pairing_session").put("active", true).put("sessionId", session.sessionId).put("code", session.code))
    }

    override fun onPairingAnnounce(device: DeviceInfo, address: String, port: Int, sessionId: String) {
        emit(ev("pairing_announce").put("device", device.toJson()).put("address", address).put("port", port).put("sessionId", sessionId))
    }

    override fun onPairingResult(ok: Boolean, peer: PeerRecord?, error: String) {
        emit(ev("pairing_result").put("ok", ok).put("peer", peerJson(peer)).put("error", error))
    }

    override fun onPaired(peer: PeerRecord) { emit(ev("paired").put("peer", peerJson(peer))) }

    override fun onConnection(peer: PeerRecord, connected: Boolean) {
        emit(ev("connection").put("connected", connected).put("peer", peerJson(peer)))
    }

    override fun onTransfer(transfer: TransferRecord) { emit(ev("transfer").apply { put("transfer", transferJson(transfer)) }) }

    override fun onOffer(transfer: TransferRecord) {
        emit(ev("offer").put("id", transfer.id).put("peerId", transfer.peerId).put("kind", transfer.kind).put("transfer", transferJson(transfer)))
    }

    override fun onClipboard(entry: ClipEntry, incoming: Boolean) {
        emit(ev("clipboard").put("direction", if (incoming) "in" else "out").put("id", entry.id).put("text", entry.text).put("from", entry.from).put("ts", entry.ts))
    }

    override fun onScreenshot(peerId: String, notice: ScreenshotNotice) {
        emit(ev("screenshot_notify").put("peerId", peerId).put("id", notice.id).put("name", notice.name).put("size", notice.size).put("mtime", notice.mtime))
        if (node.settings.screenshotAutoAccept) {
            val tid = node.requestScreenshot(peerId, notice)
            emit(ev("pull_result").put("kind", "screenshot").put("transferId", tid ?: JSONObject.NULL))
        }
    }
}

// ------------------------------------------------------------------ main

private fun tokenize(line: String): List<String> {
    val out = ArrayList<String>()
    val cur = StringBuilder()
    var inQuote = false
    for (c in line) {
        when {
            c == '"' -> inQuote = !inQuote
            c.isWhitespace() && !inQuote -> if (cur.isNotEmpty()) { out.add(cur.toString()); cur.setLength(0) }
            else -> cur.append(c)
        }
    }
    if (cur.isNotEmpty()) out.add(cur.toString())
    return out
}

fun main(args: Array<String>) {
    val opts = HashMap<String, String>()
    val flags = HashSet<String>()
    val boolFlags = setOf("auto-accept", "auto-screenshot", "clipboard", "verbose")
    var i = 0
    while (i < args.size) {
        val a = args[i]
        if (a.startsWith("--")) {
            val key = a.removePrefix("--")
            if (key in boolFlags) flags.add(key)
            else if (i + 1 < args.size) { opts[key] = args[i + 1]; i++ }
        }
        i++
    }
    val dir = File(opts["dir"] ?: System.getenv("SWAVO_CLI_DIR") ?: "./swavo-cli-data")
    val platform = opts["platform"] ?: "android"
    val name = opts["name"] ?: if (platform == "windows") "Windows PC" else "Android phone"
    val store = StateStore(dir)
    val listener = CliListener()
    val galleryDir = opts["gallery-dir"]?.let { File(it) }
    val moveDir = opts["move-dir"]?.let { File(it) }
    val accounts = opts["accounts"]?.split(",")?.filter { it.isNotBlank() }?.map { GoogleAccount(it.trim()) }
    val node = SwavoNode(
        store, platform, name, listener,
        gallery = galleryDir?.let { FsGallery(it) },
        move = moveDir?.let { FsMove(it) },
        accounts = accounts?.let { FsAccounts(it) },
    )
    listener.node = node
    listener.verbose = "verbose" in flags
    val throttleMs = opts["throttle"]?.toLongOrNull() ?: 0L

    // CLI flags are applied as settings changes; they persist like in the apps.
    node.updateSettings { s ->
        opts["dest"]?.let { s.destDir = File(it).absolutePath }
        opts["listen"]?.toIntOrNull()?.let { s.listenPort = it }
        opts["discovery"]?.toIntOrNull()?.let { s.discoveryPort = it }
        opts["shot-dir"]?.let { s.screenshotDir = File(it).absolutePath }
        if (accounts != null) s.shareGoogleAccounts = true
        if ("auto-accept" in flags) s.autoAcceptFiles = true
        if ("auto-screenshot" in flags) s.screenshotAutoAccept = true
        if ("clipboard" in flags) s.clipboardEnabled = true
    }
    node.start()
    emit(
        ev("hello").put("deviceId", node.identity.deviceId).put("fingerprint", node.identity.fingerprint)
            .put("name", node.settings.deviceName).put("platform", platform).put("port", node.settings.listenPort)
            .put("dest", node.destRoot().absolutePath),
    )

    fun firstPeer(): String? = node.connectedPeers().firstOrNull() ?: node.peers.firstOrNull()?.deviceId

    val quit = CountDownLatch(1)
    var line = readLine()
    while (line != null) {
        val t = line.trim()
        if (t.isEmpty()) { line = readLine(); continue }
        val tok = tokenize(t)
        val cmd = tok[0].lowercase(Locale.US)
        try {
            when (cmd) {
                "hello" -> emit(
                    ev("hello").put("deviceId", node.identity.deviceId).put("fingerprint", node.identity.fingerprint)
                        .put("name", node.settings.deviceName).put("platform", platform).put("port", node.settings.listenPort)
                        .put("dest", node.destRoot().absolutePath),
                )
                "status" -> emit(
                    ev("status").put("deviceId", node.identity.deviceId).put("fingerprint", node.identity.fingerprint)
                        .put("platform", platform).put("settings", node.settings.toJson())
                        .put("peers", JSONArray().apply { node.peers.forEach { put(peerJson(it)) } })
                        .put("connected", JSONArray(node.connectedPeers()))
                        .put("clipboardHistory", JSONArray().apply { node.clipHistory.forEach { put(it.toJson()) } }),
                )
                "nearby" -> {
                    emit(ev("nearby").put("devices", JSONArray().apply {
                        node.nearby().forEach { n ->
                            put(JSONObject().put("device", n.device.toJson()).put("address", n.address).put("port", n.port)
                                .put("pairing", n.pairingSession ?: "").put("paired", n.paired))
                        }
                    }))
                }
                "pair-host" -> { node.startPairing() }
                "pair-cancel" -> { node.cancelPairing() }
                "pair-join" -> {
                    if (tok.size < 5) emit(ev("error").put("msg", "pair-join <addr> <port> <session> <code>"))
                    else Thread { node.joinPairing(tok[1], tok[2].toInt(), tok[3], tok[4]) }.start()
                }
                "send" -> {
                    if (tok.size < 4) { emit(ev("error").put("msg", "send <peerId|auto> <kind> <path>...")) }
                    else {
                        val peerId = if (tok[1] == "auto") firstPeer() else tok[1]
                        if (peerId == null) emit(ev("error").put("msg", "no peer"))
                        else {
                            val raw = FileExpansion.expand(tok.drop(3).map { File(it) })
                            val sources = if (throttleMs > 0) raw.map { ThrottledSource(it, throttleMs) } else raw
                            if (sources.isEmpty()) emit(ev("error").put("msg", "no files"))
                            else {
                                val rec = node.queueTransfer(peerId, tok[2], sources)
                                emit(ev("queued").put("id", rec.id).put("peerId", peerId).put("total", rec.items.size).put("bytes", rec.totalBytes))
                            }
                        }
                    }
                }
                "clip" -> {
                    val text = t.substringAfter(' ', "")
                    val ok = node.sendClipboard(text)
                    emit(ev("clip_send").put("ok", ok))
                }
                "gallery" -> {
                    val peer = firstPeer()
                    val page = if (peer == null) null else node.galleryList(peer, tok.getOrNull(1)?.toIntOrNull() ?: 0, tok.getOrNull(2)?.toIntOrNull() ?: 50, tok.getOrNull(3))
                    if (page == null) emit(ev("error").put("msg", "gallery failed")) else emit(ev("gallery_page").put("page", page.toJson()))
                }
                "thumb" -> {
                    val peer = firstPeer()
                    if (tok.size < 3 || peer == null) emit(ev("error").put("msg", "thumb <mediaId> <outPath>"))
                    else {
                        val bytes = node.galleryThumb(peer, tok[1], tok.getOrNull(3)?.toIntOrNull() ?: 256)
                        if (bytes == null) emit(ev("error").put("msg", "thumb failed"))
                        else { val f = File(tok[2]); f.writeBytes(bytes); emit(ev("thumb").put("path", f.absolutePath).put("bytes", bytes.size).put("sha256", Crypto.sha256Hex(bytes))) }
                    }
                }
                "move-cats" -> {
                    val peer = firstPeer()
                    val cats = if (peer == null) null else node.moveCategories(peer)
                    if (cats == null) emit(ev("error").put("msg", "move-cats failed"))
                    else emit(ev("move_cats").put("categories", JSONArray().apply { cats.forEach { put(it.toJson()) } }))
                }
                "move-items" -> {
                    val peer = firstPeer()
                    val page = if (tok.size < 2 || peer == null) null else node.moveItems(peer, tok[1], tok.getOrNull(2)?.toIntOrNull() ?: 0, tok.getOrNull(3)?.toIntOrNull() ?: 100)
                    if (page == null) emit(ev("error").put("msg", "move-items failed")) else emit(ev("move_items").put("page", page.toJson()))
                }
                "pull" -> {
                    val peer = firstPeer()
                    if (tok.size < 3 || peer == null) emit(ev("error").put("msg", "pull <kind> <cat:id>..."))
                    else {
                        val refs = tok.drop(2).map { r -> MoveRef(r.substringBefore(':'), r.substringAfter(':')) }
                        val tid = node.pull(peer, tok[1], refs)
                        emit(ev("pull_result").put("kind", tok[1]).put("transferId", tid ?: JSONObject.NULL))
                    }
                }
                "screenshot-request" -> {
                    val peer = firstPeer()
                    if (tok.size < 5 || peer == null) emit(ev("error").put("msg", "screenshot-request <id> <name> <size> <mtime>"))
                    else {
                        val notice = ScreenshotNotice(tok[1], tok[2], tok[3].toLong(), tok[4].toLong())
                        val tid = node.requestScreenshot(peer, notice)
                        emit(ev("pull_result").put("kind", "screenshot").put("transferId", tid ?: JSONObject.NULL))
                    }
                }
                "screenshot-notify" -> {
                    if (tok.size < 5) emit(ev("error").put("msg", "screenshot-notify <id> <name> <size> <mtime>"))
                    else {
                        val notice = ScreenshotNotice(tok[1], tok[2], tok[3].toLong(), tok[4].toLong())
                        emit(ev("screenshot_sent").put("ok", node.notifyScreenshot(notice)))
                    }
                }
                "accept" -> { node.respondToOffer(tok.getOrElse(1) { "" }, true) }
                "reject" -> { node.respondToOffer(tok.getOrElse(1) { "" }, false) }
                "cancel" -> { node.cancelTransfer(tok.getOrElse(1) { "" }) }
                "retry" -> {
                    val rec = node.retryTransfer(tok.getOrElse(1) { "" })
                    emit(ev("queued").put("id", rec?.id ?: JSONObject.NULL).put("retry", true))
                }
                "revoke" -> { node.revokePeer(tok.getOrElse(1) { "" }); emit(ev("revoked").put("deviceId", tok.getOrElse(1) { "" })) }
                "accounts" -> {
                    val peer = firstPeer()
                    val list = if (peer == null) null else node.googleAccounts(peer)
                    emit(ev("accounts").put("accounts", if (list == null) JSONObject.NULL else JSONArray().apply { list.forEach { put(it.toJson()) } }))
                }
                "transfers" -> emit(ev("transfers").put("transfers", JSONArray().apply { node.transfers.forEach { put(transferJson(it)) } }))
                "clips" -> emit(ev("clips").put("clips", JSONArray().apply { node.clipHistory.forEach { put(it.toJson()) } }))
                "clear-clips" -> { node.clearClipboardHistory(); emit(ev("clips_cleared")) }
                "sleep" -> Thread.sleep(tok.getOrNull(1)?.toLongOrNull() ?: 100)
                "quit", "exit" -> { quit.countDown(); break }
                else -> emit(ev("error").put("msg", "unknown command: $cmd"))
            }
        } catch (e: Exception) {
            emit(ev("error").put("msg", e.message ?: e.toString()))
        }
        line = readLine()
    }
    node.stop()
    exitProcess(0)
}
