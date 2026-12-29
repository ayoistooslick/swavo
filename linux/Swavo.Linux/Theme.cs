using System.Diagnostics;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Shapes;
using Avalonia.Media;
using Avalonia.Media.Immutable;
using Avalonia.Styling;

namespace Swavo.Linux;

/// <summary>
/// SWAVO 2.1 "Liquid Interface" design tokens for Linux. See docs/design.md.
/// Glass is used only on functional layers: the navigation rail, the top bar, toasts,
/// dialogs and floating controls. Content stays on quiet opaque surfaces.
/// </summary>
public static class Theme
{
    public static bool IsDark { get; private set; }

    static Color C(string light, string dark) => Color.Parse(IsDark ? dark : light);

    public static readonly FontFamily UiFont = new("fonts:Inter#Inter, Inter, Cantarell, Noto Sans, DejaVu Sans");
    public static readonly FontFamily MonoFont = new("DejaVu Sans Mono, Liberation Mono, monospace");

    public static IBrush Bg => new ImmutableSolidColorBrush(C("#F4EFE6", "#111110"));
    public static IBrush BgGlowA => new ImmutableSolidColorBrush(Color.FromArgb((byte)(IsDark ? 30 : 26), 232, 71, 26));
    public static IBrush BgGlowB => new ImmutableSolidColorBrush(Color.FromArgb((byte)(IsDark ? 26 : 20), 255, 214, 170));

    public static IBrush Ink => new ImmutableSolidColorBrush(C("#121212", "#F5F0E6"));
    public static IBrush Muted => new ImmutableSolidColorBrush(C("#6B655C", "#ADA59A"));
    public static IBrush Faint => new ImmutableSolidColorBrush(C("#9A9388", "#7E786F"));
    public static IBrush Surface => new ImmutableSolidColorBrush(C("#FBF8F2", "#1B1A18"));
    public static IBrush Raised => new ImmutableSolidColorBrush(C("#FFFFFF", "#25231F"));
    public static IBrush Hair => new ImmutableSolidColorBrush(C("#E0D8C8", "#353228"));
    public static IBrush Orange => new ImmutableSolidColorBrush(C("#E8471A", "#FF6A3D"));
    public static IBrush AccentText => new ImmutableSolidColorBrush(C("#B83A12", "#FF8C69"));
    public static IBrush AccentSoft => new ImmutableSolidColorBrush(Color.FromArgb((byte)(IsDark ? 40 : 30), 232, 71, 26));
    public static IBrush Ok => new ImmutableSolidColorBrush(C("#1F7A4D", "#59CC8C"));
    public static IBrush OkSoft => new ImmutableSolidColorBrush(Color.FromArgb((byte)(IsDark ? 38 : 28), 31, 122, 77));
    public static IBrush Warn => new ImmutableSolidColorBrush(C("#9A6400", "#F2B047"));
    public static IBrush Bad => new ImmutableSolidColorBrush(C("#B3261E", "#FA786B"));
    public static IBrush BadSoft => new ImmutableSolidColorBrush(Color.FromArgb((byte)(IsDark ? 40 : 28), 179, 38, 30));

    // Glass layer tokens: translucent fills for functional layers only.
    public static IBrush Glass => new ImmutableSolidColorBrush(Color.FromArgb((byte)(IsDark ? 196 : 214), (byte)(IsDark ? 30 : 253), (byte)(IsDark ? 29 : 250), (byte)(IsDark ? 27 : 244)));
    public static IBrush GlassStrong => new ImmutableSolidColorBrush(Color.FromArgb((byte)(IsDark ? 226 : 236), (byte)(IsDark ? 34 : 253), (byte)(IsDark ? 33 : 251), (byte)(IsDark ? 30 : 246)));
    public static IBrush GlassStroke => new ImmutableSolidColorBrush(Color.FromArgb((byte)(IsDark ? 44 : 110), 255, 255, 255));
    public static IBrush GlassHighlight => new ImmutableSolidColorBrush(Color.FromArgb((byte)(IsDark ? 22 : 60), 255, 255, 255));
    public static IBrush GlassShadow => new ImmutableSolidColorBrush(Color.FromArgb((byte)(IsDark ? 120 : 38), 0, 0, 0));
    public static IBrush SidebarHover => new ImmutableSolidColorBrush(Color.FromArgb((byte)(IsDark ? 24 : 14), (byte)(IsDark ? 245 : 18), (byte)(IsDark ? 240 : 18), (byte)(IsDark ? 230 : 18)));

    public static readonly BoxShadows GlassBox = BoxShadows.Parse("0 10 34 0 #22000000");
    public static readonly BoxShadows FloatBox = BoxShadows.Parse("0 16 48 0 #33000000");
    public static readonly BoxShadows SoftBox = BoxShadows.Parse("0 1 2 0 #0D000000");

    public const double Radius = 16;
    public const double RadiusSmall = 10;
    public const double RadiusCard = 16;
    public const double PagePad = 30;

    public static void Set(bool dark)
    {
        IsDark = dark;
        if (Application.Current is { } app)
            app.RequestedThemeVariant = dark ? ThemeVariant.Dark : ThemeVariant.Light;
    }
}

/// <summary>Reduced-motion detection. Honours SWAVO_REDUCE_MOTION and the desktop animation setting.</summary>
public static class Motion
{
    private static bool? _reduced;

    public static bool Reduced
    {
        get
        {
            if (_reduced.HasValue) return _reduced.Value;
            _reduced = Detect();
            return _reduced.Value;
        }
    }

    private static bool Detect()
    {
        var env = Environment.GetEnvironmentVariable("SWAVO_REDUCE_MOTION");
        if (env == "1" || string.Equals(env, "true", StringComparison.OrdinalIgnoreCase)) return true;
        if (env == "0" || string.Equals(env, "false", StringComparison.OrdinalIgnoreCase)) return false;
        try
        {
            var psi = new ProcessStartInfo("gsettings", "get org.gnome.desktop.interface enable-animations")
            {
                RedirectStandardOutput = true, RedirectStandardError = true, UseShellExecute = false,
            };
            using var p = Process.Start(psi);
            if (p != null && p.WaitForExit(600))
            {
                var text = p.StandardOutput.ReadToEnd().Trim();
                if (text == "false") return true;
            }
        }
        catch { }
        return false;
    }

    public static TimeSpan Ms(double ms) => Reduced ? TimeSpan.Zero : TimeSpan.FromMilliseconds(ms);
}

/// <summary>Minimal line icon set drawn at 24 units. Consistent 1.7 stroke, round caps.</summary>
public static class Icons
{
    public const string Devices = "M3 5h12v8H3z M6 17h6 M13 13h7v7h-7z M15 16.5h3";
    public const string Transfers = "M4 8h14l-3.5-3.5 M20 16H6l3.5 3.5";
    public const string Gallery = "M3.5 5h17v14h-17z M3.5 16l5-5 4 4 3-3 5 4.5 M8 9.2a1.2 1.2 0 100-.1";
    public const string Move = "M4 7h15l-3-3 M20 17H5l3 3 M14 4l4 3-4 3 M10 14l-4 3 4 3";
    public const string Clipboard = "M9 4h6v3H9z M8 5H5v15h14V5h-3 M8 11h8 M8 15h5";
    public const string Settings = "M12 8.5a3.5 3.5 0 100 7 3.5 3.5 0 000-7 M12 2.5v3 M12 18.5v3 M2.5 12h3 M18.5 12h3 M5.2 5.2l2.1 2.1 M16.7 16.7l2.1 2.1 M18.8 5.2l-2.1 2.1 M7.3 16.7l-2.1 2.1";
    public const string Send = "M12 19V5 M6 11l6-6 6 6";
    public const string Refresh = "M20 12a8 8 0 10-2.4 5.7 M20 5v5h-5";
    public const string Check = "M5 12.5l4.5 4.5L19 7.5";
    public const string Lock = "M6.5 11h11v9h-11z M8.5 11V8a3.5 3.5 0 017 0v3";
    public const string Link = "M10 14a4 4 0 005.7 0l3-3a4 4 0 00-5.7-5.7l-1 1 M14 10a4 4 0 00-5.7 0l-3 3a4 4 0 005.7 5.7l1-1";
    public const string Close = "M6 6l12 12 M18 6L6 18";
    public const string CheckCircle = "M12 3a9 9 0 100 18 9 9 0 000-18 M8 12.3l2.8 2.8L16 9.5";
    public const string Warn = "M12 3.5l9.5 16.5h-19z M12 9.5v4.5 M12 17v.2";
    public const string Chevron = "M9 6l6 6-6 6";
    public const string Bell = "M6 17h12l-1.5-2.5V10a4.5 4.5 0 00-9 0v4.5z M10 20h4";
    public const string Folder = "M3.5 6.5h6l2 2h9v10h-17z";

    public static Avalonia.Controls.Shapes.Path Make(string data, double size = 20, IBrush? stroke = null, double thickness = 1.7)
    {
        var path = new Avalonia.Controls.Shapes.Path
        {
            Data = StreamGeometry.Parse(data),
            Stroke = stroke ?? Theme.Ink,
            StrokeThickness = thickness,
            StrokeLineCap = PenLineCap.Round,
            StrokeJoin = PenLineJoin.Round,
            Width = size,
            Height = size,
            Stretch = Stretch.Uniform,
            HorizontalAlignment = Avalonia.Layout.HorizontalAlignment.Center,
            VerticalAlignment = Avalonia.Layout.VerticalAlignment.Center,
        };
        return path;
    }
}
