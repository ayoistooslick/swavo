using System.IO;
using System.IO.Pipes;
using System.Reflection;
using System.Text.Json;
using System.Windows;
using System.Windows.Threading;
using Swavo.Core;
using WinForms = System.Windows.Forms;

namespace Swavo.App;

/// <summary>Everything shared between the window, the tray icon and the core node.</summary>
public sealed class AppState : INodeListener
{
    public SwavoNode Node { get; }
    public MainWindow? Window { get; set; }
    public bool AutoOfferPhotos { get; set; }
    public readonly List<(string PeerId, ScreenshotNotice Notice)> PendingScreenshots = new();
    public NotificationCenter Notifications { get; }
    public WindowsToastSink ToastSink { get; }
    private readonly string _extrasPath;
    private readonly string _notifPrefsPath;

    public event Action? Changed;
    public event Action<TransferRecord>? OfferArrived;
    public event Action<string, string>? Balloon;
    public event Action<ClipEntry, bool>? ClipboardArrived;

    public AppState()
    {
        var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SWAVO", "state");
        Directory.CreateDirectory(dir);
        _extrasPath = Path.Combine(dir, "extras.json");
        Node = new SwavoNode(new StateStore(dir), "windows", Environment.MachineName, this);
        Node.SourceResolver = p => File.Exists(p) ? new FileSource(p) : null;
        LoadExtras();
        _notifPrefsPath = Path.Combine(dir, "notifications.json");
        ToastSink = new WindowsToastSink();
        Notifications = new NotificationCenter(ToastSink, NotificationPrefs.Load(_notifPrefsPath));
        ToastSink.Activated += (action, value) => Post(() => HandleNotificationActivation(action, value));
    }

    /// <summary>Changes notification preferences and stores them in notifications.json.</summary>
    public void SaveNotificationPrefs(Action<NotificationPrefs> change)
    {
        Notifications.UpdatePrefs(change);
        Notifications.Prefs.Save(_notifPrefsPath);
        Changed?.Invoke();
    }

    private void HandleNotificationActivation(string action, string value)
    {
        if (action == "open")
        {
            Window?.OpenSection(value);
            return;
        }
        if ((action == "accept" || action == "decline") && value.StartsWith("transfer-", StringComparison.Ordinal))
        {
            var id = value["transfer-".Length..];
            if (id.EndsWith("-offer", StringComparison.Ordinal)) id = id[..^"-offer".Length];
            Task.Run(() => { try { Node.RespondToOffer(id, action == "accept"); } catch { } });
            Notifications.Dismiss(value);
            Window?.OpenSection("transfers");
            return;
        }
        Window?.OpenSection(action == "retry" ? "transfers" : "devices");
    }

    public void Started()
    {
        Node.Start();
    }

    private void LoadExtras()
    {
        try
        {
            if (!File.Exists(_extrasPath)) return;
            using var doc = JsonDocument.Parse(File.ReadAllText(_extrasPath));
            AutoOfferPhotos = doc.RootElement.TryGetProperty("autoOfferPhotos", out var v) && v.GetBoolean();
        }
        catch { }
    }

    public void SaveExtras()
    {
        try { File.WriteAllText(_extrasPath, JsonSerializer.Serialize(new { autoOfferPhotos = AutoOfferPhotos })); }
        catch { }
    }

    private static void Post(Action a)
    {
        var d = Application.Current?.Dispatcher;
        if (d == null) return;
        d.BeginInvoke(a, DispatcherPriority.Normal);
    }

    public void OnNearby(IReadOnlyList<NearbyDevice> devices) => Post(() => Changed?.Invoke());
    public void OnPeersChanged(IReadOnlyList<PeerRecord> peers) => Post(() => Changed?.Invoke());
    public void OnPairingSession(PairingSession? session) => Post(() => Changed?.Invoke());
    public void OnPairingAnnounce(DeviceInfo device, string address, int port, string sessionId) => Post(() => Changed?.Invoke());
    public void OnPairingResult(bool ok, PeerRecord? peer, string error) => Post(() =>
    {
        Window?.Toast(ok && peer != null ? $"paired with {peer.Name}." : $"pairing didn't go through. {(string.IsNullOrWhiteSpace(error) ? "try a fresh code." : error)}");
        Changed?.Invoke();
    });
    public void OnPaired(PeerRecord peer) => Post(() => Changed?.Invoke());
    public void OnConnection(PeerRecord peer, bool connected) => Post(() =>
    {
        if (connected)
            Notifications.Raise(new NotificationInput { Kind = NotificationKind.DeviceConnected, SubjectId = peer.DeviceId, PeerName = peer.Name });
        Changed?.Invoke();
    });

    public void OnTransfer(TransferRecord transfer) => Post(() =>
    {
        var peer = string.IsNullOrWhiteSpace(transfer.PeerName) ? Node.Peers.FirstOrDefault(p => p.DeviceId == transfer.PeerId)?.Name ?? "A device" : transfer.PeerName;
        var total = transfer.TotalBytes;
        var moved = transfer.TransferredBytes;
        NotificationInput? input = transfer.Status switch
        {
            TransferStatus.Done => new NotificationInput { Kind = NotificationKind.TransferCompleted, SubjectId = transfer.Id, PeerName = peer, ItemCount = transfer.Items.Count, Bytes = total, Direction = transfer.Direction, TransferKind = transfer.Kind },
            TransferStatus.Failed => new NotificationInput { Kind = NotificationKind.TransferFailed, SubjectId = transfer.Id, PeerName = peer, ItemCount = transfer.Items.Count, Bytes = total, Direction = transfer.Direction, TransferKind = transfer.Kind, ErrorReason = transfer.Error ?? "" },
            TransferStatus.Active or "active" or "running" => new NotificationInput { Kind = NotificationKind.TransferProgress, SubjectId = transfer.Id, PeerName = peer, ItemCount = transfer.Items.Count, Bytes = total, Direction = transfer.Direction, TransferKind = transfer.Kind, Progress = total > 0 ? (double)moved / total : -1 },
            _ => null,
        };
        if (input != null) Notifications.Raise(input);
        if (transfer.Status == TransferStatus.Failed && transfer.Direction == "in")
        {
            // Failures still show the tray balloon fallback when Windows suppresses toasts.
        }
        Changed?.Invoke();
    });

    public void OnOffer(TransferRecord transfer) => Post(() =>
    {
        Notifications.Raise(new NotificationInput
        {
            Kind = NotificationKind.TransferStarted, SubjectId = transfer.Id, PeerName = transfer.PeerName,
            ItemCount = transfer.Items.Count, Bytes = transfer.TotalBytes, Direction = "in", TransferKind = transfer.Kind,
        });
        OfferArrived?.Invoke(transfer);
        Changed?.Invoke();
    });

    public void OnClipboard(ClipEntry entry, bool incoming) => Post(() =>
    {
        ClipboardArrived?.Invoke(entry, incoming);
        if (incoming)
        {
            // Privacy: only the sender name goes to the notification policy; the text never does.
            Notifications.Raise(new NotificationInput { Kind = NotificationKind.ClipboardSynced, SubjectId = entry.Id, PeerName = entry.From });
            Changed?.Invoke();
        }
    });

    public void OnScreenshot(string peerId, ScreenshotNotice notice) => Post(() =>
    {
        if (Node.Settings.ScreenshotAutoAccept)
        {
            Task.Run(() => { try { Node.RequestScreenshot(peerId, notice); } catch { } });
        }
        else
        {
            PendingScreenshots.Add((peerId, notice));
            var who = Node.Peers.FirstOrDefault(p => p.DeviceId == peerId)?.Name ?? "Your phone";
            // The screenshot file name is not put in the notification.
            Notifications.Raise(new NotificationInput { Kind = NotificationKind.TransferStarted, SubjectId = notice.Id, PeerName = who, ItemCount = 1, Bytes = notice.Size, Direction = "in", TransferKind = "screenshot" });
            Changed?.Invoke();
        }
    });

    public void OnLog(string line) { }
}

public partial class App : Application
{
    private const string PipeName = "swavo-single-instance-v1";
    private Mutex? _mutex;
    private MainWindow? _win;
    private WinForms.NotifyIcon? _tray;
    public static AppState State { get; private set; } = null!;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        _mutex = new Mutex(true, @"Local\SWAVO-single-instance", out var first);
        if (!first)
        {
            ForwardToRunning(e.Args);
            Shutdown();
            return;
        }
        Ui.ApplyTheme(Ui.SystemPrefersDark());
        State = new AppState();
        State.ToastSink.HookActivations();
        _win = new MainWindow(State);
        State.Window = _win;
        MainWindow = _win;
        _win.Show();
        SetupTray();
        State.Started();
        StartPipe();
        foreach (var arg in e.Args.Skip(1))
        {
            if (PairingLink.Parse(arg) is { } link) { _win.OpenManualPair(link.ToUri()); break; }
        }
    }

    private static void ForwardToRunning(string[] args)
    {
        try
        {
            using var pipe = new NamedPipeClientStream(".", PipeName, PipeDirection.Out);
            pipe.Connect(1200);
            using var w = new StreamWriter(pipe) { AutoFlush = true };
            w.WriteLine("show");
            var files = new List<string>();
            for (int i = 0; i < args.Length; i++)
            {
                if (args[i] == "--send")
                {
                    for (int j = i + 1; j < args.Length; j++) if (File.Exists(args[j])) files.Add(args[j]);
                    break;
                }
                if (File.Exists(args[i])) files.Add(args[i]);
            }
            if (files.Count > 0) w.WriteLine("send|" + string.Join("|", files));
            foreach (var a in args)
            {
                if (PairingLink.Parse(a) is { } link) { w.WriteLine("pair|" + link.ToUri()); break; }
                if (a.StartsWith("swavo://", StringComparison.OrdinalIgnoreCase)) { w.WriteLine("open|" + a); break; }
            }
        }
        catch { }
    }

    private void StartPipe()
    {
        var t = new Thread(() =>
        {
            while (true)
            {
                try
                {
                    using var server = new NamedPipeServerStream(PipeName, PipeDirection.In, 1);
                    server.WaitForConnection();
                    using var r = new StreamReader(server);
                    string? line;
                    while ((line = r.ReadLine()) != null)
                    {
                        var text = line;
                        Dispatcher.BeginInvoke(() =>
                        {
                            _win?.BringBack();
                            if (text.StartsWith("send|"))
                            {
                                var files = text.Substring(5).Split('|', StringSplitOptions.RemoveEmptyEntries).Where(File.Exists).ToArray();
                                if (files.Length > 0) _win?.SendPaths(files);
                            }
                            else if (text.StartsWith("pair|")) _win?.OpenManualPair(text.Substring(5));
                            else if (text.StartsWith("open|")) _win?.OpenSection(text.Substring(5));
                        });
                    }
                }
                catch { Thread.Sleep(300); }
            }
        }) { IsBackground = true, Name = "swavo-pipe" };
        t.Start();
    }

    private static System.Drawing.Icon LoadIcon()
    {
        try
        {
            var s = GetResourceStream(new Uri("pack://application:,,,/Assets/swavo.ico"))?.Stream;
            if (s != null) return new System.Drawing.Icon(s);
        }
        catch { }
        return System.Drawing.SystemIcons.Application;
    }

    private void SetupTray()
    {
        _tray = new WinForms.NotifyIcon { Icon = LoadIcon(), Text = "SWAVO", Visible = true };
        var menu = new WinForms.ContextMenuStrip();
        menu.Items.Add("open SWAVO", null, (_, _) => _win?.BringBack());
        menu.Items.Add("send files to my phone…", null, (_, _) => _win?.PickAndSend());
        menu.Items.Add(new WinForms.ToolStripSeparator());
        menu.Items.Add("quit", null, (_, _) => Quit());
        _tray.ContextMenuStrip = menu;
        _tray.DoubleClick += (_, _) => _win?.BringBack();
        _tray.BalloonTipClicked += (_, _) => _win?.BringBack();
        _tray.ShowBalloonTip(1500, "swavo is up", "waiting for your paired devices.", WinForms.ToolTipIcon.None);

        State.ToastSink.Fallback += (title, text) =>
        {
            try { _tray?.ShowBalloonTip(2500, title, text, WinForms.ToolTipIcon.None); } catch { }
        };
        State.Changed += () =>
        {
            try { _tray.Text = State.Node.ConnectedPeers().Count > 0 ? "SWAVO — connected" : "SWAVO"; } catch { }
        };
    }

    public void Quit()
    {
        try
        {
            State.Node.Stop();
        }
        catch { }
        _tray?.Dispose();
        _tray = null;
        _win?.Close();
        Shutdown();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        try { _tray?.Dispose(); } catch { }
        base.OnExit(e);
    }
}
