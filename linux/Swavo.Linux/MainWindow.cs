using Avalonia;
using Avalonia.Animation;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Platform;
using Avalonia.Platform.Storage;
using Avalonia.Threading;
using Swavo.Core;

namespace Swavo.Linux;

/// <summary>
/// SWAVO 2.1 for Linux. A floating glass navigation rail, a translucent top bar, quiet content
/// surfaces, a toast host and a modal sheet host. All controls are built in code so the same
/// views are rendered by the desktop app and by the headless screenshot renderer.
/// </summary>
public sealed class MainWindow : Window
{
    private readonly AppState _state;
    private readonly SwavoNode N;

    private readonly Grid _root = new();
    private Grid _shell = null!;
    private readonly Dictionary<string, Border> _nav = new();
    private readonly Dictionary<string, Control> _navIconHost = new();
    private TextBlock _pageTitle = null!;
    private TextBlock _pageDetail = null!;
    private StackPanel _statusHost = null!;
    private ScrollViewer _scroll = null!;
    private StackPanel _pageContent = null!;
    private StackPanel _toastHost = null!;
    private Grid _modalLayer = null!;
    private Border _sidebar = null!;
    private readonly DispatcherTimer _timer = new() { Interval = TimeSpan.FromMilliseconds(1000) };
    private readonly DispatcherTimer _clipTimer = new() { Interval = TimeSpan.FromMilliseconds(700) };
    private PairingSession? _pairing;

    private string _section = "devices";
    private string? _galleryPeer;
    private string? _galleryQuery;
    private List<GalleryItem> _galleryItems = new();
    private string? _movePeer;
    private List<MoveCategory>? _moveCats;
    private string? _moveCategory;
    private MoveItemsPage? _moveItems;
    private readonly HashSet<string> _gallerySelected = new();
    private readonly HashSet<string> _moveSelected = new();
    private string? _clipDraft;
    private string? _lastClipboard;
    private bool _suppressClipboard;
    private bool _suppressSelection;
    private bool _firstRender = true;

    public MainWindow(AppState state)
    {
        _state = state;
        N = state.Node;
        Title = "SWAVO";
        Width = 1220;
        Height = 780;
        MinWidth = 940;
        MinHeight = 620;
        Background = Swavo.Linux.Theme.Bg;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;

        BuildShell();
        Content = _root;

        _state.Changed += OnStateChanged;
        _state.Toast += ShowToast;
        _state.OpenSection += section => SelectSection(section);
        _state.ClipboardArrived += OnClipboardArrived;
        _state.NotificationActionInvoked += OnNotificationAction;

        _timer.Tick += (_, _) => OnTick();
        _timer.Start();
        _clipTimer.Tick += async (_, _) => await WatchClipboard();
        _clipTimer.Start();

        Closing += (_, _) => { _timer.Stop(); _clipTimer.Stop(); _state.Dispose(); };

        DragDrop.SetAllowDrop(this, true);
        AddHandler(DragDrop.DragOverEvent, OnDragOver);
        AddHandler(DragDrop.DropEvent, OnDrop);

        Opened += (_, _) =>
        {
            if (!N.IsRunning && Environment.GetEnvironmentVariable("SWAVO_RENDER_ONLY") != "1")
            {
                try { _state.Start(); } catch (Exception ex) { ShowToast("SWAVO could not start", ex.Message, kind: IBrushKind.Bad); }
            }
            Render();
        };
        Render();
        _firstRender = false;
    }

    // ------------------------------------------------------------------ shell

    private void BuildShell()
    {
        _root.Background = Swavo.Linux.Theme.Bg;

        // Ambient warmth behind the translucent layers. Glass only makes sense when there is
        // something soft underneath it; content itself stays opaque.
        var glow = new Grid { IsHitTestVisible = false };
        glow.Children.Add(new Border
        {
            Background = new LinearGradientBrush
            {
                StartPoint = new RelativePoint(0, 0, RelativeUnit.Relative),
                EndPoint = new RelativePoint(1, 1, RelativeUnit.Relative),
                GradientStops =
                {
                    new GradientStop(Color.FromArgb(Swavo.Linux.Theme.IsDark ? (byte)34 : (byte)30, 232, 71, 26), 0),
                    new GradientStop(Color.FromArgb(0, 232, 71, 26), 0.45),
                    new GradientStop(Color.FromArgb(Swavo.Linux.Theme.IsDark ? (byte)20 : (byte)26, 255, 214, 170), 1),
                },
            },
        });
        _root.Children.Add(glow);

        _shell = new Grid
        {
            ColumnDefinitions = new ColumnDefinitions("248,*"),
            Margin = new Thickness(14),
        };
        _root.Children.Add(_shell);

        // Sidebar: functional glass layer.
        _sidebar = Ui.Glass(BuildSidebar(), Swavo.Linux.Theme.Radius, 0, strong: true);
        _sidebar.Margin = new Thickness(0, 0, 10, 0);
        Grid.SetColumn(_sidebar, 0);
        _shell.Children.Add(_sidebar);

        // Main column: top bar + content.
        var main = new Grid { RowDefinitions = new RowDefinitions("Auto,*") };
        Grid.SetColumn(main, 1);
        _shell.Children.Add(main);

        _pageTitle = Ui.Title("Devices", 22);
        _pageDetail = Ui.Text("Pair and connect your devices", 12.5, Swavo.Linux.Theme.Muted);
        _statusHost = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        var topBarInner = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto") };
        topBarInner.Children.Add(Ui.V(2, _pageTitle, _pageDetail));
        var actions = Ui.H(8, _statusHost, Ui.Btn("Send files", false, PickAndSend, Icons.Send), Ui.Btn("Pair device", true, StartPairing, Icons.Lock));
        Grid.SetColumn(actions, 1);
        actions.VerticalAlignment = VerticalAlignment.Center;
        topBarInner.Children.Add(actions);
        var topBar = Ui.Glass(topBarInner, 18, 0, strong: true);
        topBar.Padding = new Thickness(22, 13, 16, 13);
        topBar.Margin = new Thickness(0, 0, 0, 10);
        Grid.SetRow(topBar, 0);
        main.Children.Add(topBar);

        _pageContent = new StackPanel { Spacing = 14, MaxWidth = 920, HorizontalAlignment = HorizontalAlignment.Stretch };
        _scroll = new ScrollViewer
        {
            Content = _pageContent,
            VerticalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled,
            Padding = new Thickness(8, 10, 12, 20),
            AllowAutoHide = true,
        };
        if (!Motion.Reduced)
        {
            _scroll.Transitions = new Transitions { new DoubleTransition { Property = OpacityProperty, Duration = Motion.Ms(150) } };
        }
        Grid.SetRow(_scroll, 1);
        main.Children.Add(_scroll);

        // Toast host: floating above content, bottom right.
        _toastHost = new StackPanel
        {
            Spacing = 8,
            HorizontalAlignment = HorizontalAlignment.Right,
            VerticalAlignment = VerticalAlignment.Bottom,
            Margin = new Thickness(0, 0, 28, 24),
            MaxWidth = 420,
            IsHitTestVisible = true,
        };
        _toastHost.SetValue(Panel.ZIndexProperty, 20);
        _root.Children.Add(_toastHost);

        // Modal layer.
        _modalLayer = new Grid { IsVisible = false, Background = new SolidColorBrush(Color.FromArgb(110, 0, 0, 0)) };
        _modalLayer.SetValue(Panel.ZIndexProperty, 30);
        _root.Children.Add(_modalLayer);
    }

    private Control BuildSidebar()
    {
        var grid = new Grid { RowDefinitions = new RowDefinitions("Auto,*,Auto"), Margin = new Thickness(14, 18, 14, 14) };

        var top = Ui.V(0);
        top.Children.Add(new Border
        {
            Height = 24,
            HorizontalAlignment = HorizontalAlignment.Left,
            Margin = new Thickness(8, 2, 8, 4),
            Child = new Image { Source = wordmark(), Stretch = Stretch.Uniform, HorizontalAlignment = HorizontalAlignment.Left },
        });
        top.Children.Add(Ui.Text("Linux desktop · 2.1", 11, Swavo.Linux.Theme.Faint, wrap: false).WithMargin(10, 0, 0, 16));
        Grid.SetRow(top, 0);
        grid.Children.Add(top);

        var items = Ui.V(3);
        var defs = new (string Id, string Icon, string Label)[]
        {
            ("devices", Icons.Devices, "Devices"),
            ("transfers", Icons.Transfers, "Transfers"),
            ("gallery", Icons.Gallery, "Gallery"),
            ("move", Icons.Move, "SWAVO MOVE"),
            ("clipboard", Icons.Clipboard, "Clipboard"),
            ("settings", Icons.Settings, "Settings"),
        };
        foreach (var (id, icon, label) in defs)
        {
            var item = BuildNavItem(id, icon, label);
            _nav[id] = item;
            items.Children.Add(item);
        }
        Grid.SetRow(items, 1);
        grid.Children.Add(items);

        var footer = Ui.V(6);
        footer.Margin = new Thickness(6, 0, 6, 0);
        var statusDot = new Border { Width = 8, Height = 8, CornerRadius = new CornerRadius(4), Background = N.IsRunning ? Swavo.Linux.Theme.Ok : Swavo.Linux.Theme.Muted, VerticalAlignment = VerticalAlignment.Center };
        var connectedCount = N.ConnectedPeers().Count;
        footer.Children.Add(Ui.V(3,
            Ui.H(8, statusDot, Ui.Text(N.Identity.Name, 12.5, Swavo.Linux.Theme.Ink, FontWeight.SemiBold, wrap: false)),
            Ui.Text(N.IsRunning ? (connectedCount == 0 ? "No device connected" : $"{connectedCount} connected") : "Offline", 11.5, Swavo.Linux.Theme.Muted, wrap: false),
            Ui.Text("No account. No cloud.", 11, Swavo.Linux.Theme.Faint, wrap: false)));
        var footerCard = new Border
        {
            Child = footer,
            Background = Swavo.Linux.Theme.GlassHighlight,
            BorderBrush = Swavo.Linux.Theme.GlassStroke,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(12),
            Padding = new Thickness(12, 10, 12, 11),
        };
        Grid.SetRow(footerCard, 2);
        grid.Children.Add(footerCard);
        return grid;
    }

    private Bitmap wordmark()
    {
        var name = Swavo.Linux.Theme.IsDark ? "swavo-wordmark-dark.png" : "swavo-wordmark-light.png";
        return new Bitmap(AssetLoader.Open(new Uri($"avares://swavo/Assets/{name}")));
    }

    private Border BuildNavItem(string id, string icon, string label)
    {
        var iconPath = Icons.Make(icon, 18, Swavo.Linux.Theme.Muted, 1.7);
        _navIconHost[id] = iconPath;
        var text = Ui.Text(label, 13.5, Swavo.Linux.Theme.Muted, FontWeight.Medium, wrap: false);
        var content = Ui.H(11, iconPath, text);
        content.Margin = new Thickness(12, 9, 12, 9);
        var item = new Border
        {
            Child = content,
            CornerRadius = new CornerRadius(11),
            Background = Brushes.Transparent,
            Focusable = true,
            Cursor = new Cursor(StandardCursorType.Hand),
        };
        AutomationProperties.SetName(item, label);
        item.PointerPressed += (_, _) => SelectSection(id);
        item.PointerEntered += (_, _) => { if (_section != id) item.Background = Swavo.Linux.Theme.SidebarHover; };
        item.PointerExited += (_, _) => { if (_section != id) item.Background = Brushes.Transparent; };
        item.KeyDown += (_, e) => { if (e.Key is Key.Enter or Key.Space) { SelectSection(id); e.Handled = true; } };
        return item;
    }

    private void SelectSection(string id)
    {
        if (!_nav.ContainsKey(id)) id = "devices";
        if (id == _section && !_firstRender) { return; }
        _section = id;
        Render();
    }

    private void UpdateNav()
    {
        foreach (var (id, item) in _nav)
        {
            var selected = id == _section;
            item.Background = selected ? Swavo.Linux.Theme.AccentSoft : Brushes.Transparent;
            if (item.Child is StackPanel sp)
            {
                if (sp.Children.Count > 0 && sp.Children[0] is Avalonia.Controls.Shapes.Path p)
                    p.Stroke = selected ? Swavo.Linux.Theme.AccentText : Swavo.Linux.Theme.Muted;
                if (sp.Children.Count > 1 && sp.Children[1] is TextBlock t)
                {
                    t.Foreground = selected ? Swavo.Linux.Theme.Ink : Swavo.Linux.Theme.Muted;
                    t.FontWeight = selected ? FontWeight.SemiBold : FontWeight.Medium;
                }
            }
        }
    }

    private static (string Title, string Detail) SectionMeta(string id) => id switch
    {
        "devices" => ("Devices", "Pair once. SWAVO finds your other devices and reconnects on its own."),
        "transfers" => ("Transfers", "Everything that has moved, moving now, or waiting for you."),
        "gallery" => ("Gallery", "Browse photos and videos on a paired device. Pull only what you choose."),
        "move" => ("SWAVO MOVE", "Bring your things with you. Originals stay where they are."),
        "clipboard" => ("Clipboard", "Text shared between devices. Secrets never leave the device that copied them."),
        "settings" => ("Settings", "Name, folders, ports and notifications. Changes apply when you save."),
        _ => ("SWAVO", ""),
    };

    // ------------------------------------------------------------------ render

    /// <summary>Switches to a section and rebuilds it immediately (used by deep links and the screenshot renderer).</summary>
    public void ShowSection(string id)
    {
        _section = id;
        Render();
    }

    /// <summary>Starts pairing mode so the pairing card is visible (screenshot renderer and tests).</summary>
    public void OpenPairingForRender()
    {
        StartPairing();
    }

    /// <summary>Opens the manual pairing sheet (screenshot renderer and tests).</summary>
    public void OpenManualPairForRender()
    {
        ShowModal("Pair manually", BuildManualPairContent());
    }

    private Control BuildManualPairContent()
    {
        var uri = Ui.Input("", "Paste a swavo://pair?… link");
        var host = Ui.Input("", "IP address or host name");
        var port = Ui.Input(N.Settings.ListenPort.ToString(), "47822");
        port.Width = 110;
        var session = Ui.Input("", "Session id", mono: true);
        var code = Ui.Input("", "6-digit code", mono: true);
        code.MaxLength = 6;
        code.Width = 140;
        return Ui.V(11,
            Ui.Text("Use this when devices cannot discover each other, for example inside a Linux container on a Chromebook. On the other device choose Show pairing code and copy its pairing link.", 13, Swavo.Linux.Theme.Muted),
            Ui.Text("Pairing link (optional)", 12, Swavo.Linux.Theme.Muted),
            Ui.H(8, uri.WithWidth(360), Ui.Btn("Use link", false, () =>
            {
                var link = PairingLink.Parse(uri.Text);
                if (link == null) { ShowToast("That link is not valid", "A pairing link starts with swavo://pair? and carries host, port, session and code.", kind: IBrushKind.Warn); return; }
                host.Text = link.Host; port.Text = link.Port.ToString(); session.Text = link.SessionId; code.Text = link.Code;
            }, Icons.Link)),
            Ui.H(10,
                Ui.V(4, Ui.Text("Host", 12, Swavo.Linux.Theme.Muted), host.WithWidth(220)),
                Ui.V(4, Ui.Text("Port", 12, Swavo.Linux.Theme.Muted), port)),
            Ui.V(4, Ui.Text("Session id", 12, Swavo.Linux.Theme.Muted), session.WithWidth(400)),
            Ui.V(4, Ui.Text("Six-digit code", 12, Swavo.Linux.Theme.Muted), code),
            Ui.H(8,
                Ui.Btn("Pair", true, () =>
                {
                    var link = uri.Text != null && uri.Text.Trim().Length > 0 ? PairingLink.Parse(uri.Text) : null;
                    link ??= PairingLink.Create(host.Text ?? "", port.Text ?? "", session.Text ?? "", code.Text ?? "");
                    if (link == null) { ShowToast("Check the pairing details", "Host, port, session id and six-digit code are all needed.", kind: IBrushKind.Warn); return; }
                    CloseModal();
                    Task.Run(() => N.JoinPairing(link.Host, link.Port, link.SessionId, link.Code));
                }, Icons.Lock),
                Ui.Btn("Cancel", false, CloseModal)));
    }

    private void OnStateChanged()
    {
        try { Render(); } catch (Exception ex) { Console.Error.WriteLine("render: " + ex); }
    }

    public void Render()
    {
        if (!Dispatcher.UIThread.CheckAccess())
        {
            Dispatcher.UIThread.Post(Render);
            return;
        }
        var meta = SectionMeta(_section);
        _pageTitle.Text = meta.Title;
        _pageDetail.Text = meta.Detail;
        UpdateNav();
        UpdateStatus();

        Control body = _section switch
        {
            "devices" => BuildDevices(),
            "transfers" => BuildTransfers(),
            "gallery" => BuildGallery(),
            "move" => BuildMove(),
            "clipboard" => BuildClipboard(),
            "settings" => BuildSettings(),
            _ => BuildDevices(),
        };

        if (!Motion.Reduced && !_firstRender)
        {
            _scroll.Opacity = 0;
            _pageContent.Children.Clear();
            _pageContent.Children.Add(body);
            Dispatcher.UIThread.Post(() => _scroll.Opacity = 1, DispatcherPriority.Background);
        }
        else
        {
            _scroll.Opacity = 1;
            _pageContent.Children.Clear();
            _pageContent.Children.Add(body);
        }
    }

    private void UpdateStatus()
    {
        var connected = N.ConnectedPeers().Count;
        var running = N.IsRunning;
        var dot = new Border { Width = 8, Height = 8, CornerRadius = new CornerRadius(4), Background = running ? Swavo.Linux.Theme.Ok : Swavo.Linux.Theme.Bad, VerticalAlignment = VerticalAlignment.Center };
        var label = running ? (connected > 0 ? $"{connected} connected" : "Online") : "Offline";
        _statusHost.Children.Clear();
        _statusHost.Children.Add(new Border
        {
            Child = Ui.H(7, dot, Ui.Text(label, 12, Swavo.Linux.Theme.Ink, FontWeight.SemiBold, wrap: false)),
            Background = Swavo.Linux.Theme.GlassHighlight,
            BorderBrush = Swavo.Linux.Theme.GlassStroke,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(999),
            Padding = new Thickness(11, 5, 12, 6),
            VerticalAlignment = VerticalAlignment.Center,
        });
    }

    private Control Page(IEnumerable<Control> children)
    {
        var stack = Ui.V(16);
        foreach (var c in children) stack.Children.Add(c);
        return stack;
    }

    // ------------------------------------------------------------------ devices

    private Control BuildDevices()
    {
        var peers = N.Peers.ToList();
        var nearby = N.Nearby();
        var outList = new List<Control>();

        _pairing = N.CurrentPairing;
        if (peers.Count == 0 && _pairing == null)
        {
            var hero = Ui.Card(Ui.V(14,
                Ui.H(14,
                    new Image { Source = new Bitmap(AssetLoader.Open(new Uri($"avares://swavo/Assets/{(Swavo.Linux.Theme.IsDark ? "swavo-symbol-dark" : "swavo-symbol-light")}.png"))), Width = 46, Height = 46 },
                    Ui.V(3,
                        Ui.Text("Bring your devices together", 19, Swavo.Linux.Theme.Ink, FontWeight.Bold),
                        Ui.Text("No account. No cloud. Everything stays on your Wi-Fi.", 13.5, Swavo.Linux.Theme.Muted))),
                Ui.V(9,
                    Step(1, "Open SWAVO on both devices on the same Wi-Fi network."),
                    Step(2, "Choose “Show pairing code” here. A six-digit code appears."),
                    Step(3, "Type the code on the other device. Both say paired.")),
                Ui.H(10,
                    Ui.Btn("Show pairing code", true, StartPairing, Icons.Lock),
                    Ui.Btn("Pair manually", false, ShowManualPair, Icons.Link))), 22, Swavo.Linux.Theme.Surface);
            outList.Add(hero);
        }

        if (_pairing != null) outList.Add(PairingCard(_pairing));

        // Currently announced pairing sessions nearby.
        var offers = nearby.Where(d => !d.Paired && !string.IsNullOrEmpty(d.PairingSession)).ToList();
        if (offers.Count > 0)
        {
            var cards = new List<Control> { Ui.SectionLabel("Wants to pair") };
            foreach (var d in offers)
            {
                var dev = d;
                cards.Add(Ui.Card(Ui.H(12,
                    Ui.IconTile(Icons.Lock),
                    Ui.V(2, Ui.Text(dev.Device.Name, 15, Swavo.Linux.Theme.Ink, FontWeight.SemiBold), Ui.Text($"{Ui.PlatformName(dev.Device.Platform)} · {dev.Address}", 12, Swavo.Linux.Theme.Muted)),
                    new Control { Width = 1 },
                    Ui.Pill("Pairing", Swavo.Linux.Theme.Warn),
                    Ui.Btn("Type code", true, () => ShowPairCodeModal(dev), Icons.Lock)), 14));
            }
            outList.Add(Ui.V(8, cards.ToArray()));
        }

        // This device.
        outList.Add(Ui.V(8,
            Ui.SectionLabel("This device"),
            Ui.Card(Ui.H(12,
                Ui.IconTile(Ui.PlatformIcon("linux")),
                Ui.V(2,
                    Ui.Text(N.Identity.Name, 15, Swavo.Linux.Theme.Ink, FontWeight.SemiBold),
                    Ui.Text($"{N.Identity.DeviceId[..Math.Min(12, N.Identity.DeviceId.Length)]}… · port {N.Settings.ListenPort}", 12, Swavo.Linux.Theme.Muted, mono: true),
                    Ui.Text($"Fingerprint {N.Identity.Fingerprint[..Math.Min(16, N.Identity.Fingerprint.Length)]}…", 11.5, Swavo.Linux.Theme.Muted, mono: true)),
                new Control { Width = 1 },
                Ui.Pill(N.IsRunning ? "Online" : "Offline", N.IsRunning ? Swavo.Linux.Theme.Ok : Swavo.Linux.Theme.Bad)), 14)));

        // Nearby.
        var nearbyBlock = Ui.V(8, Ui.H(8,
            Ui.SectionLabel("Nearby"),
            new Control { Width = 1 },
            Ui.LinkBtn("Refresh", () => { N.Nearby(); _state.Refresh(); })));
        if (nearby.Count == 0)
        {
            nearbyBlock.Children.Add(Ui.Card(Ui.V(4,
                Ui.Text("No devices found yet", 14.5, Swavo.Linux.Theme.Ink, FontWeight.SemiBold),
                Ui.Text("Open SWAVO on another device on the same Wi-Fi. Devices announce themselves on UDP 47821 — give it a few seconds. Inside a container, use Pair manually.", 13, Swavo.Linux.Theme.Muted)), 14));
        }
        else
        {
            foreach (var d in nearby)
            {
                var dev = d;
                Control right;
                if (dev.Paired) right = Ui.Pill("Paired", Swavo.Linux.Theme.Ok);
                else if (!string.IsNullOrEmpty(dev.PairingSession)) right = Ui.Btn("Pair…", true, () => ShowPairCodeModal(dev), Icons.Lock);
                else right = Ui.Text("Start pairing there", 12, Swavo.Linux.Theme.Muted, wrap: false);
                nearbyBlock.Children.Add(Ui.Card(Ui.H(12,
                    Ui.IconTile(Ui.PlatformIcon(dev.Device.Platform)),
                    Ui.V(2, Ui.Text(dev.Device.Name, 14.5, Swavo.Linux.Theme.Ink, FontWeight.SemiBold), Ui.Text($"{Ui.PlatformName(dev.Device.Platform)} · {dev.Address}:{dev.Port}", 12, Swavo.Linux.Theme.Muted)),
                    new Control { Width = 1 }, right), 13));
            }
        }
        outList.Add(nearbyBlock);

        // Paired devices.
        var pairedBlock = Ui.V(8, Ui.SectionLabel("Paired devices"));
        if (peers.Count == 0)
        {
            pairedBlock.Children.Add(Ui.EmptyState(Icons.Link, "No paired devices", "Pair with another device above. After pairing, both devices keep a key and reconnect by themselves."));
        }
        else
        {
            foreach (var peer in peers)
            {
                var p = peer;
                var online = N.IsConnected(p.DeviceId);
                var actions = Ui.H(8);
                if (!online) actions.Children.Add(Ui.Btn("Connect", true, () => { var _ = Task.Run(() => N.ConnectPeer(p.DeviceId)); }, Icons.Link));
                else actions.Children.Add(Ui.Btn("Send files…", true, () => PickAndSendTo(p.DeviceId), Icons.Send));
                actions.Children.Add(Ui.LinkBtn("Revoke", () => ConfirmRevoke(p), Swavo.Linux.Theme.Bad));
                pairedBlock.Children.Add(Ui.Card(Ui.V(12,
                    Ui.H(12,
                        Ui.IconTile(Ui.PlatformIcon(p.Platform)),
                        Ui.V(2,
                            Ui.Text(p.Name, 15, Swavo.Linux.Theme.Ink, FontWeight.SemiBold),
                            Ui.Text($"{Ui.PlatformName(p.Platform)} · {p.LastAddress ?? "no address yet"}", 12, Swavo.Linux.Theme.Muted),
                            Ui.Text($"Cert SHA-256 {p.Fingerprint[..Math.Min(16, p.Fingerprint.Length)]}…", 11.5, Swavo.Linux.Theme.Muted, mono: true)),
                        new Control { Width = 1 },
                        Ui.Pill(online ? "Connected" : "Offline", online ? Swavo.Linux.Theme.Ok : Swavo.Linux.Theme.Muted)),
                    actions), 14));
            }
        }
        outList.Add(pairedBlock);

        return Page(outList);
    }

    private static Control Step(int n, string text)
    {
        var badge = new Border
        {
            Width = 22, Height = 22, CornerRadius = new CornerRadius(11), Background = Swavo.Linux.Theme.AccentSoft,
            Child = new TextBlock { Text = n.ToString(), FontSize = 11.5, FontWeight = FontWeight.Bold, Foreground = Swavo.Linux.Theme.AccentText, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
            VerticalAlignment = VerticalAlignment.Top,
        };
        return Ui.H(10, badge, Ui.Text(text, 13.5, Swavo.Linux.Theme.Ink));
    }

    private Control PairingCard(PairingSession session)
    {
        var code = session.Code.Length == 6 ? $"{session.Code[..3]} {session.Code[3..]}" : session.Code;
        var remaining = Math.Max(0, session.ExpiresAt - DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
        var progress = Ui.Bar(Math.Clamp(remaining / 120_000.0, 0, 1), 4);
        progress.Tag = session;
        var codeBox = new Border
        {
            Child = new TextBlock { Text = code, FontSize = 42, FontWeight = FontWeight.Bold, FontFamily = Swavo.Linux.Theme.MonoFont, Foreground = Swavo.Linux.Theme.Ink, LetterSpacing = 7, HorizontalAlignment = HorizontalAlignment.Center },
            Background = Swavo.Linux.Theme.Raised, BorderBrush = Swavo.Linux.Theme.Hair, BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(12), Padding = new Thickness(16, 12, 16, 12),
        };
        var link = PairingLinkFor(session);
        return Ui.Card(Ui.V(12,
            Ui.H(8,
                Icons.Make(Icons.Lock, 18, Swavo.Linux.Theme.AccentText, 1.8),
                Ui.Text("Pairing mode is on", 16, Swavo.Linux.Theme.Ink, FontWeight.SemiBold),
                new Control { Width = 1 },
                Ui.Pill($"{remaining / 1000}s left", Swavo.Linux.Theme.Warn)),
            Ui.Text("Open SWAVO on the other device, choose this device under Nearby, and type this code. Single use.", 13, Swavo.Linux.Theme.Muted),
            codeBox,
            progress,
            Ui.H(8,
                Ui.Btn("Copy pairing link", false, async () =>
                {
                    var clip = Clipboard;
                    if (clip != null) await clip.SetTextAsync(link);
                    ShowToast("Pairing link copied", "Paste it on the other device under Pair manually.", kind: IBrushKind.Good);
                }, Icons.Link),
                Ui.Text("For containers and Chromebooks where discovery is blocked.", 12, Swavo.Linux.Theme.Muted),
                new Control { Width = 1 },
                Ui.LinkBtn("Cancel pairing", () => { N.CancelPairing(); _state.Refresh(); }, Swavo.Linux.Theme.Muted))), 18, Swavo.Linux.Theme.Surface);
    }

    private string PairingLinkFor(PairingSession session)
    {
        var host = LocalAddress();
        return new PairingLink(host, N.Settings.ListenPort, session.SessionId, session.Code).ToUri();
    }

    private static string LocalAddress()
    {
        try
        {
            foreach (var ni in System.Net.NetworkInformation.NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != System.Net.NetworkInformation.OperationalStatus.Up) continue;
                if (ni.NetworkInterfaceType == System.Net.NetworkInformation.NetworkInterfaceType.Loopback) continue;
                foreach (var ua in ni.GetIPProperties().UnicastAddresses)
                {
                    if (ua.Address.AddressFamily == System.Net.Sockets.AddressFamily.InterNetwork) return ua.Address.ToString();
                }
            }
        }
        catch { }
        return "127.0.0.1";
    }

    private void StartPairing()
    {
        try
        {
            N.StartPairing();
            _state.Refresh();
        }
        catch (Exception ex) { ShowToast("Pairing did not start", ex.Message, kind: IBrushKind.Bad); }
    }

    // ------------------------------------------------------------------ transfers

    private Control BuildTransfers()
    {
        var children = new List<Control>();
        var offers = N.PendingOffers();
        foreach (var offer in offers)
        {
            var id = offer.Id;
            var names = string.Join(", ", offer.Items.Take(3).Select(i => i.Name));
            if (offer.Items.Count > 3) names += $" +{offer.Items.Count - 3} more";
            children.Add(Ui.Card(Ui.V(12,
                Ui.H(12,
                    Ui.IconTile(Icons.Transfers),
                    Ui.V(2,
                        Ui.Text($"Incoming from {offer.PeerName}", 15.5, Swavo.Linux.Theme.Ink, FontWeight.SemiBold),
                        Ui.Text($"{offer.Items.Count} item{(offer.Items.Count == 1 ? "" : "s")} · {Ui.Bytes(offer.TotalBytes)} · {names}", 12.5, Swavo.Linux.Theme.Muted)),
                    new Control { Width = 1 },
                    Ui.Pill("Waiting for you", Swavo.Linux.Theme.Warn)),
                Ui.H(8,
                    Ui.Btn("Take it", true, () => { Task.Run(() => N.RespondToOffer(id, true)); _state.Refresh(); }, Icons.Check),
                    Ui.Btn("No thanks", false, () => { Task.Run(() => N.RespondToOffer(id, false)); _state.Refresh(); }))), 16));
        }

        var transfers = N.Transfers.OrderByDescending(t => t.CreatedAt).ToList();
        if (transfers.Count == 0 && offers.Count == 0)
        {
            children.Add(Ui.EmptyState(Icons.Transfers, "Nothing has moved yet", "Send files from the top bar or drag them onto this window. Incoming files land in your received folder.", Ui.Btn("Send files", true, PickAndSend, Icons.Send)));
            return Page(children);
        }

        foreach (var t in transfers)
        {
            var tr = t;
            var fraction = tr.TotalBytes > 0 ? (double)tr.TransferredBytes / tr.TotalBytes : 0;
            var statusColor = tr.Status switch
            {
                TransferStatus.Done => Swavo.Linux.Theme.Ok,
                TransferStatus.Failed => Swavo.Linux.Theme.Bad,
                TransferStatus.Paused or TransferStatus.Partial => Swavo.Linux.Theme.Warn,
                TransferStatus.Cancelled => Swavo.Linux.Theme.Muted,
                _ => Swavo.Linux.Theme.AccentText,
            };
            var statusText = tr.Status switch
            {
                TransferStatus.Done => "Done",
                TransferStatus.Failed => "Failed",
                TransferStatus.Paused => "Paused",
                TransferStatus.Partial => "Partial",
                TransferStatus.Cancelled => "Cancelled",
                TransferStatus.Active => "Moving",
                TransferStatus.Queued => "Queued",
                _ => tr.Status,
            };
            var title = tr.Direction == "out" ? $"Sending to {tr.PeerName}" : $"Receiving from {tr.PeerName}";
            var summary = tr.Kind switch { "screenshot" => "Screenshot", "move" => "SWAVO MOVE", "gallery" => "Gallery", _ => "Files" };
            var itemText = tr.Items.Count == 1 ? tr.Items[0].Name : $"{tr.Items.Count} items";
            var row = Ui.V(10,
                Ui.H(12,
                    Ui.IconTile(tr.Direction == "out" ? Icons.Send : Icons.Transfers),
                    Ui.V(2,
                        Ui.Text(title, 14.5, Swavo.Linux.Theme.Ink, FontWeight.SemiBold),
                        Ui.Text($"{summary} · {itemText} · {Ui.Bytes(tr.TotalBytes)}", 12.5, Swavo.Linux.Theme.Muted)),
                    new Control { Width = 1 },
                    Ui.Pill(statusText, statusColor)));
            if (tr.Status is TransferStatus.Active or TransferStatus.Queued or TransferStatus.Paused or TransferStatus.Partial)
                row.Children.Add(Ui.Bar(fraction));
            if (tr.Status == TransferStatus.Failed && !string.IsNullOrWhiteSpace(tr.Error))
                row.Children.Add(Ui.Text(tr.Error, 12.5, Swavo.Linux.Theme.Bad));
            else if (tr.Status == TransferStatus.Done)
                row.Children.Add(Ui.Text(tr.Kind == "screenshot" ? "Saved to your screenshots folder." : "Saved. Originals were not changed.", 12.5, Swavo.Linux.Theme.Muted));
            var btns = Ui.H(8);
            if (tr.Status is TransferStatus.Failed or TransferStatus.Paused or TransferStatus.Partial or TransferStatus.Cancelled)
                btns.Children.Add(Ui.Btn("Retry", true, () => { var _ = Task.Run(() => N.RetryTransfer(tr.Id)); _state.Refresh(); }, Icons.Refresh));
            if (tr.Status is TransferStatus.Active or TransferStatus.Queued or TransferStatus.Paused or TransferStatus.Partial)
                btns.Children.Add(Ui.Btn("Cancel", false, () => { var _ = Task.Run(() => N.CancelTransfer(tr.Id)); _state.Refresh(); }));
            if (btns.Children.Count > 0) row.Children.Add(btns);
            children.Add(Ui.Card(row, 16));
        }
        return Page(children);
    }

    // ------------------------------------------------------------------ gallery

    private Control BuildGallery()
    {
        var peers = N.Peers.ToList();
        if (peers.Count == 0)
            return Page(new Control[] { Ui.EmptyState(Icons.Gallery, "Pair a device first", "Gallery browses photos on a paired device. Pair once, then your photos show up here.", Ui.Btn("Go to Devices", true, () => SelectSection("devices"), Icons.Devices)) });

        _galleryPeer ??= peers.FirstOrDefault(p => N.IsConnected(p.DeviceId))?.DeviceId ?? peers[0].DeviceId;
        if (peers.All(p => p.DeviceId != _galleryPeer)) _galleryPeer = peers[0].DeviceId;

        var picker = new ComboBox { ItemsSource = peers.Select(p => $"{p.Name} · {Ui.PlatformName(p.Platform)}").ToList(), SelectedIndex = peers.FindIndex(p => p.DeviceId == _galleryPeer), MinWidth = 230 };
        picker.SelectionChanged += (_, _) =>
        {
            if (picker.SelectedIndex < 0) return;
            _galleryPeer = peers[picker.SelectedIndex].DeviceId;
            _galleryItems = new();
            _gallerySelected.Clear();
            LoadGallery();
        };
        var search = Ui.Input(_galleryQuery ?? "", "Search by name");
        search.Width = 240;
        var loadBtn = Ui.Btn("Search", false, () => { _galleryQuery = search.Text; LoadGallery(); }, Icons.Refresh);

        var list = new WrapPanel { Orientation = Orientation.Horizontal };
        if (_galleryItems.Count == 0)
        {
            list.Children.Add(Ui.EmptyState(Icons.Gallery, "Nothing loaded yet", "Choose a connected device and search to list its photos and videos. Nothing downloads until you pull it."));
        }
        else
        {
            foreach (var item in _galleryItems)
            {
                var it = item;
                var cb = Ui.Check("", _gallerySelected.Contains(it.Id), v => { if (v) _gallerySelected.Add(it.Id); else _gallerySelected.Remove(it.Id); });
                var card = Ui.Card(Ui.V(6,
                    Ui.H(8, cb, Ui.Text(it.Name, 13, Swavo.Linux.Theme.Ink, FontWeight.Medium, wrap: false).WithMaxWidth(210), Ui.Pill(it.Kind == "video" ? "Video" : "Photo", Swavo.Linux.Theme.Muted)),
                    Ui.Text($"{Ui.Bytes(it.Size)} · {Ui.Ago(it.Mtime)}", 11.5, Swavo.Linux.Theme.Muted)), 12);
                card.Width = 320;
                card.Margin = new Thickness(0, 0, 10, 10);
                list.Children.Add(card);
            }
        }

        var pull = Ui.Btn("Pull selected", true, () =>
        {
            if (_galleryPeer == null || _gallerySelected.Count == 0) { ShowToast("Nothing selected", "Tick the photos you want to pull.", kind: IBrushKind.Warn); return; }
            var refs = _gallerySelected.Select(id => new MoveRef("gallery", id)).ToList();
            var peerId = _galleryPeer;
            var id = N.Pull(peerId, "gallery", refs);
            ShowToast(id != null ? "Pulling selected photos" : "Could not start the pull", id != null ? "They land in your received folder under Gallery." : "Connect the device and try again.", kind: id != null ? IBrushKind.Good : IBrushKind.Bad);
            _gallerySelected.Clear();
            _state.Refresh();
        }, Icons.Send);

        return Page(new Control[]
        {
            Ui.Card(Ui.H(10, picker, search, loadBtn, new Control { Width = 1 }, pull), 14),
            Ui.Text("Thumbnails and lists come over the encrypted link. Files download only when you pull them.", 12, Swavo.Linux.Theme.Muted).WithMargin(4, 0, 0, 0),
            list,
        });
    }

    private void LoadGallery()
    {
        var peerId = _galleryPeer;
        var query = _galleryQuery;
        if (peerId == null) return;
        Task.Run(() =>
        {
            try
            {
                var page = N.GalleryList(peerId, 0, 60, string.IsNullOrWhiteSpace(query) ? null : query);
                Dispatcher.UIThread.Post(() =>
                {
                    if (_galleryPeer != peerId || _galleryQuery != query) return;
                    _galleryItems = page?.Items ?? new();
                    Render();
                });
            }
            catch (Exception ex) { Dispatcher.UIThread.Post(() => ShowToast("Gallery did not load", ex.Message, kind: IBrushKind.Bad)); }
        });
    }

    // ------------------------------------------------------------------ move

    private Control BuildMove()
    {
        var peers = N.Peers.ToList();
        if (peers.Count == 0)
            return Page(new Control[] { Ui.EmptyState(Icons.Move, "Pair a device first", "SWAVO MOVE shows what another device carries — photos, videos, documents, downloads, audio and music. Pick what comes over.", Ui.Btn("Go to Devices", true, () => SelectSection("devices"), Icons.Devices)) });

        _movePeer ??= peers.FirstOrDefault(p => N.IsConnected(p.DeviceId))?.DeviceId ?? peers[0].DeviceId;
        if (peers.All(p => p.DeviceId != _movePeer)) _movePeer = peers[0].DeviceId;

        var picker = new ComboBox { ItemsSource = peers.Select(p => $"{p.Name} · {Ui.PlatformName(p.Platform)}").ToList(), SelectedIndex = peers.FindIndex(p => p.DeviceId == _movePeer), MinWidth = 230 };
        picker.SelectionChanged += (_, _) =>
        {
            if (picker.SelectedIndex < 0) return;
            _movePeer = peers[picker.SelectedIndex].DeviceId;
            _moveCats = null; _moveCategory = null; _moveItems = null; _moveSelected.Clear();
            LoadMoveCategories();
        };
        var children = new List<Control>
        {
            Ui.Card(Ui.H(10, picker, new Control { Width = 1 }, Ui.Btn("Load categories", false, LoadMoveCategories, Icons.Refresh)), 14),
        };

        if (_moveCats == null)
        {
            children.Add(Ui.EmptyState(Icons.Move, "See what is waiting", "Choose the device and load its categories. Counts and sizes come first; nothing moves until you choose it."));
        }
        else if (_moveCategory == null)
        {
            var wrap = new WrapPanel();
            foreach (var cat in _moveCats)
            {
                var c = cat;
                var card = Ui.Card(Ui.V(8,
                    Ui.H(10, Ui.IconTile(Icons.Folder), Ui.Text(c.Title, 14.5, Swavo.Linux.Theme.Ink, FontWeight.SemiBold)),
                    Ui.Text($"{c.Count} item{(c.Count == 1 ? "" : "s")} · {Ui.Bytes(c.Bytes)}", 12.5, Swavo.Linux.Theme.Muted),
                    Ui.Btn("Open", false, () => { _moveCategory = c.Id; _moveSelected.Clear(); LoadMoveItems(c.Id); }, Icons.Chevron)), 14);
                card.Width = 272;
                card.Margin = new Thickness(0, 0, 10, 10);
                wrap.Children.Add(card);
            }
            children.Add(wrap);
        }
        else
        {
            var catTitle = _moveCats.FirstOrDefault(c => c.Id == _moveCategory)?.Title ?? _moveCategory;
            var header = Ui.H(8,
                Ui.Btn("All categories", false, () => { _moveCategory = null; _moveItems = null; _moveSelected.Clear(); Render(); }, Icons.Chevron),
                Ui.Text(catTitle, 15, Swavo.Linux.Theme.Ink, FontWeight.SemiBold),
                new Control { Width = 1 },
                Ui.Btn("Bring selected over", true, () =>
                {
                    if (_movePeer == null || _moveCategory == null || _moveSelected.Count == 0) { ShowToast("Nothing selected", "Tick the items you want to bring over.", kind: IBrushKind.Warn); return; }
                    var refs = _moveSelected.Select(id => new MoveRef(_moveCategory!, id)).ToList();
                    var id = N.Pull(_movePeer, "move", refs);
                    ShowToast(id != null ? "Bringing them over" : "Could not start the transfer", id != null ? "Originals stay on the other device." : "Connect the device and try again.", kind: id != null ? IBrushKind.Good : IBrushKind.Bad);
                    _moveSelected.Clear();
                    _state.Refresh();
                }, Icons.Send));
            children.Add(header);
            if (_moveItems == null)
                children.Add(Ui.EmptyState(Icons.Folder, "Loading items…", "Reading this category from the other device."));
            else if (_moveItems.Items.Count == 0)
                children.Add(Ui.EmptyState(Icons.Folder, "This category is empty", "Choose another category."));
            else
                foreach (var item in _moveItems.Items)
                {
                    var it = item;
                    children.Add(Ui.Card(Ui.H(10,
                        Ui.Check("", _moveSelected.Contains(it.Id), v => { if (v) _moveSelected.Add(it.Id); else _moveSelected.Remove(it.Id); }),
                        Ui.V(2, Ui.Text(it.Name, 13.5, Swavo.Linux.Theme.Ink, FontWeight.Medium, wrap: false).WithMaxWidth(520), Ui.Text($"{Ui.Bytes(it.Size)} · {it.RelPath}", 11.5, Swavo.Linux.Theme.Muted, wrap: false).WithMaxWidth(520))), 12));
                }
        }
        return Page(children);
    }

    private void LoadMoveCategories()
    {
        var peerId = _movePeer;
        if (peerId == null) return;
        Task.Run(() =>
        {
            try
            {
                var cats = N.MoveCategories(peerId);
                Dispatcher.UIThread.Post(() =>
                {
                    if (_movePeer != peerId) return;
                    _moveCats = cats ?? new();
                    Render();
                });
            }
            catch (Exception ex) { Dispatcher.UIThread.Post(() => ShowToast("Could not read categories", ex.Message, kind: IBrushKind.Bad)); }
        });
    }

    private void LoadMoveItems(string category)
    {
        var peerId = _movePeer;
        if (peerId == null) return;
        Task.Run(() =>
        {
            try
            {
                var page = N.MoveItems(peerId, category, 0, 200);
                Dispatcher.UIThread.Post(() =>
                {
                    if (_movePeer != peerId || _moveCategory != category) return;
                    _moveItems = page;
                    Render();
                });
            }
            catch (Exception ex) { Dispatcher.UIThread.Post(() => ShowToast("Could not read items", ex.Message, kind: IBrushKind.Bad)); }
        });
    }

    // ------------------------------------------------------------------ clipboard

    private Control BuildClipboard()
    {
        var draft = Ui.Input(_clipDraft ?? "", "Type or paste text to send to your paired devices");
        draft.AcceptsReturn = true;
        draft.TextWrapping = TextWrapping.Wrap;
        draft.MinHeight = 84;
        draft.TextChanged += (_, _) => _clipDraft = draft.Text;

        var send = Ui.Btn("Send to connected devices", true, () =>
        {
            var text = _clipDraft ?? "";
            if (string.IsNullOrWhiteSpace(text)) { ShowToast("Nothing to send", "Type or paste some text first.", kind: IBrushKind.Warn); return; }
            var ok = N.SendClipboard(text);
            ShowToast(ok ? "Clipboard sent" : "No device is connected", ok ? "Text that looks like a password or code stays on this device." : "Connect a paired device first.", kind: ok ? IBrushKind.Good : IBrushKind.Warn);
            if (ok) { _clipDraft = ""; _state.Refresh(); }
        }, Icons.Send);

        var history = new List<Control>();
        var clips = N.ClipHistory.Take(30).ToList();
        if (clips.Count == 0)
        {
            history.Add(Ui.EmptyState(Icons.Clipboard, "No shared text yet", "Switch clipboard sync on, or send text above. Incoming text is copied to your clipboard."));
        }
        else
        {
            foreach (var c in clips)
            {
                var entry = c;
                var preview = entry.Text.Length > 180 ? entry.Text[..180] + "…" : entry.Text;
                history.Add(Ui.Card(Ui.V(6,
                    Ui.H(8,
                        Ui.Pill(entry.Direction == "in" ? "Received" : "Sent", entry.Direction == "in" ? Swavo.Linux.Theme.Ok : Swavo.Linux.Theme.AccentText),
                        Ui.Text($"{entry.From} · {Ui.Ago(entry.Ts)}", 11.5, Swavo.Linux.Theme.Muted),
                        new Control { Width = 1 },
                        Ui.LinkBtn("Copy", async () => { var clip = Clipboard; if (clip != null) await clip.SetTextAsync(entry.Text); ShowToast("Copied", "Text is on your clipboard.", kind: IBrushKind.Good); })),
                    Ui.Text(preview, 13.5, Swavo.Linux.Theme.Ink)), 12));
            }
        }

        return Page(new Control[]
        {
            Ui.Card(Ui.V(10,
                Ui.Text("Share text both ways", 16, Swavo.Linux.Theme.Ink, FontWeight.SemiBold),
                Ui.Text("Clipboard text travels only when sync is on. Passwords, one-time codes and anything that looks like a secret stay on the device that copied them.", 13, Swavo.Linux.Theme.Muted),
                draft, Ui.H(8, send, Ui.LinkBtn("Clear history", () => { N.ClearClipboardHistory(); _state.Refresh(); }, Swavo.Linux.Theme.Muted))), 18),
            Ui.V(8,
                Ui.SectionLabel("History"),
                Ui.V(10, history.ToArray())),
        });
    }

    // ------------------------------------------------------------------ settings

    private Control BuildSettings()
    {
        var s = N.Settings;
        var name = Ui.Input(s.DeviceName, "Device name");
        var autoAccept = Ui.Check("Auto-accept incoming files", s.AutoAcceptFiles);
        var shotAuto = Ui.Check("Auto-accept screenshots", s.ScreenshotAutoAccept);
        var dest = Ui.Input(s.DestDir, "Received files folder");
        dest.Width = 430;
        var shots = Ui.Input(s.ScreenshotDir, "Screenshots folder");
        shots.Width = 430;
        var clipOn = Ui.Check("Clipboard sync", s.ClipboardEnabled);
        var clipHist = Ui.Check("Keep clipboard history", s.ClipboardHistoryEnabled);
        var listen = Ui.Input(s.ListenPort.ToString(), "47822");
        listen.Width = 110;
        var discovery = Ui.Input(s.DiscoveryPort.ToString(), "47821");
        discovery.Width = 110;

        var prefs = _state.Notifications.Prefs;
        var tDevices = Ui.Check("Device discovered, connected and disconnected", prefs.Devices);
        var tPair = Ui.Check("Pairing requests", prefs.PairingRequests);
        var tTransfers = Ui.Check("Transfers finished or failed", prefs.Transfers);
        var tProgress = Ui.Check("Transfer progress", prefs.TransferProgress);
        var tClip = Ui.Check("Clipboard synced", prefs.Clipboard);
        var tErrors = Ui.Check("Connection problems", prefs.Errors);
        var tDetails = Ui.Check("Show item counts and sizes in notifications", prefs.ShowDetails);
        var tSound = Ui.Check("Play the system notification sound", prefs.Sound);
        var note = Ui.Text("", 12.5, Swavo.Linux.Theme.Ok);

        void SavePrefs()
        {
            _state.UpdatePrefs(p =>
            {
                p.Devices = tDevices.IsChecked == true;
                p.PairingRequests = tPair.IsChecked == true;
                p.Transfers = tTransfers.IsChecked == true;
                p.TransferProgress = tProgress.IsChecked == true;
                p.Clipboard = tClip.IsChecked == true;
                p.Errors = tErrors.IsChecked == true;
                p.ShowDetails = tDetails.IsChecked == true;
                p.Sound = tSound.IsChecked == true;
            });
            note.Text = "Notification preferences saved.";
            note.Foreground = Swavo.Linux.Theme.Ok;
        }
        foreach (var cb in new[] { tDevices, tPair, tTransfers, tProgress, tClip, tErrors, tDetails, tSound })
            cb.IsCheckedChanged += (_, _) => SavePrefs();

        Button chooseDest = Ui.Btn("Choose…", false, async () =>
        {
            var folder = await PickFolder("Choose the received files folder");
            if (folder != null) dest.Text = folder;
        }, Icons.Folder);
        Button chooseShots = Ui.Btn("Choose…", false, async () =>
        {
            var folder = await PickFolder("Choose the screenshots folder");
            if (folder != null) shots.Text = folder;
        }, Icons.Folder);

        var test = Ui.Btn("Send test notification", false, () =>
        {
            _state.Notifications.ShowTest();
            if (_state.Freedesktop == null || !_state.Freedesktop.Available)
                ShowToast("Desktop notifications unavailable", "No Freedesktop notification service was found on the session bus. In-app toasts still work.", kind: IBrushKind.Warn);
        }, Icons.Bell);

        var history = _state.Notifications.History.Take(6).Select(n =>
            (Control)Ui.Card(Ui.V(2,
                Ui.Text(n.Title, 13, Swavo.Linux.Theme.Ink, FontWeight.SemiBold),
                Ui.Text(n.Body, 12, Swavo.Linux.Theme.Muted)), 10)).ToList();

        return Page(new Control[]
        {
            Ui.Card(Ui.V(12,
                Ui.Text("This device", 16, Swavo.Linux.Theme.Ink, FontWeight.SemiBold),
                Ui.Text("Device name", 12, Swavo.Linux.Theme.Muted), name,
                Ui.Text($"Device ID  {N.Identity.DeviceId}", 12, Swavo.Linux.Theme.Muted, mono: true),
                Ui.Text($"Certificate SHA-256  {N.Identity.Fingerprint}", 11.5, Swavo.Linux.Theme.Muted, mono: true),
                Ui.Text($"SWAVO {Protocol.VersionName} · Linux desktop", 12, Swavo.Linux.Theme.Muted)), 18),
            Ui.Card(Ui.V(10,
                Ui.Text("Transfers", 16, Swavo.Linux.Theme.Ink, FontWeight.SemiBold),
                autoAccept, shotAuto,
                Ui.Text("Received files folder", 12, Swavo.Linux.Theme.Muted), Ui.H(8, dest, chooseDest),
                Ui.Text("Screenshots folder", 12, Swavo.Linux.Theme.Muted), Ui.H(8, shots, chooseShots)), 18),
            Ui.Card(Ui.V(10,
                Ui.Text("Clipboard and network", 16, Swavo.Linux.Theme.Ink, FontWeight.SemiBold),
                clipOn, clipHist,
                Ui.H(16,
                    Ui.V(4, Ui.Text("Listen port", 12, Swavo.Linux.Theme.Muted), listen),
                    Ui.V(4, Ui.Text("Discovery port (UDP)", 12, Swavo.Linux.Theme.Muted), discovery)),
                Ui.Text("Default ports are 47822 (links) and 47821 (discovery). Port changes take effect after the node restarts.", 12, Swavo.Linux.Theme.Muted)), 18),
            Ui.Card(Ui.V(10,
                Ui.Text("Notifications", 16, Swavo.Linux.Theme.Ink, FontWeight.SemiBold),
                Ui.Text("SWAVO uses your desktop's notification service (Freedesktop D-Bus). Groups, actions and deep links follow the system interface. Clipboard text and file names never appear in notifications.", 13, Swavo.Linux.Theme.Muted),
                tDevices, tPair, tTransfers, tProgress, tClip, tErrors, tDetails, tSound,
                Ui.H(10, test, note)), 18),
            history.Count > 0 ? (Control)Ui.V(8, Ui.SectionLabel("Recent notifications"), Ui.V(8, history.ToArray())) : new Border { IsVisible = false },
            Ui.H(10,
                Ui.Btn("Save settings", true, () =>
                {
                    var newListen = int.TryParse(listen.Text?.Trim(), out var lp) && lp is > 0 and < 65536 ? lp : s.ListenPort;
                    var newDisc = int.TryParse(discovery.Text?.Trim(), out var dp) && dp is > 0 and < 65536 ? dp : s.DiscoveryPort;
                    var restart = newListen != s.ListenPort || newDisc != s.DiscoveryPort;
                    N.UpdateSettings(x =>
                    {
                        var trimmed = (name.Text ?? "").Trim();
                        if (trimmed.Length > 0) x.DeviceName = trimmed;
                        x.AutoAcceptFiles = autoAccept.IsChecked == true;
                        x.ScreenshotAutoAccept = shotAuto.IsChecked == true;
                        x.ClipboardEnabled = clipOn.IsChecked == true;
                        x.ClipboardHistoryEnabled = clipHist.IsChecked == true;
                        x.DestDir = (dest.Text ?? "").Trim();
                        x.ScreenshotDir = (shots.Text ?? "").Trim();
                        x.ListenPort = newListen;
                        x.DiscoveryPort = newDisc;
                    });
                    try { Directory.CreateDirectory(N.Settings.DestDir); } catch { }
                    if (restart) { try { N.Stop(); N.Start(); } catch { } }
                    note.Foreground = Swavo.Linux.Theme.Ok;
                    note.Text = restart ? "Saved. Node restarted." : "Saved.";
                    ShowToast("Settings saved", restart ? "Ports changed, so the node restarted." : "Changes apply now.", kind: IBrushKind.Good);
                    _state.Refresh();
                }, Icons.Check),
                Ui.Text("Saved changes update the running node. Port changes restart it.", 12, Swavo.Linux.Theme.Muted)),
        });
    }

    // ------------------------------------------------------------------ actions / modals

    private async Task<string?> PickFolder(string title)
    {
        try
        {
            var folders = await StorageProvider.OpenFolderPickerAsync(new FolderPickerOpenOptions { Title = title, AllowMultiple = false });
            return folders.Count > 0 ? folders[0].TryGetLocalPath() : null;
        }
        catch { return null; }
    }

    private async void PickAndSend() => await PickAndSendTo(null);

    private async Task PickAndSendTo(string? peerId)
    {
        try
        {
            var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions { Title = "Send files with SWAVO", AllowMultiple = true });
            var paths = files.Select(f => f.TryGetLocalPath()).Where(p => !string.IsNullOrEmpty(p)).Cast<string>().ToList();
            if (paths.Count == 0) return;
            SendPathList(paths, peerId);
        }
        catch (Exception ex) { ShowToast("Could not open the file picker", ex.Message, kind: IBrushKind.Bad); }
    }

    public void SendPathList(IEnumerable<string> paths, string? peerId = null)
    {
        var list = paths.ToList();
        var sources = FileExpansion.Expand(list);
        if (sources.Count == 0) { ShowToast("Nothing readable in there", "Pick files or folders you can read.", kind: IBrushKind.Warn); return; }
        var peer = peerId != null
            ? N.Peers.FirstOrDefault(p => p.DeviceId == peerId)
            : N.Peers.FirstOrDefault(p => N.IsConnected(p.DeviceId)) ?? N.Peers.FirstOrDefault();
        if (peer == null) { ShowToast("No paired device", "Pair a device first, then send again.", kind: IBrushKind.Warn); return; }
        if (!N.IsConnected(peer.DeviceId)) Task.Run(() => N.ConnectPeer(peer.DeviceId));
        ShowToast($"Sending to {peer.Name}", $"{sources.Count} item{(sources.Count == 1 ? "" : "s")} · {Ui.Bytes(sources.Sum(s => s.Size))}", kind: IBrushKind.Good);
        Task.Run(() =>
        {
            try
            {
                if (!N.IsConnected(peer.DeviceId)) Thread.Sleep(1500);
                N.QueueTransfer(peer.DeviceId, "file", sources);
            }
            catch (Exception ex) { ShowToast("Could not start the transfer", ex.Message, kind: IBrushKind.Bad); }
            _state.Refresh();
        });
    }

    private void OnDragOver(object? sender, DragEventArgs e)
    {
        e.DragEffects = e.Data.Contains(DataFormats.Files) ? DragDropEffects.Copy : DragDropEffects.None;
        e.Handled = true;
    }

    private void OnDrop(object? sender, DragEventArgs e)
    {
        var files = e.Data.GetFiles() ?? Array.Empty<IStorageItem>();
        var paths = files.Select(f => f.TryGetLocalPath()).Where(p => !string.IsNullOrEmpty(p)).Cast<string>().ToList();
        if (paths.Count > 0) SendPathList(paths);
        e.Handled = true;
    }

    private void ConfirmRevoke(PeerRecord peer)
    {
        ShowModal("Revoke access?",
            Ui.V(12,
                Ui.Text($"Remove {peer.Name} from this device?", 14.5, Swavo.Linux.Theme.Ink, FontWeight.SemiBold),
                Ui.Text("The link key is deleted here and refused at every later handshake. The device must pair again to reconnect.", 13, Swavo.Linux.Theme.Muted),
                Ui.H(8,
                    Ui.Btn("Revoke access", true, () => { CloseModal(); Task.Run(() => N.RevokePeer(peer.DeviceId)); _state.Refresh(); }),
                    Ui.Btn("Cancel", false, CloseModal))));
    }

    private void ShowPairCodeModal(NearbyDevice dev)
    {
        var code = Ui.Input("", "6-digit code", mono: true);
        code.MaxLength = 6;
        code.Width = 190;
        ShowModal($"Pair with {dev.Device.Name}",
            Ui.V(12,
                Ui.Text($"Type the six-digit code shown on {dev.Device.Name}. It expires after two minutes and works once.", 13, Swavo.Linux.Theme.Muted),
                code,
                Ui.H(8,
                    Ui.Btn("Pair", true, () =>
                    {
                        var value = new string((code.Text ?? "").Where(char.IsDigit).ToArray());
                        if (value.Length != 6) { ShowToast("Code needs six digits", "Try again.", kind: IBrushKind.Warn); return; }
                        CloseModal();
                        Task.Run(() => N.JoinPairing(dev.Address, dev.Port, dev.PairingSession ?? "", value));
                    }, Icons.Lock),
                    Ui.Btn("Cancel", false, CloseModal))));
    }

    private void ShowManualPair()
    {
        ShowModal("Pair manually", BuildManualPairContent());
    }

    public void HandlePairUri(string uri)
    {
        var link = PairingLink.Parse(uri);
        if (link == null) { ShowToast("Pairing link not recognised", "The link is not a valid SWAVO pairing link.", kind: IBrushKind.Warn); return; }
        ShowToast("Pairing from link", $"Pairing with {link.Host}:{link.Port}…");
        Task.Run(() => N.JoinPairing(link.Host, link.Port, link.SessionId, link.Code));
    }

    private void ShowModal(string title, Control content)
    {
        var close = new Border
        {
            Width = 34, Height = 34, CornerRadius = new CornerRadius(17), Background = Swavo.Linux.Theme.Raised,
            BorderBrush = Swavo.Linux.Theme.Hair, BorderThickness = new Thickness(1), Child = Icons.Make(Icons.Close, 16, Swavo.Linux.Theme.Ink), Cursor = new Cursor(StandardCursorType.Hand),
        };
        close.PointerPressed += (_, _) => CloseModal();
        AutomationProperties.SetName(close, "Close dialog");
        var card = new Border
        {
            Background = Swavo.Linux.Theme.GlassStrong,
            BorderBrush = Swavo.Linux.Theme.GlassStroke,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(20),
            BoxShadow = Swavo.Linux.Theme.FloatBox,
            Padding = new Thickness(22),
            MaxWidth = 500,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            Child = Ui.V(14, Ui.H(8, Ui.Text(title, 18, Swavo.Linux.Theme.Ink, FontWeight.Bold), new Control { Width = 1 }, close), content),
        };
        _modalLayer.Children.Clear();
        _modalLayer.Children.Add(card);
        _modalLayer.IsVisible = true;
        if (!Motion.Reduced) card.Opacity = 0;
        Dispatcher.UIThread.Post(() =>
        {
            card.Opacity = 1;
        });
    }

    private void CloseModal()
    {
        _modalLayer.IsVisible = false;
        _modalLayer.Children.Clear();
    }

    // ------------------------------------------------------------------ toasts

    private void ShowToast(string title, string body, string? actionTitle = null, Action? action = null, IBrushKind kind = IBrushKind.Default, string? key = null) =>
        ShowToast(new ToastMessage(title, body, actionTitle, action, kind, key));

    public void ShowToast(ToastMessage toast)
    {
        if (!Dispatcher.UIThread.CheckAccess()) { Dispatcher.UIThread.Post(() => ShowToast(toast)); return; }
        var icon = toast.Kind switch
        {
            IBrushKind.Good => Icons.CheckCircle,
            IBrushKind.Warn => Icons.Warn,
            IBrushKind.Bad => Icons.Warn,
            _ => Icons.Bell,
        };
        var color = toast.Kind switch
        {
            IBrushKind.Good => Swavo.Linux.Theme.Ok,
            IBrushKind.Warn => Swavo.Linux.Theme.Warn,
            IBrushKind.Bad => Swavo.Linux.Theme.Bad,
            _ => Swavo.Linux.Theme.AccentText,
        };
        var row = Ui.H(10, Icons.Make(icon, 19, color, 1.8));
        var texts = Ui.V(2,
            Ui.Text(toast.Title, 13.5, Swavo.Linux.Theme.Ink, FontWeight.SemiBold),
            Ui.Text(toast.Body, 12.5, Swavo.Linux.Theme.Muted));
        texts.MaxWidth = 300;
        row.Children.Add(texts);
        row.Children.Add(new Control { Width = 1 });
        if (toast.ActionTitle != null && toast.Action != null)
        {
            var act = toast.Action;
            row.Children.Add(Ui.LinkBtn(toast.ActionTitle, () => { act(); }, Swavo.Linux.Theme.AccentText));
        }
        var card = Ui.Glass(row, 15, 0, strong: true, shadow: Swavo.Linux.Theme.FloatBox);
        card.Padding = new Thickness(14, 11, 13, 12);
        card.MinWidth = 320;
        card.MaxWidth = 430;
        card.Opacity = Motion.Reduced ? 1 : 0;
        if (!Motion.Reduced)
        {
            card.Transitions = new Transitions { new DoubleTransition { Property = OpacityProperty, Duration = Motion.Ms(180) } };
        }

        _toastHost.Children.Add(card);
        while (_toastHost.Children.Count > 3) _toastHost.Children.RemoveAt(0);
        Dispatcher.UIThread.Post(() => card.Opacity = 1);

        var minutes = toast.Kind is IBrushKind.Bad or IBrushKind.Warn ? 6.5 : 3.8;
        DispatcherTimer.RunOnce(() =>
        {
            card.Opacity = 0;
            if (Motion.Reduced) _toastHost.Children.Remove(card);
            else DispatcherTimer.RunOnce(() => _toastHost.Children.Remove(card), Motion.Ms(220));
        }, TimeSpan.FromSeconds(minutes));
    }

    // ------------------------------------------------------------------ timers / clipboard / notifications

    private void OnTick()
    {
        var session = N.CurrentPairing;
        if (session != null && session.Expired(DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()))
        {
            N.CancelPairing();
            _state.Refresh();
            return;
        }
        if (_section == "devices" && session != null && !_modalLayer.IsVisible)
        {
            // Update the countdown in place; no full rebuild every second.
            foreach (var child in _pageContent.Children.OfType<StackPanel>())
            {
                foreach (var card in child.Children.OfType<Border>())
                {
                    if (card.Child is StackPanel sp)
                    {
                        foreach (var bar in sp.Children.OfType<ProgressBar>())
                        {
                            if (bar.Tag is PairingSession ps)
                            {
                                var left = Math.Max(0, ps.ExpiresAt - DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
                                bar.Value = Math.Clamp(left / 120_000.0, 0, 1);
                            }
                        }
                    }
                }
            }
        }
    }

    private async Task WatchClipboard()
    {
        if (!N.Settings.ClipboardEnabled) return;
        if (WindowState == WindowState.Minimized) return;
        var clip = Clipboard;
        if (clip == null) return;
        try
        {
            var text = await clip.GetTextAsync();
            if (string.IsNullOrEmpty(text) || text == _lastClipboard) return;
            var wasSuppressed = _suppressClipboard;
            _suppressClipboard = false;
            if (wasSuppressed) { _lastClipboard = text; return; }
            _lastClipboard = text;
            if (N.ConnectedPeers().Count > 0) N.SendClipboard(text);
        }
        catch { }
    }

    private async void OnClipboardArrived(ClipEntry entry)
    {
        _suppressClipboard = true;
        _lastClipboard = entry.Text;
        try
        {
            var clip = Clipboard;
            if (clip != null) await clip.SetTextAsync(entry.Text);
        }
        catch { }
    }

    private void OnNotificationAction(string key, string action)
    {
        try
        {
            if (key.StartsWith("transfer-", StringComparison.Ordinal))
            {
                var id = key["transfer-".Length..];
                if (id.EndsWith("-offer", StringComparison.Ordinal)) id = id[..^"-offer".Length];
                else if (id.EndsWith("-progress", StringComparison.Ordinal)) id = id[..^"-progress".Length];
                else if (id.EndsWith("-done", StringComparison.Ordinal)) id = id[..^"-done".Length];
                else if (id.EndsWith("-failed", StringComparison.Ordinal)) id = id[..^"-failed".Length];
                else if (id.EndsWith("-start", StringComparison.Ordinal)) id = id[..^"-start".Length];
                if (action is "accept" or "decline")
                {
                    var accept = action == "accept";
                    Task.Run(() => N.RespondToOffer(id, accept));
                    _state.Refresh();
                    return;
                }
                SelectSection("transfers");
                return;
            }
            if (key.StartsWith("clip-", StringComparison.Ordinal)) { SelectSection("clipboard"); return; }
            if (key.StartsWith("pair-", StringComparison.Ordinal)) { SelectSection("devices"); return; }
            if (key.StartsWith("error-", StringComparison.Ordinal)) { SelectSection("devices"); return; }
            SelectSection("devices");
        }
        catch { }
    }
}

public static class ControlExt
{
    public static T WithMargin<T>(this T c, double l, double t, double r, double b) where T : Control
    {
        c.Margin = new Thickness(l, t, r, b);
        return c;
    }

    public static T WithWidth<T>(this T c, double w) where T : Control
    {
        c.Width = w;
        return c;
    }

    public static T WithMaxWidth<T>(this T c, double w) where T : Control
    {
        c.MaxWidth = w;
        if (c is TextBlock tb) tb.TextTrimming = TextTrimming.CharacterEllipsis;
        return c;
    }
}
