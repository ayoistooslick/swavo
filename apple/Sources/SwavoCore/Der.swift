import Foundation
import Crypto

/// Minimal ASN.1 DER writer/reader and the X.509 builder used for SWAVO device certificates.
/// Mirrors the DER code in Crypto.kt / Crypto.cs. The certificate is X.509 v3, ECDSA P-256 with
/// SHA-256, self-signed, CN "SWAVO <platform> device", like the other two cores.
public enum Der {
    public struct Node {
        public let tag: UInt8
        public let value: Data
        public var children: [Node] {
            var out: [Node] = []
            var rest = value
            while let (node, consumed) = Der.parseOne(rest) {
                out.append(node)
                if consumed >= rest.count { break }
                rest = rest.subdata(in: consumed..<rest.count)
            }
            return out
        }
    }

    public static func parseOne(_ data: Data) -> (Node, Int)? {
        guard data.count >= 2 else { return nil }
        let bytes = [UInt8](data)
        let tag = bytes[0]
        var idx = 1
        var len = 0
        let first = bytes[idx]
        idx += 1
        if first & 0x80 == 0 {
            len = Int(first)
        } else {
            let n = Int(first & 0x7f)
            if n == 0 || n > 4 || idx + n > bytes.count { return nil }
            for _ in 0..<n {
                len = (len << 8) | Int(bytes[idx])
                idx += 1
            }
        }
        guard idx + len <= bytes.count else { return nil }
        let value = data.subdata(in: idx..<(idx + len))
        return (Node(tag: tag, value: value), idx + len)
    }

    public static func parse(_ data: Data) -> Node? {
        return parseOne(data)?.0
    }

    public struct Builder {
        private var data = Data()
        public init() {}
        public mutating func raw(_ d: Data) { data.append(d) }
        public mutating func int(_ n: Int) {
            // Minimal two's complement encoding.
            if n == 0 { data.append(tlv(0x02, Data([0]))); return }
            var v = n
            var bytes: [UInt8] = []
            while v > 0 {
                bytes.append(UInt8(v & 0xff))
                v >>= 8
            }
            bytes.reverse()
            if bytes[0] & 0x80 != 0 { bytes.insert(0x00, at: 0) }
            data.append(tlv(0x02, Data(bytes)))
        }
        public mutating func octetString(_ d: Data) { data.append(tlv(0x04, d)) }
        public mutating func utf8(_ s: String) { data.append(tlv(0x0C, Data(s.utf8))) }
        public mutating func oid(_ dotted: String) {
            let parts = dotted.split(separator: ".").compactMap { Int($0) }
            guard parts.count >= 2 else { return }
            var out = Data([UInt8(parts[0] * 40 + parts[1])])
            for p in parts.dropFirst(2) {
                var v = p
                var stack: [UInt8] = [UInt8(v & 0x7f)]
                v >>= 7
                while v > 0 {
                    stack.append(UInt8((v & 0x7f) | 0x80))
                    v >>= 7
                }
                for s in stack.reversed() { out.append(s) }
            }
            data.append(tlv(0x06, out))
        }
        public mutating func utcTime(_ date: Date) {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.timeZone = TimeZone(identifier: "UTC")
            fmt.dateFormat = "yyMMddHHmmss'Z'"
            data.append(tlv(0x17, Data(fmt.string(from: date).utf8)))
        }
        public mutating func explicit(_ tagNo: UInt8, _ inner: Data) {
            data.append(tlv(0xA0 | tagNo, inner))
        }
        public mutating func sequence(_ inner: Data) { data.append(tlv(0x30, inner)) }
        public mutating func set(_ inner: Data) { data.append(tlv(0x31, inner)) }
        public func bytes() -> Data { return data }
    }

    public static func tlv(_ tag: UInt8, _ content: Data) -> Data {
        var out = Data([tag])
        let n = content.count
        if n < 0x80 {
            out.append(UInt8(n))
        } else {
            var lenBytes: [UInt8] = []
            var v = n
            while v > 0 {
                lenBytes.append(UInt8(v & 0xff))
                v >>= 8
            }
            lenBytes.reverse()
            out.append(UInt8(0x80 | lenBytes.count))
            out.append(contentsOf: lenBytes)
        }
        out.append(content)
        return out
    }

    static let ecdsaWithSha256: Data = {
        var b = Builder()
        b.oid("1.2.840.10045.4.3.2")
        return tlv(0x30, b.bytes())
    }()

    /// Builds a self-signed X.509 v3 certificate for the given SPKI and key.
    public static func selfSignedCert(publicKeySpki: Data, signingKey: P256.Signing.PrivateKey, cn: String) throws -> Data {
        // Name ::= SEQUENCE { SET { SEQUENCE { OID commonName, UTF8String cn } } }
        var nameBuilder = Builder()
        nameBuilder.oid("2.5.4.3")
        nameBuilder.utf8(cn)
        let atv = tlv(0x30, nameBuilder.bytes())
        var rdn = Builder()
        rdn.set(atv)
        let name = tlv(0x30, rdn.bytes())

        let now = Date()
        var validity = Builder()
        validity.utcTime(now.addingTimeInterval(-86_400))
        validity.utcTime(now.addingTimeInterval(20.0 * 365 * 86_400))

        var serial = Builder()
        // 15 random bytes, positive INTEGER (matches Kotlin's BigInteger(1, random(15))).
        var serialBytes = [UInt8](SwCrypto.random(15))
        if serialBytes[0] == 0 { serialBytes[0] = 1 }
        serial.raw(tlv(0x02, Data(serialBytes)))

        var tbs = Builder()
        tbs.explicit(0, tlv(0x02, Data([2])))  // [0] EXPLICIT version v3 (integer 2)
        tbs.raw(serial.bytes())
        tbs.raw(ecdsaWithSha256)
        tbs.raw(name)
        tbs.raw(tlv(0x30, validity.bytes()))
        tbs.raw(name)
        tbs.raw(publicKeySpki)
        let tbsBytes = tlv(0x30, tbs.bytes())

        let signature = try signingKey.signature(for: tbsBytes).derRepresentation
        var bitString = Data([0x00])
        bitString.append(signature)
        var outer = Builder()
        outer.raw(tbsBytes)
        outer.raw(ecdsaWithSha256)
        outer.raw(tlv(0x03, bitString))
        return tlv(0x30, outer.bytes())
    }
}
