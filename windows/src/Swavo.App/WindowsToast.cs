using System.Security.Cryptography;
using System.Text;
using Microsoft.Toolkit.Uwp.Notifications;
using Swavo.Core;

namespace Swavo.App;

/// <summary>Delivers SWAVO notifications through the native Windows notification platform
/// (Microsoft.Toolkit.Uwp.Notifications: toast banners in the corner and in Action Center, with
/// buttons, grouping, replacement and sound). SWAVO only supplies title, body, buttons and launch
/// arguments; Windows draws the notification. Clicking a toast or a button comes back through
/// ToastNotificationManagerCompat.OnActivated, also when SWAVO was not running.</summary>
public sealed class WindowsToastSink : INotificationSink
{
    /// <summary>action ("open", "accept", "decline", "retry", "open"), value (deep link or notification key).</summary>
    public event Action<string, string>? Activated;
    /// <summary>Raised when the Windows notification platform rejects a toast; the app then uses the tray balloon.</summary>
    public event Action<string, string>? Fallback;

    private readonly object _lock = new();
    private readonly Dictionary<string, (string Tag, string Group)> _live = new();
    private NotificationPrefs _prefs = new();

    public void UpdatePrefs(NotificationPrefs prefs) { lock (_lock) _prefs = prefs.Clone(); }

    private static string Short(string s, int len)
    {
        var hash = SHA256.HashData(Encoding.UTF8.GetBytes(s));
        var sb = new StringBuilder(len);
        for (var i = 0; sb.Length < len && i < hash.Length; i++) sb.Append(hash[i].ToString("x2"));
        return sb.ToString(0, len);
    }

    public void Show(SwavoNotification n)
    {
        var tag = Short(n.Key, 16);
        var group = Short("g:" + n.Group + "|" + n.ThreadId, 16);
        bool silent;
        lock (_lock) silent = n.Silent || !_prefs.Sound;
        try
        {
            var b = new ToastContentBuilder()
                .AddArgument("action", "open")
                .AddArgument("link", n.DeepLink)
                .AddText(n.Title)
                .AddText(n.Body);
            if (!(n.Actions.Count == 1 && n.Actions[0].Id == "open"))
            {
                foreach (var a in n.Actions.Where(a => a.Id != "open").Take(3))
                    b.AddButton(new ToastButton().SetContent(a.Title).AddArgument("action", a.Id).AddArgument("key", n.Key));
            }
            if (silent) b.AddAudio(new ToastAudio { Silent = true });
            b.Show(t =>
            {
                t.Tag = tag;
                t.Group = group;
                t.ExpirationTime = DateTimeOffset.Now.AddMinutes(15);
            });
            lock (_lock) _live[n.Key] = (tag, group);
        }
        catch
        {
            // The Windows platform refused the toast (for example notifications are off in Settings).
            // The tray balloon is a native fallback that does not depend on the toast platform.
            Fallback?.Invoke(n.Title, n.Body);
        }
    }

    public void Close(string key)
    {
        (string Tag, string Group) t;
        lock (_lock) { if (!_live.Remove(key, out t)) return; }
        try { ToastNotificationManagerCompat.History.Remove(t.Tag, t.Group); } catch { }
    }

    public void DismissAll()
    {
        try { ToastNotificationManagerCompat.History.Clear(); } catch { }
        lock (_lock) _live.Clear();
    }

    /// <summary>Starts listening for clicks on SWAVO toasts and buttons.</summary>
    public void HookActivations()
    {
        ToastNotificationManagerCompat.OnActivated += e =>
        {
            try
            {
                var args = ToastArguments.Parse(e.Argument);
                var action = args.TryGetValue("action", out var a) && !string.IsNullOrEmpty(a) ? a : "open";
                var value = action == "open"
                    ? (args.TryGetValue("link", out var l) && !string.IsNullOrEmpty(l) ? l : "devices")
                    : (args.TryGetValue("key", out var k) ? k : "");
                Activated?.Invoke(action, value);
            }
            catch { }
        };
    }
}
