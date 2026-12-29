using System.Text.Json;
using System.Text.Json.Nodes;

namespace Swavo.Core;

/// <summary>The SWAVO events that can raise a notification. See docs/notifications.md.</summary>
public enum NotificationKind
{
    DeviceDiscovered,
    DeviceConnected,
    DeviceDisconnected,
    PairingRequest,
    TransferStarted,
    TransferProgress,
    TransferCompleted,
    TransferFailed,
    ClipboardSynced,
    ConnectionError,
}

public enum NotificationPriority
{
    Low = 0,
    Default = 1,
    High = 2,
}

public sealed record NotificationAction(string Id, string Title);

/// <summary>User preferences for notifications, stored as notifications.json in the state folder.</summary>
public sealed class NotificationPrefs
{
    public bool Devices { get; set; } = true;
    public bool PairingRequests { get; set; } = true;
    public bool Transfers { get; set; } = true;
    public bool TransferProgress { get; set; } = false;
    public bool Clipboard { get; set; } = true;
    public bool Errors { get; set; } = true;
    /// <summary>Show item counts and sizes in notification text. File names are never shown.</summary>
    public bool ShowDetails { get; set; } = true;
    public bool Sound { get; set; } = true;

    public bool Allows(NotificationKind kind) => kind switch
    {
        NotificationKind.DeviceDiscovered => Devices,
        NotificationKind.DeviceConnected => Devices,
        NotificationKind.DeviceDisconnected => Devices,
        NotificationKind.PairingRequest => PairingRequests,
        NotificationKind.TransferStarted => Transfers,
        NotificationKind.TransferProgress => Transfers && TransferProgress,
        NotificationKind.TransferCompleted => Transfers,
        NotificationKind.TransferFailed => Transfers || Errors,
        NotificationKind.ClipboardSynced => Clipboard,
        NotificationKind.ConnectionError => Errors,
        _ => false,
    };

    public JsonObject ToJson() => new()
    {
        ["devices"] = Devices,
        ["pairingRequests"] = PairingRequests,
        ["transfers"] = Transfers,
        ["transferProgress"] = TransferProgress,
        ["clipboard"] = Clipboard,
        ["errors"] = Errors,
        ["showDetails"] = ShowDetails,
        ["sound"] = Sound,
    };

    public static NotificationPrefs From(JsonObject o)
    {
        var p = new NotificationPrefs();
        p.Devices = o.Bool("devices", p.Devices);
        p.PairingRequests = o.Bool("pairingRequests", p.PairingRequests);
        p.Transfers = o.Bool("transfers", p.Transfers);
        p.TransferProgress = o.Bool("transferProgress", p.TransferProgress);
        p.Clipboard = o.Bool("clipboard", p.Clipboard);
        p.Errors = o.Bool("errors", p.Errors);
        p.ShowDetails = o.Bool("showDetails", p.ShowDetails);
        p.Sound = o.Bool("sound", p.Sound);
        return p;
    }

    public static NotificationPrefs Load(string path)
    {
        try
        {
            if (File.Exists(path))
            {
                var o = JsonNode.Parse(File.ReadAllText(path)) as JsonObject;
                if (o != null) return From(o);
            }
        }
        catch { }
        return new NotificationPrefs();
    }

    public void Save(string path)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllText(path, ToJson().ToJsonString(new JsonSerializerOptions { WriteIndented = true }));
        }
        catch { }
    }

    public NotificationPrefs Clone() => From((JsonObject)JsonNode.Parse(ToJson().ToJsonString())!);
}

/// <summary>Facts supplied by the app for one notification. Never put clipboard text or file names here.</summary>
public sealed record NotificationInput
{
    public NotificationKind Kind { get; init; }
    /// <summary>Stable identity of the subject (device id or transfer id) used for dedupe and replacement.</summary>
    public string SubjectId { get; init; } = "";
    public string PeerName { get; init; } = "A device";
    public int ItemCount { get; init; } = 1;
    public long Bytes { get; init; } = 0;
    public double Progress { get; init; } = -1;
    public string ErrorReason { get; init; } = "";
    public string Direction { get; init; } = "in";
    public string TransferKind { get; init; } = "file";
}

/// <summary>A ready-to-show notification, safe to hand to the operating system.</summary>
public sealed class SwavoNotification
{
    public string Key { get; init; } = "";
    public string Group { get; init; } = "";
    public string ThreadId { get; init; } = "";
    public NotificationKind Kind { get; init; }
    public NotificationPriority Priority { get; init; }
    public string Title { get; init; } = "";
    public string Body { get; init; } = "";
    public IReadOnlyList<NotificationAction> Actions { get; init; } = Array.Empty<NotificationAction>();
    public string DeepLink { get; init; } = "devices";
    public long CreatedAt { get; init; }
    public long DedupeMs { get; init; }
    public bool Silent { get; init; }
    public bool IsProgress { get; init; }
    public double Progress { get; init; }
    public string SummaryKey { get; init; } = "";
}

/// <summary>
/// Builds privacy-safe notification text and decides how events group, replace and rate-limit.
/// Shared rules live in docs/notifications.md; the Swift and Kotlin copies follow the same rules.
/// </summary>
public static class NotificationPolicy
{
    public const int DefaultDedupeMs = 30_000;
    public const int ProgressIntervalMs = 3_000;

    public static SwavoNotification? Build(NotificationInput input, NotificationPrefs prefs, long nowMs)
    {
        if (!prefs.Allows(input.Kind)) return null;
        var peer = Clean(input.PeerName);
        switch (input.Kind)
        {
            case NotificationKind.DeviceDiscovered:
                return new SwavoNotification
                {
                    Key = "device-" + subject(input.SubjectId, "nearby"),
                    Group = "devices",
                    ThreadId = "devices",
                    Kind = input.Kind,
                    Priority = NotificationPriority.Low,
                    Title = "Device nearby",
                    Body = $"{peer} is on your Wi-Fi. Open SWAVO to pair.",
                    Actions = new[] { new NotificationAction("open", "Open") },
                    DeepLink = "devices",
                    CreatedAt = nowMs,
                    DedupeMs = 60_000,
                    Silent = true,
                };
            case NotificationKind.DeviceConnected:
                return new SwavoNotification
                {
                    Key = "device-" + subject(input.SubjectId, "connected"),
                    SummaryKey = "devices-summary",
                    Group = "devices",
                    ThreadId = "devices",
                    Kind = input.Kind,
                    Priority = NotificationPriority.Low,
                    Title = $"{peer} connected",
                    Body = "Ready to send files and share clipboard.",
                    Actions = new[] { new NotificationAction("open", "Open") },
                    DeepLink = "devices",
                    CreatedAt = nowMs,
                    DedupeMs = 5_000,
                    Silent = true,
                };
            case NotificationKind.DeviceDisconnected:
                return new SwavoNotification
                {
                    Key = "device-" + subject(input.SubjectId, "disconnected"),
                    SummaryKey = "devices-summary",
                    Group = "devices",
                    ThreadId = "devices",
                    Kind = input.Kind,
                    Priority = NotificationPriority.Low,
                    Title = $"{peer} disconnected",
                    Body = "SWAVO reconnects when the device is back on your Wi-Fi.",
                    Actions = new[] { new NotificationAction("open", "Open") },
                    DeepLink = "devices",
                    CreatedAt = nowMs,
                    DedupeMs = 10_000,
                    Silent = true,
                };
            case NotificationKind.PairingRequest:
                return new SwavoNotification
                {
                    Key = "pair-" + subject(input.SubjectId, "request"),
                    Group = "pairing",
                    ThreadId = "pairing",
                    Kind = input.Kind,
                    Priority = NotificationPriority.High,
                    Title = "Pairing request",
                    Body = $"{peer} wants to pair. Show your code or open SWAVO to answer.",
                    Actions = new[] { new NotificationAction("open", "Show code") },
                    DeepLink = "pairing",
                    CreatedAt = nowMs,
                    DedupeMs = 15_000,
                };
            case NotificationKind.TransferStarted:
                if (input.Direction == "in")
                {
                    var what = prefs.ShowDetails ? Describe(input) : "Files";
                    return new SwavoNotification
                    {
                        Key = "transfer-" + subject(input.SubjectId, "x") + "-offer",
                        Group = "transfers",
                        ThreadId = "transfers",
                        Kind = input.Kind,
                        Priority = NotificationPriority.High,
                        Title = "Incoming files",
                        Body = $"{peer} wants to send {what}.",
                        Actions = new[] { new NotificationAction("accept", "Take it"), new NotificationAction("decline", "No thanks") },
                        DeepLink = "transfers",
                        CreatedAt = nowMs,
                        DedupeMs = 5_000,
                    };
                }
                return new SwavoNotification
                {
                    Key = "transfer-" + subject(input.SubjectId, "x") + "-start",
                    Group = "transfers",
                    ThreadId = "transfers",
                    Kind = input.Kind,
                    Priority = NotificationPriority.Low,
                    Title = $"Sending to {peer}",
                    Body = prefs.ShowDetails ? $"Sending {Describe(input)}." : "Transfer started.",
                    Actions = new[] { new NotificationAction("open", "Open") },
                    DeepLink = "transfers",
                    CreatedAt = nowMs,
                    DedupeMs = 2_000,
                    Silent = true,
                };
            case NotificationKind.TransferProgress:
                var pct = (int)Math.Round(Math.Clamp(input.Progress, 0, 1) * 100);
                return new SwavoNotification
                {
                    Key = "transfer-" + subject(input.SubjectId, "x") + "-progress",
                    Group = "transfers",
                    ThreadId = "transfers",
                    Kind = input.Kind,
                    Priority = NotificationPriority.Low,
                    Title = input.Direction == "out" ? $"Sending to {peer}" : $"Receiving from {peer}",
                    Body = prefs.ShowDetails ? $"{pct}% · {Describe(input)}" : $"{pct}%",
                    Actions = new[] { new NotificationAction("open", "Open") },
                    DeepLink = "transfers",
                    CreatedAt = nowMs,
                    DedupeMs = ProgressIntervalMs,
                    Silent = true,
                    IsProgress = true,
                    Progress = Math.Clamp(input.Progress, 0, 1),
                };
            case NotificationKind.TransferCompleted:
                var done = prefs.ShowDetails ? Describe(input) : "Items";
                var where = input.TransferKind == "screenshot"
                    ? "Saved to your screenshots folder."
                    : input.TransferKind == "move" ? "Arrived in SWAVO MOVE."
                    : input.TransferKind == "gallery" ? "Arrived in Gallery." : "Saved to your received folder.";
                return new SwavoNotification
                {
                    Key = "transfer-" + subject(input.SubjectId, "x") + "-done",
                    Group = "transfers",
                    ThreadId = "transfers",
                    Kind = input.Kind,
                    Priority = NotificationPriority.Default,
                    Title = input.Direction == "out" ? $"Sent to {peer}" : "Transfer complete",
                    Body = input.Direction == "out" ? $"{done} arrived with {peer}." : $"{done} from {peer}. {where}",
                    Actions = new[] { new NotificationAction("open", input.Direction == "out" ? "Open" : "Show files") },
                    DeepLink = "transfers",
                    CreatedAt = nowMs,
                    DedupeMs = 1_500,
                };
            case NotificationKind.TransferFailed:
                var reason = string.IsNullOrWhiteSpace(input.ErrorReason) ? "The transfer did not finish." : Clean(input.ErrorReason);
                return new SwavoNotification
                {
                    Key = "transfer-" + subject(input.SubjectId, "x") + "-failed",
                    Group = "transfers",
                    ThreadId = "transfers",
                    Kind = input.Kind,
                    Priority = NotificationPriority.High,
                    Title = "Transfer failed",
                    Body = input.Direction == "out" ? $"To {peer}: {reason} Open SWAVO to retry." : $"From {peer}: {reason} Open SWAVO to retry.",
                    Actions = new[] { new NotificationAction("retry", "Open") },
                    DeepLink = "transfers",
                    CreatedAt = nowMs,
                    DedupeMs = 3_000,
                };
            case NotificationKind.ClipboardSynced:
                return new SwavoNotification
                {
                    Key = "clip-" + subject(input.SubjectId, "clip"),
                    Group = "clipboard",
                    ThreadId = "clipboard",
                    Kind = input.Kind,
                    Priority = NotificationPriority.Low,
                    // Clipboard text is never placed in a system notification. See docs/notifications.md.
                    Title = "Clipboard synced",
                    Body = $"Text from {peer} is on your clipboard.",
                    Actions = new[] { new NotificationAction("open", "Open") },
                    DeepLink = "clipboard",
                    CreatedAt = nowMs,
                    DedupeMs = 2_000,
                    Silent = true,
                };
            case NotificationKind.ConnectionError:
                return new SwavoNotification
                {
                    Key = "error-" + subject(input.SubjectId, "conn"),
                    Group = "errors",
                    ThreadId = "errors",
                    Kind = input.Kind,
                    Priority = NotificationPriority.High,
                    Title = "Connection problem",
                    Body = $"{peer} could not connect. Check that both devices are on the same Wi-Fi network.",
                    Actions = new[] { new NotificationAction("open", "Open") },
                    DeepLink = "devices",
                    CreatedAt = nowMs,
                    DedupeMs = 30_000,
                };
            default:
                return null;
        }
    }

    private static string subject(string id, string fallback)
    {
        var s = (id ?? "").Trim();
        if (s.Length == 0) return fallback;
        var chars = s.Select(c => char.IsLetterOrDigit(c) || c == '-' || c == '_' ? c : '_').ToArray();
        return new string(chars);
    }

    private static string Clean(string? text)
    {
        var s = (text ?? "").Replace("\r", " ").Replace("\n", " ").Trim();
        if (s.Length > 60) s = s[..60];
        return s.Length == 0 ? "A device" : s;
    }

    private static string Describe(NotificationInput input)
    {
        var items = input.ItemCount == 1 ? "1 item" : $"{input.ItemCount} items";
        return input.Bytes > 0 ? $"{items} · {FmtBytes(input.Bytes)}" : items;
    }

    public static string FmtBytes(long n)
    {
        if (n >= 1_000_000_000L) return $"{n / 1e9:0.0} GB";
        if (n >= 1_000_000L) return $"{n / 1e6:0.0} MB";
        if (n >= 1_000L) return $"{n / 1e3:0} KB";
        return $"{n} B";
    }
}

/// <summary>Where a platform hands its notifications to the operating system (or an in-app test double).</summary>
public interface INotificationSink
{
    void Show(SwavoNotification notification);
    void Close(string key);
    void UpdatePrefs(NotificationPrefs prefs) { }
}

/// <summary>
/// Platform-neutral notification hub: applies preferences, duplicate suppression, replacement of
/// progress notifications and keeps a short history for the notification centre UI.
/// </summary>
public sealed class NotificationCenter
{
    private readonly INotificationSink _sink;
    private readonly Func<long> _clock;
    private readonly object _lock = new();
    private readonly Dictionary<string, long> _lastByDedupe = new();
    private readonly Dictionary<string, SwavoNotification> _live = new();
    private readonly List<SwavoNotification> _history = new();

    public NotificationPrefs Prefs { get; private set; }

    public event Action<SwavoNotification>? Delivered;
    public event Action<string>? Dismissed;

    public NotificationCenter(INotificationSink sink, NotificationPrefs prefs, Func<long>? clock = null)
    {
        _sink = sink;
        Prefs = prefs.Clone();
        _clock = clock ?? (() => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
    }

    public IReadOnlyList<SwavoNotification> History
    {
        get { lock (_lock) return _history.ToList(); }
    }

    public void UpdatePrefs(Action<NotificationPrefs> change)
    {
        lock (_lock)
        {
            change(Prefs);
            Prefs = Prefs.Clone();
            _sink.UpdatePrefs(Prefs);
        }
    }

    /// <summary>Raises one event. Returns the delivered notification, or null when filtered or suppressed.</summary>
    public SwavoNotification? Raise(NotificationInput input)
    {
        SwavoNotification? n;
        lock (_lock)
        {
            var now = _clock();
            n = NotificationPolicy.Build(input, Prefs, now);
            if (n == null) return null;

            var dedupeKey = n.Group + "|" + n.Kind + "|" + (input.SubjectId ?? "");
            if (_lastByDedupe.TryGetValue(dedupeKey, out var last) && now - last < Math.Max(n.DedupeMs, NotificationPolicy.ProgressIntervalMs))
                return null;

            // A finished or failed transfer replaces its own progress/offer notification.
            if (n.Kind is NotificationKind.TransferCompleted or NotificationKind.TransferFailed or NotificationKind.TransferProgress or NotificationKind.TransferStarted)
            {
                foreach (var oldKey in _live.Keys.ToList())
                {
                    if (!oldKey.StartsWith("transfer-", StringComparison.Ordinal)) continue;
                    var old = _live[oldKey];
                    if (old.Group == "transfers" && old.Key.Contains(Token(input.SubjectId), StringComparison.Ordinal) && oldKey != n.Key)
                    {
                        _live.Remove(oldKey);
                        _sink.Close(oldKey);
                    }
                }
            }

            _lastByDedupe[dedupeKey] = now;
            _live[n.Key] = n;
            _history.Insert(0, n);
            if (_history.Count > 50) _history.RemoveRange(50, _history.Count - 50);
            _sink.Show(n);
        }
        Delivered?.Invoke(n);
        return n;
    }

    public void Dismiss(string key)
    {
        lock (_lock)
        {
            if (!_live.Remove(key)) return;
            _sink.Close(key);
        }
        Dismissed?.Invoke(key);
    }

    public void DismissAll()
    {
        List<string> keys;
        lock (_lock)
        {
            keys = _live.Keys.ToList();
            _live.Clear();
        }
        foreach (var k in keys)
        {
            _sink.Close(k);
            Dismissed?.Invoke(k);
        }
    }

    /// <summary>Shows a short confirmation that never contains private content.</summary>
    public SwavoNotification ShowTest()
    {
        var n = new SwavoNotification
        {
            Key = "test-" + _clock(),
            Group = "test",
            ThreadId = "test",
            Kind = NotificationKind.DeviceConnected,
            Priority = NotificationPriority.Default,
            Title = "Notifications are on",
            Body = "SWAVO will tell you when a device connects or a transfer lands.",
            Actions = new[] { new NotificationAction("open", "Open") },
            DeepLink = "settings",
            CreatedAt = _clock(),
            DedupeMs = 0,
            Silent = !Prefs.Sound,
        };
        lock (_lock)
        {
            _live[n.Key] = n;
            _sink.Show(n);
        }
        Delivered?.Invoke(n);
        return n;
    }

    private static string Token(string? id)
    {
        var s = (id ?? "").Trim();
        if (s.Length == 0) return "";
        return new string(s.Select(c => char.IsLetterOrDigit(c) || c == '-' || c == '_' ? c : '_').ToArray());
    }
}

/// <summary>A manual pairing link. Carries the host, port, session and one-time code out of band
/// (for example by copy-paste or a QR code) when UDP discovery cannot cross a container boundary.</summary>
public sealed record PairingLink(string Host, int Port, string SessionId, string Code)
{
    public const string Scheme = "swavo";

    public string ToUri()
    {
        var host = Host.Contains(':') && !Host.StartsWith('[') ? $"[{Host}]" : Host;
        return $"{Scheme}://pair?h={Uri.EscapeDataString(host)}&p={Port}&s={Uri.EscapeDataString(SessionId)}&c={Code}";
    }

    /// <summary>Parses swavo://pair?... links. Returns null when any field is missing or invalid.</summary>
    public static PairingLink? Parse(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        var raw = text.Trim();
        Uri? uri;
        if (!Uri.TryCreate(raw, UriKind.Absolute, out uri)) return null;
        if (!string.Equals(uri.Scheme, Scheme, StringComparison.OrdinalIgnoreCase)) return null;
        if (!string.Equals(uri.Host, "pair", StringComparison.OrdinalIgnoreCase)) return null;
        var query = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var part in uri.Query.TrimStart('?').Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var i = part.IndexOf('=');
            if (i <= 0) continue;
            query[Uri.UnescapeDataString(part[..i])] = Uri.UnescapeDataString(part[(i + 1)..]);
        }
        return Create(query.GetValueOrDefault("h", ""), query.GetValueOrDefault("p", ""), query.GetValueOrDefault("s", ""), query.GetValueOrDefault("c", ""));
    }

    public static PairingLink? Create(string host, string port, string sessionId, string code)
    {
        var h = (host ?? "").Trim().Trim('[', ']');
        if (h.Length == 0 || h.Length > 255 || h.Any(char.IsWhiteSpace)) return null;
        if (!int.TryParse((port ?? "").Trim(), out var p) || p < 1 || p > 65535) return null;
        var s = (sessionId ?? "").Trim();
        if (s.Length < 8 || s.Length > 128 || s.Any(char.IsWhiteSpace)) return null;
        var c = new string((code ?? "").Where(char.IsDigit).ToArray());
        if (c.Length != 6) return null;
        return new PairingLink(h, p, s, c);
    }
}
