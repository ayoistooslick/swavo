package app.swavo.core

import org.json.JSONArray
import org.json.JSONObject
import java.io.File

const val PROTO_VERSION = 1
const val DISCOVERY_PORT = 47821
const val LISTEN_PORT = 47822
const val CHUNK_SIZE = 128 * 1024
const val MAX_FRAME = 16 * 1024 * 1024
const val DISCOVERY_MAGIC = "swavo-discovery"
const val VERSION_NAME = "2.1.0"

/** Message types on the SWAVO link protocol. Never reuse a number. */
object Msg {
    const val HELLO = 0x01
    const val AUTH_CHALLENGE = 0x02
    const val AUTH_PROOF = 0x03
    const val AUTH_OK = 0x04
    const val AUTH_FAIL = 0x05
    const val PING = 0x06
    const val PONG = 0x07

    const val OFFER = 0x10
    const val ACCEPT = 0x11
    const val REJECT = 0x12
    const val CHUNK = 0x13
    const val ITEM_DONE = 0x14
    const val ITEM_RESULT = 0x15
    const val TRANSFER_DONE = 0x16
    const val CANCEL = 0x17

    const val GALLERY_LIST = 0x1A
    const val GALLERY_PAGE = 0x1B
    const val THUMB_REQ = 0x1C
    const val THUMB = 0x1D
    const val THUMB_FAIL = 0x1E

    const val CLIP_PUSH = 0x20
    const val CLIP_ACK = 0x21
    const val SCREEN_NOTIFY = 0x24

    const val MOVE_CATS_REQ = 0x40
    const val MOVE_CATS = 0x41
    const val MOVE_ITEMS_REQ = 0x42
    const val MOVE_ITEMS = 0x43
    const val PULL_REQ = 0x44
    const val PULL_FAIL = 0x45
    const val PULL_OK = 0x46

    const val ACCOUNTS_REQ = 0x60
    const val ACCOUNTS = 0x61
}

fun JSONObject.str(key: String, def: String = ""): String {
    if (!has(key) || isNull(key)) return def
    return optString(key, def)
}

fun JSONObject.lng(key: String, def: Long = 0L): Long {
    if (!has(key) || isNull(key)) return def
    return optLong(key, def)
}

fun JSONObject.intg(key: String, def: Int = 0): Int {
    if (!has(key) || isNull(key)) return def
    return optInt(key, def)
}

fun JSONObject.bool(key: String, def: Boolean = false): Boolean {
    if (!has(key) || isNull(key)) return def
    return optBoolean(key, def)
}

fun JSONObject.obj(key: String): JSONObject? {
    if (!has(key) || isNull(key)) return null
    return optJSONObject(key)
}

fun JSONObject.arr(key: String): JSONArray {
    if (!has(key) || isNull(key)) return JSONArray()
    return optJSONArray(key) ?: JSONArray()
}

fun JSONArray.objects(): List<JSONObject> = (0 until length()).mapNotNull { optJSONObject(it) }

data class DeviceInfo(val deviceId: String, val name: String, val platform: String) {
    fun toJson(): JSONObject = JSONObject()
        .put("deviceId", deviceId)
        .put("name", name)
        .put("platform", platform)

    companion object {
        fun from(o: JSONObject) = DeviceInfo(o.str("deviceId"), o.str("name"), o.str("platform"))
    }
}

data class PeerRecord(
    val deviceId: String,
    var name: String,
    var platform: String,
    var fingerprint: String,
    var linkKey: String,
    var pairedAt: Long,
    var lastAddress: String? = null,
    var lastPort: Int = LISTEN_PORT,
    var lastSeen: Long = 0L,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("deviceId", deviceId)
        .put("name", name)
        .put("platform", platform)
        .put("fingerprint", fingerprint)
        .put("linkKey", linkKey)
        .put("pairedAt", pairedAt)
        .put("lastAddress", lastAddress ?: "")
        .put("lastPort", lastPort)
        .put("lastSeen", lastSeen)

    fun deviceInfo() = DeviceInfo(deviceId, name, platform)

    companion object {
        fun from(o: JSONObject) = PeerRecord(
            deviceId = o.str("deviceId"),
            name = o.str("name"),
            platform = o.str("platform"),
            fingerprint = o.str("fingerprint"),
            linkKey = o.str("linkKey"),
            pairedAt = o.lng("pairedAt"),
            lastAddress = o.str("lastAddress").ifEmpty { null },
            lastPort = o.intg("lastPort", LISTEN_PORT),
            lastSeen = o.lng("lastSeen"),
        )
    }
}

/** A nearby device seen through discovery. */
data class NearbyDevice(
    val device: DeviceInfo,
    val address: String,
    val port: Int,
    val pairingSession: String? = null,
    val paired: Boolean = false,
    val seenAt: Long = System.currentTimeMillis(),
)

data class PairingSession(
    val sessionId: String,
    val code: String,
    val createdAt: Long = System.currentTimeMillis(),
    val expiresAt: Long = System.currentTimeMillis() + 120_000L,
) {
    fun expired(now: Long = System.currentTimeMillis()) = now > expiresAt
}

data class Settings(
    var deviceName: String = "SWAVO device",
    var destDir: String = "",
    var clipboardEnabled: Boolean = false,
    var clipboardHistoryEnabled: Boolean = true,
    var autoAcceptFiles: Boolean = false,
    var screenshotAutoAccept: Boolean = false,
    var screenshotDir: String = "",
    var discoveryPort: Int = DISCOVERY_PORT,
    var listenPort: Int = LISTEN_PORT,
    var shareGoogleAccounts: Boolean = false,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("deviceName", deviceName)
        .put("destDir", destDir)
        .put("clipboardEnabled", clipboardEnabled)
        .put("clipboardHistoryEnabled", clipboardHistoryEnabled)
        .put("autoAcceptFiles", autoAcceptFiles)
        .put("screenshotAutoAccept", screenshotAutoAccept)
        .put("screenshotDir", screenshotDir)
        .put("discoveryPort", discoveryPort)
        .put("listenPort", listenPort)
        .put("shareGoogleAccounts", shareGoogleAccounts)

    fun copyFrom(o: JSONObject) {
        deviceName = o.str("deviceName", deviceName)
        destDir = o.str("destDir", destDir)
        clipboardEnabled = o.bool("clipboardEnabled", clipboardEnabled)
        clipboardHistoryEnabled = o.bool("clipboardHistoryEnabled", clipboardHistoryEnabled)
        autoAcceptFiles = o.bool("autoAcceptFiles", autoAcceptFiles)
        screenshotAutoAccept = o.bool("screenshotAutoAccept", screenshotAutoAccept)
        screenshotDir = o.str("screenshotDir", screenshotDir)
        discoveryPort = o.intg("discoveryPort", discoveryPort)
        listenPort = o.intg("listenPort", listenPort)
        shareGoogleAccounts = o.bool("shareGoogleAccounts", shareGoogleAccounts)
    }

    fun deepCopy(): Settings = Settings(
        deviceName, destDir, clipboardEnabled, clipboardHistoryEnabled, autoAcceptFiles,
        screenshotAutoAccept, screenshotDir, discoveryPort, listenPort, shareGoogleAccounts,
    )
}

object TransferStatus {
    const val QUEUED = "queued"
    const val ACTIVE = "active"
    const val PAUSED = "paused"
    const val DONE = "done"
    const val PARTIAL = "partial"
    const val FAILED = "failed"
    const val CANCELLED = "cancelled"
    const val SKIPPED = "skipped"
}

object ItemStatus {
    const val PENDING = "pending"
    const val ACTIVE = "active"
    const val DONE = "done"
    const val FAILED = "failed"
    const val SKIPPED = "skipped"
    const val CANCELLED = "cancelled"
}

data class TransferItemState(
    val index: Int,
    var name: String,
    var relPath: String,
    var size: Long,
    var mtime: Long,
    var status: String = ItemStatus.PENDING,
    var bytes: Long = 0L,
    var sha256: String = "",
    var error: String = "",
    var path: String = "",
    /** Local source reference (path or content URI). Never sent to the peer. */
    var src: String = "",
) {
    fun toJson(): JSONObject = JSONObject()
        .put("i", index).put("name", name).put("rel", relPath).put("size", size).put("mtime", mtime)
        .put("status", status).put("bytes", bytes).put("sha256", sha256).put("error", error).put("path", path)
        .put("src", src)

    companion object {
        fun from(o: JSONObject) = TransferItemState(
            o.intg("i"), o.str("name"), o.str("rel"), o.lng("size"), o.lng("mtime"),
            o.str("status", ItemStatus.PENDING), o.lng("bytes"), o.str("sha256"), o.str("error"), o.str("path"), o.str("src"),
        )
    }
}

data class TransferRecord(
    val id: String,
    var peerId: String,
    var peerName: String,
    var direction: String, // "out" | "in"
    var kind: String, // "file" | "move" | "share" | "screenshot" | "gallery" | "incoming"
    var createdAt: Long,
    var status: String = TransferStatus.QUEUED,
    var error: String = "",
    var items: MutableList<TransferItemState> = mutableListOf(),
) {
    val totalBytes: Long get() = items.sumOf { it.size }
    val transferredBytes: Long get() = items.sumOf { if (it.status == ItemStatus.DONE) it.size else it.bytes }
    val doneCount: Int get() = items.count { it.status == ItemStatus.DONE || it.status == ItemStatus.SKIPPED }
    val failedCount: Int get() = items.count { it.status == ItemStatus.FAILED }

    fun toJson(): JSONObject = JSONObject()
        .put("id", id).put("peerId", peerId).put("peerName", peerName).put("direction", direction)
        .put("kind", kind).put("createdAt", createdAt).put("status", status).put("error", error)
        .put("items", JSONArray().apply { items.forEach { put(it.toJson()) } })

    companion object {
        fun from(o: JSONObject): TransferRecord = TransferRecord(
            o.str("id"), o.str("peerId"), o.str("peerName"), o.str("direction"), o.str("kind"), o.lng("createdAt"),
            o.str("status", TransferStatus.QUEUED), o.str("error"),
            o.arr("items").objects().map { TransferItemState.from(it) }.toMutableList(),
        )
    }
}

data class ClipEntry(
    val id: String,
    val text: String,
    val ts: Long,
    val from: String, // "local" | peer device name
    val direction: String, // "in" | "out"
) {
    fun toJson(): JSONObject = JSONObject().put("id", id).put("text", text).put("ts", ts).put("from", from).put("direction", direction)
    companion object {
        fun from(o: JSONObject) = ClipEntry(o.str("id"), o.str("text"), o.lng("ts"), o.str("from"), o.str("direction"))
    }
}

data class GalleryItem(
    val id: String,
    val name: String,
    val kind: String, // "photo" | "video"
    val size: Long,
    val mtime: Long,
    val width: Int = 0,
    val height: Int = 0,
    val durationMs: Long = 0L,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("id", id).put("name", name).put("kind", kind).put("size", size).put("mtime", mtime)
        .put("width", width).put("height", height).put("durationMs", durationMs)

    companion object {
        fun from(o: JSONObject) = GalleryItem(
            o.str("id"), o.str("name"), o.str("kind"), o.lng("size"), o.lng("mtime"),
            o.intg("width"), o.intg("height"), o.lng("durationMs"),
        )
    }
}

data class GalleryPage(val total: Int, val items: List<GalleryItem>) {
    fun toJson(): JSONObject = JSONObject().put("total", total)
        .put("items", JSONArray().apply { items.forEach { put(it.toJson()) } })

    companion object {
        fun from(o: JSONObject) = GalleryPage(o.intg("total"), o.arr("items").objects().map { GalleryItem.from(it) })
    }
}

data class MoveCategory(val id: String, val title: String, val count: Int, val bytes: Long) {
    fun toJson(): JSONObject = JSONObject().put("id", id).put("title", title).put("count", count).put("bytes", bytes)
    companion object {
        fun from(o: JSONObject) = MoveCategory(o.str("id"), o.str("title"), o.intg("count"), o.lng("bytes"))
    }
}

data class MoveItem(
    val id: String,
    val name: String,
    val relPath: String,
    val size: Long,
    val mtime: Long,
) {
    fun toJson(): JSONObject = JSONObject().put("id", id).put("name", name).put("rel", relPath).put("size", size).put("mtime", mtime)
    companion object {
        fun from(o: JSONObject) = MoveItem(o.str("id"), o.str("name"), o.str("rel"), o.lng("size"), o.lng("mtime"))
    }
}

data class MoveItemsPage(val total: Int, val items: List<MoveItem>) {
    fun toJson(): JSONObject = JSONObject().put("total", total)
        .put("items", JSONArray().apply { items.forEach { put(it.toJson()) } })
    companion object {
        fun from(o: JSONObject) = MoveItemsPage(o.intg("total"), o.arr("items").objects().map { MoveItem.from(it) })
    }
}

data class MoveRef(val category: String, val id: String) {
    fun toJson(): JSONObject = JSONObject().put("cat", category).put("id", id)
    companion object {
        fun from(o: JSONObject) = MoveRef(o.str("cat"), o.str("id"))
    }
}

data class GoogleAccount(val email: String, val displayName: String = "") {
    fun toJson(): JSONObject = JSONObject().put("email", email).put("name", displayName)
    companion object {
        fun from(o: JSONObject) = GoogleAccount(o.str("email"), o.str("name"))
    }
}

data class ScreenshotNotice(val id: String, val name: String, val size: Long, val mtime: Long) {
    fun toJson(): JSONObject = JSONObject().put("id", id).put("name", name).put("size", size).put("mtime", mtime)
    companion object {
        fun from(o: JSONObject) = ScreenshotNotice(o.str("id"), o.str("name"), o.lng("size"), o.lng("mtime"))
    }
}

/** Normalises a relative path from a peer and makes it safe to write on Windows and Android. */
object Paths {
    private val illegal = Regex("[<>:\"|?*\\x00-\\x1f]")
    private val reserved = setOf("CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9")

    fun safeSegment(raw: String): String {
        var s = raw.replace(illegal, "_").trim().trimEnd('.', ' ')
        if (s.isEmpty()) s = "file"
        if (s.substringBefore('.').uppercase() in reserved) s = "_$s"
        if (s.length > 180) {
            val extPos = s.lastIndexOf('.')
            s = if (extPos > 0) s.substring(0, 180 - (s.length - extPos)) + s.substring(extPos) else s.substring(0, 180)
        }
        return s
    }

    /** Returns a clean relative path with '/' separators, or null if the path is unusable. */
    fun safeRel(raw: String): String? {
        val parts = raw.replace('\\', '/').split('/').filter { it.isNotBlank() && it != "." }
        if (parts.isEmpty()) return null
        val clean = ArrayList<String>()
        for (p in parts) {
            if (p == "..") return null
            if (Regex("^[A-Za-z]:").containsMatchIn(p)) return null
            clean.add(safeSegment(p))
        }
        return clean.joinToString("/")
    }

    /** Picks a free filename if [target] exists. Used when content differs from what's already there. */
    fun uniqueTarget(dir: File, name: String): File {
        var f = File(dir, name)
        if (!f.exists()) return f
        val dot = name.lastIndexOf('.')
        val base = if (dot > 0) name.substring(0, dot) else name
        val ext = if (dot > 0) name.substring(dot) else ""
        var n = 2
        while (true) {
            f = File(dir, "$base ($n)$ext")
            if (!f.exists()) return f
            n++
        }
    }
}

/** Filters clipboard text that should never leave the device on its own. */
object ClipboardFilter {
    private val otp = Regex("^\\d{4,8}$")
    private val codeWithLabel = Regex("(?i)^(code|otp|pin|password|passcode)\\s*[:=]?\\s*\\d{4,10}$")
    private val secretWords = listOf(
        "password", "passwd", "passphrase", "one-time code", "one time code", "verification code",
        "recovery code", "backup code", "seed phrase", "private key", "cvv", "security code", "2fa code",
    )

    fun looksSensitive(text: String): Boolean {
        val t = text.trim()
        if (t.isEmpty()) return false
        if (otp.matches(t)) return true
        if (codeWithLabel.matches(t)) return true
        if (t.length <= 400) {
            val lower = t.lowercase()
            if (secretWords.any { lower.contains(it) }) return true
        }
        return false
    }
}
