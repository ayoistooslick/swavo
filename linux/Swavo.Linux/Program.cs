using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Media;
using Avalonia.Styling;
using Avalonia.Themes.Fluent;
using Swavo.Core;

namespace Swavo.Linux;

/// <summary>Command line options shared by the app entry point and the deep-link handler.</summary>
public static class LaunchOptions
{
    public static List<string> SendPaths { get; } = new();
    public static string? PairUri { get; private set; }

    public static void Parse(string[] args)
    {
        SendPaths.Clear();
        PairUri = null;
        for (var i = 0; i < args.Length; i++)
        {
            if (args[i] == "--send")
            {
                for (var j = i + 1; j < args.Length && !args[j].StartsWith("--"); j++)
                    if (File.Exists(args[j]) || Directory.Exists(args[j])) SendPaths.Add(args[j]);
                break;
            }
            if (args[i].StartsWith("swavo://", StringComparison.OrdinalIgnoreCase)) { PairUri = args[i]; continue; }
            if (args[i] == "--pair" && i + 1 < args.Length && args[i + 1].StartsWith("swavo://", StringComparison.OrdinalIgnoreCase)) { PairUri = args[i + 1]; i++; continue; }
            if (File.Exists(args[i]) || Directory.Exists(args[i])) SendPaths.Add(args[i]);
        }
    }
}

public static class Program
{
    public static AppBuilder BuildApp() =>
        AppBuilder.Configure<App>()
            .UsePlatformDetect()
            .WithInterFont()
            .LogToTrace();

    [STAThread]
    public static void Main(string[] args)
    {
        LaunchOptions.Parse(args);
        BuildApp().StartWithClassicDesktopLifetime(args);
    }
}

public class App : Application
{
    public override void Initialize()
    {
        Styles.Add(new FluentTheme());
        var accent = Color.Parse("#E8471A");
        Resources["SystemAccentColor"] = accent;
        Resources["SystemAccentColorDark1"] = Color.Parse("#C93C14");
        Resources["SystemAccentColorDark2"] = Color.Parse("#A83210");
        Resources["SystemAccentColorDark3"] = Color.Parse("#87280C");
        Resources["SystemAccentColorLight1"] = Color.Parse("#FF6A3D");
        Resources["SystemAccentColorLight2"] = Color.Parse("#FF8C69");
        Resources["SystemAccentColorLight3"] = Color.Parse("#FFB49A");
        Styles.Add(AppStyles.Build());
    }

    public static bool DetectDark()
    {
        var env = Environment.GetEnvironmentVariable("SWAVO_THEME");
        if (string.Equals(env, "dark", StringComparison.OrdinalIgnoreCase)) return true;
        if (string.Equals(env, "light", StringComparison.OrdinalIgnoreCase)) return false;
        var gtk = Environment.GetEnvironmentVariable("GTK_THEME") ?? "";
        if (gtk.Contains("dark", StringComparison.OrdinalIgnoreCase)) return true;
        try
        {
            var psi = new System.Diagnostics.ProcessStartInfo("gsettings", "get org.gnome.desktop.interface color-scheme")
            {
                RedirectStandardOutput = true, RedirectStandardError = true, UseShellExecute = false,
            };
            using var p = System.Diagnostics.Process.Start(psi);
            if (p != null && p.WaitForExit(600))
            {
                var text = p.StandardOutput.ReadToEnd();
                if (text.Contains("dark", StringComparison.OrdinalIgnoreCase)) return true;
            }
        }
        catch { }
        return false;
    }

    public override void OnFrameworkInitializationCompleted()
    {
        Theme.Set(DetectDark());
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
        {
            var state = new AppState();
            var window = new MainWindow(state);
            desktop.MainWindow = window;
            desktop.ShutdownMode = ShutdownMode.OnMainWindowClose;
            desktop.Exit += (_, _) => state.Dispose();
            if (LaunchOptions.PairUri != null) window.HandlePairUri(LaunchOptions.PairUri);
            if (LaunchOptions.SendPaths.Count > 0) window.SendPathList(LaunchOptions.SendPaths);
        }
        base.OnFrameworkInitializationCompleted();
    }
}
