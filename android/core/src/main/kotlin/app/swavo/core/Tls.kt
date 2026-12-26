package app.swavo.core

import java.io.ByteArrayInputStream
import java.io.InputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.security.KeyStore
import java.security.SecureRandom
import java.security.cert.X509Certificate
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.TrustManager
import javax.net.ssl.X509TrustManager

class TlsConn(
    val socket: SSLSocket,
    val input: InputStream,
    val output: OutputStream,
    val remoteCertDer: ByteArray,
    val remoteFingerprint: String,
    val frames: FrameStream,
) {
    fun close() {
        frames.close()
        runCatching { socket.close() }
    }
}

/**
 * Mutual TLS with self-signed device certificates. Both sides present their certificate; the
 * certificate fingerprints are pinned and verified by the SWAVO handshake and the paired record.
 */
object Tls {
    private fun trustAll(): Array<TrustManager> = arrayOf(object : X509TrustManager {
        override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {}
        override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {}
        override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
    })

    fun context(identity: Identity): SSLContext {
        val ks = KeyStore.getInstance("PKCS12")
        ks.load(null, null)
        val cert = java.security.cert.CertificateFactory.getInstance("X.509")
            .generateCertificate(ByteArrayInputStream(identity.certDer))
        ks.setKeyEntry("swavo", identity.privateKey, charArrayOf(), arrayOf(cert))
        val kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm())
        kmf.init(ks, charArrayOf())
        return SSLContext.getInstance("TLS").apply {
            init(kmf.keyManagers, trustAll(), SecureRandom())
        }
    }

    fun serverContext(identity: Identity): SSLContext = context(identity)

    private fun wrap(ssl: SSLSocket, handshakeTimeoutMs: Int): TlsConn {
        ssl.soTimeout = handshakeTimeoutMs
        ssl.startHandshake()
        ssl.soTimeout = 0
        val der = (ssl.session.peerCertificates[0] as X509Certificate).encoded
        return TlsConn(ssl, ssl.inputStream, ssl.outputStream, der, Crypto.fingerprint(der), FrameStream(ssl.inputStream, ssl.outputStream))
    }

    /** Server side of a mutual-TLS connection. Requires a client certificate. */
    fun startServer(ssl: SSLSocket): TlsConn {
        ssl.needClientAuth = true
        return wrap(ssl, 10_000)
    }

    fun connect(host: String, port: Int, identity: Identity, timeoutMs: Int = 5000): TlsConn {
        val raw = Socket()
        raw.tcpNoDelay = true
        raw.connect(InetSocketAddress(host, port), timeoutMs)
        raw.soTimeout = timeoutMs
        val factory = context(identity).socketFactory
        val ssl = factory.createSocket(raw, host, port, true) as SSLSocket
        return wrap(ssl, timeoutMs)
    }
}
