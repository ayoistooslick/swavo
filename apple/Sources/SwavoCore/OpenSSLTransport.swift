#if os(Linux)
import Foundation
import CSwavoOpenSSL
import Glibc

/// Linux TLS backend: OpenSSL through the small C shim in Sources/CSwavoOpenSSL.
public final class OpenSSLTlsProvider: TlsProvider {
    public init() {}

    public func listen(port: Int, certPem: String, keyPem: String) throws -> TlsListener {
        var err: UnsafeMutablePointer<CChar>? = nil
        guard let ctx = swavo_tls_ctx_new(1, certPem, keyPem, &err) else {
            let msg = err.map { String(cString: $0) } ?? "tls context failed"
            if let e = err { swavo_free_err(e) }
            throw SwError.message(msg)
        }
        let fd = swavo_tcp_listen(Int32(port), &err)
        if fd < 0 {
            let msg = err.map { String(cString: $0) } ?? "cannot listen"
            if let e = err { swavo_free_err(e) }
            swavo_tls_ctx_free(ctx)
            throw SwError.message(msg)
        }
        return OpenSSLTlsListener(ctx: ctx, fd: fd)
    }

    public func connect(host: String, port: Int, certPem: String, keyPem: String, timeoutMs: Int) throws -> TlsConnection {
        var err: UnsafeMutablePointer<CChar>? = nil
        guard let ctx = swavo_tls_ctx_new(0, certPem, keyPem, &err) else {
            let msg = err.map { String(cString: $0) } ?? "tls context failed"
            if let e = err { swavo_free_err(e) }
            throw SwError.message(msg)
        }
        defer { swavo_tls_ctx_free(ctx) }
        guard let conn = swavo_tls_connect(ctx, host, Int32(port), Int32(timeoutMs), &err) else {
            let msg = err.map { String(cString: $0) } ?? "connect failed"
            if let e = err { swavo_free_err(e) }
            throw SwError.message(msg)
        }
        return OpenSSLTlsConnection(ptr: conn)
    }
}

final class OpenSSLTlsListener: TlsListener {
    private let ctx: OpaquePointer
    private let fd: Int32
    private let lock = NSLock()
    private var closed = false

    init(ctx: OpaquePointer, fd: Int32) {
        self.ctx = ctx
        self.fd = fd
    }

    func accept(_ handshakeTimeoutMs: Int) -> TlsConnection? {
        while true {
            if isClosed { return nil }
            let conn = swavo_tls_accept(ctx, fd, Int32(handshakeTimeoutMs), nil)
            if let conn = conn {
                return OpenSSLTlsConnection(ptr: conn)
            }
            // Either the listener is closed or a client failed its handshake. Stop when closed.
            if isClosed { return nil }
            usleep(20_000)
        }
    }

    private var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    func close() {
        lock.lock()
        if closed {
            lock.unlock()
            return
        }
        closed = true
        lock.unlock()
        swavo_tcp_close_listen(fd)
    }

    deinit {
        swavo_tls_ctx_free(ctx)
    }
}

final class OpenSSLTlsConnection: TlsConnection {
    // Reads and writes happen on different threads (reader thread vs sender threads), so there is
    // deliberately no lock around SSL_read/SSL_write: a blocking read must never block a write.
    // The C shim keeps the TLS state alive until deinit; close() only shuts the socket down.
    private let ptr: OpaquePointer
    public let remoteCertDer: Data
    public let remoteFingerprint: String
    public let remoteAddress: String

    init(ptr: OpaquePointer) {
        self.ptr = ptr
        var addrBuf = [CChar](repeating: 0, count: 64)
        if swavo_tls_peer_addr(ptr, &addrBuf, Int32(addrBuf.count)) == 0 {
            self.remoteAddress = String(cString: addrBuf)
        } else {
            self.remoteAddress = ""
        }
        var der = Data()
        var buf: UnsafeMutablePointer<UInt8>? = nil
        var len: Int32 = 0
        if swavo_tls_peer_cert(ptr, &buf, &len) == 0, let b = buf {
            der = Data(bytes: b, count: Int(len))
            free(b)
        }
        self.remoteCertDer = der
        self.remoteFingerprint = SwCrypto.sha256Hex(der)
    }

    func read(_ max: Int) -> Data? {
        if max <= 0 { return Data() }
        var buf = [UInt8](repeating: 0, count: max)
        let n = swavo_tls_read(ptr, &buf, Int32(max))
        if n > 0 { return Data(buf[0..<Int(n)]) }
        return nil
    }

    func writeAll(_ data: Data) throws {
        if data.isEmpty { return }
        let ok = data.withUnsafeBytes { raw -> Bool in
            swavo_tls_write(ptr, raw.baseAddress, Int32(data.count)) == 0
        }
        if !ok { throw SwError.message("write failed") }
    }

    func setReadTimeout(_ ms: Int) {
        swavo_tls_set_timeout(ptr, Int32(ms))
    }

    func close() {
        swavo_tls_shutdown(ptr)
    }

    deinit {
        swavo_tls_free(ptr)
    }
}
#endif
