using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Microsoft.Win32;

namespace Swavo.App;

/// <summary>SWAVO design tokens and small builders: warm paper, ink, one orange signal colour.
/// See docs/design.md. ApplyTheme() swaps the palette when Windows is in dark mode.</summary>
public static class Ui
{
    public static SolidColorBrush Ink { get; private set; } = B("#121212");
    public static SolidColorBrush Paper { get; private set; } = B("#F4EFE6");
    public static SolidColorBrush CardBg { get; private set; } = B("#FBF8F2");
    public static SolidColorBrush Raised { get; private set; } = B("#FFFFFF");
    public static SolidColorBrush Hair { get; private set; } = B("#E0D8C8");
    public static SolidColorBrush Muted { get; private set; } = B("#6B655C");
    public static SolidColorBrush Orange { get; private set; } = B("#E8471A");
    public static SolidColorBrush AccentText { get; private set; } = B("#B83A12");
    public static SolidColorBrush Ok { get; private set; } = B("#1F7A4D");
    public static SolidColorBrush Warn { get; private set; } = B("#9A6400");
    public static SolidColorBrush Bad { get; private set; } = B("#B3261E");
    public static SolidColorBrush Glass { get; private set; } = B("#D9FBF8F2");
    public static SolidColorBrush GlassStrong { get; private set; } = B("#F7FFFDF8");
    public static SolidColorBrush GlassStroke { get; private set; } = B("#8CFFFFFF");
    public static SolidColorBrush AmbientA { get; private set; } = B("#F9E4D2");
    public static SolidColorBrush AmbientB { get; private set; } = B("#F1E9DE");
    public static bool IsDark { get; private set; }

    /// <summary>True when the user asked for less motion (Windows animation setting or SWAVO_REDUCE_MOTION=1).</summary>
    public static bool ReducedMotion()
    {
        if (Environment.GetEnvironmentVariable("SWAVO_REDUCE_MOTION") == "1") return true;
        try { return !SystemParameters.ClientAreaAnimation; } catch { return false; }
    }

    public static SolidColorBrush B(string hex) => (SolidColorBrush)new BrushConverter().ConvertFromString(hex)!;

    private static readonly FontFamily UiFont = new("Segoe UI Variable Text, Segoe UI");
    private static readonly FontFamily DisplayFont = new("Segoe UI Variable Display, Segoe UI");
    private static readonly FontFamily MonoFont = new("Cascadia Mono, Consolas, Courier New");

    public static bool SystemPrefersDark()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
            return key?.GetValue("AppsUseLightTheme") is int v && v == 0;
        }
        catch { return false; }
    }

    /// <summary>Applies the light or dark palette to Ui brushes and to the XAML resources.
    /// Call before the main window is created.</summary>
    public static void ApplyTheme(bool dark)
    {
        IsDark = dark;
        if (dark)
        {
            Ink = B("#F5F0E6"); Paper = B("#121212"); CardBg = B("#1B1A18"); Raised = B("#25231F");
            Hair = B("#353228"); Muted = B("#ADA59A"); Orange = B("#FF6A3D"); AccentText = B("#FF8C69");
            Ok = B("#59CC8C"); Warn = B("#F2B047"); Bad = B("#FA786B");
            Glass = B("#D9272522"); GlassStrong = B("#F72E2C28"); GlassStroke = B("#3DFFFFFF");
            AmbientA = B("#2A211C"); AmbientB = B("#1A1B22");
        }
        else
        {
            Ink = B("#121212"); Paper = B("#F4EFE6"); CardBg = B("#FBF8F2"); Raised = B("#FFFFFF");
            Hair = B("#E0D8C8"); Muted = B("#6B655C"); Orange = B("#E8471A"); AccentText = B("#B83A12");
            Ok = B("#1F7A4D"); Warn = B("#9A6400"); Bad = B("#B3261E");
            Glass = B("#D9FBF8F2"); GlassStrong = B("#F7FFFDF8"); GlassStroke = B("#8CFFFFFF");
            AmbientA = B("#F9E4D2"); AmbientB = B("#F1E9DE");
        }
        var res = Application.Current?.Resources;
        if (res == null) return;
        res["Ink"] = Ink; res["Paper"] = Paper; res["CardBg"] = CardBg; res["Raised"] = Raised;
        res["Hair"] = Hair; res["Muted"] = Muted; res["Orange"] = Orange; res["AccentText"] = AccentText;
        res["Ok"] = Ok; res["Warn"] = Warn; res["Bad"] = Bad;
        res["Glass"] = Glass; res["GlassStrong"] = GlassStrong; res["GlassStroke"] = GlassStroke;
        res["AmbientA"] = AmbientA; res["AmbientB"] = AmbientB;
    }

    public static TextBlock T(string text, double size = 14.5, Brush? brush = null, bool bold = false, bool mono = false) => new()
    {
        Text = text,
        FontSize = size,
        Foreground = brush ?? Ink,
        TextWrapping = TextWrapping.Wrap,
        FontFamily = mono ? MonoFont : UiFont,
        FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
        Margin = new Thickness(0, 0, 0, 4),
        LineHeight = size * 1.42,
    };

    public static TextBlock Head(string text, double size = 28) => new()
    {
        Text = text,
        FontSize = size,
        Foreground = Ink,
        FontWeight = FontWeights.Bold,
        FontFamily = DisplayFont,
        TextWrapping = TextWrapping.Wrap,
        Margin = new Thickness(0, 0, 0, 6),
    };

    public static TextBlock Lead(string text) => T(text, 14.5, Muted);

    public static TextBlock Tiny(string text) => T(text, 12.5, Muted);
    public static TextBlock Section(string text) => new()
    {
        Text = text.ToUpperInvariant(),
        FontSize = 11.5,
        Foreground = Muted,
        FontWeight = FontWeights.SemiBold,
        FontFamily = UiFont,
        Margin = new Thickness(0, 8, 0, 7),
    };

    public static Border Card(UIElement child) => new()
    {
        Child = child,
        Background = CardBg,
        BorderBrush = Hair,
        BorderThickness = new Thickness(1),
        CornerRadius = new CornerRadius(16),
        Padding = new Thickness(20),
        Margin = new Thickness(0, 0, 0, 12),
    };

    /// <summary>Shared empty / zero state: title, one sentence, optional action.</summary>
    public static Border Empty(string title, string detail, UIElement? action = null)
    {
        var col = V(T(title, 15.5, Ink, bold: true), T(detail, 13.5, Muted));
        if (action != null) { col.Children.Add(Gap(8)); col.Children.Add(action); }
        col.Margin = new Thickness(4, 10, 4, 10);
        return Card(col);
    }

    public static StackPanel V(params UIElement[] kids)
    {
        var p = new StackPanel();
        foreach (var k in kids) p.Children.Add(k);
        return p;
    }

    public static StackPanel Row(params UIElement[] kids)
    {
        var p = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var k in kids) p.Children.Add(k);
        return p;
    }

    public static WrapPanel Wrap(params UIElement[] kids)
    {
        var p = new WrapPanel();
        foreach (var k in kids) p.Children.Add(k);
        return p;
    }

    public static Border Gap(double h = 10) => new() { Height = h };

    public static Button Btn(string text, bool primary, Action click)
    {
        var b = new Button { Content = text, Style = (Style)Application.Current.FindResource(primary ? "BtnPrimary" : "BtnGhost") };
        b.Click += (_, _) => click();
        return b;
    }

    public static TextBox Input(string text, double width = double.NaN)
    {
        var t = new TextBox { Text = text, Style = (Style)Application.Current.FindResource("Input") };
        if (!double.IsNaN(width)) t.Width = width;
        return t;
    }

    public static CheckBox Check(string text, bool isChecked, Action<bool>? changed = null)
    {
        var c = new CheckBox
        {
            Content = text,
            IsChecked = isChecked,
            Style = (Style)Application.Current.FindResource("Check"),
            Margin = new Thickness(0, 0, 0, 8),
            Foreground = Ink,
        };
        if (changed != null)
        {
            c.Checked += (_, _) => changed(true);
            c.Unchecked += (_, _) => changed(false);
        }
        return c;
    }

    public static ProgressBar Bar(double fraction)
    {
        var p = new ProgressBar
        {
            Minimum = 0, Maximum = 1000, Value = Math.Clamp(fraction * 1000, 0, 1000), Height = 5,
            Foreground = Orange, Background = Hair, BorderThickness = new Thickness(0), Margin = new Thickness(0, 6, 0, 6),
        };
        return p;
    }

    public static Border Pill(string text, Brush color)
    {
        var t = T(text, 11.5, color, bold: true);
        t.Margin = new Thickness(0);
        return new Border
        {
            Child = t,
            Background = new SolidColorBrush(Color.FromArgb(28, ((SolidColorBrush)color).Color.R, ((SolidColorBrush)color).Color.G, ((SolidColorBrush)color).Color.B)),
            CornerRadius = new CornerRadius(999),
            Padding = new Thickness(9, 3, 9, 3),
            VerticalAlignment = VerticalAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Right,
        };
    }

    public static string Bytes(long n) => n >= 1_000_000_000L ? $"{n / 1e9:0.0} GB" : n >= 1_000_000L ? $"{n / 1e6:0.0} MB" : n >= 1000L ? $"{n / 1e3:0} KB" : $"{n} B";

    public static string Ago(long ts)
    {
        if (ts <= 0) return "never";
        var s = (DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() - ts) / 1000;
        return s < 60 ? "just now" : s < 3600 ? $"{s / 60}m ago" : s < 86400 ? $"{s / 3600}h ago" : $"{s / 86400}d ago";
    }
}
