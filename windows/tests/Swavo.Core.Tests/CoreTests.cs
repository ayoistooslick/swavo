using System.Collections.Concurrent;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;
using Swavo.Core;
using Xunit;

namespace Swavo.Core.Tests;

public class CoreTests
{
    private sealed class Recorder : INodeListener
    {
        public readonly ConcurrentQueue<PeerRecord> Paired = new();
        public readonly ConcurrentQueue<(bool, string)> Connections = new();
        public readonly ConcurrentQueue<TransferRecord> Offers = new();
        public readonly ConcurrentQueue<ClipEntry> Clips = new();
        public readonly ConcurrentQueue<ScreenshotNotice> Screenshots = new();
        public readonly ConcurrentQueue<TransferRecord> Finished = new();
        public readonly ConcurrentQueue<(bool, string)> PairingResults = new();
        public readonly ConcurrentQueue<string> Logs = new();
        public readonly object FinishLock = new();

        public void OnPaired(PeerRecord peer) => Paired.Enqueue(peer);
        public void OnConnection(PeerRecord peer, bool connected) => Connections.Enqueue((connected, peer.DeviceId));
        public void OnTransfer(TransferRecord t)
        {
            if (t.Status is TransferStatus.Done or TransferStatus.Partial or TransferStatus.Failed or TransferStatus.Cancelled)
            {
                lock (FinishLock)
                {
                    var keep = Finished.Where(f => f.Id != t.Id).ToList();
                    while (Finished.TryDequeue(out _)) { }
                    foreach (var k in keep) Finished.Enqueue(k);
                    Finished.Enqueue(t);
                    Monitor.PulseAll(FinishLock);
                }
            }
        }
        public void OnOffer(TransferRecord t) => Offers.Enqueue(t);
        public void OnClipboard(ClipEntry e, bool incoming) => Clips.Enqueue(e);
        public void OnScreenshot(string peerId, ScreenshotNotice n) => Screenshots.Enqueue(n);
        public void OnPairingResult(bool ok, PeerRecord? peer, string error) => PairingResults.Enqueue((ok, error));
        public void OnLog(string line) => Logs.Enqueue(line);

        public TransferRecord? WaitFinished(string id, int timeoutMs = 20_000)
        {
            var deadline = Environment.TickCount64 + timeoutMs;
            lock (FinishLock)
            {
                while (true)
                {
                    var hit = Finished.FirstOrDefault(f => f.Id == id);
                    if (hit != null) return hit;
                    var remain = deadline - Environment.TickCount64;
                    if (remain <= 0) return null;
                    Monitor.Wait(FinishLock, (int)remain);
                }
            }
        }

        public bool WaitConnected(string deviceId, int timeoutMs = 10_000)
        {
            var deadline = Environment.TickCount64 + timeoutMs;
            while (Environment.TickCount64 < deadline)
            {
                if (Connections.Any(c => c.Item2 == deviceId && c.Item1)) return true;
                Thread.Sleep(50);
            }
            return false;
        }
    }

    private static string TempDir(string prefix)
    {
        var d = Path.Combine(Path.GetTempPath(), "swavo-test-" + prefix + "-" + Guid.NewGuid().ToString("N")[..8]);
        Directory.CreateDirectory(d);
        return d;
    }

    private static SwavoNode Node(string dir, string name, string platform, Recorder rec, int listen, int discovery,
        IGalleryProvider? gallery = null, IMoveProvider? move = null, Func<List<GoogleAccount>>? accounts = null)
    {
        var n = new SwavoNode(new StateStore(dir), platform, name, rec, gallery, move, accounts);
        n.UpdateSettings(s => { s.ListenPort = listen; s.DiscoveryPort = discovery; s.DestDir = Path.Combine(dir, "dest"); });
        n.Start();
        return n;
    }

    private static bool WaitFor(Func<bool> cond, int timeoutMs = 10_000)
    {
        var deadline = Environment.TickCount64 + timeoutMs;
        while (Environment.TickCount64 < deadline)
        {
            if (cond()) return true;
            Thread.Sleep(50);
        }
        return cond();
    }

    private static PeerRecord? Pair(SwavoNode a, SwavoNode b, string? code = null)
    {
        var session = a.StartPairing();
        return b.JoinPairing("127.0.0.1", a.Settings.ListenPort, session.SessionId, code ?? session.Code);
    }

    private static string Sha(string path) => Crypto.Hex(Crypto.Sha256File(path));

    private static string RandomFile(string dir, string name, int size, int seed = 42)
    {
        var f = Path.Combine(dir, name);
        Directory.CreateDirectory(Path.GetDirectoryName(f)!);
        var rnd = new Random(seed);
        var buf = new byte[65536];
        using var fs = File.Create(f);
        var left = size;
        while (left > 0) { rnd.NextBytes(buf); var n = Math.Min(left, buf.Length); fs.Write(buf, 0, n); left -= n; }
        return f;
    }

    private static (SwavoNode A, SwavoNode B, Recorder RA, Recorder RB) PairedPair(string tag, int portBase, bool autoAccept,
        string? moveDir = null, string? galleryDir = null)
    {
        var ra = new Recorder(); var rb = new Recorder();
        var a = Node(TempDir(tag + "w"), "ProBook", "windows", ra, portBase, portBase + 10);
        var b = Node(TempDir(tag + "a"), "Pixel", "android", rb, portBase + 1, portBase + 11,
            gallery: galleryDir != null ? new FsGallery(galleryDir) : null, move: moveDir != null ? new FsMove(moveDir) : null);
        if (autoAccept) { a.UpdateSettings(s => s.AutoAcceptFiles = true); b.UpdateSettings(s => s.AutoAcceptFiles = true); }
        Assert.True(Pair(a, b) != null, $"pair failed: a={string.Join(";", ra.Logs)} b={string.Join(";", rb.Logs)}");
        Assert.True(WaitFor(() => a.IsConnected(b.Identity.DeviceId) && b.IsConnected(a.Identity.DeviceId)), "not connected");
        return (a, b, ra, rb);
    }

    [Fact]
    public void HkdfMatchesRfc5869Vector()
    {
        var ikm = Enumerable.Repeat((byte)0x0b, 22).ToArray();
        var salt = Crypto.Unhex("000102030405060708090a0b0c");
        var info = Crypto.Unhex("f0f1f2f3f4f5f6f7f8f9");
        Assert.Equal("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865", Crypto.Hex(Crypto.Hkdf(ikm, salt, info, 42)));
    }

    [Fact]
    public void CertificateIsValidX509()
    {
        var id = Identity.Create("windows", "test");
        var cert = new System.Security.Cryptography.X509Certificates.X509Certificate2(id.CertDer);
        Assert.Equal("CN=SWAVO windows device", cert.Subject);
        Assert.Equal(id.Fingerprint, Crypto.Fingerprint(id.CertDer));
        using var tls = id.BuildTlsCert();
        Assert.True(tls.HasPrivateKey);
    }

    [Fact]
    public void EcdhSharedSecretsMatch()
    {
        using var a = Crypto.NewEcdh();
        using var b = Crypto.NewEcdh();
        var sa = Crypto.Ecdh(a, Crypto.B64(b.ExportSubjectPublicKeyInfo()));
        var sb = Crypto.Ecdh(b, Crypto.B64(a.ExportSubjectPublicKeyInfo()));
        Assert.Equal(sa, sb);
        Assert.Equal(32, sa.Length);
    }

    [Fact]
    public void PathsAreSanitised()
    {
        Assert.Equal("Photos/DCIM/IMG_1.jpg", Paths.SafeRel("Photos/DCIM/IMG_1.jpg"));
        Assert.Null(Paths.SafeRel("../etc/passwd"));
        Assert.Null(Paths.SafeRel("C:/Windows/system.ini"));
        Assert.Equal("_CON.txt", Paths.SafeSegment("CON.txt"));
        Assert.Equal("a_b_.txt", Paths.SafeSegment("a?b?.txt"));
    }

    [Fact]
    public void ClipboardFilterBlocksSecrets()
    {
        Assert.True(ClipboardFilter.LooksSensitive("482913"));
        Assert.True(ClipboardFilter.LooksSensitive("Your verification code is 991122"));
        Assert.True(ClipboardFilter.LooksSensitive("Password: hunter2"));
        Assert.False(ClipboardFilter.LooksSensitive("meet me at the usual place"));
    }

    [Fact]
    public void PairingRequiresTheRightCode()
    {
        var ra = new Recorder(); var rb = new Recorder();
        var a = Node(TempDir("pa"), "ProBook", "windows", ra, 21301, 21311);
        var b = Node(TempDir("pb"), "Pixel", "android", rb, 21302, 21312);
        try
        {
            var session = a.StartPairing();
            var wrong = session.Code == "000000" ? "111111" : "000000";
            Assert.Null(b.JoinPairing("127.0.0.1", a.Settings.ListenPort, session.SessionId, wrong));
            Assert.False(rb.PairingResults.Last().Item1);
            Assert.Empty(a.Peers);
            var peer = Pair(a, b);
            Assert.NotNull(peer);
            Assert.Equal("ProBook", peer!.Name);
            Assert.True(WaitFor(() => a.IsConnected(b.Identity.DeviceId) && b.IsConnected(a.Identity.DeviceId)));
            Assert.Equal(32, Crypto.Unhex(a.Peers[0].LinkKey).Length);
            Assert.Equal(a.Peers[0].LinkKey, b.Peers[0].LinkKey);
        }
        finally { a.Stop(); b.Stop(); }
    }

    [Fact]
    public void RevokedPeerCannotReconnectOrSend()
    {
        var ra = new Recorder(); var rb = new Recorder();
        var a = Node(TempDir("ra"), "ProBook", "windows", ra, 21303, 21313);
        var b = Node(TempDir("rb"), "Pixel", "android", rb, 21304, 21314);
        try
        {
            Assert.NotNull(Pair(a, b));
            Assert.True(WaitFor(() => a.IsConnected(b.Identity.DeviceId) && b.IsConnected(a.Identity.DeviceId)));
            a.RevokePeer(b.Identity.DeviceId);
            Assert.Empty(a.Peers);
            Assert.True(WaitFor(() => !a.IsConnected(b.Identity.DeviceId) && !b.IsConnected(a.Identity.DeviceId)));
            Thread.Sleep(3500);
            Assert.False(a.IsConnected(b.Identity.DeviceId));
            Assert.False(a.ConnectPeer(b.Identity.DeviceId));
            var src = RandomFile(TempDir("src"), "secret.txt", 2048);
            var rec = b.QueueTransfer(a.Identity.DeviceId, "file", new List<ITransferSource> { new FileSource(src) });
            Assert.Null(rb.WaitFinished(rec.Id, 3000));
            Assert.False(File.Exists(Path.Combine(a.DestRoot(), "secret.txt")));
        }
        finally { a.Stop(); b.Stop(); }
    }

    [Fact]
    public void ReconnectsAfterRestart()
    {
        var dirA = TempDir("ca"); var dirB = TempDir("cb");
        var ra = new Recorder();
        var a = Node(dirA, "ProBook", "windows", ra, 21305, 21315);
        var b = Node(dirB, "Pixel", "android", new Recorder(), 21306, 21316);
        try
        {
            Assert.NotNull(Pair(a, b));
            Assert.True(WaitFor(() => a.IsConnected(b.Identity.DeviceId) && b.IsConnected(a.Identity.DeviceId)));
            b.Stop();
            Assert.True(WaitFor(() => !a.IsConnected(b.Identity.DeviceId)));
            var rb2 = new Recorder();
            var b2 = Node(dirB, "Pixel", "android", rb2, 21306, 21316);
            try
            {
                Assert.True(WaitFor(() => a.IsConnected(b2.Identity.DeviceId) && b2.IsConnected(a.Identity.DeviceId), 15_000), "no reconnect");
                Assert.Single(b2.Peers);
            }
            finally { b2.Stop(); }
        }
        finally { a.Stop(); b.Stop(); }
    }

    [Fact]
    public void AndroidToWindowsTransferVerifiesIntegrity()
    {
        var (a, b, ra, _) = PairedPair("x1", 21320, true);
        try
        {
            var srcDir = TempDir("src1");
            var f1 = RandomFile(srcDir, "photo.jpg", 300_000, 1);
            var f2 = RandomFile(srcDir, "sub/notes.txt", 1024, 2);
            File.SetLastWriteTimeUtc(f1, DateTimeOffset.FromUnixTimeMilliseconds(1_700_000_000_000).UtcDateTime);
            var rec = b.QueueTransfer(a.Identity.DeviceId, "file", new List<ITransferSource> { new FileSource(f1, "DCIM/Camera/photo.jpg"), new FileSource(f2, "notes/sub/notes.txt") });
            var done = ra.WaitFinished(rec.Id)!;
            Assert.Equal(TransferStatus.Done, done.Status);
            var out1 = Path.Combine(a.DestRoot(), "DCIM", "Camera", "photo.jpg");
            Assert.True(File.Exists(out1));
            Assert.Equal(Sha(f1), Sha(out1));
            Assert.Equal(1_700_000_000_000, new DateTimeOffset(File.GetLastWriteTimeUtc(out1)).ToUnixTimeMilliseconds());
            Assert.Equal(Sha(f2), Sha(Path.Combine(a.DestRoot(), "notes", "sub", "notes.txt")));
        }
        finally { a.Stop(); b.Stop(); }
    }

    [Fact]
    public void WindowsToAndroidLargeTransfer()
    {
        var (a, b, _, rb) = PairedPair("x2", 21330, true);
        try
        {
            b.UpdateSettings(s => s.DestDir = Path.Combine(b.Store.Dir, "inbox"));
            var big = RandomFile(TempDir("src2"), "movie.bin", 9 * 1024 * 1024 + 12345, 7);
            var rec = a.QueueTransfer(b.Identity.DeviceId, "file", new List<ITransferSource> { new FileSource(big, "Videos/movie.bin") });
            var done = rb.WaitFinished(rec.Id)!;
            Assert.Equal(TransferStatus.Done, done.Status);
            var outp = Path.Combine(b.DestRoot(), "Videos", "movie.bin");
            Assert.Equal(Sha(big), Sha(outp));
        }
        finally { a.Stop(); b.Stop(); }
    }

    [Fact]
    public void DuplicatesAreSkippedAndConflictsRenamed()
    {
        var (a, b, ra, _) = PairedPair("x3", 21340, true);
        try
        {
            var dir = TempDir("src3");
            var dup = RandomFile(dir, "dup.txt", 5000);
            var r1 = b.QueueTransfer(a.Identity.DeviceId, "file", new List<ITransferSource> { new FileSource(dup, "Docs/dup.txt") });
            Assert.Equal(TransferStatus.Done, ra.WaitFinished(r1.Id)!.Status);
            var r2 = b.QueueTransfer(a.Identity.DeviceId, "file", new List<ITransferSource> { new FileSource(dup, "Docs/dup.txt") });
            var d2 = ra.WaitFinished(r2.Id)!;
            Assert.Equal(TransferStatus.Done, d2.Status);
            Assert.Equal(ItemStatus.Skipped, d2.Items[0].Status);
            var other = Path.Combine(dir, "report.txt");
            File.WriteAllText(other, "first version");
            var r3 = b.QueueTransfer(a.Identity.DeviceId, "file", new List<ITransferSource> { new FileSource(other, "Docs/report.txt") });
            Assert.Equal(TransferStatus.Done, ra.WaitFinished(r3.Id)!.Status);
            var other2 = Path.Combine(dir, "report2.txt");
            File.WriteAllText(other2, "second version, different length");
            var r4 = b.QueueTransfer(a.Identity.DeviceId, "file", new List<ITransferSource> { new FileSource(other2, "Docs/report.txt") });
            Assert.Equal(TransferStatus.Done, ra.WaitFinished(r4.Id)!.Status);
            Assert.True(File.Exists(Path.Combine(a.DestRoot(), "Docs", "report.txt")));
            Assert.True(File.Exists(Path.Combine(a.DestRoot(), "Docs", "report (2).txt")));
        }
        finally { a.Stop(); b.Stop(); }
    }

    [Fact]
    public void ResumesFromPartialFile()
    {
        var (a, b, ra, _) = PairedPair("x5", 21350, true);
        try
        {
            var src = RandomFile(TempDir("src5"), "resume.bin", 600_000, 9);
            var id = Guid.NewGuid().ToString();
            var partialDir = Path.Combine(a.DestRoot(), ".swavo-partial", id);
            Directory.CreateDirectory(partialDir);
            var part = Path.Combine(partialDir, $"0_{new FileInfo(src).Length}.part");
            using (var srcStream = File.OpenRead(src))
            using (var outStream = File.Create(part))
            {
                var buf = new byte[250_000];
                srcStream.ReadExactly(buf);
                outStream.Write(buf);
            }
            Assert.Equal(250_000, new FileInfo(part).Length);
            var rec = b.QueueTransfer(a.Identity.DeviceId, "file", new List<ITransferSource> { new FileSource(src, "big/resume.bin") }, id);
            var done = ra.WaitFinished(rec.Id)!;
            Assert.Equal(TransferStatus.Done, done.Status);
            Assert.Equal(Sha(src), Sha(Path.Combine(a.DestRoot(), "big", "resume.bin")));
            Assert.False(File.Exists(part));
        }
        finally { a.Stop(); b.Stop(); }
    }

    [Fact]
    public void ManualOfferAcceptAndReject()
    {
        var ra = new Recorder(); var rb = new Recorder();
        var a = Node(TempDir("ma"), "ProBook", "windows", ra, 21360, 21370);
        var b = Node(TempDir("mb"), "Pixel", "android", rb, 21361, 21371);
        try
        {
            Assert.NotNull(Pair(a, b));
            Assert.True(WaitFor(() => a.IsConnected(b.Identity.DeviceId) && b.IsConnected(a.Identity.DeviceId)));
            var src = RandomFile(TempDir("msrc"), "hello.txt", 300);
            var r1 = b.QueueTransfer(a.Identity.DeviceId, "file", new List<ITransferSource> { new FileSource(src, "hello.txt") });
            Assert.True(WaitFor(() => ra.Offers.Any(o => o.Id == r1.Id)));
            a.RespondToOffer(r1.Id, true);
            Assert.Equal(TransferStatus.Done, ra.WaitFinished(r1.Id)!.Status);
            Assert.True(File.Exists(Path.Combine(a.DestRoot(), "hello.txt")));
            var r2 = b.QueueTransfer(a.Identity.DeviceId, "file", new List<ITransferSource> { new FileSource(src, "nope.txt") });
            Assert.True(WaitFor(() => ra.Offers.Any(o => o.Id == r2.Id)));
            a.RespondToOffer(r2.Id, false);
            var d2 = ra.WaitFinished(r2.Id)!;
            Assert.True(d2.Status is TransferStatus.Cancelled or TransferStatus.Failed);
            Assert.False(File.Exists(Path.Combine(a.DestRoot(), "nope.txt")));
        }
        finally { a.Stop(); b.Stop(); }
    }

    [Fact]
    public void TransferCancelStopsSender()
    {
        // Manual accept so the cancel cannot race a fast loopback transfer: the receiver cancels the
        // offered transfer before any byte streams, and the sender must abort its outgoing record.
        var (a, b, ra, rb) = PairedPair("cx", 21380, false);
        try
        {
            var src = RandomFile(TempDir("csrc"), "huge.bin", 6 * 1024 * 1024, 3);
            var rec = b.QueueTransfer(a.Identity.DeviceId, "file", new List<ITransferSource> { new FileSource(src, "huge.bin") });
            Assert.True(WaitFor(() => a.Transfers.Any(t => t.Id == rec.Id), 5000));
            a.CancelTransfer(rec.Id);
            var done = rb.WaitFinished(rec.Id, 15_000);
            Assert.NotNull(done);
            Assert.True(done!.Status is TransferStatus.Cancelled or TransferStatus.Failed);
            Assert.False(File.Exists(Path.Combine(a.DestRoot(), "huge.bin")));
        }
        finally { a.Stop(); b.Stop(); }
    }

    [Fact]
    public void ClipboardFlowsBothWaysOnlyWhenEnabled()
    {
        var ra = new Recorder(); var rb = new Recorder();
        var a = Node(TempDir("cla"), "ProBook", "windows", ra, 21401, 21421);
        var b = Node(TempDir("clb"), "Pixel", "android", rb, 21402, 21422);
        try
        {
            Assert.NotNull(Pair(a, b));
            Assert.True(WaitFor(() => a.IsConnected(b.Identity.DeviceId) && b.IsConnected(a.Identity.DeviceId)));
            Assert.False(b.SendClipboard("hello from the phone"));
            Thread.Sleep(300);
            Assert.Empty(ra.Clips);
            a.UpdateSettings(s => s.ClipboardEnabled = true);
            b.UpdateSettings(s => s.ClipboardEnabled = true);
            Assert.True(b.SendClipboard("hello from the phone"));
            Assert.True(WaitFor(() => ra.Clips.Any(c => c.Text == "hello from the phone")));
            Assert.False(b.SendClipboard("429118"));
            Assert.False(b.SendClipboard("Your verification code is 221133"));
            Thread.Sleep(400);
            Assert.Single(ra.Clips);
            Assert.True(a.SendClipboard("from the laptop"));
            Assert.True(WaitFor(() => rb.Clips.Any(c => c.Text == "from the laptop")));
            a.UpdateSettings(s => s.ClipboardEnabled = false);
            b.SendClipboard("should not arrive");
            Thread.Sleep(500);
            Assert.DoesNotContain(ra.Clips, c => c.Text == "should not arrive");
        }
        finally { a.Stop(); b.Stop(); }
    }

    [Fact]
    public void GalleryBrowsingThumbnailsAndSelectivePull()
    {
        var galleryDir = TempDir("gal");
        RandomFile(galleryDir, "beach.jpg", 40_000, 5);
        RandomFile(galleryDir, "clip.mp4", 60_000, 6);
        File.WriteAllText(Path.Combine(galleryDir, "notes.txt"), "not media");
        var (a, b, ra, _) = PairedPair("g", 21430, true, galleryDir: galleryDir);
        try
        {
            var page = a.GalleryList(b.Identity.DeviceId, 0, 10)!;
            Assert.Equal(2, page.Total);
            var photo = page.Items.First(i => i.Kind == "photo");
            Assert.Equal("beach.jpg", photo.Name);
            Assert.Single(a.GalleryList(b.Identity.DeviceId, 0, 10, "clip")!.Items);
            var thumb = a.GalleryThumb(b.Identity.DeviceId, photo.Id);
            Assert.NotNull(thumb);
            Assert.Equal(Math.Min(40_000, 32_768), thumb!.Length);
            var tid = a.Pull(b.Identity.DeviceId, "gallery", new List<MoveRef> { new("gallery", photo.Id) });
            Assert.NotNull(tid);
            Assert.Equal(TransferStatus.Done, ra.WaitFinished(tid!)!.Status);
            Assert.Equal(Sha(Path.Combine(galleryDir, "beach.jpg")), Sha(Path.Combine(a.DestRoot(), "Gallery", "beach.jpg")));
            Assert.False(File.Exists(Path.Combine(a.DestRoot(), "Gallery", "clip.mp4")));
        }
        finally { a.Stop(); b.Stop(); }
    }

    [Fact]
    public void MoveCategoriesAndSelectivePull()
    {
        var moveDir = TempDir("mv");
        RandomFile(moveDir, "trips/paris.jpg", 120_000, 11);
        RandomFile(moveDir, "trips/rome.png", 80_000, 12);
        RandomFile(moveDir, "docs/cv.pdf", 30_000, 13);
        var (a, b, ra, _) = PairedPair("mv", 21440, true, moveDir: moveDir);
        try
        {
            var cats = a.MoveCategories(b.Identity.DeviceId)!;
            var photos = cats.First(c => c.Id == "photos");
            Assert.Equal(2, photos.Count);
            Assert.Equal(200_000, photos.Bytes);
            Assert.Equal(1, cats.First(c => c.Id == "documents").Count);
            var items = a.MoveItems(b.Identity.DeviceId, "photos", 0, 100)!;
            Assert.Equal(2, items.Total);
            var tid = a.Pull(b.Identity.DeviceId, "move", new List<MoveRef> { new("photos", items.Items[0].Id) });
            Assert.Equal(TransferStatus.Done, ra.WaitFinished(tid!)!.Status);
            Assert.True(File.Exists(Path.Combine(a.DestRoot(), items.Items[0].RelPath)));
            Assert.False(File.Exists(Path.Combine(a.DestRoot(), items.Items[1].RelPath)));
        }
        finally { a.Stop(); b.Stop(); }
    }

    [Fact]
    public void ScreenshotNoticeAndPull()
    {
        var galleryDir = TempDir("shots");
        var shot = RandomFile(galleryDir, "Screenshot_20261226.png", 55_000, 21);
        var (a, b, ra, _) = PairedPair("ss", 21450, true, galleryDir: galleryDir);
        try
        {
            a.UpdateSettings(s => s.ScreenshotDir = Path.Combine(a.Store.Dir, "shots-out"));
            var notice = new ScreenshotNotice(shot, "Screenshot_20261226.png", new FileInfo(shot).Length, new DateTimeOffset(File.GetLastWriteTimeUtc(shot)).ToUnixTimeMilliseconds());
            Assert.True(b.NotifyScreenshot(notice));
            Assert.True(WaitFor(() => ra.Screenshots.Any(s => s.Name == notice.Name)));
            var tid = a.RequestScreenshot(b.Identity.DeviceId, notice);
            Assert.NotNull(tid);
            Assert.Equal(TransferStatus.Done, ra.WaitFinished(tid!)!.Status);
            Assert.Equal(Sha(shot), Sha(Path.Combine(a.ScreenshotDir(), notice.Name)));
        }
        finally { a.Stop(); b.Stop(); }
    }

    [Fact]
    public void SettingsPersistAcrossRestart()
    {
        var dir = TempDir("persist");
        var n1 = Node(dir, "My Laptop", "windows", new Recorder(), 21470, 21490);
        n1.UpdateSettings(s => { s.ClipboardEnabled = true; s.ScreenshotAutoAccept = true; s.DestDir = Path.Combine(dir, "moved"); s.DeviceName = "HP ProBook"; });
        n1.Stop();
        var n2 = new SwavoNode(new StateStore(dir), "windows", "fallback", new Recorder());
        Assert.Equal("HP ProBook", n2.Settings.DeviceName);
        Assert.True(n2.Settings.ClipboardEnabled);
        Assert.True(n2.Settings.ScreenshotAutoAccept);
        Assert.Equal(n1.Identity.DeviceId, n2.Identity.DeviceId);
        Assert.Equal(n1.Identity.Fingerprint, n2.Identity.Fingerprint);
    }
}
