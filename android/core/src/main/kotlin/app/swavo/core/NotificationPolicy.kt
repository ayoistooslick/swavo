package app.swavo.core

import org.json.JSONObject
import java.io.File
import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder
import kotlin.math.roundToInt

/**
 * Notification policy for Android, following the same rules as the C# and Swift copies
 * (docs/notifications.md): privacy-safe text, grouping, priorities, actions, dedupe windows and
 * progress coalescing. No Android imports, so it is covered by plain JVM unit tests.
 */
enum class NotificationKind {
    DEVICE_DISCOVERED,
    DEVICE_CONNECTED,
    DEVICE_DISCONNECTED,
    PAIRING_REQUEST,
    TRANSFER_STARTED,
    TRANSFER_PROGRESS,
    TRANSFER_COMPLETED,
    TRANSFER_FAILED,
    CLIPBOARD_SYNCED,
    CONNECTION_ERROR,
}

enum class NotificationPriority { LOW, DEFAULT, HIGH }

data class NotificationAction(val id: String, val title: String)

class NotificationPrefs {
    var devices: Boolean = true
    var pairingRequests: Boolean = true
    var transfers: Boolean = true
    var transferProgress: Boolean = false
    var clipboard: Boolean = true
    var errors: Boolean = true
    var showDetails: Boolean = true
    var sound: Boolean = true

    fun allows(kind: NotificationKind): Boolean = when (kind) {
        NotificationKind.DEVICE_DISCOVERED -> devices
        NotificationKind.DEVICE_CONNECTED -> devices
        NotificationKind.DEVICE_DISCONNECTED -> devices
        NotificationKind.PAIRING_REQUEST -> pairingRequests
        NotificationKind.TRANSFER_STARTED -> transfers
        NotificationKind.TRANSFER_PROGRESS -> transfers && transferProgress
        NotificationKind.TRANSFER_COMPLETED -> transfers
        NotificationKind.TRANSFER_FAILED -> transfers || errors
        NotificationKind.CLIPBOARD_SYNCED -> clipboard
        NotificationKind.CONNECTION_ERROR -> errors
    }

    fun toJson(): JSONObject = JSONObject()
        .put("devices", devices)
        .put("pairingRequests", pairingRequests)
        .put("transfers", transfers)
        .put("transferProgress", transferProgress)
        .put("clipboard", clipboard)
        .put("errors", errors)
        .put("showDetails", showDetails)
        .put("sound", sound)

    fun copy(): NotificationPrefs = from(toJson())

    fun save(file: File) {
        try {
            file.parentFile?.mkdirs()
            file.writeText(toJson().toString(2))
        } catch (_: Exception) {
        }
    }

    companion object {
        fun from(o: JSONObject): NotificationPrefs {
            val p = NotificationPrefs()
            p.devices = o.optBoolean("devices", p.devices)
            p.pairingRequests = o.optBoolean("pairingRequests", p.pairingRequests)
            p.transfers = o.optBoolean("transfers", p.transfers)
            p.transferProgress = o.optBoolean("transferProgress", p.transferProgress)
            p.clipboard = o.optBoolean("clipboard", p.clipboard)
            p.errors = o.optBoolean("errors", p.errors)
            p.showDetails = o.optBoolean("showDetails", p.showDetails)
            p.sound = o.optBoolean("sound", p.sound)
            return p
        }

        fun load(json: String?): NotificationPrefs = try {
            if (json.isNullOrBlank()) NotificationPrefs() else from(JSONObject(json))
        } catch (_: Exception) {
            NotificationPrefs()
        }

        fun load(file: File): NotificationPrefs = try {
            if (file.isFile) load(file.readText()) else NotificationPrefs()
        } catch (_: Exception) {
            NotificationPrefs()
        }
    }
}

/** Facts supplied by the app for one notification. Never put clipboard text or file names here. */
data class NotificationInput(
    val kind: NotificationKind,
    val subjectId: String = "",
    val peerName: String = "A device",
    val itemCount: Int = 1,
    val bytes: Long = 0,
    val progress: Double = -1.0,
    val errorReason: String = "",
    val direction: String = "in",
    val transferKind: String = "file",
)

data class SwavoNotification(
    val key: String,
    val group: String,
    val threadId: String,
    val kind: NotificationKind,
    val priority: NotificationPriority,
    val title: String,
    val body: String,
    val actions: List<NotificationAction> = emptyList(),
    val deepLink: String = "devices",
    val createdAt: Long = 0,
    val dedupeMs: Int = NotificationPolicy.DEFAULT_DEDUPE_MS,
    val silent: Boolean = false,
    val isProgress: Boolean = false,
    val progress: Double = 0.0,
)

object NotificationPolicy {
    const val DEFAULT_DEDUPE_MS = 30_000
    const val PROGRESS_INTERVAL_MS = 3_000

    fun build(input: NotificationInput, prefs: NotificationPrefs, nowMs: Long): SwavoNotification? {
        if (!prefs.allows(input.kind)) return null
        val peer = clean(input.peerName).ifEmpty { "A device" }
        val subj = subject(input.subjectId)
        val open = listOf(NotificationAction("open", "Open"))
        return when (input.kind) {
            NotificationKind.DEVICE_DISCOVERED -> SwavoNotification(
                key = "device-$subj-nearby", group = "devices", threadId = "devices", kind = input.kind,
                priority = NotificationPriority.LOW, title = "Device nearby",
                body = "$peer is on your Wi-Fi. Open SWAVO to pair.", actions = open, deepLink = "devices",
                createdAt = nowMs, dedupeMs = 60_000, silent = true,
            )
            NotificationKind.DEVICE_CONNECTED -> SwavoNotification(
                key = "device-$subj-connected", group = "devices", threadId = "devices", kind = input.kind,
                priority = NotificationPriority.LOW, title = "$peer connected",
                body = "Ready to send files and share clipboard.", actions = open, deepLink = "devices",
                createdAt = nowMs, dedupeMs = 5_000, silent = true,
            )
            NotificationKind.DEVICE_DISCONNECTED -> SwavoNotification(
                key = "device-$subj-disconnected", group = "devices", threadId = "devices", kind = input.kind,
                priority = NotificationPriority.LOW, title = "$peer disconnected",
                body = "SWAVO reconnects when the device is back on your Wi-Fi.", actions = open, deepLink = "devices",
                createdAt = nowMs, dedupeMs = 10_000, silent = true,
            )
            NotificationKind.PAIRING_REQUEST -> SwavoNotification(
                key = "pair-$subj-request", group = "pairing", threadId = "pairing", kind = input.kind,
                priority = NotificationPriority.HIGH, title = "Pairing request",
                body = "$peer wants to pair. Show your code or open SWAVO to answer.",
                actions = listOf(NotificationAction("open", "Show code")), deepLink = "pairing",
                createdAt = nowMs, dedupeMs = 15_000,
            )
            NotificationKind.TRANSFER_STARTED -> {
                if (input.direction == "in") {
                    val what = if (prefs.showDetails) describe(input) else "Files"
                    SwavoNotification(
                        key = "transfer-$subj-offer", group = "transfers", threadId = "transfers", kind = input.kind,
                        priority = NotificationPriority.HIGH, title = "Incoming files",
                        body = "$peer wants to send $what.",
                        actions = listOf(NotificationAction("accept", "Take it"), NotificationAction("decline", "No thanks")),
                        deepLink = "transfers", createdAt = nowMs, dedupeMs = 5_000,
                    )
                } else {
                    SwavoNotification(
                        key = "transfer-$subj-start", group = "transfers", threadId = "transfers", kind = input.kind,
                        priority = NotificationPriority.LOW, title = "Sending to $peer",
                        body = if (prefs.showDetails) "Sending ${describe(input)}." else "Transfer started.",
                        actions = open, deepLink = "transfers", createdAt = nowMs, dedupeMs = 2_000, silent = true,
                    )
                }
            }
            NotificationKind.TRANSFER_PROGRESS -> {
                val pct = (input.progress.coerceIn(0.0, 1.0) * 100).roundToInt()
                SwavoNotification(
                    key = "transfer-$subj-progress", group = "transfers", threadId = "transfers", kind = input.kind,
                    priority = NotificationPriority.LOW,
                    title = if (input.direction == "out") "Sending to $peer" else "Receiving from $peer",
                    body = if (prefs.showDetails) "$pct% · ${describe(input)}" else "$pct%",
                    actions = open, deepLink = "transfers", createdAt = nowMs, dedupeMs = PROGRESS_INTERVAL_MS,
                    silent = true, isProgress = true, progress = input.progress.coerceIn(0.0, 1.0),
                )
            }
            NotificationKind.TRANSFER_COMPLETED -> {
                val done = if (prefs.showDetails) describe(input) else "Items"
                val where = when (input.transferKind) {
                    "screenshot" -> "Saved to your screenshots folder."
                    "move" -> "Arrived in SWAVO MOVE."
                    "gallery" -> "Arrived in Gallery."
                    else -> "Saved to your received folder."
                }
                SwavoNotification(
                    key = "transfer-$subj-done", group = "transfers", threadId = "transfers", kind = input.kind,
                    priority = NotificationPriority.DEFAULT,
                    title = if (input.direction == "out") "Sent to $peer" else "Transfer complete",
                    body = if (input.direction == "out") "$done arrived with $peer." else "$done from $peer. $where",
                    actions = listOf(NotificationAction("open", if (input.direction == "out") "Open" else "Show files")),
                    deepLink = "transfers", createdAt = nowMs, dedupeMs = 1_500,
                )
            }
            NotificationKind.TRANSFER_FAILED -> {
                val reason = clean(input.errorReason).ifEmpty { "The transfer did not finish." }
                SwavoNotification(
                    key = "transfer-$subj-failed", group = "transfers", threadId = "transfers", kind = input.kind,
                    priority = NotificationPriority.HIGH, title = "Transfer failed",
                    body = if (input.direction == "out") "To $peer: $reason Open SWAVO to retry." else "From $peer: $reason Open SWAVO to retry.",
                    actions = listOf(NotificationAction("retry", "Open")), deepLink = "transfers",
                    createdAt = nowMs, dedupeMs = 3_000,
                )
            }
            NotificationKind.CLIPBOARD_SYNCED -> SwavoNotification(
                key = "clip-$subj-clip", group = "clipboard", threadId = "clipboard", kind = input.kind,
                priority = NotificationPriority.LOW, title = "Clipboard synced",
                // Clipboard text is never placed in a system notification. See docs/notifications.md.
                body = "Text from $peer is on your clipboard.", actions = open, deepLink = "clipboard",
                createdAt = nowMs, dedupeMs = 2_000, silent = true,
            )
            NotificationKind.CONNECTION_ERROR -> SwavoNotification(
                key = "error-$subj-conn", group = "errors", threadId = "errors", kind = input.kind,
                priority = NotificationPriority.HIGH, title = "Connection problem",
                body = "$peer: ${clean(input.errorReason).ifEmpty { "Could not connect. SWAVO will try again." }}",
                actions = open, deepLink = "devices", createdAt = nowMs, dedupeMs = 10_000,
            )
        }
    }

    private fun subject(id: String?): String {
        val s = (id ?: "").trim()
        if (s.isEmpty()) return "x"
        return s.map { c -> if (c.isLetterOrDigit() || c == '-' || c == '_') c else '_' }.joinToString("").take(64)
    }

    /** Removes control characters and shortens. Names are peer names only, never file names. */
    fun clean(value: String?): String {
        val sb = StringBuilder()
        for (ch in (value ?: "")) {
            if (ch == '\n' || ch == '\t') sb.append(' ') else if (!ch.isISOControl()) sb.append(ch)
            if (sb.length >= 80) break
        }
        return sb.toString().trim()
    }

    private fun describe(input: NotificationInput): String {
        val n = input.itemCount.coerceAtLeast(1)
        val items = if (n == 1) "1 item" else "$n items"
        val what = when (input.transferKind) {
            "screenshot" -> "1 screenshot"
            "move" -> if (n == 1) "1 item to bring over" else "$n items to bring over"
            "gallery" -> if (n == 1) "1 photo" else "$n photos"
            else -> items
        }
        return if (input.bytes > 0) "$what (${fmtBytes(input.bytes)})" else what
    }

    fun fmtBytes(n: Long): String = when {
        n >= 1_000_000_000L -> String.format("%.1f GB", n / 1_000_000_000.0)
        n >= 1_000_000L -> String.format("%.1f MB", n / 1_000_000.0)
        n >= 1_000L -> String.format("%.0f KB", n / 1_000.0)
        else -> "$n B"
    }
}

/**
 * A manual pairing link: host, port, session and one-time code carried out of band (for example
 * by copy-paste or a QR code) when UDP discovery cannot cross a container boundary.
 */
data class PairingLink(val host: String, val port: Int, val sessionId: String, val code: String) {
    fun toUri(): String {
        val h = if (host.contains(':') && !host.startsWith("[")) "[$host]" else host
        return "swavo://pair?h=${enc(h)}&p=$port&s=${enc(sessionId)}&c=$code"
    }

    companion object {
        private fun enc(s: String) = URLEncoder.encode(s, "UTF-8").replace("+", "%20")

        fun parse(text: String?): PairingLink? {
            val raw = (text ?: "").trim()
            if (raw.isEmpty()) return null
            val uri = try { URI(raw) } catch (_: Exception) { return null }
            if (!uri.scheme.equals("swavo", ignoreCase = true)) return null
            if (!uri.host.equals("pair", ignoreCase = true)) return null
            val q = mutableMapOf<String, String>()
            for (part in (uri.rawQuery ?: "").split("&")) {
                val i = part.indexOf('=')
                if (i <= 0) continue
                try {
                    q[URLDecoder.decode(part.substring(0, i), "UTF-8").lowercase()] = URLDecoder.decode(part.substring(i + 1), "UTF-8")
                } catch (_: Exception) {
                }
            }
            return create(q["h"] ?: "", q["p"] ?: "", q["s"] ?: "", q["c"] ?: "")
        }

        fun create(host: String?, port: String?, sessionId: String?, code: String?): PairingLink? {
            val h = (host ?: "").trim().trim('[', ']')
            if (h.isEmpty() || h.length > 255 || h.any { it.isWhitespace() }) return null
            val p = (port ?: "").trim().toIntOrNull() ?: return null
            if (p !in 1..65535) return null
            val s = (sessionId ?: "").trim()
            if (s.length < 8 || s.length > 128 || s.any { it.isWhitespace() }) return null
            val c = (code ?: "").filter { it.isDigit() }
            if (c.length != 6) return null
            return PairingLink(h, p, s, c)
        }
    }
}
