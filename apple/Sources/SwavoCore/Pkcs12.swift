import Foundation
import Crypto
#if canImport(CommonCrypto)
import CommonCrypto
#elseif os(Linux)
import CSwavoOpenSSL
#endif

/// PKCS#12 (PFX) writer for the device identity. Network.framework on Apple platforms needs a
/// `SecIdentity`, and the only public way to build one from the core's PEM certificate + PKCS#8
/// key is `SecPKCS12Import`. The format written here is the classic, widely accepted one:
/// PBE-SHA1-3DES (PKCS#12 PBE, OID 1.2.840.113549.1.12.1.3) with a SHA-1 MAC over the
/// AuthenticatedSafe, matching `openssl pkcs12 -export -keypbe PBE-SHA1-3DES -certpbe
/// PBE-SHA1-3DES -macalg sha1`. The same code runs in unit tests on Linux, where it is checked
/// against OpenSSL (KDF vectors + real `openssl pkcs12` import).
public enum Pkcs12 {
    static let oidData = "1.2.840.113549.1.7.1"
    static let oidEncryptedData = "1.2.840.113549.1.7.6"
    static let oidPbeSha1TripleDes = "1.2.840.113549.1.12.1.3"
    static let oidKeyBag = "1.2.840.113549.1.12.10.1.2"
    static let oidCertBag = "1.2.840.113549.1.12.10.1.3"
    static let oidX509Cert = "1.2.840.113549.1.9.22.1"
    static let oidFriendlyName = "1.2.840.113549.1.9.20"
    static let oidLocalKeyId = "1.2.840.113549.1.9.21"
    static let oidSha1 = "1.3.14.3.2.26"

    /// PKCS#12 passwords are BMPStrings (UTF-16BE) with a trailing NUL.
    static func passwordBmp(_ s: String) -> Data {
        var out = Data()
        for unit in s.utf16 {
            out.append(UInt8((unit >> 8) & 0xff))
            out.append(UInt8(unit & 0xff))
        }
        out.append(contentsOf: [0, 0])
        return out
    }

    /// BMPString attribute value (no trailing NUL, like OpenSSL's friendlyName).
    static func bmpString(_ s: String) -> Data {
        var out = Data()
        for unit in s.utf16 {
            out.append(UInt8((unit >> 8) & 0xff))
            out.append(UInt8(unit & 0xff))
        }
        return out
    }

    static func sha1(_ d: Data) -> Data {
        return Data(Insecure.SHA1.hash(data: d))
    }

    static func hmacSha1(key: Data, _ d: Data) -> Data {
        return Data(HMAC<Insecure.SHA1>.authenticationCode(for: d, using: SymmetricKey(data: key)))
    }

    /// PKCS#12 key derivation (RFC 7292 Appendix B.2), SHA-1. Matches OpenSSL's PKCS12KDF
    /// (`openssl kdf -kdfopt digest:SHA1 ... PKCS12KDF`), checked by unit tests.
    /// `id`: 1 = encryption key, 2 = IV, 3 = MAC key. Salt and password repeat cyclically to a
    /// multiple of the SHA-1 block size (64), not zero-padded.
    static func kdf(password: Data, salt: Data, iterations: Int, id: UInt8, length: Int) -> Data {
        let v = 64  // SHA-1 block size in bytes
        let u = 20  // SHA-1 digest size in bytes
        let D = Data(repeating: id, count: v)
        var S = Data()
        if !salt.isEmpty {
            let slen = v * ((salt.count + v - 1) / v)
            S.reserveCapacity(slen)
            for i in 0..<slen { S.append(salt[salt.startIndex + (i % salt.count)]) }
        }
        var P = Data()
        if !password.isEmpty {
            let plen = v * ((password.count + v - 1) / v)
            P.reserveCapacity(plen)
            for i in 0..<plen { P.append(password[password.startIndex + (i % password.count)]) }
        }
        var I = S
        I.append(P)
        var out = Data()
        let iters = max(1, iterations)
        while out.count < length {
            var A = sha1(D + I)
            if iters > 1 {
                for _ in 1..<iters { A = sha1(A) }
            }
            let take = min(u, length - out.count)
            out.append(A.prefix(take))
            if out.count >= length { break }
            let ab = [UInt8](A)
            var B = [UInt8](repeating: 0, count: v)
            for j in 0..<v { B[j] = ab[j % u] }
            var iv = [UInt8](I)
            var off = 0
            while off < iv.count {
                var carry = 1
                var k = v - 1
                while k >= 0 {
                    carry += Int(iv[off + k]) + Int(B[k])
                    iv[off + k] = UInt8(carry & 0xff)
                    carry >>= 8
                    k -= 1
                }
                off += v
            }
            I = Data(iv)
        }
        return out
    }

    /// 3DES-CBC with PKCS#7 padding. CommonCrypto on Apple platforms, the OpenSSL C shim on
    /// Linux (tests / CLI export).
    static func tripleDesEncrypt(key: Data, iv: Data, plaintext: Data) -> Data? {
        guard key.count == 24, iv.count == 8 else { return nil }
        #if canImport(CommonCrypto)
        let outLen = plaintext.count + kCCBlockSize3DES
        var out = Data(count: outLen)
        var moved = 0
        let status = out.withUnsafeMutableBytes { outPtr -> Int32 in
            plaintext.withUnsafeBytes { inPtr in
                key.withUnsafeBytes { keyPtr in
                    iv.withUnsafeBytes { ivPtr in
                        CCCrypt(
                            CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithm3DES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyPtr.baseAddress, key.count, ivPtr.baseAddress,
                            inPtr.baseAddress, plaintext.count,
                            outPtr.baseAddress, outLen, &moved
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return Data(out.prefix(moved))
        #elseif os(Linux)
        var out = [UInt8](repeating: 0, count: plaintext.count + 16)
        var outLen: Int32 = 0
        let rc = key.withUnsafeBytes { k -> Int32 in
            iv.withUnsafeBytes { v in
                plaintext.withUnsafeBytes { p in
                    let kb = k.bindMemory(to: UInt8.self).baseAddress
                    let vb = v.bindMemory(to: UInt8.self).baseAddress
                    let pb = p.bindMemory(to: UInt8.self).baseAddress
                    return swavo_3des_cbc_encrypt(kb, vb, pb, Int32(plaintext.count), &out, &outLen)
                }
            }
        }
        guard rc == 0 else { return nil }
        return Data(out[0..<Int(outLen)])
        #else
        return nil
        #endif
    }

    static func pbeAlgorithm(salt: Data, iterations: Int) -> Data {
        var params = Der.Builder()
        params.octetString(salt)
        params.int(iterations)
        var b = Der.Builder()
        b.oid(oidPbeSha1TripleDes)
        b.sequence(params.bytes())
        return Der.tlv(0x30, b.bytes())
    }

    static func pbeEncrypt(_ plaintext: Data, passwordBmp: Data, salt: Data, iterations: Int) -> (alg: Data, cipher: Data)? {
        let key = kdf(password: passwordBmp, salt: salt, iterations: iterations, id: 1, length: 24)
        let iv = kdf(password: passwordBmp, salt: salt, iterations: iterations, id: 2, length: 8)
        guard let ct = tripleDesEncrypt(key: key, iv: iv, plaintext: plaintext) else { return nil }
        return (pbeAlgorithm(salt: salt, iterations: iterations), ct)
    }

    static func attributes(friendlyName: String, keyId: Data) -> Data {
        // Attribute ::= SEQUENCE { type OID, values SET { ... } }
        var fn = Der.Builder()
        fn.oid(oidFriendlyName)
        var fnSet = Der.Builder()
        fnSet.raw(Der.tlv(0x1E, bmpString(friendlyName)))
        fn.set(fnSet.bytes())
        let fnAttr = Der.tlv(0x30, fn.bytes())

        var lk = Der.Builder()
        lk.oid(oidLocalKeyId)
        var lkSet = Der.Builder()
        lkSet.octetString(keyId)
        lk.set(lkSet.bytes())
        let lkAttr = Der.tlv(0x30, lk.bytes())

        var setB = Der.Builder()
        setB.raw(fnAttr)
        setB.raw(lkAttr)
        return Der.tlv(0x31, setB.bytes())
    }

    /// Builds a PFX containing the certificate and its PKCS#8 private key, both encrypted with
    /// PBE-SHA1-3DES under `password`.
    public static func build(certDer: Data, pkcs8: Data, password: String, friendlyName: String = "swavo", iterations: Int = 2048) -> Data? {
        let pw = passwordBmp(password)
        let keyId = sha1(certDer)
        let attrs = attributes(friendlyName: friendlyName, keyId: keyId)

        // PKCS#8 shrouded key bag: EncryptedPrivateKeyInfo { AlgorithmIdentifier, OCTET STRING }
        guard let kEnc = pbeEncrypt(pkcs8, passwordBmp: pw, salt: SwCrypto.random(8), iterations: iterations) else { return nil }
        var epki = Der.Builder()
        epki.raw(kEnc.alg)
        epki.octetString(kEnc.cipher)
        let encPki = Der.tlv(0x30, epki.bytes())
        var kb = Der.Builder()
        kb.oid(oidKeyBag)
        kb.explicit(0, encPki)
        kb.raw(attrs)
        let keyBag = Der.tlv(0x30, kb.bytes())

        // Certificate bag: CertBag { x509Certificate OID, [0] EXPLICIT OCTET STRING cert }
        var cbInner = Der.Builder()
        cbInner.oid(oidX509Cert)
        cbInner.explicit(0, Der.tlv(0x04, certDer))
        let certBagInner = Der.tlv(0x30, cbInner.bytes())
        var cb = Der.Builder()
        cb.oid(oidCertBag)
        cb.explicit(0, certBagInner)
        cb.raw(attrs)
        let certBag = Der.tlv(0x30, cb.bytes())

        // SafeContents ::= SEQUENCE OF SafeBag
        var safeContents = Der.Builder()
        safeContents.raw(keyBag)
        safeContents.raw(certBag)
        guard let scEnc = pbeEncrypt(Der.tlv(0x30, safeContents.bytes()), passwordBmp: pw, salt: SwCrypto.random(8), iterations: iterations) else { return nil }

        // EncryptedContentInfo { contentType, contentEncryptionAlgorithm, [0] IMPLICIT OCTET STRING }
        var eci = Der.Builder()
        eci.oid(oidData)
        eci.raw(scEnc.alg)
        eci.raw(Der.tlv(0x80, scEnc.cipher))
        let ecInfo = Der.tlv(0x30, eci.bytes())

        // EncryptedData { version 0, encryptedContentInfo }
        var ed = Der.Builder()
        ed.int(0)
        ed.raw(ecInfo)
        let encryptedData = Der.tlv(0x30, ed.bytes())

        // ContentInfo { encryptedData, [0] EXPLICIT EncryptedData }
        var edCi = Der.Builder()
        edCi.oid(oidEncryptedData)
        edCi.explicit(0, encryptedData)
        let encCi = Der.tlv(0x30, edCi.bytes())

        // AuthenticatedSafe ::= SEQUENCE OF ContentInfo
        let authenticatedSafe = Der.tlv(0x30, encCi)

        // authSafe ContentInfo { data, [0] EXPLICIT OCTET STRING AuthenticatedSafe }
        var asCi = Der.Builder()
        asCi.oid(oidData)
        asCi.explicit(0, Der.tlv(0x04, authenticatedSafe))
        let authSafeCi = Der.tlv(0x30, asCi.bytes())

        // MacData { DigestInfo { sha1, digest }, macSalt, iterations }
        let macSalt = SwCrypto.random(16)
        let macKey = kdf(password: pw, salt: macSalt, iterations: iterations, id: 3, length: 20)
        let mac = hmacSha1(key: macKey, authenticatedSafe)
        var di = Der.Builder()
        di.oid(oidSha1)
        di.raw(Der.tlv(0x05, Data()))  // NULL parameters
        var digestInfo = Der.Builder()
        digestInfo.sequence(di.bytes())
        digestInfo.octetString(mac)
        let digestInfoDer = Der.tlv(0x30, digestInfo.bytes())
        var md = Der.Builder()
        md.raw(digestInfoDer)
        md.octetString(macSalt)
        md.int(iterations)
        let macData = Der.tlv(0x30, md.bytes())

        // PFX ::= SEQUENCE { version 3, authSafe, macData }
        var pfx = Der.Builder()
        pfx.int(3)
        pfx.raw(authSafeCi)
        pfx.raw(macData)
        return Der.tlv(0x30, pfx.bytes())
    }
}
