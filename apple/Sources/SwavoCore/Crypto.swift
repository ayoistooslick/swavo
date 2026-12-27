import Foundation
import Crypto
#if canImport(Security)
import Security
#endif
#if canImport(Glibc)
import Glibc
#endif

/// All cryptography used by the SWAVO Swift core. Primitives come from swift-crypto
/// (Apple CryptoKit on Apple platforms, BoringSSL on Linux), so Linux and Apple run the
/// same code. Wire formats match Crypto.kt / Crypto.cs exactly.
public enum SwCrypto {
    public static func b64(_ data: Data) -> String {
        return data.base64EncodedString()
    }

    public static func unb64(_ s: String) -> Data? {
        return Data(base64Encoded: s, options: [.ignoreUnknownCharacters])
    }

    public static func hex(_ data: Data) -> String {
        var out = ""
        out.reserveCapacity(data.count * 2)
        for b in data {
            out += String(format: "%02x", b)
        }
        return out
    }

    public static func unhex(_ s: String) -> Data? {
        let chars = Array(s.utf8)
        if chars.count % 2 != 0 { return nil }
        var out = Data(capacity: chars.count / 2)
        var i = 0
        while i < chars.count {
            guard let hi = hexVal(chars[i]), let lo = hexVal(chars[i + 1]) else { return nil }
            out.append((hi << 4) | lo)
            i += 2
        }
        return out
    }

    private static func hexVal(_ c: UInt8) -> UInt8? {
        switch c {
        case 48...57: return c - 48
        case 97...102: return c - 87
        case 65...70: return c - 55
        default: return nil
        }
    }

    public static func random(_ n: Int) -> Data {
        var data = Data(count: n)
        _ = data.withUnsafeMutableBytes { SecRandomCopyBytesCompat($0.baseAddress, n) }
        return data
    }

    public static func randomHex(_ n: Int) -> String {
        return hex(random(n))
    }

    public static func sha256(_ data: Data) -> Data {
        return Data(SHA256.hash(data: data))
    }

    public static func sha256Hex(_ data: Data) -> String {
        return hex(sha256(data))
    }

    public static func sha256Hex(_ text: String) -> String {
        return sha256Hex(Data(text.utf8))
    }

    public static func hmac(key: Data, _ data: Data) -> Data {
        let k = SymmetricKey(data: key)
        return Data(HMAC<SHA256>.authenticationCode(for: data, using: k))
    }

    public static func hmacHex(key: Data, _ data: Data) -> String {
        return hex(hmac(key: key, data))
    }

    public static func hmacHex(key: Data, _ text: String) -> String {
        return hmacHex(key: key, Data(text.utf8))
    }

    /// HKDF-SHA256 (RFC 5869), the same construction as Crypto.hkdf in the Kotlin and C# cores.
    public static func hkdf(ikm: Data, salt: Data, info: Data, len: Int = 32) -> Data {
        let zeroSalt = Data(count: 32)
        let prk = hmac(key: salt.isEmpty ? zeroSalt : salt, ikm)
        var out = Data()
        var t = Data()
        var counter: UInt8 = 1
        while out.count < len {
            var input = Data()
            input.append(t)
            input.append(info)
            input.append(counter)
            t = hmac(key: prk, input)
            out.append(t)
            counter += 1
        }
        return out.prefix(len)
    }

    public static func constEq(_ a: Data, _ b: Data) -> Bool {
        if a.count != b.count { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= a[a.startIndex + i] ^ b[b.startIndex + i]
        }
        return diff == 0
    }

    public static func constEqStr(_ a: String, _ b: String) -> Bool {
        return constEq(Data(a.utf8), Data(b.utf8))
    }

    /// ECDH on P-256, returning the 32-byte x coordinate (same output as JCA KeyAgreement).
    public static func ecdh(privateKey: P256.KeyAgreement.PrivateKey, peerSpki: Data) throws -> Data {
        let pub = try P256.KeyAgreement.PublicKey(derRepresentation: peerSpki)
        let secret = try privateKey.sharedSecretFromKeyAgreement(with: pub)
        return secret.withUnsafeBytes { Data($0) }
    }

    /// Parses a PKCS#8 DER private key (P-256) into the raw 32-byte scalar.
    public static func p256ScalarFromPkcs8(_ pkcs8: Data) -> Data? {
        // PrivateKeyInfo ::= SEQUENCE { version INTEGER, algorithm SEQUENCE, privateKey OCTET STRING }
        guard let root = Der.parse(pkcs8), root.tag == 0x30 else { return nil }
        let children = root.children
        guard children.count >= 3, children[2].tag == 0x04 else { return nil }
        let ecKey = children[2].value
        guard let ec = Der.parse(ecKey), ec.tag == 0x30 else { return nil }
        // ECPrivateKey ::= SEQUENCE { version INTEGER(1), privateKey OCTET STRING, ... }
        for c in ec.children where c.tag == 0x04 && c.value.count == 32 {
            return c.value
        }
        return nil
    }

    /// Builds a PKCS#8 DER private key for a P-256 scalar (compatible with JCA and .NET).
    public static func pkcs8FromP256(signingKey: P256.Signing.PrivateKey) -> Data {
        let scalar = signingKey.rawRepresentation
        let pubX963 = signingKey.publicKey.x963Representation
        var ecBuilder = Der.Builder()
        ecBuilder.int(1)
        ecBuilder.octetString(scalar)
        // [1] EXPLICIT BIT STRING publicKey
        var bit = Data([0x00])
        bit.append(pubX963)
        ecBuilder.explicit(1, Der.tlv(0x03, bit))
        let ecKey = Der.tlv(0x30, ecBuilder.bytes())
        var alg = Der.Builder()
        alg.oid("1.2.840.10045.2.1")
        alg.oid("1.2.840.10045.3.1.7")  // prime256v1
        var top = Der.Builder()
        top.int(0)
        top.raw(Der.tlv(0x30, alg.bytes()))
        top.octetString(ecKey)
        return Der.tlv(0x30, top.bytes())
    }
}

/// Random bytes from the operating system CSPRNG (arc4random on Apple, getrandom(2) on Linux
/// through Swift's SystemRandomNumberGenerator).
func SecRandomCopyBytesCompat(_ ptr: UnsafeMutableRawPointer?, _ count: Int) -> Int32 {
    guard let ptr = ptr, count > 0 else { return 0 }
    let bytes = UnsafeMutableRawBufferPointer(start: ptr, count: count)
    var g = SystemRandomNumberGenerator()
    for i in 0..<bytes.count {
        bytes[i] = UInt8.random(in: 0...255, using: &g)
    }
    return 0
}

public enum SwError: Error, LocalizedError {
    case message(String)

    public var errorDescription: String? {
        switch self {
        case .message(let m): return m
        }
    }
}

/// The device's long-lived identity: an ECDSA P-256 key and a self-signed X.509 certificate.
/// Stored in identity.json exactly like the Kotlin and C# cores (PKCS#8 base64 + cert DER base64).
public final class Identity {
    public let deviceId: String
    public let name: String
    public let platform: String
    public let privateKeyPkcs8: Data
    public let certDer: Data
    public let fingerprint: String
    public let signingKey: P256.Signing.PrivateKey

    public init(deviceId: String, name: String, platform: String, privateKeyPkcs8: Data, certDer: Data) throws {
        guard let scalar = SwCrypto.p256ScalarFromPkcs8(privateKeyPkcs8) else {
            throw SwError.message("bad private key")
        }
        self.deviceId = deviceId
        self.name = name
        self.platform = platform
        self.privateKeyPkcs8 = privateKeyPkcs8
        self.certDer = certDer
        self.fingerprint = SwCrypto.sha256Hex(certDer)
        self.signingKey = try P256.Signing.PrivateKey(rawRepresentation: scalar)
    }

    public static func generate(deviceId: String, name: String, platform: String) throws -> Identity {
        let key = P256.Signing.PrivateKey()
        let pkcs8 = SwCrypto.pkcs8FromP256(signingKey: key)
        let cert = try Der.selfSignedCert(publicKeySpki: key.publicKey.derRepresentation, signingKey: key, cn: "SWAVO \(platform) device")
        return try Identity(deviceId: deviceId, name: name, platform: platform, privateKeyPkcs8: pkcs8, certDer: cert)
    }

    public func deviceInfo() -> DeviceInfo {
        return DeviceInfo(deviceId, name, platform)
    }

    /// PEM certificate for the TLS stack.
    public func certPem() -> String {
        let b64 = certDer.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return "-----BEGIN CERTIFICATE-----\n\(b64)\n-----END CERTIFICATE-----\n"
    }

    /// PEM PKCS#8 private key for the TLS stack.
    public func keyPem() -> String {
        let b64 = privateKeyPkcs8.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return "-----BEGIN PRIVATE KEY-----\n\(b64)\n-----END PRIVATE KEY-----\n"
    }

    public func withName(_ newName: String) -> Identity {
        return try! Identity(deviceId: deviceId, name: newName, platform: platform, privateKeyPkcs8: privateKeyPkcs8, certDer: certDer)
    }
}
