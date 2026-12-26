package app.swavo.core

import java.io.ByteArrayOutputStream
import java.math.BigInteger
import java.security.KeyFactory
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.PublicKey
import java.security.SecureRandom
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.security.spec.PKCS8EncodedKeySpec
import java.security.spec.X509EncodedKeySpec
import java.text.SimpleDateFormat
import java.util.Base64
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/**
 * All cryptography used by SWAVO. Pure JCA, so the same code runs on the JVM and on Android.
 *
 * Mirror: windows/src/Swavo.Core/Crypto.cs. The wire formats and derived values must match exactly.
 */
object Crypto {
    private val rng = SecureRandom()

    fun b64(bytes: ByteArray): String = Base64.getEncoder().encodeToString(bytes)
    fun unb64(s: String): ByteArray = Base64.getDecoder().decode(s)

    fun hex(bytes: ByteArray): String {
        val sb = StringBuilder(bytes.size * 2)
        for (b in bytes) sb.append(String.format(Locale.US, "%02x", b.toInt() and 0xff))
        return sb.toString()
    }

    fun unhex(s: String): ByteArray {
        require(s.length % 2 == 0) { "bad hex" }
        return ByteArray(s.length / 2) { s.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
    }

    fun random(n: Int): ByteArray = ByteArray(n).also { rng.nextBytes(it) }
    fun randomHex(n: Int): String = hex(random(n))

    fun sha256(data: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(data)
    fun sha256Hex(data: ByteArray): String = hex(sha256(data))

    fun hmac(key: ByteArray, data: ByteArray): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(key, "HmacSHA256"))
        return mac.doFinal(data)
    }

    fun hmacHex(key: ByteArray, data: ByteArray): String = hex(hmac(key, data))

    /** HKDF-SHA256 (RFC 5869). */
    fun hkdf(ikm: ByteArray, salt: ByteArray, info: ByteArray, len: Int = 32): ByteArray {
        val prk = hmac(if (salt.isEmpty()) ByteArray(32) else salt, ikm)
        val out = ByteArrayOutputStream()
        var t = ByteArray(0)
        var counter = 1
        while (out.size() < len) {
            t = hmac(prk, t + info + byteArrayOf(counter.toByte()))
            out.write(t)
            counter++
        }
        return out.toByteArray().copyOf(len)
    }

    fun constEq(a: ByteArray, b: ByteArray): Boolean = MessageDigest.isEqual(a, b)
    fun constEqStr(a: String, b: String): Boolean = constEq(a.toByteArray(Charsets.UTF_8), b.toByteArray(Charsets.UTF_8))

    fun ecKeyPair(): KeyPair {
        val gen = KeyPairGenerator.getInstance("EC")
        gen.initialize(ECGenParameterSpec("secp256r1"), rng)
        return gen.generateKeyPair()
    }

    fun ecdh(privateKey: PrivateKey, publicKey: PublicKey): ByteArray {
        val ka = KeyAgreement.getInstance("ECDH")
        ka.init(privateKey)
        ka.doPhase(publicKey, true)
        return ka.generateSecret()
    }

    fun publicKeyFromSpki(spki: ByteArray): PublicKey =
        KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(spki))

    fun privateKeyFromPkcs8(pkcs8: ByteArray): PrivateKey =
        KeyFactory.getInstance("EC").generatePrivate(PKCS8EncodedKeySpec(pkcs8))

    fun fingerprint(certDer: ByteArray): String = sha256Hex(certDer)

    // ---- Minimal DER / X.509 v1 self-signed certificate builder ----

    private fun derLen(n: Int): ByteArray {
        if (n < 0x80) return byteArrayOf(n.toByte())
        var v = n
        val bytes = ArrayList<Byte>()
        while (v > 0) {
            bytes.add((v and 0xff).toByte())
            v = v ushr 8
        }
        val out = ByteArray(bytes.size + 1)
        out[0] = (0x80 or bytes.size).toByte()
        for (i in bytes.indices) out[i + 1] = bytes[bytes.size - 1 - i]
        return out
    }

    private fun der(tag: Int, content: ByteArray): ByteArray =
        byteArrayOf(tag.toByte()) + derLen(content.size) + content

    private fun cat(parts: List<ByteArray>): ByteArray {
        val out = ByteArrayOutputStream()
        parts.forEach { out.write(it) }
        return out.toByteArray()
    }

    private fun derSeq(vararg parts: ByteArray): ByteArray = der(0x30, cat(parts.toList()))
    private fun derSet(vararg parts: ByteArray): ByteArray = der(0x31, cat(parts.toList()))
    private fun derInt(n: BigInteger): ByteArray = der(0x02, n.toByteArray())
    private fun derUtf8(s: String): ByteArray = der(0x0C, s.toByteArray(Charsets.UTF_8))

    private fun derOid(dotted: String): ByteArray {
        val parts = dotted.split('.').map { it.toLong() }
        val out = ByteArrayOutputStream()
        out.write((parts[0] * 40 + parts[1]).toInt())
        for (p in parts.drop(2)) {
            var v = p
            val stack = ArrayList<Int>()
            stack.add((v and 0x7f).toInt())
            v = v ushr 7
            while (v > 0) {
                stack.add(((v and 0x7f) or 0x80).toInt())
                v = v ushr 7
            }
            for (i in stack.indices.reversed()) out.write(stack[i])
        }
        return der(0x06, out.toByteArray())
    }

    private fun derUtcTime(millis: Long): ByteArray {
        val fmt = SimpleDateFormat("yyMMddHHmmss'Z'", Locale.US)
        fmt.timeZone = TimeZone.getTimeZone("UTC")
        return der(0x17, fmt.format(Date(millis)).toByteArray(Charsets.US_ASCII))
    }

    private val ECDSA_WITH_SHA256 = derSeq(derOid("1.2.840.10045.4.3.2"))

    /** Builds a self-signed X.509 certificate for [keyPair]. The DER is stable and readable by .NET and JCA. */
    fun selfSignedCert(keyPair: KeyPair, cn: String): ByteArray {
        val name = derSeq(derSet(derSeq(derOid("2.5.4.3"), derUtf8(cn))))
        val now = System.currentTimeMillis()
        val validity = derSeq(derUtcTime(now - 86_400_000L), derUtcTime(now + 20L * 365 * 86_400_000L))
        val tbs = derSeq(
            der(0xA0, derInt(BigInteger.valueOf(2))), // [0] EXPLICIT version v3
            derInt(BigInteger(1, random(15))),
            ECDSA_WITH_SHA256,
            name,
            validity,
            name,
            keyPair.public.encoded,
        )
        val sig = Signature.getInstance("SHA256withECDSA").run {
            initSign(keyPair.private)
            update(tbs)
            sign()
        }
        return derSeq(tbs, ECDSA_WITH_SHA256, der(0x03, byteArrayOf(0) + sig))
    }
}

class Identity(
    val deviceId: String,
    val name: String,
    val platform: String,
    val privateKey: PrivateKey,
    val certDer: ByteArray,
) {
    val fingerprint: String = Crypto.fingerprint(certDer)
    fun deviceInfo() = DeviceInfo(deviceId, name, platform)
}
