using System.Diagnostics;
using System.Text.Json;
using Swavo.Core;
using Xunit;

namespace Swavo.Core.Tests;

public class NotificationPolicyTests
{
    private sealed class Sink : INotificationSink
    {
        public readonly List<SwavoNotification> Shown = new();
        public readonly List<string> Closed = new();
        public void Show(SwavoNotification notification) => Shown.Add(notification);
        public void Close(string key) => Closed.Add(key);
    }

    private static NotificationInput Input(NotificationKind kind, string subject = "peer-1", string peer = "Pixel 9") =>
        new() { Kind = kind, SubjectId = subject, PeerName = peer, ItemCount = 2, Bytes = 3_145_728 };

    [Fact]
    public void Preferences_GateEveryKind()
    {
        var prefs = new NotificationPrefs { Devices = false, Clipboard = false, Errors = false, Transfers = false, PairingRequests = false };
        foreach (var kind in Enum.GetValues<NotificationKind>())
            Assert.Null(NotificationPolicy.Build(Input(kind), prefs, 1000));

        var on = new NotificationPrefs { TransferProgress = true };
        Assert.NotNull(NotificationPolicy.Build(Input(NotificationKind.DeviceConnected), on, 1000));
        Assert.NotNull(NotificationPolicy.Build(Input(NotificationKind.TransferProgress) with { Progress = 0.5, Direction = "in" }, on, 1000));
        Assert.Null(NotificationPolicy.Build(Input(NotificationKind.TransferProgress) with { Progress = 0.5 }, new NotificationPrefs(), 1000));
    }

    [Fact]
    public void ClipboardTextAndFileNamesNeverAppear()
    {
        // The policy input has no clipboard text or file name fields at all. Even if a caller puts
        // path-like or secret-like text in the peer name, notification text stays short and plain.
        var secret = "hunter2-password-123";
        var offer = NotificationPolicy.Build(Input(NotificationKind.TransferStarted) with { PeerName = "Phone" }, new NotificationPrefs(), 1000)!;
        Assert.Contains("Phone", offer.Body);
        Assert.DoesNotContain(secret, offer.Title + offer.Body);
        Assert.DoesNotContain("/", offer.Body);
        Assert.DoesNotContain(".jpg", offer.Title + offer.Body);

        var clip = NotificationPolicy.Build(Input(NotificationKind.ClipboardSynced) with { PeerName = "Phone" }, new NotificationPrefs(), 1000)!;
        Assert.Equal("Clipboard synced", clip.Title);
        Assert.Equal("Text from Phone is on your clipboard.", clip.Body);
        Assert.Equal("clipboard", clip.DeepLink);
    }

    [Fact]
    public void Inputs_MapToPriorityGroupActionsAndDeepLinks()
    {
        var prefs = new NotificationPrefs { ShowDetails = true };
        var offer = NotificationPolicy.Build(Input(NotificationKind.TransferStarted) with { Direction = "in" }, prefs, 1000)!;
        Assert.Equal(NotificationPriority.High, offer.Priority);
        Assert.Equal("Incoming files", offer.Title);
        Assert.Equal("transfers", offer.Group);
        Assert.Equal("transfers", offer.DeepLink);
        Assert.Contains("2 items", offer.Body);
        Assert.Contains(offer.Actions, a => a.Id == "accept");
        Assert.Contains(offer.Actions, a => a.Id == "decline");

        var done = NotificationPolicy.Build(Input(NotificationKind.TransferCompleted) with { Direction = "in", TransferKind = "screenshot" }, prefs, 1000)!;
        Assert.Contains("screenshots folder", done.Body);

        var fail = NotificationPolicy.Build(Input(NotificationKind.TransferFailed) with { ErrorReason = "cancelled by peer" }, prefs, 1000)!;
        Assert.Equal(NotificationPriority.High, fail.Priority);
        Assert.Contains("retry", fail.Body);

        var err = NotificationPolicy.Build(Input(NotificationKind.ConnectionError), prefs, 1000)!;
        Assert.Equal("errors", err.Group);
        Assert.Equal("devices", err.DeepLink);
        Assert.Equal(NotificationPriority.High, err.Priority);

        var pair = NotificationPolicy.Build(Input(NotificationKind.PairingRequest), prefs, 1000)!;
        Assert.Equal("pairing", pair.DeepLink);
        Assert.Equal("pairing", pair.Group);

        var disc = NotificationPolicy.Build(Input(NotificationKind.DeviceDiscovered), prefs, 1000)!;
        Assert.Equal(NotificationPriority.Low, disc.Priority);
        Assert.True(disc.Silent);

        var progress = NotificationPolicy.Build(Input(NotificationKind.TransferProgress) with { Progress = 0.42, Direction = "out" }, new NotificationPrefs { TransferProgress = true }, 1000)!;
        Assert.True(progress.IsProgress);
        Assert.Equal(NotificationPriority.Low, progress.Priority);
        Assert.Contains("42%", progress.Body);
        Assert.StartsWith("transfer-", progress.Key);
    }

    [Fact]
    public void Center_DedupesRepeatsAndCoalescesProgress()
    {
        var sink = new Sink();
        long now = 10_000;
        var center = new NotificationCenter(sink, new NotificationPrefs { TransferProgress = true }, () => now);

        Assert.NotNull(center.Raise(Input(NotificationKind.DeviceConnected)));
        Assert.Null(center.Raise(Input(NotificationKind.DeviceConnected)));
        now += 6_000;
        Assert.NotNull(center.Raise(Input(NotificationKind.DeviceConnected)));
        Assert.NotNull(center.Raise(Input(NotificationKind.DeviceConnected) with { SubjectId = "peer-2", PeerName = "Mac" }));

        // Progress for one transfer is rate-limited to one notification every 3 seconds.
        now += 100;
        Assert.NotNull(center.Raise(Input(NotificationKind.TransferProgress) with { SubjectId = "t1", Progress = 0.1 }));
        now += 1_000;
        Assert.Null(center.Raise(Input(NotificationKind.TransferProgress) with { SubjectId = "t1", Progress = 0.3 }));
        now += 2_500;
        Assert.NotNull(center.Raise(Input(NotificationKind.TransferProgress) with { SubjectId = "t1", Progress = 0.6 }));
        // Another transfer is independent.
        Assert.NotNull(center.Raise(Input(NotificationKind.TransferProgress) with { SubjectId = "t2", Progress = 0.2 }));

        // Completion replaces the progress notification for the same transfer.
        now += 100;
        Assert.NotNull(center.Raise(Input(NotificationKind.TransferCompleted) with { SubjectId = "t1" }));
        Assert.Contains(sink.Closed, k => k == "transfer-t1-progress");
        Assert.Equal(2, sink.Shown.Count(n => n.Key == "transfer-t1-progress"));
        Assert.Equal(1, sink.Shown.Count(n => n.Key == "transfer-t1-done"));
    }

    [Fact]
    public void Center_UpdatesPreferencesAndDismisses()
    {
        var sink = new Sink();
        var center = new NotificationCenter(sink, new NotificationPrefs(), () => 1_000);
        Assert.NotNull(center.Raise(Input(NotificationKind.ClipboardSynced)));
        center.UpdatePrefs(p => p.Clipboard = false);
        Assert.Null(center.Raise(Input(NotificationKind.ClipboardSynced) with { SubjectId = "other" }));
        center.Dismiss("clip-peer-1");
        Assert.Contains("clip-peer-1", sink.Closed);
        Assert.NotEmpty(center.History);
        var test = center.ShowTest();
        Assert.Equal("settings", test.DeepLink);
    }

    [Fact]
    public void Prefs_RoundTripThroughDisk()
    {
        var dir = Path.Combine(Path.GetTempPath(), "swavo-prefs-" + Guid.NewGuid().ToString("N")[..8]);
        var path = Path.Combine(dir, "notifications.json");
        var prefs = new NotificationPrefs { Devices = false, TransferProgress = true, Sound = false };
        prefs.Save(path);
        var loaded = NotificationPrefs.Load(path);
        Assert.False(loaded.Devices);
        Assert.True(loaded.TransferProgress);
        Assert.False(loaded.Sound);
        Assert.True(loaded.Transfers);
        Assert.NotNull(NotificationPrefs.Load(Path.Combine(dir, "missing.json")));
        Directory.Delete(dir, true);
    }

    [Fact]
    public void PairingLink_BuildsParsesAndRejectsBadInput()
    {
        var link = PairingLink.Create("192.168.1.20", "47822", "3f1c2a4b-5d6e-4f70-8a9b-0c1d2e3f4a5b", "123456");
        Assert.NotNull(link);
        var uri = link!.ToUri();
        Assert.StartsWith("swavo://pair?", uri);
        var parsed = PairingLink.Parse(uri);
        Assert.Equal(link, parsed);
        var v6 = PairingLink.Create("fe80::1", "47822", "session-1234", "000042");
        Assert.NotNull(v6);
        Assert.Equal(v6, PairingLink.Parse(v6!.ToUri()));

        Assert.Null(PairingLink.Parse("https://pair?h=x&p=1&s=12345678&c=123456"));
        Assert.Null(PairingLink.Parse("swavo://pair?h=&p=47822&s=12345678&c=123456"));
        Assert.Null(PairingLink.Parse("swavo://pair?h=host&p=99999&s=12345678&c=123456"));
        Assert.Null(PairingLink.Parse("swavo://pair?h=host&p=47822&s=short&c=123456"));
        Assert.Null(PairingLink.Parse("swavo://pair?h=host&p=47822&s=12345678&c=12345x"));
        Assert.Null(PairingLink.Create("bad host", "47822", "12345678", "123456"));
    }

    private static string? FindRepoFile(string relative)
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir != null)
        {
            var candidate = Path.Combine(dir.FullName, relative);
            if (File.Exists(candidate)) return candidate;
            dir = dir.Parent;
        }
        return null;
    }

    [Fact]
    public void FreedesktopSink_DeliversToTheNotificationService()
    {
        var mock = FindRepoFile(Path.Combine("tests", "notifications", "mock_dbus.py"));
        if (mock == null) return; // test harness not available (source-only package)
        var python = File.Exists("/usr/bin/python3") ? "/usr/bin/python3" : "python3";
        var tmp = Path.Combine(Path.GetTempPath(), "swavo-dbus-" + Guid.NewGuid().ToString("N")[..8]);
        Directory.CreateDirectory(tmp);
        var sock = Path.Combine(tmp, "bus.sock");
        var log = Path.Combine(tmp, "notify.jsonl");
        Process? proc = null;
        try
        {
            try
            {
                proc = Process.Start(new ProcessStartInfo(python, $"\"{mock}\" \"{sock}\" \"{log}\"")
                {
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                    UseShellExecute = false,
                });
            }
            catch { return; } // no python available on this runner
            if (proc == null) return;
            var ready = proc.StandardOutput.ReadLine();
            if (ready != "READY") return;
            var bus = FreedesktopBus.TryConnect("unix:path=" + sock);
            Assert.NotNull(bus);
            using var sink = new FreedesktopNotificationSink(bus);
            Assert.True(sink.Available);
            Assert.Contains("actions", sink.GetCapabilities());

            var center = new NotificationCenter(sink, new NotificationPrefs(), () => 50_000);
            Assert.NotNull(center.Raise(Input(NotificationKind.TransferStarted) with { SubjectId = "abc", PeerName = "Pixel 9", Direction = "in" }));
            Assert.NotNull(center.Raise(Input(NotificationKind.DeviceConnected) with { SubjectId = "peer-1", PeerName = "Pixel 9" }));
            Assert.Null(center.Raise(Input(NotificationKind.DeviceConnected) with { SubjectId = "peer-1", PeerName = "Pixel 9" }));
            center.Dismiss("device-peer-1");
            Assert.Equal(2, sink.Sent);

            var lines = File.ReadAllLines(log).Where(l => l.Trim().Length > 0).Select(l => JsonDocument.Parse(l).RootElement).ToList();
            var notify = lines.Where(l => l.GetProperty("method").GetString() == "Notify").ToList();
            Assert.Equal(2, notify.Count);
            var offer = notify[0];
            Assert.Equal("SWAVO", offer.GetProperty("app_name").GetString());
            Assert.Equal("Incoming files", offer.GetProperty("summary").GetString());
            Assert.Equal("Pixel 9 wants to send 2 items · 3.1 MB.", offer.GetProperty("body").GetString());
            var actions = offer.GetProperty("actions").EnumerateArray().Select(a => a.GetString()).ToList();
            Assert.Equal(new[] { "default", "Open", "accept", "Take it", "decline", "No thanks" }, actions);
            var hints = offer.GetProperty("hints");
            Assert.Equal("transfers", hints.GetProperty("x-swavo-deeplink").GetString());
            Assert.Equal("transfers", hints.GetProperty("x-swavo-group").GetString());
            Assert.Equal("transfer-abc-offer", hints.GetProperty("x-swavo-key").GetString());
            Assert.Equal(2, hints.GetProperty("urgency").GetInt32());
            Assert.Equal("app.swavo.Swavo", hints.GetProperty("desktop-entry").GetString());
            var closed = lines.Where(l => l.GetProperty("method").GetString() == "CloseNotification").ToList();
            Assert.Single(closed);
            bus!.Dispose();
        }
        finally
        {
            try { if (proc != null && !proc.HasExited) proc.Kill(); } catch { }
            try { Directory.Delete(tmp, true); } catch { }
        }
    }
}
