using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Microsoft.Win32;
using Swavo.Core;

namespace Swavo.App;

public partial class MainWindow : Window
{
    [DllImport("user32.dll")]
    private static extern uint GetClipboardSequenceNumber();

    private readonly AppState _s;
    private readonly DispatcherTimer _timer;
    private bool _ready;
    private string _tab = "home";

    private PairingSession? _pairing;
    private List<MoveCategory>? _moveCats;
    private string? _moveCatsPeer;
    private bool _moveBusy;
    private readonly Dictionary<string, List<MoveItem>> _moveItems = new();
    private readonly Dictionary<string, HashSet<string>> _moveSel = new();
    private readonly HashSet<string> _moveOpen = new();

    private GalleryPage? _gallery;
    private string _galleryQuery = "";
    private string? _galleryPeer;
    private bool _galleryBusy;
    private readonly HashSet<string> _gallerySel = new();
    private readonly Dictionary<string, BitmapImage?> _thumbs = new();
    private readonly HashSet<string> _thumbAsked = new();

    private List<GoogleAccount> _phoneAccounts = new();
    private string? _accountsPeer;
    private bool _accountsBusy;

    private string _clipDraft = "";
    private string _nameDraft = "";
    private bool _nameDraftInit;
    private long _clipSeq;
    private string _lastClip = "";
    private bool _suppressClip;
    private bool _photosPrimed;
    private DateTime _lastPhotoPoll = DateTime.MinValue;
    private long _autoStart = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
    private readonly HashSet<string> _seenPhotos = new();

    private string _toast = "";
    private readonly DispatcherTimer _toastTimer = new() { Interval = TimeSpan.FromSeconds(5) };
    private Action? _toastAction;

    public MainWindow(AppState state)
    {
        InitializeComponent();
        _s = state;
        _s.Changed += () => { if (IsVisible) Render(); };
        _s.ClipboardArrived += OnClipboardArrived;
        _timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(700) };
        _timer.Tick += (_, _) => Tick();
        _timer.Start();
        _toastTimer.Tick += (_, _) => HideToast();
        PreviewKeyDown += OnPreviewKey;
        _ready = true;
        Render();
    }

    private SwavoNode N => _s.Node;
    private PeerRecord? Connected => N.Peers.FirstOrDefault(p => N.IsConnected(p.DeviceId));

    // ------------------------------------------------------------------ chrome

    private void OnTabChecked(object sender, RoutedEventArgs e)
    {
        if (!_ready) return;
        _tab = sender == TabMove ? "move" : sender == TabSend ? "send" : sender == TabGallery ? "gallery" : sender == TabYou ? "you" : "home";
        if (_tab == "move") EnsureMoveCats();
        if (_tab == "gallery") { EnsureGallery(); }
        if (_tab == "you") EnsureAccounts();
        Render();
    }

    private void Render()
    {
        if (!_ready) return;
        StatusText.Text = N.Peers.Count == 0 ? "not paired yet" : Connected != null ? "connected" : "nobody's connected rn.";
        PageHost.Children.Clear();
        switch (_tab)
        {
            case "home": BuildHome(); break;
            case "move": BuildMove(); break;
            case "send": BuildSend(); break;
            case "gallery": BuildGallery(); break;
            default: BuildYou(); break;
        }
    }

    public void Toast(string msg) => ShowToast("SWAVO", msg);

    /// <summary>Shows the in-app toast card (separate from the native Windows notification).</summary>
    public void ShowToast(string title, string body, Action? click = null, double seconds = 5)
    {
        if (!_ready) return;
        _toast = body;
        _toastAction = click;
        ToastTitle.Text = title;
        ToastBody.Text = body;
        ToastLayer.Visibility = Visibility.Visible;
        if (Ui.ReducedMotion())
        {
            ToastLayer.Opacity = 1;
            ToastShift.Y = 0;
        }
        else
        {
            ToastLayer.BeginAnimation(OpacityProperty, new System.Windows.Media.Animation.DoubleAnimation(0, 1, TimeSpan.FromMilliseconds(160)));
            ToastShift.BeginAnimation(System.Windows.Media.TranslateTransform.YProperty, new System.Windows.Media.Animation.DoubleAnimation(14, 0, TimeSpan.FromMilliseconds(180)));
        }
        _toastTimer.Stop();
        _toastTimer.Interval = TimeSpan.FromSeconds(seconds);
        _toastTimer.Start();
    }

    private void HideToast()
    {
        _toastTimer.Stop();
        ToastLayer.Visibility = Visibility.Collapsed;
        _toast = "";
    }

    private void OnToastClick(object sender, MouseButtonEventArgs e)
    {
        var a = _toastAction;
        _toastAction = null;
        HideToast();
        a?.Invoke();
    }

    private void OnManualPairClick(object sender, RoutedEventArgs e) => OpenManualPair();

    private void OnPreviewKey(object sender, KeyEventArgs e)
    {
        if (Keyboard.Modifiers != ModifierKeys.Control) return;
        var tab = e.Key switch
        {
            Key.D1 or Key.NumPad1 => TabHome,
            Key.D2 or Key.NumPad2 => TabMove,
            Key.D3 or Key.NumPad3 => TabSend,
            Key.D4 or Key.NumPad4 => TabGallery,
            Key.D5 or Key.NumPad5 => TabYou,
            _ => null,
        };
        if (tab != null) { tab.IsChecked = true; e.Handled = true; }
        else if (e.Key == Key.P) { OpenManualPair(); e.Handled = true; }
    }

    /// <summary>Jumps to a page from a notification, deep link or tray menu.</summary>
    public void OpenSection(string section)
    {
        var s = (section ?? "").Trim().ToLowerInvariant();
        var tab = s switch
        {
            "move" => TabMove,
            "transfers" or "send" or "clipboard" or "pairing" or "offers" => TabSend,
            "gallery" => TabGallery,
            "settings" or "you" or "notifications" => TabYou,
            _ => TabHome,
        };
        if (tab.IsChecked == true) OnTabChecked(tab, new RoutedEventArgs());
        else tab.IsChecked = true;
    }

    /// <summary>Opens the manual pairing dialog, optionally pre-filled from a swavo://pair? link.</summary>
    public void OpenManualPair(string? linkText = null)
    {
        BringBack();
        var uri = Ui.Input(linkText ?? "", 420);
        uri.Margin = new Thickness(0, 0, 0, 4);
        var host = Ui.Input("", 220);
        var port = Ui.Input(N.Settings.ListenPort.ToString(), 90);
        var session = Ui.Input("", 300);
        var code = Ui.Input("", 120);
        var dlg = new Window
        {
            Title = "Pair manually", Width = 580, SizeToContent = SizeToContent.Height, Owner = this,
            WindowStartupLocation = WindowStartupLocation.CenterOwner, Background = Ui.Paper, ResizeMode = ResizeMode.NoResize, Icon = Icon,
        };
        void Fill()
        {
            var link = PairingLink.Parse(uri.Text);
            if (link == null) { Toast("that pairing link isn't valid."); return; }
            host.Text = link.Host; port.Text = link.Port.ToString(); session.Text = link.SessionId; code.Text = link.Code;
        }
        var body = Ui.V(
            Ui.T("pair manually", 17, Ui.Ink, bold: true),
            Ui.T("use this when devices can't discover each other, for example inside a Linux container on a Chromebook. on the other device choose \"show pairing code\", then paste its swavo://pair? link or type the details.", 13, Ui.Muted),
            Ui.Gap(10),
            Ui.Section("pairing link"), uri,
            Ui.Row(Ui.Btn("use link", false, Fill)),
            Ui.Gap(4),
            Ui.Section("or type the details"),
            Ui.T("host", 12, Ui.Muted, bold: true), host,
            Ui.Row(Ui.V(Ui.T("port", 12, Ui.Muted, bold: true), port), Ui.Gap(10), Ui.V(Ui.T("six-digit code", 12, Ui.Muted, bold: true), code)),
            Ui.T("session id", 12, Ui.Muted, bold: true), session,
            Ui.Gap(10),
            Ui.Row(
                Ui.Btn("pair", true, () =>
                {
                    var raw = uri.Text.Trim();
                    var link = raw.Length > 0 ? PairingLink.Parse(raw) : null;
                    link ??= PairingLink.Create(host.Text, port.Text, session.Text, code.Text);
                    if (link == null) { Toast("check the pairing details — host, port, session id and six-digit code are all needed."); return; }
                    dlg.Close();
                    Run(() => N.JoinPairing(link.Host, link.Port, link.SessionId, link.Code));
                }),
                Ui.Btn("cancel", false, () => dlg.Close())
            )
        );
        body.Margin = new Thickness(22);
        dlg.Content = body;
        dlg.ShowDialog();
    }

    public void BringBack()
    {
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Show();
        Activate();
        Topmost = true;
        Topmost = false;
    }

    private static void Run(Action a) => Task.Run(() => { try { a(); } catch { } });

    // ------------------------------------------------------------------ drag & drop / context menu

    private void OnDragOver(object sender, DragEventArgs e)
    {
        e.Effects = e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None;
        e.Handled = true;
    }

    private void OnDrop(object sender, DragEventArgs e)
    {
        if (e.Data.GetData(DataFormats.FileDrop) is string[] files && files.Length > 0) SendPaths(files);
    }

    public void PickAndSend()
    {
        var dlg = new OpenFileDialog { Multiselect = true, Title = "what's coming with you?" };
        if (dlg.ShowDialog(this) == true) SendPaths(dlg.FileNames);
    }

    private void PickFolderAndSend()
    {
        using var dlg = new System.Windows.Forms.FolderBrowserDialog { Description = "pick a folder to send to your phone" };
        if (dlg.ShowDialog() == System.Windows.Forms.DialogResult.OK) SendPaths(new[] { dlg.SelectedPath });
    }

    private string? PickFolder(string title)
    {
        using var dlg = new System.Windows.Forms.FolderBrowserDialog { Description = title };
        return dlg.ShowDialog() == System.Windows.Forms.DialogResult.OK ? dlg.SelectedPath : null;
    }

    public void SendPaths(string[] paths)
    {
        var sources = FileExpansion.Expand(paths);
        if (sources.Count == 0) { Toast("nothing readable in there."); return; }
        var peer = Connected;
        if (peer == null) { Toast("nobody's connected rn. pair a phone first."); return; }
        Toast($"heading to {peer.Name}.");
        Run(() => N.QueueTransfer(peer.DeviceId, "file", sources));
    }

    // ------------------------------------------------------------------ home

    private void BuildHome()
    {
        var peers = N.Peers.ToList();
        if (peers.Count == 0)
        {
            PageHost.Children.Add(Ui.Head("Your phone, on your PC."));
            PageHost.Children.Add(Ui.Lead("Pair once on your Wi-Fi. SWAVO finds the other device and reconnects on its own. No account, no cloud."));
            PageHost.Children.Add(Ui.Gap(14));
            PageHost.Children.Add(Ui.Card(Ui.V(
                Ui.T("Bring your devices together", 17, Ui.Ink, bold: true),
                Ui.T("1  Open SWAVO on both devices on the same Wi-Fi network.", 13.5, Ui.Ink),
                Ui.T("2  Show a pairing code here. A six-digit code appears.", 13.5, Ui.Ink),
                Ui.T("3  Type the code on the other device. Both say paired.", 13.5, Ui.Ink)
            )));
            PageHost.Children.Add(Ui.Gap(6));
        }

        var session = _pairing ?? N.CurrentPairing;
        if (session != null && !session.Expired(DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()))
        {
            _pairing = session;
            var code = session.Code.Length == 6 ? session.Code.Substring(0, 3) + " " + session.Code.Substring(3) : session.Code;
            PageHost.Children.Add(Ui.Card(Ui.V(
                Ui.Section("Pairing mode is on · type this on the other device"),
                Ui.T(code, 42, Ui.Ink, bold: true, mono: true),
                Ui.Tiny("Single use. It stops working after two minutes."),
                Ui.Gap(10),
                Ui.Btn("Cancel pairing", false, () => Run(() => N.CancelPairing()))
            )));
        }
        else
        {
            PageHost.Children.Add(Ui.Card(Ui.V(
                Ui.T("Pair another device", 16.5, Ui.Ink, bold: true),
                Ui.T("Show a code here and type it on the phone, or enter a code the phone is showing.", 13.5, Ui.Muted),
                Ui.Gap(10),
                Ui.Row(
                    Ui.Btn("Show pairing code", true, () => Run(() => N.StartPairing())),
                    Ui.Btn("I have a code from my phone", false, PromptJoin)
                )
            )));
        }

        var pending = _s.PendingScreenshots.ToList();
        foreach (var (pid, notice) in pending)
        {
            PageHost.Children.Add(Ui.Card(Ui.V(
                Ui.Section("screenshot waiting on your phone"),
                Ui.T(notice.Name, 15.5, Ui.Ink, bold: true),
                Ui.Tiny($"{Ui.Bytes(notice.Size)} · {Ui.Ago(notice.Mtime)}"),
                Ui.Gap(8),
                Ui.Row(
                    Ui.Btn("bring it over", true, () =>
                    {
                        _s.PendingScreenshots.RemoveAll(x => x.Notice.Id == notice.Id);
                        Run(() => N.RequestScreenshot(pid, notice));
                        Toast("pulling that screenshot over.");
                    }),
                    Ui.Btn("not now", false, () => { _s.PendingScreenshots.RemoveAll(x => x.Notice.Id == notice.Id); Render(); })
                )
            )));
        }

        var nearby = N.Nearby();
        var joinable = nearby.Where(d => !d.Paired && !string.IsNullOrEmpty(d.PairingSession)).ToList();
        if (peers.Count == 0 || joinable.Count > 0 || nearby.Count > 0)
        {
            PageHost.Children.Add(Ui.Section("Nearby"));
            if (nearby.Count == 0) PageHost.Children.Add(Ui.Empty("No devices found yet", "Open SWAVO on another device on the same Wi-Fi. Devices announce themselves on UDP 47821 — give it a few seconds."));
            foreach (var d in nearby)
            {
                var row = new Grid();
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                var info = Ui.V(
                    Ui.T(d.Device.Name, 16, Ui.Ink, bold: true),
                    Ui.T($"{d.Device.Platform} · {d.Address}" + (d.Paired ? " · paired" : ""), 12.5, Ui.Muted)
                );
                row.Children.Add(info);
                if (!string.IsNullOrEmpty(d.PairingSession) && !d.Paired)
                {
                    var b = Ui.Btn("join with code", false, () => PromptJoinFor(d));
                    Grid.SetColumn(b, 1);
                    b.VerticalAlignment = VerticalAlignment.Center;
                    row.Children.Add(b);
                }
                PageHost.Children.Add(Ui.Card(row));
            }
        }

        if (peers.Count > 0)
        {
            PageHost.Children.Add(Ui.Section("Paired devices"));
            foreach (var p in peers)
            {
                var connected = N.IsConnected(p.DeviceId);
                var head = Ui.Row();
                var dot = new Border { Width = 10, Height = 10, CornerRadius = new CornerRadius(5), Background = connected ? Ui.Orange : Ui.Paper, BorderBrush = connected ? Ui.Orange : Ui.Hair, BorderThickness = new Thickness(1), Margin = new Thickness(0, 0, 10, 0) };
                head.Children.Add(dot);
                head.Children.Add(Ui.V(
                    Ui.T(p.Name, 16.5, Ui.Ink, bold: true),
                    Ui.T(connected ? $"connected · {p.Platform}" : $"offline — comes back when it can · seen {Ui.Ago(p.LastSeen)}", 12.5, Ui.Muted)
                ));
                var actions = Ui.Row();
                if (!connected) actions.Children.Add(Ui.Btn("try now", false, () => Run(() => N.ConnectPeer(p.DeviceId))));
                actions.Children.Add(Ui.Btn("forget this device", false, () => { Run(() => N.RevokePeer(p.DeviceId)); Render(); }));
                PageHost.Children.Add(Ui.Card(Ui.V(
                    head,
                    Ui.Gap(6),
                    Ui.T($"key {p.Fingerprint[..Math.Min(20, p.Fingerprint.Length)]}…", 11.5, Ui.Muted, mono: true),
                    Ui.Gap(10),
                    actions
                )));
            }
        }
    }

    private void PromptJoin()
    {
        var box = Ui.Input("", 200);
        box.Margin = new Thickness(0, 0, 0, 4);
        var dlg = new Window
        {
            Title = "join with a code", Width = 420, SizeToContent = SizeToContent.Height, Owner = this, WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Background = Ui.Paper, ResizeMode = ResizeMode.NoResize, Icon = Icon,
        };
        var body = Ui.V(
            Ui.T("what's the code on your phone?", 15.5, Ui.Ink, bold: true),
            Ui.Tiny("six digits, from the phone's home tab."),
            Ui.Gap(8),
            box,
            Ui.Row(
                Ui.Btn("join", true, () =>
                {
                    var code = box.Text.Trim();
                    dlg.Close();
                    Run(() =>
                    {
                        var peer = N.JoinPairing("", 0, "", code);
                        if (peer == null) Toast("that code didn't match.");
                        else Toast($"paired with {peer.Name}.");
                    });
                }),
                Ui.Btn("never mind", false, () => dlg.Close())
            )
        );
        body.Margin = new Thickness(20);
        dlg.Content = body;
        dlg.ShowDialog();
    }

    private void PromptJoinFor(NearbyDevice d)
    {
        var sessionId = d.PairingSession ?? "";
        var box = Ui.Input("", 200);
        box.Margin = new Thickness(0, 0, 0, 4);
        var dlg = new Window
        {
            Title = "join " + d.Device.Name, Width = 420, SizeToContent = SizeToContent.Height, Owner = this, WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Background = Ui.Paper, ResizeMode = ResizeMode.NoResize, Icon = Icon,
        };
        var body = Ui.V(
            Ui.T("code on " + d.Device.Name, 15.5, Ui.Ink, bold: true),
            Ui.Gap(8),
            box,
            Ui.Row(
                Ui.Btn("join", true, () =>
                {
                    var code = box.Text.Trim();
                    dlg.Close();
                    Run(() =>
                    {
                        var peer = N.JoinPairing(d.Address, d.Port, sessionId, code);
                        Toast(peer == null ? "that code didn't match." : $"paired with {peer.Name}.");
                    });
                }),
                Ui.Btn("never mind", false, () => dlg.Close())
            )
        );
        body.Margin = new Thickness(20);
        dlg.Content = body;
        dlg.ShowDialog();
    }

    // ------------------------------------------------------------------ move

    private void EnsureMoveCats()
    {
        var peer = Connected;
        if (peer == null) return;
        if (_moveBusy || (_moveCats != null && _moveCatsPeer == peer.DeviceId)) return;
        _moveBusy = true;
        var pid = peer.DeviceId;
        Run(() =>
        {
            var cats = N.MoveCategories(pid);
            Dispatcher.BeginInvoke(() =>
            {
                _moveBusy = false;
                if (cats != null)
                {
                    if (_moveCatsPeer != pid)
                    {
                        _moveCatsPeer = pid;
                        _moveItems.Clear();
                        _moveSel.Clear();
                        _moveOpen.Clear();
                    }
                    _moveCats = cats;
                }
                Render();
            });
        });
    }

    private void LoadMoveItems(string cat, Action? after = null)
    {
        var peer = Connected;
        if (peer == null) return;
        var pid = peer.DeviceId;
        Run(() =>
        {
            var page = N.MoveItems(pid, cat, 0, 300);
            Dispatcher.BeginInvoke(() =>
            {
                if (page != null) _moveItems[cat] = page.Items;
                after?.Invoke();
                Render();
            });
        });
    }

    private List<string> SelectedMoveIds(string cat) => _moveSel.TryGetValue(cat, out var set) ? set.ToList() : new List<string>();

    private void BuildMove()
    {
        PageHost.Children.Add(Ui.Head("SWAVO MOVE"));
        PageHost.Children.Add(Ui.Lead("Pick what leaves the phone. Nothing moves until you say so, and nothing on the phone gets deleted."));
        PageHost.Children.Add(Ui.Gap(12));

        PageHost.Children.Add(Ui.Card(Ui.V(
            Ui.Section("going to"),
            Ui.T(N.DestRoot(), 14, Ui.Ink, mono: true),
            Ui.Gap(8),
            Ui.Btn("change folder", false, () =>
            {
                var dir = PickFolder("where should the phone's stuff land?");
                if (dir != null) { Run(() => N.UpdateSettings(s => s.DestDir = dir)); Render(); }
            })
        )));

        var peer = Connected;
        if (peer == null)
        {
            PageHost.Children.Add(Ui.Card(Ui.V(Ui.T("No device connected", 15.5, Ui.Ink, bold: true), Ui.T("Open SWAVO on your phone and connect. The list below fills in from the phone itself.", 13.5, Ui.Muted))));
            AddMoveProgress();
            return;
        }
        EnsureMoveCats();
        if (_moveBusy) { PageHost.Children.Add(Ui.T("asking the phone what it has…", 14, Ui.Muted)); return; }
        var cats = _moveCats;
        if (cats == null) { PageHost.Children.Add(Ui.T("couldn't get the list from the phone. try again in a second.", 14, Ui.Muted)); return; }

        int totalSel = 0;
        long bytesSel = 0;
        foreach (var cat in cats)
        {
            var sel = _moveSel.TryGetValue(cat.Id, out var set) ? set : null;
            var itemsLoaded = _moveItems.TryGetValue(cat.Id, out var items);
            var nSel = sel?.Count ?? 0;
            var bSel = itemsLoaded && sel != null ? items.Where(i => sel.Contains(i.Id)).Sum(i => i.Size) : 0;
            totalSel += nSel;
            bytesSel += bSel;

            var head = new Grid();
            head.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var checks = Ui.Check($"{cat.Title} — {(cat.Count == 0 ? "nothing here yet" : $"{cat.Count} {(cat.Count == 1 ? "file" : "files")} · {Ui.Bytes(cat.Bytes)}")}", nSel > 0, v =>
            {
                if (!v)
                {
                    _moveSel.Remove(cat.Id);
                    Render();
                    return;
                }
                if (_moveItems.ContainsKey(cat.Id)) SelectAllMove(cat.Id);
                else LoadMoveItems(cat.Id, () => SelectAllMove(cat.Id));
            });
            checks.VerticalAlignment = VerticalAlignment.Center;
            head.Children.Add(checks);
            if (cat.Count > 0)
            {
                var look = Ui.Btn(_moveOpen.Contains(cat.Id) ? "hide" : "look inside", false, () =>
                {
                    if (!_moveOpen.Add(cat.Id)) _moveOpen.Remove(cat.Id);
                    if (_moveOpen.Contains(cat.Id) && !_moveItems.ContainsKey(cat.Id)) LoadMoveItems(cat.Id);
                    else Render();
                });
                Grid.SetColumn(look, 1);
                look.VerticalAlignment = VerticalAlignment.Center;
                head.Children.Add(look);
            }
            var body = Ui.V(head);
            if (nSel > 0) body.Children.Add(Ui.Tiny($"{nSel} selected" + (itemsLoaded ? $" · {Ui.Bytes(bSel)}" : "")));
            if (_moveOpen.Contains(cat.Id))
            {
                if (!itemsLoaded) body.Children.Add(Ui.Tiny("loading…"));
                else
                {
                    body.Children.Add(Ui.Gap(8));
                    foreach (var it in items!)
                    {
                        var id = it.Id;
                        body.Children.Add(Ui.Check($"{it.Name} · {Ui.Bytes(it.Size)}", sel != null && sel.Contains(id), v =>
                        {
                            if (!_moveSel.TryGetValue(cat.Id, out var s2)) { s2 = new HashSet<string>(); _moveSel[cat.Id] = s2; }
                            if (v) s2.Add(id); else s2.Remove(id);
                            Render();
                        }));
                    }
                    if (items!.Count == 0) body.Children.Add(Ui.Tiny("nothing in here."));
                }
            }
            PageHost.Children.Add(Ui.Card(body));
        }

        PageHost.Children.Add(Ui.Card(Ui.V(
            Ui.T(totalSel == 0 ? "nothing picked yet" : $"{totalSel} {(totalSel == 1 ? "file" : "files")} picked" + (bytesSel > 0 ? $" · {Ui.Bytes(bytesSel)}" : ""), 15.5, Ui.Ink, bold: true),
            Ui.Tiny("originals stay on the phone. duplicates get skipped, name clashes get a (2)."),
            Ui.Gap(10),
            Ui.Row(
                Ui.Btn("bring them over", true, BringSelectedMove),
                Ui.Btn("refresh list", false, () => { _moveCats = null; _moveCatsPeer = null; EnsureMoveCats(); Render(); })
            )
        )));

        AddMoveProgress();
    }

    private void SelectAllMove(string cat)
    {
        if (!_moveItems.TryGetValue(cat, out var items)) return;
        _moveSel[cat] = items.Select(i => i.Id).ToHashSet();
        Render();
    }

    private void BringSelectedMove()
    {
        var peer = Connected;
        if (peer == null) { Toast("nobody's connected rn."); return; }
        var refs = new List<MoveRef>();
        foreach (var (cat, set) in _moveSel)
            foreach (var id in set) refs.Add(new MoveRef(cat, id));
        if (refs.Count == 0) { Toast("pick something first."); return; }
        var pid = peer.DeviceId;
        Toast($"bringing {refs.Count} {(refs.Count == 1 ? "thing" : "things")} over.");
        Run(() => N.Pull(pid, "move", refs));
    }

    private void AddMoveProgress()
    {
        var moving = N.Transfers.Where(t => t.Kind == "move").OrderByDescending(t => t.CreatedAt).Take(8).ToList();
        if (moving.Count == 0) return;
        PageHost.Children.Add(Ui.Section("on the move"));
        foreach (var t in moving) PageHost.Children.Add(TransferCard(t));
    }

    // ------------------------------------------------------------------ send

    private void BuildSend()
    {
        PageHost.Children.Add(Ui.Head("send"));
        var peer = Connected;
        if (peer == null)
        {
            PageHost.Children.Add(Ui.Card(Ui.V(Ui.T("No device connected", 15.5, Ui.Ink, bold: true), Ui.T("Pair a phone on the Home tab, or wait for it to come back. Then everything here starts working.", 13.5, Ui.Muted))));
        }
        else
        {
            PageHost.Children.Add(Ui.T($"Sending to {peer.Name}.", 13.5, Ui.AccentText, bold: true));
            PageHost.Children.Add(Ui.Gap(8));
        }

        PageHost.Children.Add(Ui.Card(Ui.V(
            Ui.T("what's coming with you?", 16, Ui.Ink, bold: true),
            Ui.T("pick files or a folder, or drag them onto this window. folders keep their shape on the phone.", 13, Ui.Muted),
            Ui.Gap(10),
            Ui.Row(
                Ui.Btn("pick files", true, PickAndSend),
                Ui.Btn("pick a folder", false, PickFolderAndSend)
            )
        )));

        foreach (var offer in N.PendingOffers())
        {
            var names = string.Join(", ", offer.Items.Select(i => i.Name));
            if (names.Length > 140) names = names[..140] + "…";
            PageHost.Children.Add(Ui.Card(Ui.V(
                Ui.Section($"coming your way from {offer.PeerName}"),
                Ui.T(names, 15.5, Ui.Ink, bold: true),
                Ui.Gap(8),
                Ui.Row(
                    Ui.Btn("take it", true, () => { Run(() => N.RespondToOffer(offer.Id, true)); Render(); }),
                    Ui.Btn("no thanks", false, () => { Run(() => N.RespondToOffer(offer.Id, false)); Render(); })
                )
            )));
        }

        var clip = new StackPanel();
        clip.Children.Add(Ui.T("shared clipboard", 16, Ui.Ink, bold: true));
        clip.Children.Add(Ui.Gap(6));
        clip.Children.Add(Ui.Check("sync the clipboard", N.Settings.ClipboardEnabled, v => { Run(() => N.UpdateSettings(s => s.ClipboardEnabled = v)); Render(); }));
        clip.Children.Add(Ui.Tiny("text only. passwords and one-time codes never leave the device. on the phone, swavo can only read the clipboard while the app is open."));
        clip.Children.Add(Ui.Gap(10));
        var edit = Ui.Input("type or paste something", 360);
        edit.Text = _clipDraft;
        edit.TextChanged += (_, _) => _clipDraft = edit.Text;
        clip.Children.Add(Ui.Row(
            edit,
            Ui.Btn("send", false, () =>
            {
                var text = _clipDraft.Trim();
                if (text.Length == 0) { Toast("nothing to send."); return; }
                Run(() =>
                {
                    var ok = N.SendClipboard(text);
                    Dispatcher.BeginInvoke(() =>
                    {
                        if (ok) { _clipDraft = ""; Toast("clipboard sent."); Render(); }
                        else Toast(!N.Settings.ClipboardEnabled ? "turn sync on first." : Connected == null ? "nobody to send it to." : "that looks like a secret — kept it on this pc.");
                    });
                });
            })
        ));
        var hist = N.ClipHistory.Take(8).ToList();
        if (hist.Count > 0)
        {
            clip.Children.Add(Ui.Gap(8));
            clip.Children.Add(Ui.Section("recent clipboard"));
            foreach (var c in hist)
            {
                var text = c.Text.Replace("\r", " ").Replace("\n", " ");
                if (text.Length > 90) text = text[..90] + "…";
                clip.Children.Add(Ui.T($"{(c.Direction == "in" ? "←" : "→")} {text}", 13, Ui.Ink));
            }
            clip.Children.Add(Ui.Gap(8));
            clip.Children.Add(Ui.Btn("clear history", false, () => { Run(() => N.ClearClipboardHistory()); Render(); }));
        }
        PageHost.Children.Add(Ui.Card(clip));

        PageHost.Children.Add(Ui.Section("history"));
        var list = N.Transfers.OrderByDescending(t => t.CreatedAt).Take(30).ToList();
        if (list.Count == 0) PageHost.Children.Add(Ui.Empty("Nothing transferred yet", "Send files from Home or Send, or ask your phone for photos in SWAVO MOVE."));
        foreach (var t in list) PageHost.Children.Add(TransferCard(t));
    }

    private static string StatusWord(TransferRecord t) => t.Status switch
    {
        TransferStatus.Done => "all yours.",
        TransferStatus.Active => "moving",
        TransferStatus.Queued => "waiting",
        TransferStatus.Paused => "paused",
        TransferStatus.Failed => "didn't land",
        TransferStatus.Cancelled => "cancelled",
        TransferStatus.Partial => "partly there",
        _ => t.Status,
    };

    private Border TransferCard(TransferRecord t)
    {
        var head = new Grid();
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var dir = t.Direction == "out" ? $"to {t.PeerName}" : $"from {t.PeerName}";
        head.Children.Add(Ui.Section($"{t.Kind} · {dir}"));
        var word = Ui.T(StatusWord(t), 12.5, t.Status == TransferStatus.Failed ? Ui.Bad : Ui.Muted, bold: true);
        Grid.SetColumn(word, 1);
        head.Children.Add(word);
        var names = string.Join(", ", t.Items.Take(2).Select(i => i.Name)) + (t.Items.Count > 2 ? $" +{t.Items.Count - 2} more" : "");
        var body = Ui.V(head, Ui.Gap(4), Ui.T(string.IsNullOrEmpty(names) ? "no items" : names, 15, Ui.Ink, bold: true));
        if (t.TotalBytes > 0)
        {
            body.Children.Add(Ui.Bar(t.TotalBytes == 0 ? 0 : (double)t.TransferredBytes / t.TotalBytes));
            body.Children.Add(Ui.Tiny($"{Ui.Bytes(t.TransferredBytes)} of {Ui.Bytes(t.TotalBytes)}" + (t.FailedCount > 0 ? $" · {t.FailedCount} didn't make it" : "")));
        }
        if (!string.IsNullOrWhiteSpace(t.Error)) body.Children.Add(Ui.T(t.Error, 12.5, Ui.Bad));
        var canCancel = t.Status == TransferStatus.Active || t.Status == TransferStatus.Queued || t.Status == TransferStatus.Paused;
        var canRetry = t.Status == TransferStatus.Failed || t.Status == TransferStatus.Cancelled || t.Status == TransferStatus.Partial || (t.Status == TransferStatus.Done && t.FailedCount > 0);
        if (canCancel || canRetry)
        {
            var row = Ui.Row();
            if (canCancel) row.Children.Add(Ui.Btn("cancel", false, () => { Run(() => N.CancelTransfer(t.Id)); Render(); }));
            if (canRetry) row.Children.Add(Ui.Btn("retry", false, () => { Run(() => N.RetryTransfer(t.Id)); Render(); }));
            body.Children.Add(Ui.Gap(10));
            body.Children.Add(row);
        }
        return Ui.Card(body);
    }

    // ------------------------------------------------------------------ gallery

    private void EnsureGallery()
    {
        var peer = Connected;
        if (peer == null) return;
        if (_galleryPeer != peer.DeviceId)
        {
            _gallery = null;
            _gallerySel.Clear();
            _thumbs.Clear();
            _thumbAsked.Clear();
            _galleryPeer = peer.DeviceId;
            LoadGallery();
        }
    }

    private void LoadGallery()
    {
        var peer = Connected;
        if (peer == null) return;
        if (_galleryBusy) return;
        _galleryBusy = true;
        var pid = peer.DeviceId;
        var q = _galleryQuery;
        Run(() =>
        {
            var page = N.GalleryList(pid, 0, 60, string.IsNullOrWhiteSpace(q) ? null : q);
            Dispatcher.BeginInvoke(() =>
            {
                _galleryBusy = false;
                _gallery = page;
                Render();
            });
        });
    }

    private void AskThumb(string mediaId)
    {
        var peer = Connected;
        if (peer == null || !_thumbAsked.Add(mediaId)) return;
        var pid = peer.DeviceId;
        Run(() =>
        {
            var bytes = N.GalleryThumb(pid, mediaId, 220);
            var img = ToImage(bytes);
            Dispatcher.BeginInvoke(() =>
            {
                _thumbs[mediaId] = img;
                if (_tab == "gallery") Render();
            });
        });
    }

    private static BitmapImage? ToImage(byte[]? bytes)
    {
        if (bytes == null || bytes.Length == 0) return null;
        try
        {
            var img = new BitmapImage();
            using var ms = new MemoryStream(bytes);
            img.BeginInit();
            img.CacheOption = BitmapCacheOption.OnLoad;
            img.StreamSource = ms;
            img.EndInit();
            img.Freeze();
            return img;
        }
        catch { return null; }
    }

    private void BuildGallery()
    {
        PageHost.Children.Add(Ui.Head("Gallery"));
        PageHost.Children.Add(Ui.T("your phone's photos and videos, streamed on demand. nothing is downloaded until you pick it.", 14.5, Ui.Muted));
        PageHost.Children.Add(Ui.Gap(12));

        var peer = Connected;
        if (peer == null)
        {
            PageHost.Children.Add(Ui.Card(Ui.V(Ui.T("No device connected", 15.5, Ui.Ink, bold: true), Ui.T("Your phone's gallery shows up here as soon as it is connected and you allowed photos on it.", 13.5, Ui.Muted))));
            return;
        }
        if (_galleryPeer != peer.DeviceId) { EnsureGallery(); }

        var search = Ui.Input("search by name", 280);
        search.Text = _galleryQuery;
        search.TextChanged += (_, _) => _galleryQuery = search.Text;
        search.KeyDown += (_, e) => { if (e.Key == Key.Enter) { _gallery = null; LoadGallery(); Render(); } };
        PageHost.Children.Add(Ui.Row(
            search,
            Ui.Btn("search", false, () => { _gallery = null; LoadGallery(); Render(); }),
            Ui.Btn("show all", false, () => { _galleryQuery = ""; _gallery = null; LoadGallery(); Render(); })
        ));

        var page = _gallery;
        if (page == null)
        {
            PageHost.Children.Add(Ui.T(_galleryBusy ? "asking your phone for the gallery…" : "nothing loaded yet.", 14, Ui.Muted));
            return;
        }

        PageHost.Children.Add(Ui.Card(Ui.V(
            Ui.T($"{(string.IsNullOrWhiteSpace(_galleryQuery) ? page.Total + " photos & videos" : page.Items.Count + " matches")} · showing {page.Items.Count}", 13.5, Ui.Ink, bold: true),
            Ui.Check("auto-grab new photos from this phone", _s.AutoOfferPhotos, v =>
            {
                _s.AutoOfferPhotos = v;
                _s.SaveExtras();
                Toast(v ? "new photos will come over on their own, every 90 seconds." : "new photos stay on the phone until you pick them.");
            })
        )));

        if (page.Items.Count == 0)
        {
            PageHost.Children.Add(Ui.T(string.IsNullOrWhiteSpace(_galleryQuery) ? "no photos or videos on the phone yet." : "nothing matches that name.", 14, Ui.Muted));
            return;
        }

        var wrap = new WrapPanel { Orientation = Orientation.Horizontal };
        foreach (var item in page.Items)
        {
            var thumb = new Border { Width = 168, Height = 112, CornerRadius = new CornerRadius(10), Background = Ui.Hair, Margin = new Thickness(0, 0, 8, 8), ClipToBounds = true };
            if (_thumbs.TryGetValue(item.Id, out var img))
            {
                if (img != null) thumb.Child = new Image { Source = img, Stretch = Stretch.UniformToFill };
            }
            else
            {
                AskThumb(item.Id);
                thumb.Child = new TextBlock { Text = "…", Foreground = Ui.Muted, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
            }
            var name = item.Name.Length > 24 ? item.Name[..24] + "…" : item.Name;
            var id = item.Id;
            var cell = new StackPanel { Width = 176, Margin = new Thickness(0, 0, 10, 14) };
            cell.Children.Add(new Border
            {
                BorderBrush = _gallerySel.Contains(id) ? Ui.Orange : Ui.Hair,
                BorderThickness = new Thickness(_gallerySel.Contains(id) ? 2 : 1),
                CornerRadius = new CornerRadius(12),
                Padding = new Thickness(3),
                Child = thumb,
                Background = Ui.CardBg,
            });
            cell.Children.Add(Ui.Check(name, _gallerySel.Contains(id), v =>
            {
                if (v) _gallerySel.Add(id); else _gallerySel.Remove(id);
                Render();
            }));
            cell.Children.Add(Ui.Tiny($"{Ui.Bytes(item.Size)}" + (item.Width > 0 ? $" · {item.Width}×{item.Height}" : "") + (item.Kind == "video" ? " · video" : "")));
            wrap.Children.Add(cell);
        }
        PageHost.Children.Add(new Border { Child = wrap, Margin = new Thickness(0, 4, 0, 10) });

        var selIds = page.Items.Where(i => _gallerySel.Contains(i.Id)).Select(i => i.Id).ToList();
        PageHost.Children.Add(Ui.Card(Ui.V(
            Ui.T(selIds.Count == 0 ? "nothing picked yet" : $"{selIds.Count} picked", 15.5, Ui.Ink, bold: true),
            Ui.Tiny("thumbnails are tiny on purpose; full files only come over for the ones you pick."),
            Ui.Gap(10),
            Ui.Row(
                Ui.Btn("send selected", true, () =>
                {
                    var ids = _gallerySel.ToList();
                    if (ids.Count == 0) { Toast("pick something first."); return; }
                    var p = Connected;
                    if (p == null) { Toast("nobody's connected rn."); return; }
                    var pid = p.DeviceId;
                    Toast($"sending {ids.Count} from the gallery.");
                    var refs = ids.Select(id => new MoveRef("gallery", id)).ToList();
                    Run(() => N.Pull(pid, "gallery", refs));
                    _gallerySel.Clear();
                    Render();
                }),
                Ui.Btn("select all shown", false, () => { foreach (var i in page.Items) _gallerySel.Add(i.Id); Render(); }),
                Ui.Btn("clear", false, () => { _gallerySel.Clear(); Render(); })
            )
        )));

        var pulling = N.Transfers.Where(t => t.Kind == "gallery" || t.Kind == "screenshot").OrderByDescending(t => t.CreatedAt).Take(6).ToList();
        if (pulling.Count > 0)
        {
            PageHost.Children.Add(Ui.Section("coming over"));
            foreach (var t in pulling) PageHost.Children.Add(TransferCard(t));
        }
    }

    // ------------------------------------------------------------------ you

    private void EnsureAccounts()
    {
        var peer = Connected;
        if (peer == null) { _phoneAccounts = new(); _accountsPeer = null; return; }
        if (_accountsBusy || _accountsPeer == peer.DeviceId) return;
        _accountsBusy = true;
        var pid = peer.DeviceId;
        Run(() =>
        {
            var list = N.GoogleAccounts(pid);
            Dispatcher.BeginInvoke(() =>
            {
                _accountsBusy = false;
                if (list != null) { _phoneAccounts = list; _accountsPeer = pid; }
                if (_tab == "you") Render();
            });
        });
    }

    private static void SetStartWithWindows(bool on)
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", true);
            if (key == null) return;
            if (on) key.SetValue("SWAVO", "\"" + Environment.ProcessPath + "\"");
            else key.DeleteValue("SWAVO", false);
        }
        catch { }
    }

    private void BuildYou()
    {
        PageHost.Children.Add(Ui.Head("Settings"));
        if (!_nameDraftInit) { _nameDraft = N.Settings.DeviceName; _nameDraftInit = true; }

        var nameEdit = Ui.Input("name this pc", 280);
        nameEdit.Text = _nameDraft;
        nameEdit.TextChanged += (_, _) => _nameDraft = nameEdit.Text;
        PageHost.Children.Add(Ui.Card(Ui.V(
            Ui.Section("this pc"),
            nameEdit,
            Ui.Btn("save name", false, () =>
            {
                var v = _nameDraft.Trim();
                if (v.Length == 0) { Toast("give it a name first."); return; }
                Run(() => N.UpdateSettings(s => s.DeviceName = v));
                Toast("saved.");
            }),
            Ui.Gap(6),
            Ui.T($"key {N.Identity.Fingerprint[..Math.Min(32, N.Identity.Fingerprint.Length)]}…", 11.5, Ui.Muted, mono: true),
            Ui.Tiny("every phone you pair pins this key. if it ever changes, that's not your swavo.")
        )));

        var basics = Ui.V(Ui.Section("the basics"), Ui.Gap(6));
        basics.Children.Add(Ui.Check("take files without asking", N.Settings.AutoAcceptFiles, v => Run(() => N.UpdateSettings(s => s.AutoAcceptFiles = v))));
        basics.Children.Add(Ui.Check("take screenshots from my phone automatically", N.Settings.ScreenshotAutoAccept, v => Run(() => N.UpdateSettings(s => s.ScreenshotAutoAccept = v))));
        basics.Children.Add(Ui.Check("keep clipboard history", N.Settings.ClipboardHistoryEnabled, v => Run(() => N.UpdateSettings(s => s.ClipboardHistoryEnabled = v))));
        basics.Children.Add(Ui.Check("start swavo when i sign in", N.Settings.StartWithWindows, v =>
        {
            Run(() => N.UpdateSettings(s => s.StartWithWindows = v));
            SetStartWithWindows(v);
        }));
        if (!N.Settings.AutoAcceptFiles) basics.Children.Add(Ui.Tiny("with this off, swavo asks before anything from your phone is saved."));
        PageHost.Children.Add(Ui.Card(basics));

        var prefs = _s.Notifications.Prefs;
        var notif = Ui.V(Ui.Section("notifications"), Ui.Tiny("swavo uses the real Windows notification system. titles and bodies never include clipboard text or file names. actions (take it, no thanks) work from the notification."), Ui.Gap(6));
        void Pref(string label, bool value, Action<NotificationPrefs, bool> set) =>
            notif.Children.Add(Ui.Check(label, value, v => _s.SaveNotificationPrefs(p => set(p, v))));
        Pref("device connects", prefs.Devices, (p, v) => p.Devices = v);
        Pref("pairing requests", prefs.PairingRequests, (p, v) => p.PairingRequests = v);
        Pref("transfer finished or failed", prefs.Transfers, (p, v) => p.Transfers = v);
        Pref("transfer progress (quiet)", prefs.TransferProgress, (p, v) => p.TransferProgress = v);
        Pref("clipboard synced (no text shown)", prefs.Clipboard, (p, v) => p.Clipboard = v);
        Pref("connection errors", prefs.Errors, (p, v) => p.Errors = v);
        Pref("show sizes and item counts", prefs.ShowDetails, (p, v) => p.ShowDetails = v);
        Pref("play a sound", prefs.Sound, (p, v) => p.Sound = v);
        notif.Children.Add(Ui.Gap(6));
        notif.Children.Add(Ui.Row(
            Ui.Btn("send a test notification", false, () => _s.Notifications.ShowTest()),
            Ui.Btn("clear active notifications", false, () => _s.Notifications.DismissAll())
        ));
        PageHost.Children.Add(Ui.Card(notif));

        PageHost.Children.Add(Ui.Card(Ui.V(
            Ui.Section("folders"),
            Ui.T("from your phone", 13, Ui.Muted, bold: true),
            Ui.T(N.DestRoot(), 13.5, Ui.Ink, mono: true),
            Ui.Btn("change", false, () =>
            {
                var dir = PickFolder("where should files from your phone land?");
                if (dir != null) { Run(() => N.UpdateSettings(s => s.DestDir = dir)); Render(); }
            }),
            Ui.Gap(10),
            Ui.T("screenshots", 13, Ui.Muted, bold: true),
            Ui.T(N.ScreenshotDir(), 13.5, Ui.Ink, mono: true),
            Ui.Btn("change", false, () =>
            {
                var dir = PickFolder("where should screenshots from your phone land?");
                if (dir != null) { Run(() => N.UpdateSettings(s => s.ScreenshotDir = dir)); Render(); }
            })
        )));

        var google = Ui.V(Ui.Section("google continuity"), Ui.Gap(6));
        google.Children.Add(Ui.T("swavo never copies your google login. the phone can share account names; your pc opens google's real sign-in with the account name filled in and google does the rest.", 13.5, Ui.Ink));
        google.Children.Add(Ui.Gap(8));
        if (Connected == null)
        {
            google.Children.Add(Ui.Tiny("connect your phone to see the google accounts it shares."));
        }
        else
        {
            EnsureAccounts();
            if (_accountsBusy) google.Children.Add(Ui.Tiny("asking your phone…"));
            else if (_phoneAccounts.Count == 0) google.Children.Add(Ui.Tiny("your phone isn't sharing account names. turn on 'share google account names with my pc' on the phone's you tab."));
            else
            {
                google.Children.Add(Ui.Section("accounts your phone shares"));
                foreach (var a in _phoneAccounts)
                {
                    var email = a.Email;
                    google.Children.Add(Ui.Row(
                        Ui.T(email, 15, Ui.Ink, bold: true),
                        Ui.Gap(4),
                        Ui.Btn("sign in", true, () => { GoogleSignIn.Open(GoogleSignIn.SignInUrl(email)); Toast($"opening google sign-in for {email} in your browser."); })
                    ));
                    google.Children.Add(Ui.Tiny("opens accounts.google.com with this address pre-filled. google asks for the password, not swavo."));
                    google.Children.Add(Ui.Gap(8));
                }
            }
        }
        google.Children.Add(Ui.Gap(6));
        google.Children.Add(Ui.Section("after you're signed in"));
        google.Children.Add(Ui.Row(
            Ui.Btn("open drive", false, () => GoogleSignIn.Open(GoogleSignIn.DriveUrl)),
            Ui.Btn("open photos", false, () => GoogleSignIn.Open(GoogleSignIn.PhotosUrl)),
            Ui.Btn("chrome sync help", false, () => GoogleSignIn.Open(GoogleSignIn.ChromeSyncUrl))
        ));
        google.Children.Add(Ui.Gap(10));
        var clientId = Environment.GetEnvironmentVariable("SWAVO_GOOGLE_CLIENT_ID") ?? "";
        if (clientId.Length > 0)
        {
            google.Children.Add(Ui.Btn("use google device sign-in", false, async () =>
            {
                Toast("asking google for a device code…");
                var result = await GoogleSignIn.DeviceFlowAsync(clientId, code => Dispatcher.BeginInvoke(() => Toast(code)));
                Dispatcher.BeginInvoke(() => Toast(result));
            }));
        }
        else
        {
            google.Children.Add(Ui.Tiny("device sign-in (google's OAuth device flow) works when you run swavo with SWAVO_GOOGLE_CLIENT_ID set to your own google oauth desktop client id. see docs/google-continuity.md."));
        }
        PageHost.Children.Add(Ui.Card(google));

        PageHost.Children.Add(Ui.Card(Ui.V(
            Ui.Section("keep it ready"),
            Ui.Tiny("swavo lives in the tray while it runs. right-click the SW icon for 'send files to my phone'. closing the window keeps it running; quit from the tray or here."),
            Ui.Gap(10),
            Ui.Row(
                Ui.Btn("quit swavo", false, () => ((App)Application.Current).Quit()),
                Ui.Btn("open the app data folder", false, () =>
                {
                    try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe", "\"" + N.Store.Dir + "\"") { UseShellExecute = true }); } catch { }
                })
            )
        )));
    }

    // ------------------------------------------------------------------ clipboard + auto photos

    private void OnClipboardArrived(ClipEntry entry, bool incoming)
    {
        if (!incoming || !N.Settings.ClipboardEnabled) return;
        try
        {
            _suppressClip = true;
            _lastClip = entry.Text;
            Clipboard.SetText(entry.Text);
            Toast($"clipboard from {entry.From}.");
        }
        catch { _suppressClip = false; }
    }

    private void Tick()
    {
        if (N.Settings.ClipboardEnabled)
        {
            try
            {
                var seq = GetClipboardSequenceNumber();
                if (seq != _clipSeq && seq != 0)
                {
                    _clipSeq = seq;
                    if (_suppressClip) _suppressClip = false;
                    else if (Clipboard.ContainsText())
                    {
                        var text = Clipboard.GetText();
                        if (!string.IsNullOrEmpty(text) && text != _lastClip)
                        {
                            _lastClip = text;
                            Run(() => N.SendClipboard(text));
                        }
                    }
                }
            }
            catch { }
        }

        if (_s.AutoOfferPhotos && DateTime.UtcNow - _lastPhotoPoll > TimeSpan.FromSeconds(90))
        {
            var peer = Connected;
            if (peer == null) return;
            _lastPhotoPoll = DateTime.UtcNow;
            var pid = peer.DeviceId;
            Run(() =>
            {
                var page = N.GalleryList(pid, 0, 20, null);
                if (page == null) return;
                var primed = _photosPrimed;
                var fresh = new List<GalleryItem>();
                foreach (var i in page.Items)
                {
                    if (i.Kind != "photo") continue;
                    if (!_seenPhotos.Add(i.Id)) continue;
                    if (primed && i.Mtime > _autoStart) fresh.Add(i);
                }
                _photosPrimed = true;
                if (fresh.Count > 0)
                {
                    Dispatcher.BeginInvoke(() => Toast($"new photo{(fresh.Count == 1 ? "" : "s")} on your phone — grabbing {fresh.Count}."));
                    N.Pull(pid, "gallery", fresh.Select(i => new MoveRef("gallery", i.Id)).ToList());
                }
            });
        }
    }
}
