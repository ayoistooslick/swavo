import XCTest
import Crypto
@testable import SwavoCore

/// Mirror of android/core/src/test/.../CoreTest.kt. Runs against the real transport
/// (OpenSSL on Linux, Network.framework on macOS) and the real protocol node.
final class CoreTests: XCTestCase {
    private func tmpDir(_ prefix: String) -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(prefix)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // ---------------------------------------------------------------- crypto vectors

    func testHkdfMatchesRfc5869Vector() {
        let ikm = Data(repeating: 0x0b, count: 22)
        let salt = SwCrypto.unhex("000102030405060708090a0b0c")!
        let info = SwCrypto.unhex("f0f1f2f3f4f5f6f7f8f9")!
        let okm = SwCrypto.hkdf(ikm: ikm, salt: salt, info: info, len: 42)
        XCTAssertEqual(SwCrypto.hex(okm), "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865")
    }

    func testStreamingSha256MatchesOneShot() {
        let data = Data((0..<200_000).map { UInt8($0 % 251) })
        XCTAssertEqual(Sha256Stream.hex(data), SwCrypto.sha256Hex(data))
        let f = tmpDir("sha").appendingPathComponent("blob.bin")
        try! data.write(to: f)
        XCTAssertEqual(Sha256Stream.hexFile(f), SwCrypto.sha256Hex(data))
    }

    func testSelfSignedCertificateBuildsValidX509() throws {
        let key = P256.Signing.PrivateKey()
        let der = try Der.selfSignedCert(publicKeySpki: key.publicKey.derRepresentation, signingKey: key, cn: "SWAVO test")
        let root = try XCTUnwrap(Der.parse(der))
        XCTAssertEqual(root.tag, 0x30)
        XCTAssertEqual(root.children.count, 3)
        let tbs = Der.tlv(0x30, root.children[0].value)
        // signature verifies with the public key (swift-crypto hashes with SHA-256)
        let sigNode = root.children[2]
        XCTAssertEqual(sigNode.tag, 0x03)
        let sigDer = sigNode.value.dropFirst()
        let sig = try P256.Signing.ECDSASignature(derRepresentation: sigDer)
        XCTAssertTrue(key.publicKey.isValidSignature(sig, for: tbs))
        // CN present in the Name (OID 2.5.4.3 followed by UTF8String)
        XCTAssertNotNil(der.range(of: Data([0x06, 0x03, 0x55, 0x04, 0x03])))
        XCTAssertNotNil(der.range(of: Data("SWAVO test".utf8)))
        XCTAssertEqual(SwCrypto.sha256Hex(der), SwCrypto.sha256Hex(der))
    }

    func testEcdhDerivesTheSameSecret() throws {
        let a = P256.KeyAgreement.PrivateKey()
        let b = P256.KeyAgreement.PrivateKey()
        let sa = try SwCrypto.ecdh(privateKey: a, peerSpki: b.publicKey.derRepresentation)
        let sb = try SwCrypto.ecdh(privateKey: b, peerSpki: a.publicKey.derRepresentation)
        XCTAssertEqual(sa, sb)
        XCTAssertEqual(sa.count, 32)
    }

    func testPkcs8RoundTripMatchesSigningKey() throws {
        let key = P256.Signing.PrivateKey()
        let pkcs8 = SwCrypto.pkcs8FromP256(signingKey: key)
        let scalar = try XCTUnwrap(SwCrypto.p256ScalarFromPkcs8(pkcs8))
        XCTAssertEqual(scalar, key.rawRepresentation)
        let id = try Identity(deviceId: "d", name: "n", platform: "macos", privateKeyPkcs8: pkcs8, certDer: Data([1, 2, 3]))
        XCTAssertEqual(id.signingKey.publicKey.x963Representation, key.publicKey.x963Representation)
        XCTAssertEqual(id.fingerprint, SwCrypto.sha256Hex(Data([1, 2, 3])))
    }

    func testTlsHandshakeExposesVerifiableFingerprints() throws {
        let idA = try Identity.generate(deviceId: "a", name: "A", platform: "windows")
        let idB = try Identity.generate(deviceId: "b", name: "B", platform: "macos")
        let provider = defaultTlsProvider()
        let port = 21401
        let listener = try provider.listen(port: port, certPem: idA.certPem(), keyPem: idA.keyPem())
        defer { listener.close() }
        var serverFp = ""
        let done = expectation(description: "accepted")
        DispatchQueue.global().async {
            if let c = listener.accept(5000) {
                serverFp = c.remoteFingerprint
                c.close()
            }
            done.fulfill()
        }
        let client = try provider.connect(host: "127.0.0.1", port: port, certPem: idB.certPem(), keyPem: idB.keyPem(), timeoutMs: 5000)
        XCTAssertEqual(idA.fingerprint, client.remoteFingerprint)
        wait(for: [done], timeout: 6)
        XCTAssertEqual(idB.fingerprint, serverFp)
        client.close()
    }

    // ---------------------------------------------------------------- pure helpers

    func testPathsAreSanitised() {
        XCTAssertEqual(Paths.safeRel("Photos/DCIM/IMG_1.jpg"), "Photos/DCIM/IMG_1.jpg")
        XCTAssertNil(Paths.safeRel("../etc/passwd"))
        XCTAssertNil(Paths.safeRel("a/../../b"))
        XCTAssertEqual(Paths.safeRel("weird:/a?b?.txt"), "weird_/a_b_.txt")
        XCTAssertEqual(Paths.safeSegment("CON.txt"), "_CON.txt")
        XCTAssertEqual(Paths.safeSegment("   "), "file")
        XCTAssertNil(Paths.safeRel("C:/Windows/system.ini"))
    }

    func testClipboardFilterBlocksSecrets() {
        XCTAssertTrue(ClipboardFilter.looksSensitive("482913"))
        XCTAssertTrue(ClipboardFilter.looksSensitive("Your verification code is 991122"))
        XCTAssertTrue(ClipboardFilter.looksSensitive("Password: hunter2"))
        XCTAssertFalse(ClipboardFilter.looksSensitive("meet me at the usual place"))
        XCTAssertFalse(ClipboardFilter.looksSensitive("https://github.com/ayoistooslick/swavo"))
    }

    // ---------------------------------------------------------------- node helpers

    final class Recorder: NodeListener {
        private let lock = NSLock()
        private var _paired: [PeerRecord] = []
        private var _connections: [(Bool, String)] = []
        private var _offers: [TransferRecord] = []
        private var _clips: [ClipEntry] = []
        private var _screenshots: [ScreenshotNotice] = []
        private var _finished: [TransferRecord] = []
        private var _pairingResults: [(Bool, String)] = []
        private var _logs: [String] = []
        private let cond = NSCondition()

        var paired: [PeerRecord] { lock.lock(); defer { lock.unlock() }; return _paired }
        var offers: [TransferRecord] { lock.lock(); defer { lock.unlock() }; return _offers }
        var clips: [ClipEntry] { lock.lock(); defer { lock.unlock() }; return _clips }
        var screenshots: [ScreenshotNotice] { lock.lock(); defer { lock.unlock() }; return _screenshots }
        var pairingResults: [(Bool, String)] { lock.lock(); defer { lock.unlock() }; return _pairingResults }
        var logs: [String] { lock.lock(); defer { lock.unlock() }; return _logs }

        func onLog(_ line: String) { lock.lock(); _logs.append(line); lock.unlock() }
        func onPaired(_ peer: PeerRecord) { lock.lock(); _paired.append(peer); lock.unlock() }
        func onConnection(_ peer: PeerRecord, _ connected: Bool) {
            lock.lock(); _connections.append((connected, peer.deviceId)); lock.unlock()
        }
        func onTransfer(_ transfer: TransferRecord) {
            if transfer.status == TransferStatus.DONE || transfer.status == TransferStatus.PARTIAL ||
                transfer.status == TransferStatus.FAILED || transfer.status == TransferStatus.CANCELLED {
                cond.lock()
                _finished.removeAll { $0.id == transfer.id }
                _finished.append(transfer)
                cond.broadcast()
                cond.unlock()
            }
        }
        func onOffer(_ transfer: TransferRecord) { lock.lock(); _offers.append(transfer); lock.unlock() }
        func onClipboard(_ entry: ClipEntry, _ incoming: Bool) { lock.lock(); _clips.append(entry); lock.unlock() }
        func onScreenshot(_ peerId: String, _ notice: ScreenshotNotice) { lock.lock(); _screenshots.append(notice); lock.unlock() }
        func onPairingResult(_ ok: Bool, _ peer: PeerRecord?, _ error: String) {
            lock.lock(); _pairingResults.append((ok, error)); lock.unlock()
        }

        func waitFinished(_ id: String, timeoutMs: Int = 20_000) -> TransferRecord? {
            let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
            cond.lock()
            defer { cond.unlock() }
            while true {
                if let f = _finished.first(where: { $0.id == id }) { return f }
                if Date() >= deadline { return nil }
                _ = cond.wait(until: min(deadline, Date().addingTimeInterval(0.2)))
            }
        }

        func waitConnected(_ deviceId: String, timeoutMs: Int = 10_000) -> Bool {
            let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
            while Date() < deadline {
                lock.lock()
                let last = _connections.last { $0.1 == deviceId }
                lock.unlock()
                if let l = last, l.0 { return true }
                usleep(50_000)
            }
            return false
        }
    }

    private func node(
        _ dir: URL, _ name: String, _ platform: String, _ listener: NodeListener,
        listen: Int, discovery: Int, gallery: GalleryProvider? = nil, move: MoveProvider? = nil,
        accounts: AccountProvider? = nil
    ) -> SwavoNode {
        let n = SwavoNode(
            store: StateStore(dir), platform: platform, defaultName: name, listener: listener,
            gallery: gallery, move: move, accounts: accounts, tls: defaultTlsProvider()
        )
        n.updateSettings { s in
            s.listenPort = listen
            s.discoveryPort = discovery
            s.destDir = dir.appendingPathComponent("dest").path
        }
        n.start()
        return n
    }

    @discardableResult
    private func pair(_ a: SwavoNode, _ b: SwavoNode, _ errorCode: String? = nil) -> PeerRecord? {
        let session = a.startPairing()
        var code = errorCode ?? session.code
        if let e = errorCode, e == session.code { code = "111111" }
        return b.joinPairing(address: "127.0.0.1", port: a.settings.listenPort, sessionId: session.sessionId, code: code)
    }

    private func waitFor(_ timeoutMs: Int = 10_000, _ cond: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
        while Date() < deadline {
            if cond() { return true }
            usleep(50_000)
        }
        return cond()
    }

    private func randomFile(_ dir: URL, _ name: String, _ size: Int, seed: UInt64 = 42) -> URL {
        let f = dir.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        var state = seed &+ 0x9e3779b97f4a7c15
        var out = Data(capacity: size)
        var left = size
        while left > 0 {
            var block = Data(count: min(left, 65536))
            block.withUnsafeMutableBytes { raw in
                let buf = raw.bindMemory(to: UInt8.self)
                for i in 0..<buf.count {
                    state = state &* 6364136223846793005 &+ 1442695040888963407
                    buf[i] = UInt8((state >> 33) & 0xff)
                }
            }
            out.append(block)
            left -= block.count
        }
        try! out.write(to: f)
        return f
    }

    private func sha(_ url: URL) -> String {
        return Sha256Stream.hexFile(url)
    }

    // ---------------------------------------------------------------- pairing & auth

    func testPairingWithWrongCodeFailsAndRightCodePairs() {
        let la = Recorder()
        let lb = Recorder()
        let a = node(tmpDir("a"), "ProBook", "windows", la, listen: 21101, discovery: 21111)
        let b = node(tmpDir("b"), "Pixel", "android", lb, listen: 21102, discovery: 21112)
        defer { a.stop(); b.stop() }
        XCTAssertNil(pair(a, b, "000000"))
        usleep(200_000)
        XCTAssertEqual(lb.pairingResults.count, 1)
        XCTAssertFalse(lb.pairingResults[0].0)
        XCTAssertTrue(a.peers.isEmpty)
        let peer = pair(a, b)
        XCTAssertNotNil(peer)
        XCTAssertEqual(peer?.name, "ProBook")
        XCTAssertEqual(peer?.platform, "windows")
        XCTAssertEqual(peer?.fingerprint, a.identity.fingerprint)
        XCTAssertTrue(waitFor { a.isConnected(b.identity.deviceId) && b.isConnected(a.identity.deviceId) })
        XCTAssertEqual(SwCrypto.unhex(a.peers[0].linkKey)?.count, 32)
        XCTAssertEqual(a.peers[0].linkKey, b.peers[0].linkKey)
    }

    func testPairedDevicesReconnectAfterDisconnect() {
        let la = Recorder()
        let lb = Recorder()
        let dirA = tmpDir("ra")
        let dirB = tmpDir("rb")
        let a = node(dirA, "ProBook", "windows", la, listen: 21103, discovery: 21113)
        let b = node(dirB, "Pixel", "android", lb, listen: 21104, discovery: 21114)
        defer { a.stop() }
        XCTAssertNotNil(pair(a, b))
        XCTAssertTrue(waitFor { a.isConnected(b.identity.deviceId) && b.isConnected(a.identity.deviceId) })
        b.stop()
        XCTAssertTrue(waitFor { !a.isConnected(b.identity.deviceId) })
        let lb2 = Recorder()
        let b2 = node(dirB, "Pixel", "android", lb2, listen: 21104, discovery: 21114)
        defer { b2.stop() }
        XCTAssertTrue(waitFor(15_000) { a.isConnected(b2.identity.deviceId) && b2.isConnected(a.identity.deviceId) }, "A reconnects to restarted B")
        XCTAssertEqual(b2.peers.count, 1)
    }

    func testRevokedPeerCannotReconnectOrSend() {
        let la = Recorder()
        let lb = Recorder()
        let a = node(tmpDir("va"), "ProBook", "windows", la, listen: 21105, discovery: 21115)
        let b = node(tmpDir("vb"), "Pixel", "android", lb, listen: 21106, discovery: 21116)
        defer { a.stop(); b.stop() }
        XCTAssertNotNil(pair(a, b))
        XCTAssertTrue(waitFor { a.isConnected(b.identity.deviceId) && b.isConnected(a.identity.deviceId) })
        a.revokePeer(b.identity.deviceId)
        XCTAssertTrue(a.peers.isEmpty)
        XCTAssertTrue(waitFor { !a.isConnected(b.identity.deviceId) && !b.isConnected(a.identity.deviceId) })
        sleep(3)
        XCTAssertFalse(a.isConnected(b.identity.deviceId))
        XCTAssertFalse(a.connectPeer(b.identity.deviceId))
        let src = randomFile(tmpDir("src"), "secret.txt", 2048)
        let rec = b.queueTransfer(peerId: a.identity.deviceId, kind: "file", sources: [FileSource(src)])
        let done = lb.waitFinished(rec.id, timeoutMs: 4000)
        XCTAssertNil(done, "revoked transfer must not complete")
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.destRoot().appendingPathComponent("secret.txt").path))
    }

    // ---------------------------------------------------------------- transfers

    private func pairedPair(_ tag: String, _ base: Int, autoAccept: Bool, moveDir: URL? = nil, galleryDir: URL? = nil) -> (SwavoNode, SwavoNode, Recorder, Recorder) {
        let la = Recorder()
        let lb = Recorder()
        let a = node(tmpDir("\(tag)w"), "ProBook", "windows", la, listen: base, discovery: base + 10)
        let b = node(tmpDir("\(tag)a"), "Pixel", "android", lb, listen: base + 1, discovery: base + 11, gallery: galleryDir.map { FsGallery($0) }, move: moveDir.map { FsMove($0) })
        if autoAccept {
            a.updateSettings { $0.autoAcceptFiles = true }
            b.updateSettings { $0.autoAcceptFiles = true }
        }
        XCTAssertNotNil(pair(a, b), "pairing failed: results=\(lb.pairingResults) logs=\(la.logs) \(lb.logs)")
        XCTAssertTrue(waitFor { a.isConnected(b.identity.deviceId) && b.isConnected(a.identity.deviceId) })
        return (a, b, la, lb)
    }

    func testAndroidToWindowsFileTransferVerifiesIntegrityAndMetadata() {
        let (a, b, la, _) = pairedPair("x1", 21120, autoAccept: true)
        defer { a.stop(); b.stop() }
        let srcDir = tmpDir("src1")
        let f1 = randomFile(srcDir, "photo.jpg", 300_000, seed: 1)
        let f2 = randomFile(srcDir, "notes/sub/readme.txt", 1024, seed: 2)
        try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: f1.path)
        let rec = b.queueTransfer(peerId: a.identity.deviceId, kind: "file", sources: [FileSource(f1, "DCIM/Camera/photo.jpg"), FileSource(f2, "notes/sub/readme.txt")])
        let done = la.waitFinished(rec.id)
        XCTAssertEqual(done?.status, TransferStatus.DONE, "\(String(describing: done?.items.map { $0.error }))")
        let out1 = a.destRoot().appendingPathComponent("DCIM/Camera/photo.jpg")
        let out2 = a.destRoot().appendingPathComponent("notes/sub/readme.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: out1.path))
        XCTAssertEqual(sha(f1), sha(out1))
        XCTAssertEqual(sha(f2), sha(out2))
        let mtime = Int64(((try? FileManager.default.attributesOfItem(atPath: out1.path)[.modificationDate]) as? Date ?? Date()).timeIntervalSince1970)
        XCTAssertEqual(mtime, 1_700_000_000, accuracy: 2)
        XCTAssertEqual(done?.items[0].sha256, sha(out1))
    }

    func testWindowsToAndroidTransferWithLargeFile() {
        let (a, b, _, lb) = pairedPair("x2", 21130, autoAccept: true)
        defer { a.stop(); b.stop() }
        b.updateSettings { $0.destDir = b.store.dir.appendingPathComponent("inbox").path }
        let srcDir = tmpDir("src2")
        let big = randomFile(srcDir, "movie.bin", 9 * 1024 * 1024 + 12345, seed: 7)
        let rec = a.queueTransfer(peerId: b.identity.deviceId, kind: "file", sources: [FileSource(big, "Videos/movie.bin")])
        let done = lb.waitFinished(rec.id, timeoutMs: 180_000)
        XCTAssertEqual(done?.status, TransferStatus.DONE)
        let out = b.destRoot().appendingPathComponent("Videos/movie.bin")
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.path))
        XCTAssertEqual(sha(big), sha(out))
    }

    func testDuplicateFilesAreSkippedOnSecondMove() {
        let (a, b, la, _) = pairedPair("x3", 21140, autoAccept: true)
        defer { a.stop(); b.stop() }
        let src = randomFile(tmpDir("src3"), "dup.txt", 5000)
        let r1 = b.queueTransfer(peerId: a.identity.deviceId, kind: "file", sources: [FileSource(src, "Docs/dup.txt")])
        XCTAssertEqual(la.waitFinished(r1.id)?.status, TransferStatus.DONE)
        let r2 = b.queueTransfer(peerId: a.identity.deviceId, kind: "file", sources: [FileSource(src, "Docs/dup.txt")])
        let done2 = la.waitFinished(r2.id)
        XCTAssertEqual(done2?.status, TransferStatus.DONE)
        XCTAssertEqual(done2?.items[0].status, ItemStatus.SKIPPED)
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.destRoot().appendingPathComponent("Docs/dup (2).txt").path))
    }

    func testDifferentFileWithSameNameGetsNewName() {
        let (a, b, la, _) = pairedPair("x4", 21150, autoAccept: true)
        defer { a.stop(); b.stop() }
        let srcDir = tmpDir("src4")
        let f1 = srcDir.appendingPathComponent("report.txt")
        let f2 = srcDir.appendingPathComponent("report (2).txt")
        try! Data("first version".utf8).write(to: f1)
        try! Data("second version, different length".utf8).write(to: f2)
        let r1 = b.queueTransfer(peerId: a.identity.deviceId, kind: "file", sources: [FileSource(f1, "Docs/report.txt")])
        XCTAssertEqual(la.waitFinished(r1.id)?.status, TransferStatus.DONE)
        let r2 = b.queueTransfer(peerId: a.identity.deviceId, kind: "file", sources: [FileSource(f2, "Docs/report.txt")])
        XCTAssertEqual(la.waitFinished(r2.id)?.status, TransferStatus.DONE)
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.destRoot().appendingPathComponent("Docs/report.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.destRoot().appendingPathComponent("Docs/report (2).txt").path))
    }

    func testTransferResumesFromPartialFile() {
        let (a, b, la, lb) = pairedPair("x5", 21160, autoAccept: true)
        defer { a.stop(); b.stop() }
        let src = randomFile(tmpDir("src5"), "resume.bin", 600_000, seed: 9)
        let id = UUID().uuidString.lowercased()
        let partialDir = a.destRoot().appendingPathComponent(".swavo-partial").appendingPathComponent(id)
        try! FileManager.default.createDirectory(at: partialDir, withIntermediateDirectories: true)
        let size = (try? FileManager.default.attributesOfItem(atPath: src.path)[.size] as? NSNumber)?.int64Value ?? 0
        let part = partialDir.appendingPathComponent("0_\(size).part")
        let head = try! Data(contentsOf: src).prefix(250_000)
        try! Data(head).write(to: part)
        XCTAssertEqual((try? FileManager.default.attributesOfItem(atPath: part.path)[.size] as? NSNumber)?.int64Value, 250_000)
        let rec = b.queueTransfer(peerId: a.identity.deviceId, kind: "file", sources: [FileSource(src, "big/resume.bin")], forcedId: id)
        let done = la.waitFinished(rec.id)
        if done == nil {
            print("RESUME A:", a.transfers.map { "\($0.id) \($0.direction) \($0.status) [\($0.items.map { "\($0.status) \($0.bytes) \($0.error)" })] err=\($0.error)" })
            print("RESUME B:", b.transfers.map { "\($0.id) \($0.direction) \($0.status) [\($0.items.map { "\($0.status) \($0.bytes) \($0.error)" })] err=\($0.error)" })
            print("RESUME LOGS A:", la.logs.suffix(12))
            print("RESUME LOGS B:", lb.logs.suffix(12))
        }
        XCTAssertEqual(done?.status, TransferStatus.DONE)
        let out = a.destRoot().appendingPathComponent("big/resume.bin")
        XCTAssertEqual(sha(src), sha(out))
        XCTAssertFalse(FileManager.default.fileExists(atPath: part.path))
    }

    func testManualOfferAcceptAndReject() {
        let la = Recorder()
        let lb = Recorder()
        let a = node(tmpDir("ma"), "ProBook", "windows", la, listen: 21170, discovery: 21180)
        let b = node(tmpDir("ma2"), "Pixel", "android", lb, listen: 21171, discovery: 21181)
        defer { a.stop(); b.stop() }
        XCTAssertNotNil(pair(a, b))
        XCTAssertTrue(waitFor { a.isConnected(b.identity.deviceId) && b.isConnected(a.identity.deviceId) })
        let src = randomFile(tmpDir("msrc"), "hello.txt", 300)
        let r1 = b.queueTransfer(peerId: a.identity.deviceId, kind: "file", sources: [FileSource(src, "hello.txt")])
        XCTAssertTrue(waitFor { la.offers.contains { $0.id == r1.id } })
        a.respondToOffer(r1.id, accept: true)
        XCTAssertEqual(la.waitFinished(r1.id)?.status, TransferStatus.DONE)
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.destRoot().appendingPathComponent("hello.txt").path))
        let r2 = b.queueTransfer(peerId: a.identity.deviceId, kind: "file", sources: [FileSource(src, "nope.txt")])
        XCTAssertTrue(waitFor { la.offers.contains { $0.id == r2.id } })
        a.respondToOffer(r2.id, accept: false)
        let done2 = la.waitFinished(r2.id)
        XCTAssertTrue(done2?.status == TransferStatus.CANCELLED || done2?.status == TransferStatus.FAILED)
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.destRoot().appendingPathComponent("nope.txt").path))
    }

    func testTransferCancelStopsSender() {
        let (a, b, _, lb) = pairedPair("cx", 21190, autoAccept: true)
        defer { a.stop(); b.stop() }
        let src = randomFile(tmpDir("csrc"), "huge.bin", 6 * 1024 * 1024, seed: 3)
        let rec = b.queueTransfer(peerId: a.identity.deviceId, kind: "file", sources: [FileSource(src, "huge.bin")])
        XCTAssertTrue(waitFor(3000) { a.transfers.contains { $0.id == rec.id } })
        a.cancelTransfer(rec.id)
        let done = lb.waitFinished(rec.id, timeoutMs: 60_000)
        XCTAssertNotNil(done)
        XCTAssertTrue(done?.status == TransferStatus.CANCELLED || done?.status == TransferStatus.FAILED)
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.destRoot().appendingPathComponent("huge.bin").path))
    }

    // ---------------------------------------------------------------- clipboard

    func testClipboardOnlyFlowsWhenEnabledAndFiltersSecrets() {
        let la = Recorder()
        let lb = Recorder()
        let a = node(tmpDir("ca"), "ProBook", "windows", la, listen: 21201, discovery: 21221)
        let b = node(tmpDir("cb"), "Pixel", "android", lb, listen: 21202, discovery: 21222)
        defer { a.stop(); b.stop() }
        XCTAssertNotNil(pair(a, b))
        XCTAssertTrue(waitFor { a.isConnected(b.identity.deviceId) && b.isConnected(a.identity.deviceId) })
        // Off by default: nothing is sent.
        XCTAssertFalse(b.sendClipboard("hello from the phone"))
        usleep(300_000)
        XCTAssertTrue(la.clips.isEmpty)
        a.updateSettings { $0.clipboardEnabled = true }
        b.updateSettings { $0.clipboardEnabled = true }
        XCTAssertTrue(b.sendClipboard("hello from the phone"))
        XCTAssertTrue(waitFor { la.clips.contains { $0.text == "hello from the phone" } })
        // Sensitive things never leave the device automatically.
        XCTAssertFalse(b.sendClipboard("429118"))
        XCTAssertFalse(b.sendClipboard("Your verification code is 221133"))
        XCTAssertFalse(b.sendClipboard("password: correct horse"))
        usleep(400_000)
        XCTAssertEqual(la.clips.count, 1)
        XCTAssertTrue(a.clipHistory.contains { $0.text == "hello from the phone" })
        // Windows -> Android
        XCTAssertTrue(a.sendClipboard("from the laptop"))
        XCTAssertTrue(waitFor { lb.clips.contains { $0.text == "from the laptop" } })
        // Receiver with clipboard disabled rejects
        a.updateSettings { $0.clipboardEnabled = false }
        _ = b.sendClipboard("should not arrive")
        usleep(500_000)
        XCTAssertFalse(la.clips.contains { $0.text == "should not arrive" })
        XCTAssertFalse(a.clipHistory.contains { $0.text == "should not arrive" })
    }

    // ---------------------------------------------------------------- gallery, move, screenshot

    func testGalleryBrowsingAndThumbnailsAndSelectivePull() {
        let galleryDir = tmpDir("gal")
        _ = randomFile(galleryDir, "beach.jpg", 40_000, seed: 5)
        _ = randomFile(galleryDir, "clip.mp4", 60_000, seed: 6)
        _ = randomFile(galleryDir, "notes.txt", 10, seed: 7)
        let (a, b, la, _) = pairedPair("g", 21230, autoAccept: true, galleryDir: galleryDir)
        defer { a.stop(); b.stop() }
        let page = a.galleryList(peerId: b.identity.deviceId, offset: 0, limit: 10)
        XCTAssertEqual(page?.total, 2)
        let photo = page?.items.first { $0.kind == "photo" }
        let video = page?.items.first { $0.kind == "video" }
        XCTAssertEqual(photo?.name, "beach.jpg")
        XCTAssertEqual(video?.name, "clip.mp4")
        let search = a.galleryList(peerId: b.identity.deviceId, offset: 0, limit: 10, query: "clip")
        XCTAssertEqual(search?.total, 1)
        let thumb = a.galleryThumb(peerId: b.identity.deviceId, mediaId: photo!.id)
        XCTAssertEqual(thumb?.count, 32_768)
        let tid = a.pull(peerId: b.identity.deviceId, kind: "gallery", refs: [MoveRef("gallery", photo!.id)])
        XCTAssertNotNil(tid)
        let done = la.waitFinished(tid!)
        XCTAssertEqual(done?.status, TransferStatus.DONE)
        let out = a.destRoot().appendingPathComponent("Gallery/beach.jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.destRoot().appendingPathComponent("Gallery/clip.mp4").path))
        XCTAssertEqual(sha(galleryDir.appendingPathComponent("beach.jpg")), sha(out))
    }

    func testMoveCategoriesAndSelectiveMove() {
        let moveDir = tmpDir("mv")
        _ = randomFile(moveDir, "trips/paris.jpg", 120_000, seed: 11)
        _ = randomFile(moveDir, "trips/rome.png", 80_000, seed: 12)
        _ = randomFile(moveDir, "docs/cv.pdf", 30_000, seed: 13)
        _ = randomFile(moveDir, "recordings/memo.m4a", 20_000, seed: 14)
        let (a, b, la, _) = pairedPair("mv", 21240, autoAccept: true, moveDir: moveDir)
        defer { a.stop(); b.stop() }
        let cats = a.moveCategories(peerId: b.identity.deviceId)
        XCTAssertNotNil(cats)
        let photos = cats?.first { $0.id == "photos" }
        XCTAssertEqual(photos?.count, 2)
        XCTAssertEqual(photos?.bytes, 200_000)
        XCTAssertEqual(cats?.first { $0.id == "documents" }?.count, 1)
        XCTAssertEqual(cats?.first { $0.id == "audio" }?.count, 1)
        let items = a.moveItems(peerId: b.identity.deviceId, category: "photos", offset: 0, limit: 100)
        XCTAssertEqual(items?.total, 2)
        let tid = a.pull(peerId: b.identity.deviceId, kind: "move", refs: [MoveRef("photos", items!.items[0].id)])
        XCTAssertNotNil(tid)
        let done = la.waitFinished(tid!)
        XCTAssertEqual(done?.status, TransferStatus.DONE)
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.destRoot().appendingPathComponent(items!.items[0].relPath).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.destRoot().appendingPathComponent(items!.items[1].relPath).path))
    }

    func testScreenshotNoticeAndPullToScreenshotFolder() {
        let galleryDir = tmpDir("shots")
        let shot = randomFile(galleryDir, "Screenshot_20261226.png", 55_000, seed: 21)
        let (a, b, la, _) = pairedPair("ss", 21250, autoAccept: true, galleryDir: galleryDir)
        defer { a.stop(); b.stop() }
        let outDir = a.store.dir.appendingPathComponent("shots-out")
        a.updateSettings { $0.screenshotDir = outDir.path }
        let attrs = try! FileManager.default.attributesOfItem(atPath: shot.path)
        let size = (attrs[.size] as! NSNumber).int64Value
        let mtime = Int64((attrs[.modificationDate] as! Date).timeIntervalSince1970 * 1000)
        let notice = ScreenshotNotice(shot.path, shot.lastPathComponent, size, mtime)
        XCTAssertTrue(b.notifyScreenshot(notice))
        XCTAssertTrue(waitFor { la.screenshots.contains { $0.name == shot.lastPathComponent } })
        let tid = a.requestScreenshot(peerId: b.identity.deviceId, notice: notice)
        XCTAssertNotNil(tid)
        let done = la.waitFinished(tid!)
        XCTAssertEqual(done?.status, TransferStatus.DONE)
        let out = outDir.appendingPathComponent(shot.lastPathComponent)
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.path))
        XCTAssertEqual(sha(shot), sha(out))
    }

    func testAccountsOnlySharedWhenAuthorised() {
        let la = Recorder()
        let lb = Recorder()
        let a = node(tmpDir("ga"), "ProBook", "windows", la, listen: 21260, discovery: 21280)
        let b = node(tmpDir("gb"), "Pixel", "android", lb, listen: 21261, discovery: 21281, accounts: FsAccounts([GoogleAccount("ayo@example.com", "Ayo")]))
        defer { a.stop(); b.stop() }
        XCTAssertNotNil(pair(a, b))
        XCTAssertTrue(waitFor { a.isConnected(b.identity.deviceId) && b.isConnected(a.identity.deviceId) })
        XCTAssertNil(a.googleAccounts(peerId: b.identity.deviceId), "not authorised by default")
        b.updateSettings { $0.shareGoogleAccounts = true }
        let list = a.googleAccounts(peerId: b.identity.deviceId)
        XCTAssertEqual(list?.count, 1)
        XCTAssertEqual(list?[0].email, "ayo@example.com")
    }

    func testSettingsPersistAcrossRestart() {
        let dir = tmpDir("persist")
        let n1 = node(dir, "My Laptop", "windows", Recorder(), listen: 21270, discovery: 21290)
        n1.updateSettings { s in
            s.clipboardEnabled = true
            s.screenshotAutoAccept = true
            s.destDir = dir.appendingPathComponent("moved").path
            s.deviceName = "HP ProBook"
        }
        n1.stop()
        let n2 = SwavoNode(store: StateStore(dir), platform: "windows", defaultName: "fallback", tls: defaultTlsProvider())
        XCTAssertEqual(n2.settings.deviceName, "HP ProBook")
        XCTAssertTrue(n2.settings.clipboardEnabled)
        XCTAssertTrue(n2.settings.screenshotAutoAccept)
        XCTAssertEqual(n2.settings.destDir, dir.appendingPathComponent("moved").path)
        XCTAssertEqual(n1.identity.deviceId, n2.identity.deviceId)
        XCTAssertEqual(n1.identity.fingerprint, n2.identity.fingerprint)
    }
}
