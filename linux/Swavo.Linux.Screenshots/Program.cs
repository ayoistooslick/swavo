using Avalonia;
using Avalonia.Headless;
using Avalonia.Threading;
using Swavo.Core;
using Swavo.Linux;

namespace Swavo.Linux.Screenshots;

/// <summary>
/// Renders the real SWAVO Linux UI with Avalonia's headless platform and Skia, and saves PNG
/// frames. This is the application's own renderer, not a desktop screenshot: it verifies the
/// layout, type, themes and materials without a display server. Sample state is written with
/// the real StateStore classes into a temporary SWAVO_HOME.
/// </summary>
public static class Program
{
    private static readonly (string Section, string Name)[] Shots =
    {
        ("devices", "devices"),
        ("transfers", "transfers"),
        ("gallery", "gallery"),
        ("move", "move"),
        ("clipboard", "clipboard"),
        ("settings", "settings"),
    };

    public static int Main(string[] args)
    {
        var outDir = args.Length > 0 ? Path.GetFullPath(args[0]) : Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "../../../../../docs/screenshots"));
        Directory.CreateDirectory(outDir);
        Environment.SetEnvironmentVariable("SWAVO_RENDER_ONLY", "1");

        var only = Environment.GetEnvironmentVariable("SWAVO_SHOT_THEME");
        if (only is "light" or "dark")
        {
            RenderTheme(only == "dark", outDir);
            return 0;
        }
        // Avalonia can only be set up once per process, so render each theme in a child process.
        foreach (var theme in new[] { "light", "dark" })
        {
            var dll = typeof(Program).Assembly.Location;
            var psi = new System.Diagnostics.ProcessStartInfo(Environment.ProcessPath ?? "dotnet")
            {
                UseShellExecute = false,
            };
            if (Path.GetFileNameWithoutExtension(Environment.ProcessPath) == "swavo-screenshots") psi.ArgumentList.Add(outDir);
            else { psi.ArgumentList.Add(dll); psi.ArgumentList.Add(outDir); }
            psi.Environment["SWAVO_SHOT_THEME"] = theme;
            psi.Environment["SWAVO_RENDER_ONLY"] = "1";
            using var p = System.Diagnostics.Process.Start(psi)!;
            p.WaitForExit();
            if (p.ExitCode != 0) return p.ExitCode;
        }
        Console.WriteLine("rendered " + Directory.GetFiles(outDir, "linux-*.png").Length + " frames into " + outDir);
        return 0;
    }

    private static void RenderTheme(bool dark, string outDir)
    {
        var theme = dark ? "dark" : "light";
        var home = Path.Combine(Path.GetTempPath(), "swavo-shot-" + theme + "-" + Guid.NewGuid().ToString("N")[..6]);
        Seed(home, dark);
        Environment.SetEnvironmentVariable("SWAVO_HOME", home);
        Environment.SetEnvironmentVariable("SWAVO_THEME", theme);

        AppBuilder.Configure<App>()
            .WithInterFont()
            .UseSkia()
            .UseHeadless(new AvaloniaHeadlessPlatformOptions { UseHeadlessDrawing = false })
            .SetupWithoutStarting();
        Theme.Set(dark);

        var state = new AppState();
        var window = new MainWindow(state) { Width = 1280, Height = 820 };
        window.Show();
        Tick(window);

        foreach (var (section, name) in Shots)
        {
            // The onboarding view is the empty profile; other pages use the seeded profile.
            window.ShowSection(section);
            Tick(window);
            Save(window, outDir, $"linux-{name}-{theme}.png");
        }

        // Pairing card.
        window.ShowSection("devices");
        window.OpenPairingForRender();
        Tick(window);
        Save(window, outDir, $"linux-pairing-{theme}.png");

        // Manual pairing sheet.
        window.OpenManualPairForRender();
        Tick(window);
        if (!dark) Save(window, outDir, "linux-manual-pairing.png");

        window.Close();
        state.Dispose();
        try { Directory.Delete(home, true); } catch { }
    }

    private static void Tick(MainWindow window)
    {
        for (var i = 0; i < 4; i++)
        {
            Dispatcher.UIThread.RunJobs();
            AvaloniaHeadlessPlatform.ForceRenderTimerTick();
            Thread.Sleep(30);
        }
        Dispatcher.UIThread.RunJobs();
    }

    private static void Save(MainWindow window, string outDir, string file)
    {
        var frame = window.CaptureRenderedFrame();
        if (frame == null) { Console.Error.WriteLine("no frame for " + file); return; }
        frame.Save(Path.Combine(outDir, file));
    }

    /// <summary>Writes a small sample profile using the same state files the app uses.</summary>
    private static void Seed(string home, bool dark)
    {
        Directory.CreateDirectory(home);
        var store = new StateStore(home);
        var now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        store.LoadIdentity("Aurora", "linux");
        var settings = new Settings
        {
            DeviceName = "Aurora",
            DestDir = "/home/aurora/Downloads/SWAVO",
            ScreenshotDir = "/home/aurora/Downloads/SWAVO/Screenshots",
            ClipboardEnabled = true,
        };
        store.SaveSettings(settings);

        var demo = dark ? SeedPairs(home, now, onboarding: false) : SeedPairs(home, now, onboarding: false);
        _ = demo;
    }

    private static bool SeedPairs(string home, long now, bool onboarding)
    {
        var store = new StateStore(home);
        if (onboarding) return true;
        var peers = new List<PeerRecord>
        {
            new("peer-android-7f3a9c", "Pixel 9 Pro", "android", "9f2c41a7b6d8e0f1135a7c9d2e4b6081a3c5e7f90b1d2e4f60718293a4b5c6d7",
                "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff", now - 86400000 * 6L, "192.168.1.24", 47822, now - 60000),
            new("peer-mac-1b8e2d", "Studio Mac", "macos", "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678abcdef0123456789abcdef01",
                "ffeeddccbbaa99887766554433221100ffeeddccbbaa99887766554433221100", now - 86400000 * 3L, "192.168.1.31", 47822, now - 300000),
        };
        store.SavePeers(peers);

        var transfers = new List<TransferRecord>
        {
            new("tr-101", peers[0].DeviceId, "Pixel 9 Pro", "in", "screenshot", now - 420000)
            {
                Status = TransferStatus.Done,
                Items = { new TransferItemState(0, "Screenshot_20261228-1042.png", "Screenshots/Screenshot_20261228-1042.png", 1_824_512, now - 420000) { Status = ItemStatus.Done, Bytes = 1_824_512 } },
            },
            new("tr-102", peers[1].DeviceId, "Studio Mac", "out", "file", now - 1_500_000)
            {
                Status = TransferStatus.Active,
                Items =
                {
                    new TransferItemState(0, "Q4-handbook.pdf", "Q4-handbook.pdf", 8_388_608, now - 1_500_000) { Status = ItemStatus.Done, Bytes = 8_388_608 },
                    new TransferItemState(1, "Brand-shoot.zip", "Brand-shoot.zip", 402_653_184, now - 1_500_000) { Status = ItemStatus.Active, Bytes = 126_877_696 },
                    new TransferItemState(2, "Notes.md", "Notes.md", 18_432, now - 1_500_000) { Status = ItemStatus.Pending },
                },
            },
            new("tr-103", peers[0].DeviceId, "Pixel 9 Pro", "in", "move", now - 86_400_000)
            {
                Status = TransferStatus.Failed, Error = "the device went offline before the last file finished.",
                Items = { new TransferItemState(0, "IMG_2041.HEIC", "Photos/IMG_2041.HEIC", 4_194_304, now - 86_400_000) { Status = ItemStatus.Failed } },
            },
        };
        store.SaveTransfers(transfers);

        var clips = new List<ClipEntry>
        {
            new("c1", "https://example.org/swavo/local-first", now - 200000, "Studio Mac", "in"),
            new("c2", "Meet at 14:30 by the north entrance.", now - 2_400_000, "Pixel 9 Pro", "in"),
            new("c3", "SHIPPING_ADDRESS=221B Baker Street", now - 7_200_000, "Aurora", "out"),
        };
        store.SaveClipboardHistory(clips);
        return true;
    }
}
