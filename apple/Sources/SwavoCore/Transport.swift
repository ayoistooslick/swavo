import Foundation

/// One TLS connection with a pinned peer certificate. Transport-agnostic: the Linux core uses
/// OpenSSL, Apple platforms use Network.framework, and both present the same interface.
public protocol TlsConnection: AnyObject {
    var remoteCertDer: Data { get }
    var remoteFingerprint: String { get }
    /// Peer IP address (no port), e.g. "192.168.1.20".
    var remoteAddress: String { get }
    /// Returns up to max bytes. Nil on EOF or error. Blocks until data or timeout.
    func read(_ max: Int) -> Data?
    func writeAll(_ data: Data) throws
    func setReadTimeout(_ ms: Int)
    func close()
}

public protocol TlsListener: AnyObject {
    /// Blocks until a connection is accepted and its TLS handshake is done. Nil once closed.
    func accept(_ handshakeTimeoutMs: Int) -> TlsConnection?
    func close()
}

public protocol TlsProvider {
    func listen(port: Int, certPem: String, keyPem: String) throws -> TlsListener
    func connect(host: String, port: Int, certPem: String, keyPem: String, timeoutMs: Int) throws -> TlsConnection
}

/// The transport for the current platform: OpenSSL on Linux, Network.framework on macOS/iOS.
public func defaultTlsProvider() -> TlsProvider {
    #if os(Linux)
    return OpenSSLTlsProvider()
    #else
    return NetworkTlsProvider()
    #endif
}
