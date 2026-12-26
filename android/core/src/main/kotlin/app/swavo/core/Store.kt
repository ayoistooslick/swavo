package app.swavo.core

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

data class ManifestEntry(val sha256: String, val rel: String, val size: Long, val mtime: Long, val at: Long) {
    fun toJson() = JSONObject().put("sha256", sha256).put("rel", rel).put("size", size).put("mtime", mtime).put("at", at)
    companion object {
        fun from(o: JSONObject) = ManifestEntry(o.str("sha256"), o.str("rel"), o.lng("size"), o.lng("mtime"), o.lng("at"))
    }
}

/** Local persistent state. Nothing here leaves the device except through an authenticated link. */
class StateStore(val dir: File) {
    private val lock = Any()

    init {
        if (!dir.exists()) dir.mkdirs()
    }

    private fun readJson(name: String): JSONObject? {
        return try {
            val f = File(dir, name)
            if (f.exists()) JSONObject(f.readText(Charsets.UTF_8)) else null
        } catch (_: Exception) {
            null
        }
    }

    private fun writeJson(name: String, obj: JSONObject) {
        synchronized(lock) {
            val text = obj.toString()
            val dst = File(dir, name)
            val tmp = File(dir, "$name.tmp")
            tmp.writeText(text, Charsets.UTF_8)
            if (dst.exists()) dst.delete()
            if (!tmp.renameTo(dst)) {
                dst.writeText(text, Charsets.UTF_8)
                tmp.delete()
            }
        }
    }

    fun loadIdentity(defaultName: String, platform: String): Identity {
        val o = readJson("identity.json")
        if (o != null) {
            try {
                val priv = Crypto.privateKeyFromPkcs8(Crypto.unb64(o.str("privateKey")))
                val cert = Crypto.unb64(o.str("cert"))
                return Identity(o.str("deviceId"), defaultName, platform, priv, cert)
            } catch (_: Exception) {
                // fall through and make a new identity
            }
        }
        val kp = Crypto.ecKeyPair()
        val cert = Crypto.selfSignedCert(kp, "SWAVO $platform device")
        val id = Identity(UUID.randomUUID().toString(), defaultName, platform, kp.private, cert)
        saveIdentity(id)
        return id
    }

    fun saveIdentity(id: Identity) {
        val o = JSONObject()
            .put("deviceId", id.deviceId)
            .put("platform", id.platform)
            .put("privateKey", Crypto.b64(id.privateKey.encoded))
            .put("cert", Crypto.b64(id.certDer))
        writeJson("identity.json", o)
    }

    fun loadSettings(): Settings {
        val s = Settings()
        readJson("settings.json")?.let { s.copyFrom(it) }
        return s
    }

    fun saveSettings(s: Settings) = writeJson("settings.json", s.toJson())

    fun loadPeers(): MutableList<PeerRecord> {
        val arr = readJson("peers.json")?.arr("peers") ?: JSONArray()
        return arr.objects().map { PeerRecord.from(it) }.toMutableList()
    }

    fun savePeers(peers: List<PeerRecord>) {
        writeJson("peers.json", JSONObject().put("peers", JSONArray().apply { peers.forEach { put(it.toJson()) } }))
    }

    fun loadTransfers(): MutableList<TransferRecord> {
        val arr = readJson("transfers.json")?.arr("transfers") ?: JSONArray()
        return arr.objects().map { TransferRecord.from(it) }.toMutableList()
    }

    fun saveTransfers(transfers: List<TransferRecord>) {
        writeJson("transfers.json", JSONObject().put("transfers", JSONArray().apply { transfers.forEach { put(it.toJson()) } }))
    }

    fun loadClipboardHistory(): MutableList<ClipEntry> {
        val arr = readJson("clipboard.json")?.arr("clips") ?: JSONArray()
        return arr.objects().map { ClipEntry.from(it) }.toMutableList()
    }

    fun saveClipboardHistory(clips: List<ClipEntry>) {
        writeJson("clipboard.json", JSONObject().put("clips", JSONArray().apply { clips.forEach { put(it.toJson()) } }))
    }

    fun loadManifest(): MutableList<ManifestEntry> {
        val arr = readJson("manifest.json")?.arr("entries") ?: JSONArray()
        return arr.objects().map { ManifestEntry.from(it) }.toMutableList()
    }

    fun saveManifest(entries: List<ManifestEntry>) {
        writeJson("manifest.json", JSONObject().put("entries", JSONArray().apply { entries.forEach { put(it.toJson()) } }))
    }
}
