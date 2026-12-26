package app.swavo.core

import org.json.JSONObject
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream

class Frame(val type: Int, val payload: ByteArray)

/**
 * Length-prefixed frames over a stream. Layout: [u32 length][u8 type][payload].
 * Writes are serialised so several threads can share a link.
 */
class FrameStream(private val inp: InputStream, private val out: OutputStream) {
    private val writeLock = Any()

    @Volatile
    var closed: Boolean = false
        private set

    fun read(): Frame? {
        val header = ByteArray(5)
        if (!readFully(header)) return null
        val len = ((header[0].toInt() and 0xff) shl 24) or
            ((header[1].toInt() and 0xff) shl 16) or
            ((header[2].toInt() and 0xff) shl 8) or
            (header[3].toInt() and 0xff)
        if (len < 0 || len > MAX_FRAME) throw IOException("frame too large: $len")
        val payload = ByteArray(len)
        if (len > 0 && !readFully(payload)) return null
        return Frame(header[4].toInt() and 0xff, payload)
    }

    private fun readFully(buf: ByteArray): Boolean {
        var off = 0
        while (off < buf.size) {
            val n = inp.read(buf, off, buf.size - off)
            if (n < 0) return false
            off += n
        }
        return true
    }

    fun write(type: Int, payload: ByteArray) {
        if (payload.size > MAX_FRAME) throw IOException("payload too large: ${payload.size}")
        synchronized(writeLock) {
            if (closed) throw IOException("stream closed")
            val header = ByteArray(5)
            val len = payload.size
            header[0] = (len ushr 24).toByte()
            header[1] = (len ushr 16).toByte()
            header[2] = (len ushr 8).toByte()
            header[3] = len.toByte()
            header[4] = type.toByte()
            out.write(header)
            if (payload.isNotEmpty()) out.write(payload)
            out.flush()
        }
    }

    fun writeJson(type: Int, obj: JSONObject) = write(type, obj.toString().toByteArray(Charsets.UTF_8))

    fun toJson(frame: Frame): JSONObject = JSONObject(String(frame.payload, Charsets.UTF_8))

    fun close() {
        closed = true
        runCatching { out.close() }
        runCatching { inp.close() }
    }
}
