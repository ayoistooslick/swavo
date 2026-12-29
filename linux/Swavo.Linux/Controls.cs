using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Controls.Shapes;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Immutable;
using Avalonia.Styling;

namespace Swavo.Linux;

/// <summary>Small builders for the SWAVO Linux UI. Keeps spacing, type and material rules consistent.</summary>
public static class Ui
{
    public static TextBlock Text(string text, double size = 14, IBrush? color = null, FontWeight? weight = null, bool mono = false, bool wrap = true)
    {
        return new TextBlock
        {
            Text = text,
            FontSize = size,
            Foreground = color ?? Theme.Ink,
            FontWeight = weight ?? FontWeight.Normal,
            FontFamily = mono ? Theme.MonoFont : Theme.UiFont,
            TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap,
            LineHeight = size * 1.38,
            VerticalAlignment = VerticalAlignment.Center,
        };
    }

    public static TextBlock Title(string text, double size = 28) => new()
    {
        Text = text, FontSize = size, FontWeight = FontWeight.Bold, Foreground = Theme.Ink,
        FontFamily = Theme.UiFont, LetterSpacing = -0.4, TextWrapping = TextWrapping.Wrap,
    };

    public static TextBlock SectionLabel(string text) => new()
    {
        Text = text.ToUpperInvariant(), FontSize = 11, FontWeight = FontWeight.SemiBold, Foreground = Theme.Muted,
        LetterSpacing = 0.9, FontFamily = Theme.UiFont,
    };

    public static StackPanel V(double gap, params Control[] kids)
    {
        var p = new StackPanel { Orientation = Orientation.Vertical, Spacing = gap };
        foreach (var k in kids) p.Children.Add(k);
        return p;
    }

    public static StackPanel H(double gap, params Control[] kids)
    {
        var p = new StackPanel { Orientation = Orientation.Horizontal, Spacing = gap, VerticalAlignment = VerticalAlignment.Center };
        foreach (var k in kids) p.Children.Add(k);
        return p;
    }

    public static Border Glass(Control child, double radius = Theme.Radius, double pad = 0, bool strong = false, BoxShadows? shadow = null)
    {
        return new Border
        {
            Child = child,
            CornerRadius = new CornerRadius(radius),
            Padding = new Thickness(pad),
            Background = strong ? Theme.GlassStrong : Theme.Glass,
            BorderBrush = Theme.GlassStroke,
            BorderThickness = new Thickness(1),
            BoxShadow = shadow ?? Theme.GlassBox,
        };
    }

    public static Border Card(Control child, double pad = 18, IBrush? bg = null)
    {
        return new Border
        {
            Child = child,
            CornerRadius = new CornerRadius(Theme.RadiusCard),
            Padding = new Thickness(pad),
            Background = bg ?? Theme.Surface,
            BorderBrush = Theme.Hair,
            BorderThickness = new Thickness(1),
            BoxShadow = Theme.SoftBox,
        };
    }

    public static Border Pill(string text, IBrush color, IBrush? bg = null)
    {
        return new Border
        {
            Child = new TextBlock { Text = text, FontSize = 11.5, FontWeight = FontWeight.SemiBold, Foreground = color, FontFamily = Theme.UiFont },
            Background = bg ?? Theme.Raised,
            BorderBrush = Theme.Hair,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(999),
            Padding = new Thickness(9, 3, 9, 4),
            VerticalAlignment = VerticalAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Left,
        };
    }

    public static Button Btn(string text, bool primary, Action click, string? icon = null)
    {
        var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 7, VerticalAlignment = VerticalAlignment.Center };
        if (icon != null) content.Children.Add(Icons.Make(icon, 16, primary ? Theme.Bg : Theme.Ink, 1.8));
        content.Children.Add(new TextBlock { Text = text, FontSize = 13.5, FontWeight = FontWeight.SemiBold, FontFamily = Theme.UiFont });
        var b = new Button
        {
            Content = content,
            Background = primary ? Theme.Ink : Theme.Raised,
            Foreground = primary ? Theme.Bg : Theme.Ink,
            BorderBrush = primary ? Brushes.Transparent : Theme.Hair,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(Theme.RadiusSmall),
            Padding = new Thickness(14, 8, 15, 8),
            Cursor = new Avalonia.Input.Cursor(Avalonia.Input.StandardCursorType.Hand),
        };
        b.Click += (_, _) => click();
        return b;
    }

    public static Button LinkBtn(string text, Action click, IBrush? color = null)
    {
        var b = new Button
        {
            Content = new TextBlock { Text = text, FontSize = 12.5, FontWeight = FontWeight.SemiBold, FontFamily = Theme.UiFont, Foreground = color ?? Theme.AccentText },
            Background = Brushes.Transparent, BorderThickness = new Thickness(0), Padding = new Thickness(6, 4),
            Cursor = new Avalonia.Input.Cursor(Avalonia.Input.StandardCursorType.Hand),
        };
        b.Click += (_, _) => click();
        return b;
    }

    public static TextBox Input(string value, string? placeholder = null, bool mono = false, bool password = false)
    {
        return new TextBox
        {
            Text = value,
            Watermark = placeholder,
            FontFamily = mono ? Theme.MonoFont : Theme.UiFont,
            FontSize = 14,
            Background = Theme.Raised,
            Foreground = Theme.Ink,
            BorderBrush = Theme.Hair,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(Theme.RadiusSmall),
            Padding = new Thickness(11, 8, 11, 8),
            PasswordChar = password ? '•' : '\0',
            MinHeight = 38,
        };
    }

    public static CheckBox Check(string text, bool value, Action<bool>? changed = null)
    {
        var c = new CheckBox { Content = text, IsChecked = value, Foreground = Theme.Ink, FontFamily = Theme.UiFont, FontSize = 13.5 };
        if (changed != null) c.IsCheckedChanged += (_, _) => changed(c.IsChecked == true);
        return c;
    }

    public static ProgressBar Bar(double fraction, double height = 5)
    {
        var p = new ProgressBar
        {
            Minimum = 0, Maximum = 1, Value = Math.Clamp(fraction, 0, 1), Height = height,
            Foreground = Theme.Orange, Background = Theme.Hair, CornerRadius = new CornerRadius(999),
            MinHeight = height,
        };
        return p;
    }

    public static Border IconTile(string icon, IBrush? color = null, double size = 38)
    {
        return new Border
        {
            Width = size, Height = size,
            CornerRadius = new CornerRadius(size * 0.3),
            Background = Theme.AccentSoft,
            Child = Icons.Make(icon, size * 0.5, color ?? Theme.AccentText, 1.8),
            VerticalAlignment = VerticalAlignment.Center,
        };
    }

    public static Control EmptyState(string icon, string title, string detail, Control? action = null)
    {
        var stack = V(10,
            new Border { Width = 52, Height = 52, CornerRadius = new CornerRadius(26), Background = Theme.Raised, BorderBrush = Theme.Hair, BorderThickness = new Thickness(1), Child = Icons.Make(icon, 24, Theme.Muted, 1.6), HorizontalAlignment = HorizontalAlignment.Center },
            Text(title, 16, Theme.Ink, FontWeight.SemiBold, wrap: true),
            new TextBlock { Text = detail, FontSize = 13.5, Foreground = Theme.Muted, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center, MaxWidth = 430, FontFamily = Theme.UiFont, LineHeight = 19 });
        if (action != null) { action.HorizontalAlignment = HorizontalAlignment.Center; stack.Children.Add(action); }
        return Card(stack, 26);
    }

    public static string Bytes(long n) => n >= 1_000_000_000L ? $"{n / 1e9:0.0} GB" : n >= 1_000_000L ? $"{n / 1e6:0.0} MB" : n >= 1000L ? $"{n / 1e3:0} KB" : $"{n} B";

    public static string Ago(long ts)
    {
        if (ts <= 0) return "never";
        var s = (DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() - ts) / 1000;
        return s < 60 ? "just now" : s < 3600 ? $"{s / 60}m ago" : s < 86400 ? $"{s / 3600}h ago" : $"{s / 86400}d ago";
    }

    public static string PlatformName(string platform) => platform switch
    {
        "android" => "Android",
        "windows" => "Windows",
        "macos" => "Mac",
        "ios" => "iPhone",
        "ipados" => "iPad",
        "linux" => "Linux",
        _ => platform,
    };

    public static string PlatformIcon(string platform) => platform switch
    {
        "android" or "ios" or "ipados" => "M8 3h8v18H8z M10.5 18h3",
        _ => "M3 5h18v11H3z M8 20h8 M12 16v4",
    };
}

/// <summary>Application-level styles: primary buttons, inputs, switches and focus rings.</summary>
public static class AppStyles
{
    public static Styles Build()
    {
        var styles = new Styles();
        styles.Add(new Style(x => x.OfType<ToggleSwitch>())
        {
            Setters =
            {
                new Setter(TemplatedControl.ForegroundProperty, Theme.Ink),
                new Setter(TemplatedControl.FontFamilyProperty, Theme.UiFont),
                new Setter(TemplatedControl.FontSizeProperty, 13.5),
            },
        });
        styles.Add(new Style(x => x.OfType<CheckBox>())
        {
            Setters =
            {
                new Setter(TemplatedControl.ForegroundProperty, Theme.Ink),
                new Setter(TemplatedControl.FontFamilyProperty, Theme.UiFont),
            },
        });
        styles.Add(new Style(x => x.OfType<ComboBox>())
        {
            Setters =
            {
                new Setter(TemplatedControl.BackgroundProperty, Theme.Raised),
                new Setter(TemplatedControl.ForegroundProperty, Theme.Ink),
                new Setter(TemplatedControl.BorderBrushProperty, Theme.Hair),
                new Setter(TemplatedControl.CornerRadiusProperty, new CornerRadius(10)),
                new Setter(TemplatedControl.FontFamilyProperty, Theme.UiFont),
                new Setter(TemplatedControl.PaddingProperty, new Thickness(11, 7, 11, 7)),
            },
        });
        styles.Add(new Style(x => x.OfType<Button>())
        {
            Setters =
            {
                new Setter(TemplatedControl.FontFamilyProperty, Theme.UiFont),
            },
        });
        return styles;
    }
}
