#if canImport(Network) && !os(Linux)
import Foundation
import Network
import Security

/// Apple TLS backend: Network.framework (NWListener / NWConnection) with mutual TLS using the
/// device's self-signed P-256 certificate, the same identity the Kotlin, C# and Linux Swift
/// cores use. Network.framework needs a `SecIdentity`, so the core's PEM certificate and PKCS#8
/// key are wrapped in an in-memory PKCS#12 (Pkcs12.build) and imported with SecPKCS12Import.
///
/// Certificate pinning is done by SwavoCore on `remoteCertDer` / `remoteFingerprint`: the TLS
/// verify block accepts any certificate so a new device can pair (trust on first use), and the
/// core refuses links whose certificate does not match the stored fingerprint. That is the same
/// model as the OpenSSL, JCA and SslStream backends; TLS still gives an encrypted,
/// integrity-protected channel, and the AUTH_PROOF frame authenticates the link key.
public final class NetworkTlsProvider: TlsProvider {
    private let queue = DispatchQueue(label: "swavo.network")

    public init() {}

    public func listen(port: Int, certPem: String, keyPem: String) throws -> TlsListener {
        let identity = try NetworkTlsProvider.loadIdentity(certPem: certPem, keyPem: keyPem)
        let q = queue
        return try NetworkTlsListener(port: port, identity: identity, queue: q) { tls in
            NetworkTlsProvider.configure(tls, identity: identity, server: true, queue: q)
        }
    }

    public func connect(host: String, port: Int, certPem: String, keyPem: String, timeoutMs: Int) throws -> TlsConnection {
        let identity = try NetworkTlsProvider.loadIdentity(certPem: certPem, keyPem: keyPem)
        let tls = NWProtocolTLS.Options()
        NetworkTlsProvider.configure(tls, identity: identity, server: false, queue: queue)
        let params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            throw SwError.message("bad port \(port)")
        }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        let sem = DispatchSemaphore(value: 0)
        let box = NetBox()
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                sem.signal()
            case .failed(let e):
                box.set("connect failed: \(e.localizedDescription)")
                sem.signal()
            default:
                break
            }
        }
        conn.start(queue: queue)
        if sem.wait(timeout: .now() + .milliseconds(max(1, timeoutMs))) == .timedOut {
            conn.cancel()
            throw SwError.message("connect timed out")
        }
        if let e = box.value {
            conn.cancel()
            throw SwError.message(e)
        }
        let der = NetworkTlsProvider.peerCertificate(conn)
        if der.isEmpty {
            conn.cancel()
            throw SwError.message("no peer certificate")
        }
        let addr = host == "localhost" ? "127.0.0.1" : host
        return NetworkTlsConnection(connection: conn, queue: queue, remoteCertDer: der, remoteAddress: addr)
    }

    // ------------------------------------------------------------------ helpers

    static func configure(_ tls: NWProtocolTLS.Options, identity: SecIdentity, server: Bool, queue: DispatchQueue) {
        let opts = tls.securityProtocolOptions
        if let secId = sec_identity_create(identity) {
            sec_protocol_options_set_local_identity(opts, secId)
        }
        sec_protocol_options_set_min_tls_protocol_version(opts, .TLSv12)
        if server {
            // Mutual TLS: every client must present a certificate (pinned by SwavoCore).
            sec_protocol_options_set_peer_authentication_required(opts, true)
        }
        sec_protocol_options_set_verify_block(opts, { _, _, complete in
            complete(true)
        }, queue)
    }

    /// Extracts the leaf certificate DER from an established TLS connection.
    static func peerCertificate(_ conn: NWConnection) -> Data {
        guard let meta = conn.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else {
            return Data()
        }
        let secMeta = meta.securityProtocolMetadata
        var der = Data()
        sec_protocol_metadata_access_peer_certificate_chain(secMeta) { cert in
            if der.isEmpty {
                // sec_certificate_copy_ref is non-null and returns a +1 reference.
                let ref = sec_certificate_copy_ref(cert).takeRetainedValue()
                der = SecCertificateCopyData(ref) as Data
            }
        }
        return der
    }

    static func hostOf(_ ep: NWEndpoint) -> String {
        if case let .hostPort(host, _) = ep {
            var h = "\(host)"
            if let pct = h.firstIndex(of: "%") { h = String(h[..<pct]) }
            if h == "localhost" { h = "127.0.0.1" }
            // IPv6 scope / brackets are not part of an IP literal.
            h = h.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            return h
        }
        return ""
    }

    static func pemDer(_ pem: String, _ label: String) -> Data? {
        let begin = "-----BEGIN \(label)-----"
        let end = "-----END \(label)-----"
        guard let r1 = pem.range(of: begin), let r2 = pem.range(of: end), r1.upperBound <= r2.lowerBound else {
            return nil
        }
        let body = pem[r1.upperBound..<r2.lowerBound].filter { !$0.isWhitespace }
        return Data(base64Encoded: String(body))
    }

    /// Rebuilds a SecIdentity from the core's PEM certificate + PKCS#8 key.
    static func loadIdentity(certPem: String, keyPem: String) throws -> SecIdentity {
        guard let cert = pemDer(certPem, "CERTIFICATE"), let key = pemDer(keyPem, "PRIVATE KEY") else {
            throw SwError.message("bad identity PEM")
        }
        let password = SwCrypto.randomHex(16)
        guard let p12 = Pkcs12.build(certDer: cert, pkcs8: key, password: password) else {
            throw SwError.message("cannot build identity")
        }
        var items: CFArray?
        let opts: [CFString: Any] = [kSecImportExportPassphrase: password]
        let status = SecPKCS12Import(p12 as CFData, opts as CFDictionary, &items)
        guard status == errSecSuccess,
              let arr = items as? [[String: Any]],
              let first = arr.first,
              let identity = first[kSecImportItemIdentity as String] else {
            throw SwError.message("cannot import identity (SecPKCS12Import \(status))")
        }
        return identity as! SecIdentity
    }
}

/// Small thread-safe string box for results passed between Network.framework callbacks.
final class NetBox {
    private let lock = NSLock()
    private var v: String?

    func set(_ s: String) {
        lock.lock()
        if v == nil { v = s }
        lock.unlock()
    }

    var value: String? {
        lock.lock()
        defer { lock.unlock() }
        return v
    }
}

final class NetworkTlsListener: TlsListener {
    private let listener: NWListener
    private let queue: DispatchQueue
    private let cond = NSCondition()
    private var pending: [NWConnection] = []
    private var closed = false

    init(port: Int, identity: SecIdentity, queue: DispatchQueue, configure: (NWProtocolTLS.Options) -> Void) throws {
        let tls = NWProtocolTLS.Options()
        configure(tls)
        let params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        params.allowLocalEndpointReuse = true
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            throw SwError.message("bad port \(port)")
        }
        do {
            listener = try NWListener(using: params, on: nwPort)
        } catch {
            throw SwError.message("cannot listen on \(port)")
        }
        self.queue = queue
        listener.newConnectionHandler = { [weak self] conn in
            guard let self = self else {
                conn.cancel()
                return
            }
            self.cond.lock()
            if self.closed {
                self.cond.unlock()
                conn.cancel()
                return
            }
            self.pending.append(conn)
            self.cond.broadcast()
            self.cond.unlock()
        }
        let sem = DispatchSemaphore(value: 0)
        let box = NetBox()
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                sem.signal()
            case .failed(let e):
                box.set("cannot listen on \(port): \(e.localizedDescription)")
                sem.signal()
            default:
                break
            }
        }
        listener.start(queue: queue)
        if sem.wait(timeout: .now() + 5) == .timedOut {
            listener.cancel()
            throw SwError.message("listen timed out on \(port)")
        }
        if let e = box.value {
            listener.cancel()
            throw SwError.message(e)
        }
    }

    func accept(_ handshakeTimeoutMs: Int) -> TlsConnection? {
        while true {
            cond.lock()
            while pending.isEmpty && !closed { cond.wait() }
            if closed {
                cond.unlock()
                return nil
            }
            let conn = pending.removeFirst()
            cond.unlock()

            let sem = DispatchSemaphore(value: 0)
            let box = NetBox()
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    sem.signal()
                case .failed(let e):
                    box.set(e.localizedDescription)
                    sem.signal()
                default:
                    break
                }
            }
            conn.start(queue: queue)
            let waited = sem.wait(timeout: .now() + .milliseconds(max(1, handshakeTimeoutMs)))
            if waited == .timedOut || box.value != nil {
                conn.cancel()
                continue
            }
            let der = NetworkTlsProvider.peerCertificate(conn)
            if der.isEmpty {
                // A peer that completes TLS without a certificate is not a SWAVO device.
                conn.cancel()
                continue
            }
            let addr = NetworkTlsProvider.hostOf(conn.endpoint)
            return NetworkTlsConnection(connection: conn, queue: queue, remoteCertDer: der, remoteAddress: addr)
        }
    }

    func close() {
        cond.lock()
        if closed {
            cond.unlock()
            return
        }
        closed = true
        let list = pending
        pending = []
        cond.broadcast()
        cond.unlock()
        for c in list { c.cancel() }
        listener.cancel()
    }
}

final class NetworkTlsConnection: TlsConnection {
    private let connection: NWConnection
    private let cond = NSCondition()
    private var buffer = Data()
    private var ended = false
    private var readTimeoutMs = 0
    public let remoteCertDer: Data
    public let remoteFingerprint: String
    public let remoteAddress: String

    /// The connection must already be started and in the `.ready` state.
    init(connection: NWConnection, queue: DispatchQueue, remoteCertDer: Data, remoteAddress: String) {
        self.connection = connection
        self.remoteCertDer = remoteCertDer
        self.remoteFingerprint = SwCrypto.sha256Hex(remoteCertDer)
        self.remoteAddress = remoteAddress
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.markEnded()
            default:
                break
            }
        }
        receiveLoop()
    }

    private func markEnded() {
        cond.lock()
        ended = true
        cond.broadcast()
        cond.unlock()
    }

    /// Keeps one receive outstanding and appends everything that arrives to the buffer, so
    /// blocking `read` works on any caller thread (reader thread, senders, UI).
    private func receiveLoop() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            self.cond.lock()
            if let d = data, !d.isEmpty { self.buffer.append(d) }
            if isComplete || error != nil { self.ended = true }
            self.cond.broadcast()
            let done = self.ended
            self.cond.unlock()
            if !done { self.receiveLoop() }
        }
    }

    func read(_ max: Int) -> Data? {
        if max <= 0 { return Data() }
        cond.lock()
        defer { cond.unlock() }
        let deadline = readTimeoutMs > 0 ? Date().addingTimeInterval(Double(readTimeoutMs) / 1000.0) : nil
        while buffer.isEmpty && !ended {
            if let dl = deadline {
                if !cond.wait(until: dl) { return nil }
            } else {
                cond.wait()
            }
        }
        if buffer.isEmpty { return nil }
        let n = min(max, buffer.count)
        let out = Data(buffer.prefix(n))
        buffer.removeFirst(n)
        return out
    }

    func writeAll(_ data: Data) throws {
        if data.isEmpty { return }
        let sem = DispatchSemaphore(value: 0)
        let box = NetBox()
        connection.send(content: data, completion: .contentProcessed { error in
            if let e = error { box.set(e.localizedDescription) }
            sem.signal()
        })
        if sem.wait(timeout: .now() + 30) == .timedOut {
            throw SwError.message("write timed out")
        }
        if let e = box.value {
            throw SwError.message("write failed: \(e)")
        }
    }

    func setReadTimeout(_ ms: Int) {
        cond.lock()
        readTimeoutMs = ms
        cond.broadcast()
        cond.unlock()
    }

    func close() {
        markEnded()
        connection.cancel()
    }

    deinit {
        connection.cancel()
    }
}
#endif
