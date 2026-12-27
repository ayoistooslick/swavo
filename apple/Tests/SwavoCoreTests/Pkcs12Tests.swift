import XCTest
@testable import SwavoCore

/// PKCS#12 writer tests. The KDF vectors and the import check are taken from OpenSSL, so these
/// tests prove the Apple transport's identity packaging (SecPKCS12Import input) is real PKCS#12
/// and not a private format.
final class Pkcs12Tests: XCTestCase {
    func testKdfMatchesOpenSSL() {
        // openssl kdf -keylen 24 -kdfopt digest:SHA1 -kdfopt hexpass:0073..0000 \
        //   -kdfopt hexsalt:0c0a78fb39b12ec6 -kdfopt iter:N -kdfopt id:1 PKCS12KDF
        let pw = Pkcs12.passwordBmp("swavo")
        let salt = SwCrypto.unhex("0c0a78fb39b12ec6")!
        let it1 = Pkcs12.kdf(password: pw, salt: salt, iterations: 1, id: 1, length: 24)
        XCTAssertEqual(SwCrypto.hex(it1).uppercased(), "17EB62CA9F153E69C44E6C5054A080E4F1BB8F3E9918C6B8")
        let it2048 = Pkcs12.kdf(password: pw, salt: salt, iterations: 2048, id: 1, length: 24)
        XCTAssertEqual(SwCrypto.hex(it2048).uppercased(), "6D50C828A3D0F3D22B9BDBBDB793418F157429FF41F21A16")
    }

    func testBuildMacAndStructure() throws {
        let id = try Identity.generate(deviceId: SwCrypto.randomHex(8), name: "Test", platform: "macos")
        let password = "swavo-test-pass"
        guard let p12 = Pkcs12.build(certDer: id.certDer, pkcs8: id.privateKeyPkcs8, password: password) else {
            return XCTFail("build failed")
        }
        guard let pfx = Der.parse(p12), pfx.tag == 0x30 else { return XCTFail("pfx is not a SEQUENCE") }
        let top = pfx.children
        XCTAssertEqual(top.count, 3, "PFX = version, authSafe, macData")
        XCTAssertEqual(top[0].tag, 0x02)
        XCTAssertEqual(top[0].value, Data([3]))

        // authSafe ContentInfo { data OID, [0] EXPLICIT OCTET STRING AuthenticatedSafe }
        let authSafe = top[1]
        XCTAssertEqual(authSafe.tag, 0x30)
        let asKids = authSafe.children
        XCTAssertEqual(asKids.count, 2)
        XCTAssertEqual(asKids[1].tag, 0xA0)
        let octet = asKids[1].children
        XCTAssertEqual(octet.count, 1)
        XCTAssertEqual(octet[0].tag, 0x04)
        let authenticatedSafe = octet[0].value
        // AuthenticatedSafe is a SEQUENCE (of one encryptedData ContentInfo).
        XCTAssertEqual(authenticatedSafe.first, 0x30)

        // MacData { DigestInfo { AlgId, OCTET STRING digest }, OCTET STRING salt, INTEGER iterations }
        let macData = top[2]
        XCTAssertEqual(macData.tag, 0x30)
        let md = macData.children
        XCTAssertEqual(md.count, 3)
        let digestInfo = md[0]
        XCTAssertEqual(digestInfo.tag, 0x30)
        let di = digestInfo.children
        XCTAssertEqual(di.count, 2)
        XCTAssertEqual(di[1].tag, 0x04)
        let digest = di[1].value
        XCTAssertEqual(digest.count, 20)
        XCTAssertEqual(md[1].tag, 0x04)
        let macSalt = md[1].value
        XCTAssertEqual(md[2].tag, 0x02)
        let iterations = md[2].value.reduce(0) { ($0 << 8) | Int($1) }
        XCTAssertEqual(iterations, 2048)
        let macKey = Pkcs12.kdf(password: Pkcs12.passwordBmp(password), salt: macSalt, iterations: iterations, id: 3, length: 20)
        let expected = Pkcs12.hmacSha1(key: macKey, authenticatedSafe)
        XCTAssertEqual(digest, expected, "MAC over AuthenticatedSafe must verify")

        // A wrong password must not verify.
        let wrongKey = Pkcs12.kdf(password: Pkcs12.passwordBmp("wrong"), salt: macSalt, iterations: iterations, id: 3, length: 20)
        XCTAssertNotEqual(Pkcs12.hmacSha1(key: wrongKey, authenticatedSafe), digest)
    }

    func testOpenSSLImportsGeneratedP12() throws {
        let openssl = ["/usr/bin/openssl", "/usr/local/bin/openssl", "/opt/homebrew/bin/openssl"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
        try XCTSkipIf(openssl == nil, "openssl binary not installed")
        let id = try Identity.generate(deviceId: SwCrypto.randomHex(8), name: "Test", platform: "macos")
        let password = "swavo-import-check"
        guard let p12 = Pkcs12.build(certDer: id.certDer, pkcs8: id.privateKeyPkcs8, password: password) else {
            return XCTFail("build failed")
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("swavo-test-\(UUID().uuidString).p12")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try p12.write(to: tmp)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: openssl!)
        proc.arguments = ["pkcs12", "-in", tmp.path, "-passin", "pass:\(password)", "-nodes"]
        let out = Pipe()
        let err = Pipe()
        proc.standardOutput = out
        proc.standardError = err
        try proc.run()
        proc.waitUntilExit()
        let stdout = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderr = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertEqual(proc.terminationStatus, 0, "openssl pkcs12 failed: \(stderr)")
        XCTAssertTrue(stdout.contains("BEGIN CERTIFICATE"), "certificate missing in openssl output")
        XCTAssertTrue(stdout.contains("BEGIN PRIVATE KEY"), "private key missing in openssl output")
    }
}
