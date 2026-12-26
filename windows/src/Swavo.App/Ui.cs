using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace Swavo.App;

/// <summary>Small builders for the SWAVO look: paper, ink, one orange accent, rounded cards.</summary>
public static class Ui
{
    public static readonly SolidColorBrush Ink = B("#121212");
    public static readonly SolidColorBrush Paper = B("#F4EFE6");
    public static readonly SolidColorBrush CardBg = B("#FBF8F2");
    public static readonly SolidColorBrush Hair = B("#E0D8C8");
    public static readonly SolidColorBrush Muted = B("#6B655C");
    public static readonly SolidColorBrush Orange = B("#FF4D1C");

    public static SolidColorBrush B(string hex) => (SolidColorBrush)new BrushConverter().ConvertFromString(hex)!;

    public static TextBlock T(string text, double size = 15, Brush? brush = null, bool bold = false, bool mono = false) => new()
    {
        Text = text,
        FontSize = size,
        Foreground = brush ?? Ink,
        TextWrapping = TextWrapping.Wrap,
        FontFamily = new FontFamily(mono ? "Consolas" : "Segoe UI"),
        FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
        Margin = new Thickness(0, 0, 0, 4),
        LineHeight = size * 1.35,
    };

    public static TextBlock Head(string text, double size = 26) => new()
    {
        Text = text,
        FontSize = size,
        Foreground = Ink,
        FontWeight = FontWeights.Black,
        FontFamily = new FontFamily("Segoe UI"),
        TextWrapping = TextWrapping.Wrap,
        Margin = new Thickness(0, 0, 0, 8),
    };

    public static TextBlock Tiny(string text) => T(text, 12.5, Muted);
    public static TextBlock Section(string text) => T(text, 12.5, Muted, bold: true);

    public static Border Card(UIElement child) => new()
    {
        Child = child,
        Background = CardBg,
        BorderBrush = Hair,
        BorderThickness = new Thickness(1),
        CornerRadius = new CornerRadius(18),
        Padding = new Thickness(16),
        Margin = new Thickness(0, 0, 0, 12),
    };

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
            Margin = new Thickness(0, 0, 0, 6),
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
        var p = new ProgressBar { Minimum = 0, Maximum = 1000, Value = Math.Clamp(fraction * 1000, 0, 1000), Height = 6, Foreground = Orange, Background = Hair, BorderThickness = new Thickness(0), Margin = new Thickness(0, 6, 0, 6) };
        return p;
    }

    public static string Bytes(long n) => n >= 1_000_000_000L ? $"{n / 1e9:0.0} GB" : n >= 1_000_000L ? $"{n / 1e6:0.0} MB" : n >= 1000L ? $"{n / 1e3:0} KB" : $"{n} B";

    public static string Ago(long ts)
    {
        if (ts <= 0) return "never";
        var s = (DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() - ts) / 1000;
        return s < 60 ? "just now" : s < 3600 ? $"{s / 60}m ago" : s < 86400 ? $"{s / 3600}h ago" : $"{s / 86400}d ago";
    }
}
