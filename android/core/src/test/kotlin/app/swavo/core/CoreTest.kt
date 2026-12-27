package app.swavo.core

import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.nio.file.Files
import java.security.MessageDigest
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class CoreTest {
    private fun tmpDir(prefix: String): File = Files.createTempDirectory(prefix).toFile()

    // ---------------------------------------------------------------- crypto vectors

    @Test
    fun hkdfMatchesRfc5869Vector() {
        // RFC 5869 test case 1
        val ikm = ByteArray(22) { 0x0b }
        val salt = Crypto.unhex("000102030405060708090a0b0c")
        val info = Crypto.unhex("f0f1f2f3f4f5f6f7f8f9")
        val okm = Crypto.hkdf(ikm, salt, info, 42)
        assertEquals("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865", Crypto.hex(okm))
    }

    @Test
    fun selfSignedCertificateIsValidX509() {
        val kp = Crypto.ecKeyPair()
        val der = Crypto.selfSignedCert(kp, "SWAVO test")
        val cert = CertificateFactory.getInstance("X.509").generateCertificate(ByteArrayInputStream(der)) as X509Certificate
        cert.checkValidity()
        cert.verify(kp.public)
        assertEquals("CN=SWAVO test", cert.subjectX500Principal.name)
        assertEquals(Crypto.sha256Hex(der), Crypto.fingerprint(der))
    }

    @Test
    fun ecdhDerivesTheSameSecret() {
        val a = Crypto.ecKeyPair()
        val b = Crypto.ecKeyPair()
        val sa = Crypto.ecdh(a.private, b.public)
        val sb = Crypto.ecdh(b.private, a.public)
        assertArrayEquals(sa, sb)
        // public keys survive SPKI round trip
        assertEquals(a.public, Crypto.publicKeyFromSpki(a.public.encoded))
    }

    @Test
    fun tlsHandshakeExposesVerifiableFingerprints() {
        val dirA = tmpDir("tlsA")
        val dirB = tmpDir("tlsB")
        val idA = StateStore(dirA).loadIdentity("A", "windows")
        val idB = StateStore(dirB).loadIdentity("B", "android")
        val ctx = Tls.serverContext(idA)
        val server = ctx.serverSocketFactory.createServerSocket(0) as javax.net.ssl.SSLServerSocket
        val port = server.localPort
        val accepted = CountDownLatch(1)
        var serverSideFp = ""
        Thread {
            val s = server.accept() as javax.net.ssl.SSLSocket
            val c = Tls.startServer(s)
            serverSideFp = c.remoteFingerprint
            accepted.countDown()
            c.close()
        }.start()
        val client = Tls.connect("127.0.0.1", port, idB)
        assertEquals(idA.fingerprint, client.remoteFingerprint)
        assertTrue(accepted.await(5, TimeUnit.SECONDS))
        assertEquals(idB.fingerprint, serverSideFp)
        client.close()
        server.close()
    }

    // ---------------------------------------------------------------- pure helpers

    @Test
    fun pathsAreSanitised() {
        assertEquals("Photos/DCIM/IMG_1.jpg", Paths.safeRel("Photos/DCIM/IMG_1.jpg"))
        assertNull(Paths.safeRel("../etc/passwd"))
        assertNull(Paths.safeRel("a/../../b"))
        assertEquals("weird_/a_b_.txt", Paths.safeRel("weird:/a?b?.txt"))
        assertEquals("_CON.txt", Paths.safeSegment("CON.txt"))
        assertEquals("file", Paths.safeSegment("   "))
        assertNull(Paths.safeRel("C:/Windows/system.ini"))
    }

    @Test
    fun clipboardFilterBlocksSecrets() {
        assertTrue(ClipboardFilter.looksSensitive("482913"))
        assertTrue(ClipboardFilter.looksSensitive("Your verification code is 991122"))
        assertTrue(ClipboardFilter.looksSensitive("Password: hunter2"))
        assertFalse(ClipboardFilter.looksSensitive("meet me at the usual place"))
        assertFalse(ClipboardFilter.looksSensitive("https://github.com/ayoistooslick/swavo"))
    }

    // ---------------------------------------------------------------- node helpers

    class Recorder : NodeListener {
        val paired = java.util.concurrent.CopyOnWriteArrayList<PeerRecord>()
        val connections = java.util.concurrent.CopyOnWriteArrayList<Pair<Boolean, String>>()
        val offers = java.util.concurrent.CopyOnWriteArrayList<TransferRecord>()
        val clips = java.util.concurrent.CopyOnWriteArrayList<ClipEntry>()
        val screenshots = java.util.concurrent.CopyOnWriteArrayList<ScreenshotNotice>()
        val finished = java.util.concurrent.CopyOnWriteArrayList<TransferRecord>()
        val pairingResults = java.util.concurrent.CopyOnWriteArrayList<Pair<Boolean, String>>()
        val logs = java.util.concurrent.CopyOnWriteArrayList<String>()
        val transferLock = Object()
        override fun onLog(line: String) { logs.add(line) }

        override fun onPaired(peer: PeerRecord) { paired.add(peer) }
        override fun onConnection(peer: PeerRecord, connected: Boolean) { connections.add(Pair(connected, peer.deviceId)) }
        override fun onTransfer(transfer: TransferRecord) {
            if (transfer.status == TransferStatus.DONE || transfer.status == TransferStatus.PARTIAL || transfer.status == TransferStatus.FAILED || transfer.status == TransferStatus.CANCELLED) {
                synchronized(transferLock) { finished.removeAll { it.id == transfer.id }; finished.add(transfer); transferLock.notifyAll() }
            }
        }
        override fun onOffer(transfer: TransferRecord) { offers.add(transfer) }
        override fun onClipboard(entry: ClipEntry, incoming: Boolean) { clips.add(entry) }
        override fun onScreenshot(peerId: String, notice: ScreenshotNotice) { screenshots.add(notice) }
        override fun onPairingResult(ok: Boolean, peer: PeerRecord?, error: String) { pairingResults.add(Pair(ok, error)) }

        fun waitFinished(id: String, timeoutMs: Long = 20_000): TransferRecord? {
            val deadline = System.currentTimeMillis() + timeoutMs
            synchronized(transferLock) {
                while (true) {
                    finished.firstOrNull { it.id == id }?.let { return it }
                    val remain = deadline - System.currentTimeMillis()
                    if (remain <= 0) return null
                    transferLock.wait(remain)
                }
            }
        }

        fun waitConnected(deviceId: String, timeoutMs: Long = 10_000): Boolean {
            val deadline = System.currentTimeMillis() + timeoutMs
            while (System.currentTimeMillis() < deadline) {
                val last = connections.lastOrNull { it.second == deviceId }
                if (last != null && last.first) return true
                Thread.sleep(50)
            }
            return false
        }
    }

    private fun node(
        dir: File, name: String, platform: String, listener: NodeListener,
        listen: Int, discovery: Int, gallery: GalleryProvider? = null, move: MoveProvider? = null, accounts: AccountProvider? = null,
    ): SwavoNode {
        val n = SwavoNode(StateStore(dir), platform, name, listener, gallery, move, accounts)
        n.updateSettings { it.listenPort = listen; it.discoveryPort = discovery; it.destDir = File(dir, "dest").absolutePath }
        n.start()
        return n
    }

    private fun pair(a: SwavoNode, b: SwavoNode, errorCode: String? = null): PeerRecord? {
        val session = a.startPairing()
        return b.joinPairing("127.0.0.1", a.settings.listenPort, session.sessionId, errorCode ?: session.code)
    }

    private fun waitFor(timeoutMs: Long = 10_000, cond: () -> Boolean): Boolean {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            if (cond()) return true
            Thread.sleep(50)
        }
        return cond()
    }

    private fun sha(path: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        path.inputStream().use { ins -> val buf = ByteArray(65536); while (true) { val n = ins.read(buf); if (n < 0) break; md.update(buf, 0, n) } }
        return Crypto.hex(md.digest())
    }

    private fun randomFile(dir: File, name: String, size: Int, seed: Long = 42): File {
        val f = File(dir, name)
        f.parentFile?.mkdirs()
        val rnd = java.util.Random(seed)
        val buf = ByteArray(65536)
        f.outputStream().use { out ->
            var left = size
            while (left > 0) { rnd.nextBytes(buf); val n = minOf(left, buf.size); out.write(buf, 0, n); left -= n }
        }
        return f
    }

    // ---------------------------------------------------------------- pairing & auth

    @Test
    fun pairingWithWrongCodeFailsAndRightCodePairs() {
        val la = Recorder(); val lb = Recorder()
        val a = node(tmpDir("a"), "ProBook", "windows", la, 21101, 21111)
        val b = node(tmpDir("b"), "Pixel", "android", lb, 21102, 21112)
        try {
            assertNull(pair(a, b, "000000".let { if (it == a.currentPairing()?.code) "111111" else it }))
            assertEquals(1, lb.pairingResults.size)
            assertFalse(lb.pairingResults[0].first)
            assertTrue(a.peers.isEmpty())
            val peer = pair(a, b)
            assertNotNull(peer)
            assertEquals("ProBook", peer!!.name)
            assertEquals("windows", peer.platform)
            assertEquals(a.identity.fingerprint, peer.fingerprint)
            assertTrue(waitFor { a.isConnected(b.identity.deviceId) && b.isConnected(a.identity.deviceId) })
            assertEquals(32, Crypto.unhex(a.peers[0].linkKey).size)
            assertEquals(a.peers[0].linkKey, b.peers[0].linkKey)
        } finally { a.stop(); b.stop() }
    }

    @Test
    fun supportFunctions() {
        // silence "unused" for helpers used by other tests
        assertTrue(waitFor(100) { true })
    }

    @Test
    fun pairedDevicesReconnectAfterDisconnect() {
        val la = Recorder(); val lb = Recorder()
        val dirA = tmpDir("ra"); val dirB = tmpDir("rb")
        val a = node(dirA, "ProBook", "windows", la, 21103, 21113)
        val b = node(dirB, "Pixel", "android", lb, 21104, 21114)
        try {
            assertNotNull(pair(a, b))
            assertTrue(waitFor { a.isConnected(b.identity.deviceId) && b.isConnected(a.identity.deviceId) })
            // Restart B (new process would be the same). A should reconnect when B is reachable again.
            b.stop()
            assertTrue(waitFor { !a.isConnected(b.identity.deviceId) })
            val lb2 = Recorder()
            val b2 = node(dirB, "Pixel", "android", lb2, 21104, 21114)
            try {
                assertTrue("A reconnects to restarted B", waitFor(15_000) { a.isConnected(b2.identity.deviceId) && b2.isConnected(a.identity.deviceId) })
                // pairing survives restart
                assertEquals(1, b2.peers.size)
            } finally { b2.stop() }
        } finally { a.stop(); b.stop() }
    }

    @Test
    fun revokedPeerCannotReconnectOrSend() {
        val la = Recorder(); val lb = Recorder()
        val a = node(tmpDir("va"), "ProBook", "windows", la, 21105, 21115)
        val b = node(tmpDir("vb"), "Pixel", "android", lb, 21106, 21116)
        try {
            assertNotNull("revoke test pairing failed: " + lb.pairingResults + " " + la.logs + lb.logs, pair(a, b))
            assertTrue(waitFor { a.isConnected(b.identity.deviceId) && b.isConnected(a.identity.deviceId) })
            a.revokePeer(b.identity.deviceId)
            assertTrue(a.peers.isEmpty())
            assertTrue(waitFor { !a.isConnected(b.identity.deviceId) && !b.isConnected(a.identity.deviceId) })
            // B keeps trying to reconnect with its old link key; A must keep rejecting it.
            Thread.sleep(3500)
            assertFalse(a.isConnected(b.identity.deviceId))
            assertFalse(a.connectPeer(b.identity.deviceId))
            // Direct transfer also fails to arrive at A.
            val src = randomFile(tmpDir("src"), "secret.txt", 2048)
            val rec = b.queueTransfer(a.identity.deviceId, "file", listOf(FileSource(src)))
            val done = lb.waitFinished(rec.id, 4000)
            assertNull("revoked transfer must not complete", done)
            assertFalse(File(a.destRoot(), "secret.txt").exists())
        } finally { a.stop(); b.stop() }
    }

    // ---------------------------------------------------------------- transfers

    private fun pairedPair(tag: String, base: Int, autoAccept: Boolean, moveDir: File? = null, galleryDir: File? = null): Triple<SwavoNode, SwavoNode, Pair<Recorder, Recorder>> {
        val la = Recorder(); val lb = Recorder()
        val a = node(tmpDir("${tag}w"), "ProBook", "windows", la, base, base + 10)
        val b = node(tmpDir("${tag}a"), "Pixel", "android", lb, base + 1, base + 11, move = moveDir?.let { FsMove(it) }, gallery = galleryDir?.let { FsGallery(it) })
        if (autoAccept) { a.updateSettings { it.autoAcceptFiles = true }; b.updateSettings { it.autoAcceptFiles = true } }
        assertNotNull("pairing failed: results=" + lb.pairingResults + " logs=" + la.logs + lb.logs + " peers=" + a.peers.size + "/" + b.peers.size, pair(a, b))
        assertTrue(waitFor { a.isConnected(b.identity.deviceId) && b.isConnected(a.identity.deviceId) })
        return Triple(a, b, Pair(la, lb))
    }

    @Test
    fun androidToWindowsFileTransferVerifiesIntegrityAndMetadata() {
        val (a, b, recs) = pairedPair("x1", 21120, true)
        try {
            val srcDir = tmpDir("src1")
            val f1 = randomFile(srcDir, "photo.jpg", 300_000, 1)
            val f2 = randomFile(srcDir, "notes/sub/readme.txt", 1024, 2)
            f1.setLastModified(1_700_000_000_000L)
            val rec = b.queueTransfer(a.identity.deviceId, "file", listOf(FileSource(f1, "DCIM/Camera/photo.jpg"), FileSource(f2, "notes/sub/readme.txt")))
            val done = recs.first.waitFinished(rec.id)!!
            assertEquals(TransferStatus.DONE, done.status)
            val out1 = File(a.destRoot(), "DCIM/Camera/photo.jpg")
            val out2 = File(a.destRoot(), "notes/sub/readme.txt")
            assertTrue(out1.isFile); assertTrue(out2.isFile)
            assertEquals(sha(f1), sha(out1))
            assertEquals(sha(f2), sha(out2))
            assertEquals(1_700_000_000_000L, out1.lastModified())
            assertEquals(done.items[0].sha256, sha(out1))
        } finally { a.stop(); b.stop() }
    }

    @Test
    fun windowsToAndroidTransferWithLargeFile() {
        val (a, b, recs) = pairedPair("x2", 21130, true)
        try {
            b.updateSettings { it.destDir = File(b.store.dir, "inbox").absolutePath }
            val srcDir = tmpDir("src2")
            val big = randomFile(srcDir, "movie.bin", 9 * 1024 * 1024 + 12345, 7)
            val rec = a.queueTransfer(b.identity.deviceId, "file", listOf(FileSource(big, "Videos/movie.bin")))
            val done = recs.second.waitFinished(rec.id)!!
            assertEquals(TransferStatus.DONE, done.status)
            val out = File(b.destRoot(), "Videos/movie.bin")
            assertTrue(out.isFile)
            assertEquals(sha(big), sha(out))
            assertEquals(big.length(), out.length())
        } finally { a.stop(); b.stop() }
    }

    @Test
    fun duplicateFilesAreSkippedOnSecondMove() {
        val (a, b, recs) = pairedPair("x3", 21140, true)
        try {
            val src = randomFile(tmpDir("src3"), "dup.txt", 5000)
            val r1 = b.queueTransfer(a.identity.deviceId, "file", listOf(FileSource(src, "Docs/dup.txt")))
            assertEquals(TransferStatus.DONE, recs.first.waitFinished(r1.id)!!.status)
            val r2 = b.queueTransfer(a.identity.deviceId, "file", listOf(FileSource(src, "Docs/dup.txt")))
            val done2 = recs.first.waitFinished(r2.id)!!
            assertEquals(TransferStatus.DONE, done2.status)
            assertEquals(ItemStatus.SKIPPED, done2.items[0].status)
            assertFalse(File(a.destRoot(), "Docs/dup (2).txt").exists())
        } finally { a.stop(); b.stop() }
    }

    @Test
    fun differentFileWithSameNameGetsNewName() {
        val (a, b, recs) = pairedPair("x4", 21150, true)
        try {
            val srcDir = tmpDir("src4")
            val f1 = File(srcDir, "report.txt").also { it.writeText("first version") }
            val f2 = File(srcDir, "report (2).txt").also { it.writeText("second version, different length") }
            val r1 = b.queueTransfer(a.identity.deviceId, "file", listOf(FileSource(f1, "Docs/report.txt")))
            assertEquals(TransferStatus.DONE, recs.first.waitFinished(r1.id)!!.status)
            val r2 = b.queueTransfer(a.identity.deviceId, "file", listOf(FileSource(f2, "Docs/report.txt")))
            assertEquals(TransferStatus.DONE, recs.first.waitFinished(r2.id)!!.status)
            assertTrue(File(a.destRoot(), "Docs/report.txt").isFile)
            assertTrue(File(a.destRoot(), "Docs/report (2).txt").isFile)
        } finally { a.stop(); b.stop() }
    }

    @Test
    fun transferResumesFromPartialFile() {
        val (a, b, recs) = pairedPair("x5", 21160, true)
        try {
            val srcDir = tmpDir("src5")
            val src = randomFile(srcDir, "resume.bin", 600_000, 9)
            val id = UUID.randomUUID().toString()
            // Simulate an interrupted earlier attempt: the first 250000 bytes already sit in the partial dir.
            val partialDir = File(a.destRoot(), ".swavo-partial/$id").also { it.mkdirs() }
            val part = File(partialDir, "0_${src.length()}.part")
            src.inputStream().use { ins ->
                part.outputStream().use { out ->
                    val buf = ByteArray(250_000)
                    var off = 0
                    while (off < buf.size) { val n = ins.read(buf, off, buf.size - off); if (n < 0) break; off += n }
                    out.write(buf, 0, off)
                }
            }
            assertEquals(250_000L, part.length())
            val rec = b.queueTransfer(a.identity.deviceId, "file", listOf(FileSource(src, "big/resume.bin")), id)
            val done = recs.first.waitFinished(rec.id)!!
            assertEquals(TransferStatus.DONE, done.status)
            val out = File(a.destRoot(), "big/resume.bin")
            assertEquals(sha(src), sha(out))
            assertFalse(part.exists())
        } finally { a.stop(); b.stop() }
    }

    @Test
    fun manualOfferAcceptAndReject() {
        val la = Recorder(); val lb = Recorder()
        val a = node(tmpDir("ma"), "ProBook", "windows", la, 21170, 21180)
        val b = node(tmpDir("ma2"), "Pixel", "android", lb, 21171, 21181)
        try {
            assertNotNull(pair(a, b))
            assertTrue(waitFor { a.isConnected(b.identity.deviceId) && b.isConnected(a.identity.deviceId) })
            val src = randomFile(tmpDir("msrc"), "hello.txt", 300)
            // autoAccept is off on both sides: Windows waits for the user
            val r1 = b.queueTransfer(a.identity.deviceId, "file", listOf(FileSource(src, "hello.txt")))
            assertTrue(waitFor { la.offers.any { it.id == r1.id } })
            a.respondToOffer(r1.id, true)
            assertEquals(TransferStatus.DONE, la.waitFinished(r1.id)!!.status)
            assertTrue(File(a.destRoot(), "hello.txt").isFile)
            val r2 = b.queueTransfer(a.identity.deviceId, "file", listOf(FileSource(src, "nope.txt")))
            assertTrue(waitFor { la.offers.any { it.id == r2.id } })
            a.respondToOffer(r2.id, false)
            val done2 = la.waitFinished(r2.id)!!
            assertTrue(done2.status == TransferStatus.CANCELLED || done2.status == TransferStatus.FAILED)
            assertFalse(File(a.destRoot(), "nope.txt").exists())
        } finally { a.stop(); b.stop() }
    }

    @Test
    fun transferCancelStopsSender() {
        // Manual accept so the cancel below cannot race a fast loopback transfer: the receiver cancels
        // the offered transfer before any byte streams, and the sender must abort its outgoing record.
        val (a, b, recs) = pairedPair("cx", 21190, false)
        try {
            val src = randomFile(tmpDir("csrc"), "huge.bin", 6 * 1024 * 1024, 3)
            val rec = b.queueTransfer(a.identity.deviceId, "file", listOf(FileSource(src, "huge.bin")))
            assertTrue("offer never arrived", waitFor(5000) { a.transfers.any { it.id == rec.id } })
            a.cancelTransfer(rec.id)
            val done = recs.second.waitFinished(rec.id, 15_000)
            assertNotNull(done)
            assertTrue(done!!.status == TransferStatus.CANCELLED || done.status == TransferStatus.FAILED)
            assertFalse(File(a.destRoot(), "huge.bin").exists())
        } finally { a.stop(); b.stop() }
    }

    // ---------------------------------------------------------------- clipboard

    @Test
    fun clipboardOnlyFlowsWhenEnabledAndFiltersSecrets() {
        val la = Recorder(); val lb = Recorder()
        val a = node(tmpDir("ca"), "ProBook", "windows", la, 21201, 21221)
        val b = node(tmpDir("cb"), "Pixel", "android", lb, 21202, 21222)
        try {
            assertNotNull(pair(a, b))
            assertTrue(waitFor { a.isConnected(b.identity.deviceId) && b.isConnected(a.identity.deviceId) })
            // Off by default: nothing is sent.
            assertFalse(b.sendClipboard("hello from the phone"))
            Thread.sleep(300)
            assertTrue(la.clips.isEmpty())
            a.updateSettings { it.clipboardEnabled = true }
            b.updateSettings { it.clipboardEnabled = true }
            assertTrue(b.sendClipboard("hello from the phone"))
            assertTrue(waitFor { la.clips.any { it.text == "hello from the phone" } })
            // Sensitive things never leave the device automatically.
            assertFalse(b.sendClipboard("429118"))
            assertFalse(b.sendClipboard("Your verification code is 221133"))
            assertFalse(b.sendClipboard("password: correct horse"))
            Thread.sleep(400)
            assertEquals(1, la.clips.size)
            // History holds the received entry only
            assertTrue(a.clipHistory.any { it.text == "hello from the phone" })
            // Windows -> Android
            assertTrue(a.sendClipboard("from the laptop"))
            assertTrue(waitFor { lb.clips.any { it.text == "from the laptop" } })
            // Receiver with clipboard disabled rejects
            a.updateSettings { it.clipboardEnabled = false }
            b.sendClipboard("should not arrive")
            Thread.sleep(500)
            assertFalse("receiver with clipboard off must not surface the clip", la.clips.any { it.text == "should not arrive" })
            assertFalse("receiver with clipboard off must not keep history", a.clipHistory.any { it.text == "should not arrive" })
        } finally { a.stop(); b.stop() }
    }

    // ---------------------------------------------------------------- gallery, move, screenshot

    @Test
    fun galleryBrowsingAndThumbnailsAndSelectivePull() {
        val galleryDir = tmpDir("gal")
        randomFile(galleryDir, "beach.jpg", 40_000, 5)
        randomFile(galleryDir, "clip.mp4", 60_000, 6)
        randomFile(galleryDir, "notes.txt", 10, 7)
        val (a, b, recs) = pairedPair("g", 21230, true, galleryDir = galleryDir)
        try {
            val page = a.galleryList(b.identity.deviceId, 0, 10)!!
            assertEquals(2, page.total)
            val photo = page.items.first { it.kind == "photo" }
            val video = page.items.first { it.kind == "video" }
            assertEquals("beach.jpg", photo.name)
            assertEquals("clip.mp4", video.name)
            val search = a.galleryList(b.identity.deviceId, 0, 10, "clip")!!
            assertEquals(1, search.total)
            val thumb = a.galleryThumb(b.identity.deviceId, photo.id)
            assertNotNull(thumb)
            assertEquals(minOf(40_000L, 32_768L), thumb!!.size.toLong())
            // pull only the photo
            val tid = a.pull(b.identity.deviceId, "gallery", listOf(MoveRef("gallery", photo.id)))
            assertNotNull(tid)
            val done = recs.first.waitFinished(tid!!)!!
            assertEquals(TransferStatus.DONE, done.status)
            assertTrue(File(a.destRoot(), "Gallery/beach.jpg").isFile)
            assertFalse(File(a.destRoot(), "Gallery/clip.mp4").exists())
            assertEquals(sha(File(galleryDir, "beach.jpg")), sha(File(a.destRoot(), "Gallery/beach.jpg")))
        } finally { a.stop(); b.stop() }
    }

    @Test
    fun moveCategoriesAndSelectiveMove() {
        val moveDir = tmpDir("mv")
        randomFile(moveDir, "trips/paris.jpg", 120_000, 11)
        randomFile(moveDir, "trips/rome.png", 80_000, 12)
        randomFile(moveDir, "docs/cv.pdf", 30_000, 13)
        randomFile(moveDir, "recordings/memo.m4a", 20_000, 14)
        val (a, b, recs) = pairedPair("mv", 21240, true, moveDir = moveDir)
        try {
            val cats = a.moveCategories(b.identity.deviceId)
            assertNotNull("moveCategories returned null", cats)
            val ids = cats!!.joinToString(", ") { "${it.id}:${it.count}" }
            val photos = cats.firstOrNull { it.id == "photos" }
            assertNotNull("no photos category in [$ids]", photos)
            assertEquals(2, photos!!.count)
            assertEquals(200_000L, photos.bytes)
            assertEquals(1, cats.firstOrNull { it.id == "documents" }?.count)
            val items = a.moveItems(b.identity.deviceId, "photos", 0, 100)!!
            assertEquals(2, items.total)
            // only bring one of the two photos
            val tid = a.pull(b.identity.deviceId, "move", listOf(MoveRef("photos", items.items[0].id)))
            val done = recs.first.waitFinished(tid!!)!!
            assertEquals(TransferStatus.DONE, done.status)
            assertTrue(File(a.destRoot(), items.items[0].relPath).isFile)
            assertFalse(File(a.destRoot(), items.items[1].relPath).exists())
        } finally { a.stop(); b.stop() }
    }

    @Test
    fun screenshotNoticeAndPullToScreenshotFolder() {
        val galleryDir = tmpDir("shots")
        val shot = randomFile(galleryDir, "Screenshot_20261226.png", 55_000, 21)
        val (a, b, recs) = pairedPair("ss", 21250, true, galleryDir = galleryDir)
        try {
            b.updateSettings { it.screenshotDir = File(a.store.dir, "shots-out").absolutePath }
            // Android announces; Windows auto-accepts (autoAccept in settings + expected incoming)
            val notice = ScreenshotNotice(shot.absolutePath, shot.name, shot.length(), shot.lastModified())
            assertTrue(b.notifyScreenshot(notice))
            assertTrue(waitFor { recs.first.screenshots.any { it.name == shot.name } })
            val tid = a.requestScreenshot(b.identity.deviceId, notice)
            assertNotNull(tid)
            val done = recs.first.waitFinished(tid!!)!!
            assertEquals(TransferStatus.DONE, done.status)
            val out = File(a.screenshotDir(), shot.name)
            assertTrue(out.isFile)
            assertEquals(Crypto.sha256Hex(shot.readBytes()), Crypto.sha256Hex(out.readBytes()))
        } finally { a.stop(); b.stop() }
    }

    @Test
    fun accountsOnlySharedWhenAuthorised() {
        val la = Recorder(); val lb = Recorder()
        val a = node(tmpDir("ga"), "ProBook", "windows", la, 21260, 21280)
        val b = node(tmpDir("gb"), "Pixel", "android", lb, 21261, 21281, accounts = FsAccounts(listOf(GoogleAccount("ayo@example.com", "Ayo"))))
        try {
            assertNotNull(pair(a, b))
            assertTrue(waitFor { a.isConnected(b.identity.deviceId) && b.isConnected(a.identity.deviceId) })
            assertNull("not authorised by default", a.googleAccounts(b.identity.deviceId))
            b.updateSettings { it.shareGoogleAccounts = true }
            val list = a.googleAccounts(b.identity.deviceId)!!
            assertEquals(1, list.size)
            assertEquals("ayo@example.com", list[0].email)
        } finally { a.stop(); b.stop() }
    }

    @Test
    fun settingsPersistAcrossRestart() {
        val dir = tmpDir("persist")
        val l1 = Recorder()
        val n1 = node(dir, "My Laptop", "windows", l1, 21270, 21290)
        n1.updateSettings { it.clipboardEnabled = true; it.screenshotAutoAccept = true; it.destDir = File(dir, "moved").absolutePath; it.deviceName = "HP ProBook" }
        n1.stop()
        val n2 = SwavoNode(StateStore(dir), "windows", "fallback", Recorder())
        assertEquals("HP ProBook", n2.settings.deviceName)
        assertTrue(n2.settings.clipboardEnabled)
        assertTrue(n2.settings.screenshotAutoAccept)
        assertEquals(File(dir, "moved").absolutePath, n2.settings.destDir)
        assertEquals(n1.identity.deviceId, n2.identity.deviceId)
        assertEquals(n1.identity.fingerprint, n2.identity.fingerprint)
    }
}
