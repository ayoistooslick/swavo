using System.Collections.Concurrent;
using Avalonia.Threading;
using Swavo.Core;

namespace Swavo.Linux;

/// <summary>In-app transient overlay (the SWAVO toast). Separate from system notifications.</summary>
public sealed record ToastMessage(string Title, string Body, string? ActionTitle = null, Action? Action = null, IBrushKind Kind = IBrushKind.Default, string? Key = null);

public enum IBrushKind { Default, Good, Warn, Bad }

/// <summary>A MOVE provider that reads the usual Linux home folders.</summary>
public sealed class LinuxMoveProvider : IMoveProvider
{
    private readonly string _home;
    private static readonly (string Id, string Title, string Folder)[] Cats =
    {
        ("photos", "Photos", "Pictures"),
        ("videos", "Videos", "Videos"),
        ("documents", "Documents", "Documents"),
        ("downloads", "Downloads", "Downloads"),
        ("music", "Music", "Music"),
        ("other", "Desktop", "Desktop"),
    };

    public LinuxMoveProvider(string home) { _home = home; }

    private string Dir(string category) =>
        Path.Combine(_home, Cats.FirstOrDefault(c => c.Id == category).Folder ?? "Documents");

    private string Title(string category) =>
        Cats.FirstOrDefault(c => c.Id == category).Title ?? "Other";

    private IEnumerable<FileInfo> FilesFor(string category)
    {
        var dir = Dir(category);
        if (!Directory.Exists(dir)) return Array.Empty<FileInfo>();
        var depth = category is "documents" or "downloads" or "photos" or "videos" ? 3 : 1;
        try
        {
            return Directory.EnumerateFiles(dir, "*", new EnumerationOptions { RecurseSubdirectories = true, MaxRecursionDepth = depth, IgnoreInaccessible = true })
                .Select(p => new FileInfo(p)).OrderByDescending(f => f.LastWriteTimeUtc).ToList();
        }
        catch { return Array.Empty<FileInfo>(); }
    }

    public List<MoveCategory> Categories() => Cats.Select(c =>
    {
        var files = FilesFor(c.Id).ToList();
        return new MoveCategory(c.Id, c.Title, files.Count, files.Sum(f => f.Length));
    }).ToList();

    public MoveItemsPage Items(string category, int offset, int limit)
    {
        var files = FilesFor(category).ToList();
        var page = files.Skip(Math.Max(0, offset)).Take(Math.Clamp(limit, 1, 1000)).ToList();
        return new MoveItemsPage(files.Count, page.Select(f => new MoveItem(
            f.FullName, f.Name, $"{Title(category)}/{f.Name}", f.Length,
            new DateTimeOffset(f.LastWriteTimeUtc).ToUnixTimeMilliseconds())).ToList());
    }

    public List<ITransferSource> Resolve(IEnumerable<MoveRef> refs)
    {
        var list = new List<ITransferSource>();
        foreach (var r in refs)
            if (File.Exists(r.Id)) list.Add(new FileSource(r.Id, $"{Title(r.Category)}/{Path.GetFileName(r.Id)}"));
        return list;
    }
}

/// <summary>Owns the SWAVO node, the notification centre and the Linux desktop glue.</summary>
public sealed class AppState : INodeListener, IDisposable
{
    public SwavoNode Node { get; }
    public NotificationCenter Notifications { get; }
    public NotificationPrefs Prefs { get; }
    public FreedesktopNotificationSink? Freedesktop { get; }
    public string HomeDir { get; }
    public string StateDir { get; }
    public string DestDir { get; }
    public string PrefsPath { get; }
    public bool AutoOfferScreenshots { get; set; } = true;
    public bool NotificationsSuppressedInApp { get; set; }

    public readonly ConcurrentQueue<(string PeerId, ScreenshotNotice Notice)> PendingScreenshots = new();
    private FileSystemWatcher? _shots;
    private readonly HashSet<string> _seenShots = new();
    private Thread? _shotThread;
    private volatile bool _disposed;

    public event Action? Changed;
    public event Action<ToastMessage>? Toast;
    public event Action<string>? OpenSection;
    public event Action<ClipEntry>? ClipboardArrived;
    public event Action<string, string>? NotificationActionInvoked;

    public AppState()
    {
        HomeDir = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        var envHome = Environment.GetEnvironmentVariable("SWAVO_HOME");
        if (!string.IsNullOrWhiteSpace(envHome)) StateDir = envHome;
        else
        {
            var xdg = Environment.GetEnvironmentVariable("XDG_CONFIG_HOME");
            var baseCfg = string.IsNullOrWhiteSpace(xdg) ? Path.Combine(HomeDir, ".config") : xdg;
            StateDir = Path.Combine(baseCfg, "swavo");
        }
        Directory.CreateDirectory(StateDir);
        var downloads = Path.Combine(HomeDir, "Downloads", "SWAVO");
        DestDir = downloads;

        var store = new StateStore(StateDir);
        var pictures = Path.Combine(HomeDir, "Pictures");
        var move = new LinuxMoveProvider(HomeDir);
        var name = System.Net.Dns.GetHostName();
        if (string.IsNullOrWhiteSpace(name)) name = "Linux desktop";
        Node = new SwavoNode(store, "linux", name, this, new FsGallery(pictures), move);
        Node.SourceResolver = p => File.Exists(p) ? new FileSource(p) : null;

        if (string.IsNullOrWhiteSpace(Node.Settings.DestDir))
            Node.UpdateSettings(s => s.DestDir = DestDir);
        if (string.IsNullOrWhiteSpace(Node.Settings.ScreenshotDir))
            Node.UpdateSettings(s => s.ScreenshotDir = Path.Combine(Node.Settings.DestDir, "Screenshots"));
        try { Directory.CreateDirectory(Node.Settings.DestDir); } catch { }

        PrefsPath = Path.Combine(StateDir, "notifications.json");
        Prefs = NotificationPrefs.Load(PrefsPath);
        var bus = FreedesktopBus.TryConnect();
        Freedesktop = bus != null ? new FreedesktopNotificationSink(bus) : null;
        INotificationSink sink = Freedesktop != null ? Freedesktop : new NullSink();
        Notifications = new NotificationCenter(sink, Prefs);
        Notifications.Delivered += n =>
        {
            if (n.IsProgress || n.Kind == NotificationKind.DeviceDiscovered) return;
            Dispatcher.UIThread.Post(() => Toast?.Invoke(new ToastMessage(n.Title, n.Body, "Open", () => OpenSection?.Invoke(n.DeepLink), ToastKind(n), n.Key)));
        };
        if (Freedesktop != null)
        {
            Freedesktop.ActionInvoked += (key, action) => Dispatcher.UIThread.Post(() => NotificationActionInvoked?.Invoke(key, action));
        }
    }

    private static IBrushKind ToastKind(SwavoNotification n) => n.Kind switch
    {
        NotificationKind.TransferFailed or NotificationKind.ConnectionError => IBrushKind.Bad,
        NotificationKind.PairingRequest or NotificationKind.TransferStarted when n.Actions.Count > 1 => IBrushKind.Warn,
        NotificationKind.TransferCompleted or NotificationKind.DeviceConnected => IBrushKind.Good,
        _ => IBrushKind.Default,
    };

    public void SavePrefs() => Prefs.Save(PrefsPath);

    public void UpdatePrefs(Action<NotificationPrefs> change)
    {
        Prefs.Save(PrefsPath);
        Notifications.UpdatePrefs(change);
        var updated = Notifications.Prefs;
        Prefs.Devices = updated.Devices; Prefs.PairingRequests = updated.PairingRequests;
        Prefs.Transfers = updated.Transfers; Prefs.TransferProgress = updated.TransferProgress;
        Prefs.Clipboard = updated.Clipboard; Prefs.Errors = updated.Errors;
        Prefs.ShowDetails = updated.ShowDetails; Prefs.Sound = updated.Sound;
        SavePrefs();
    }

    public void Start()
    {
        Node.Start();
        StartScreenshotWatcher();
    }

    private sealed class NullSink : INotificationSink
    {
        public void Show(SwavoNotification notification) { }
        public void Close(string key) { }
    }

    /// <summary>Watches ~/Pictures/Screenshots (when it exists) for new screenshot files.</summary>
    private void StartScreenshotWatcher()
    {
        _shotThread = new Thread(() =>
        {
            while (!_disposed)
            {
                try
                {
                    foreach (var dir in new[] { Path.Combine(HomeDir, "Pictures", "Screenshots"), Path.Combine(HomeDir, "Desktop") })
                    {
                        if (!Directory.Exists(dir)) continue;
                        foreach (var f in Directory.EnumerateFiles(dir))
                        {
                            var n = Path.GetFileName(f);
                            if (!(n.StartsWith("Screenshot", StringComparison.OrdinalIgnoreCase) || n.StartsWith("Screen Shot", StringComparison.OrdinalIgnoreCase))) continue;
                            var stamp = f + "|" + File.GetLastWriteTimeUtc(f).Ticks;
                            if (!_seenShots.Add(stamp)) continue;
                            if (DateTime.UtcNow - File.GetLastWriteTimeUtc(f) > TimeSpan.FromMinutes(10)) continue;
                            var info = new FileInfo(f);
                            var notice = new ScreenshotNotice(f, n, info.Length, new DateTimeOffset(info.LastWriteTimeUtc).ToUnixTimeMilliseconds());
                            if (Node.Settings.ScreenshotAutoAccept)
                            {
                                foreach (var peer in Node.ConnectedPeers())
                                {
                                    try { Node.NotifyScreenshot(notice, peer); } catch { }
                                }
                            }
                            else
                            {
                                try { Node.NotifyScreenshot(notice); } catch { }
                            }
                        }
                    }
                }
                catch { }
                Thread.Sleep(3500);
            }
        }) { IsBackground = true, Name = "swavo-shots" };
        _shotThread.Start();
    }

    public void Refresh() => Dispatcher.UIThread.Post(() => Changed?.Invoke());

    public void ShowToast(string title, string body, string? actionTitle = null, Action? action = null, IBrushKind kind = IBrushKind.Default) =>
        Dispatcher.UIThread.Post(() => Toast?.Invoke(new ToastMessage(title, body, actionTitle, action, kind)));

    // ------------------------------------------------------------------ INodeListener (background threads)

    public void OnNearby(IReadOnlyList<NearbyDevice> devices)
    {
        Refresh();
        var paired = Node.Peers.Select(p => p.DeviceId).ToHashSet();
        foreach (var d in devices.Where(d => !d.Paired && !paired.Contains(d.Device.DeviceId)))
        {
            Notifications.Raise(new NotificationInput { Kind = NotificationKind.DeviceDiscovered, SubjectId = d.Device.DeviceId, PeerName = d.Device.Name });
        }
    }

    public void OnPeersChanged(IReadOnlyList<PeerRecord> peers) => Refresh();

    public void OnPairingSession(PairingSession? session) => Refresh();

    public void OnPairingAnnounce(DeviceInfo device, string address, int port, string sessionId)
    {
        Refresh();
        Notifications.Raise(new NotificationInput { Kind = NotificationKind.PairingRequest, SubjectId = sessionId, PeerName = device.Name });
    }

    public void OnPairingResult(bool ok, PeerRecord? peer, string error) => Dispatcher.UIThread.Post(() =>
    {
        if (ok && peer != null)
        {
            ShowToast($"Paired with {peer.Name}", "Both devices keep a key and reconnect by themselves.", kind: IBrushKind.Good);
            Notifications.Raise(new NotificationInput { Kind = NotificationKind.DeviceConnected, SubjectId = peer.DeviceId, PeerName = peer.Name });
        }
        else
        {
            ShowToast("Pairing did not finish", string.IsNullOrWhiteSpace(error) ? "Try a fresh code." : error, kind: IBrushKind.Bad);
        }
        Changed?.Invoke();
    });

    public void OnPaired(PeerRecord peer) => Refresh();

    private readonly ConcurrentDictionary<string, bool> _wasConnected = new();

    public void OnConnection(PeerRecord peer, bool connected)
    {
        Refresh();
        var prev = _wasConnected.TryGetValue(peer.DeviceId, out var v) && v;
        _wasConnected[peer.DeviceId] = connected;
        if (connected && !prev)
            Notifications.Raise(new NotificationInput { Kind = NotificationKind.DeviceConnected, SubjectId = peer.DeviceId, PeerName = peer.Name });
        else if (!connected && prev)
            Notifications.Raise(new NotificationInput { Kind = NotificationKind.DeviceDisconnected, SubjectId = peer.DeviceId, PeerName = peer.Name });
    }

    public void OnTransfer(TransferRecord transfer)
    {
        Refresh();
        var input = new NotificationInput
        {
            Kind = NotificationKind.TransferProgress, SubjectId = transfer.Id, PeerName = transfer.PeerName,
            ItemCount = transfer.Items.Count, Bytes = transfer.TotalBytes,
            Progress = transfer.TotalBytes > 0 ? (double)transfer.TransferredBytes / transfer.TotalBytes : 0,
            Direction = transfer.Direction, TransferKind = transfer.Kind,
        };
        switch (transfer.Status)
        {
            case TransferStatus.Queued:
            case TransferStatus.Active:
                if (transfer.Direction == "out" && transfer.Status == TransferStatus.Active)
                {
                    Notifications.Raise(input with { Kind = NotificationKind.TransferStarted });
                    Notifications.Raise(input);
                }
                else if (transfer.Status == TransferStatus.Active)
                {
                    Notifications.Raise(input);
                }
                break;
            case TransferStatus.Done:
                Notifications.Raise(input with { Kind = NotificationKind.TransferCompleted });
                break;
            case TransferStatus.Failed:
                Notifications.Raise(input with { Kind = NotificationKind.TransferFailed, ErrorReason = EnglishError(transfer.Error) });
                break;
        }
    }

    private static string EnglishError(string? error)
    {
        if (string.IsNullOrWhiteSpace(error)) return "";
        var e = error.Trim();
        if (e.Length > 90) e = e[..90];
        return e.EndsWith('.') ? e : e + ".";
    }

    public void OnOffer(TransferRecord transfer)
    {
        Refresh();
        Notifications.Raise(new NotificationInput
        {
            Kind = NotificationKind.TransferStarted, SubjectId = transfer.Id, PeerName = transfer.PeerName,
            ItemCount = transfer.Items.Count, Bytes = transfer.TotalBytes, Direction = "in", TransferKind = transfer.Kind,
        });
    }

    public void OnClipboard(ClipEntry entry, bool incoming)
    {
        Refresh();
        if (!incoming) return;
        Dispatcher.UIThread.Post(() => ClipboardArrived?.Invoke(entry));
        Notifications.Raise(new NotificationInput { Kind = NotificationKind.ClipboardSynced, SubjectId = entry.Id, PeerName = entry.From });
    }

    public void OnScreenshot(string peerId, ScreenshotNotice notice)
    {
        Refresh();
        var peerName = Node.Peers.FirstOrDefault(p => p.DeviceId == peerId)?.Name ?? "A device";
        if (!Node.Settings.ScreenshotAutoAccept) PendingScreenshots.Enqueue((peerId, notice));
        Notifications.Raise(new NotificationInput
        {
            Kind = NotificationKind.TransferStarted, SubjectId = notice.Id, PeerName = peerName,
            ItemCount = 1, Bytes = notice.Size, Direction = "out", TransferKind = "screenshot",
        });
    }

    public void OnLog(string line) { }

    public void Dispose()
    {
        _disposed = true;
        try { Node.Stop(); } catch { }
        try { _shots?.Dispose(); } catch { }
        Freedesktop?.Dispose();
    }
}
