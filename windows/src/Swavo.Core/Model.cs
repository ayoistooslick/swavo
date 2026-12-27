using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Swavo.Core;

public static class Protocol
{
    public const int Version = 1;
    public const int DiscoveryPort = 47821;
    public const int ListenPort = 47822;
    public const int ChunkSize = 128 * 1024;
    public const int MaxFrame = 16 * 1024 * 1024;
    public const string DiscoveryMagic = "swavo-discovery";
    public const string VersionName = "1.1.0";
}

public static class Msg
{
    public const int Hello = 0x01;
    public const int AuthChallenge = 0x02;
    public const int AuthProof = 0x03;
    public const int AuthOk = 0x04;
    public const int AuthFail = 0x05;
    public const int Ping = 0x06;
    public const int Pong = 0x07;

    public const int Offer = 0x10;
    public const int Accept = 0x11;
    public const int Reject = 0x12;
    public const int Chunk = 0x13;
    public const int ItemDone = 0x14;
    public const int ItemResult = 0x15;
    public const int TransferDone = 0x16;
    public const int Cancel = 0x17;

    public const int GalleryList = 0x1A;
    public const int GalleryPage = 0x1B;
    public const int ThumbReq = 0x1C;
    public const int Thumb = 0x1D;
    public const int ThumbFail = 0x1E;

    public const int ClipPush = 0x20;
    public const int ClipAck = 0x21;
    public const int ScreenNotify = 0x24;

    public const int MoveCatsReq = 0x40;
    public const int MoveCats = 0x41;
    public const int MoveItemsReq = 0x42;
    public const int MoveItems = 0x43;
    public const int PullReq = 0x44;
    public const int PullFail = 0x45;
    public const int PullOk = 0x46;

    public const int AccountsReq = 0x60;
    public const int Accounts = 0x61;
}

public static class JsonExt
{
    public static string Str(this JsonObject o, string key, string def = "")
    {
        if (!o.TryGetPropertyValue(key, out var n) || n is null) return def;
        if (n is JsonValue v)
        {
            if (v.TryGetValue<string>(out var s)) return s;
            return n.ToJsonString().Trim('"');
        }
        return def;
    }

    public static long Lng(this JsonObject o, string key, long def = 0)
    {
        if (!o.TryGetPropertyValue(key, out var n) || n is null) return def;
        if (n is JsonValue v)
        {
            if (v.TryGetValue<long>(out var l)) return l;
            if (v.TryGetValue<double>(out var d)) return (long)d;
            if (v.TryGetValue<int>(out var i)) return i;
            if (v.TryGetValue<string>(out var s) && long.TryParse(s, out var p)) return p;
        }
        return def;
    }

    public static int Int(this JsonObject o, string key, int def = 0) => (int)o.Lng(key, def);

    public static bool Bool(this JsonObject o, string key, bool def = false)
    {
        if (!o.TryGetPropertyValue(key, out var n) || n is null) return def;
        if (n is JsonValue v)
        {
            if (v.TryGetValue<bool>(out var b)) return b;
            if (v.TryGetValue<string>(out var s) && bool.TryParse(s, out var p)) return p;
            if (v.TryGetValue<long>(out var l)) return l != 0;
        }
        return def;
    }

    public static JsonObject? Obj(this JsonObject o, string key)
    {
        if (!o.TryGetPropertyValue(key, out var n) || n is null) return null;
        return n as JsonObject;
    }

    public static JsonArray Arr(this JsonObject o, string key)
    {
        if (!o.TryGetPropertyValue(key, out var n) || n is null) return new JsonArray();
        return n as JsonArray ?? new JsonArray();
    }

    public static IEnumerable<JsonObject> Objects(this JsonArray a)
    {
        foreach (var n in a) if (n is JsonObject o) yield return o;
    }

    /// <summary>Sets a property and returns the same object, so calls can be chained.</summary>
    public static JsonObject With(this JsonObject o, string key, JsonNode? value) { o[key] = value; return o; }

    public static JsonArray ToJsonArray<T>(this IEnumerable<T> items, Func<T, JsonNode?> map)
    {
        var arr = new JsonArray();
        foreach (var it in items) arr.Add(map(it));
        return arr;
    }
}

public sealed record DeviceInfo(string DeviceId, string Name, string Platform)
{
    public JsonObject ToJson() => new() { ["deviceId"] = DeviceId, ["name"] = Name, ["platform"] = Platform };
    public static DeviceInfo From(JsonObject o) => new(o.Str("deviceId"), o.Str("name"), o.Str("platform"));
}

public sealed class PeerRecord
{
    public string DeviceId { get; set; }
    public string Name { get; set; }
    public string Platform { get; set; }
    public string Fingerprint { get; set; }
    public string LinkKey { get; set; }
    public long PairedAt { get; set; }
    public string? LastAddress { get; set; }
    public int LastPort { get; set; } = Protocol.ListenPort;
    public long LastSeen { get; set; }

    public PeerRecord(string deviceId, string name, string platform, string fingerprint, string linkKey, long pairedAt, string? lastAddress = null, int lastPort = Protocol.ListenPort, long lastSeen = 0)
    {
        DeviceId = deviceId; Name = name; Platform = platform; Fingerprint = fingerprint; LinkKey = linkKey;
        PairedAt = pairedAt; LastAddress = lastAddress; LastPort = lastPort; LastSeen = lastSeen;
    }

    public JsonObject ToJson() => new()
    {
        ["deviceId"] = DeviceId, ["name"] = Name, ["platform"] = Platform, ["fingerprint"] = Fingerprint,
        ["linkKey"] = LinkKey, ["pairedAt"] = PairedAt, ["lastAddress"] = LastAddress ?? "", ["lastPort"] = LastPort, ["lastSeen"] = LastSeen,
    };

    public static PeerRecord From(JsonObject o) => new(
        o.Str("deviceId"), o.Str("name"), o.Str("platform"), o.Str("fingerprint"), o.Str("linkKey"), o.Lng("pairedAt"),
        o.Str("lastAddress").Length == 0 ? null : o.Str("lastAddress"), o.Int("lastPort", Protocol.ListenPort), o.Lng("lastSeen"));

    public DeviceInfo DeviceInfo() => new(DeviceId, Name, Platform);
}

public sealed record NearbyDevice(DeviceInfo Device, string Address, int Port, string? PairingSession, bool Paired, long SeenAt);

public sealed class PairingSession
{
    public string SessionId { get; }
    public string Code { get; }
    public long CreatedAt { get; }
    public long ExpiresAt { get; }
    public PairingSession(string sessionId, string code, long createdAt, long expiresAt) { SessionId = sessionId; Code = code; CreatedAt = createdAt; ExpiresAt = expiresAt; }
    public bool Expired(long now) => now > ExpiresAt;
}

public sealed class Settings
{
    public string DeviceName { get; set; } = "SWAVO device";
    public string DestDir { get; set; } = "";
    public bool ClipboardEnabled { get; set; }
    public bool ClipboardHistoryEnabled { get; set; } = true;
    public bool AutoAcceptFiles { get; set; }
    public bool ScreenshotAutoAccept { get; set; }
    public string ScreenshotDir { get; set; } = "";
    public int DiscoveryPort { get; set; } = Protocol.DiscoveryPort;
    public int ListenPort { get; set; } = Protocol.ListenPort;
    public bool ShareGoogleAccounts { get; set; }
    public bool StartWithWindows { get; set; }

    public JsonObject ToJson() => new()
    {
        ["deviceName"] = DeviceName, ["destDir"] = DestDir, ["clipboardEnabled"] = ClipboardEnabled,
        ["clipboardHistoryEnabled"] = ClipboardHistoryEnabled, ["autoAcceptFiles"] = AutoAcceptFiles,
        ["screenshotAutoAccept"] = ScreenshotAutoAccept, ["screenshotDir"] = ScreenshotDir,
        ["discoveryPort"] = DiscoveryPort, ["listenPort"] = ListenPort, ["shareGoogleAccounts"] = ShareGoogleAccounts,
        ["startWithWindows"] = StartWithWindows,
    };

    public static Settings From(JsonObject o)
    {
        var s = new Settings();
        s.DeviceName = o.Str("deviceName", s.DeviceName);
        s.DestDir = o.Str("destDir", s.DestDir);
        s.ClipboardEnabled = o.Bool("clipboardEnabled", s.ClipboardEnabled);
        s.ClipboardHistoryEnabled = o.Bool("clipboardHistoryEnabled", s.ClipboardHistoryEnabled);
        s.AutoAcceptFiles = o.Bool("autoAcceptFiles", s.AutoAcceptFiles);
        s.ScreenshotAutoAccept = o.Bool("screenshotAutoAccept", s.ScreenshotAutoAccept);
        s.ScreenshotDir = o.Str("screenshotDir", s.ScreenshotDir);
        s.DiscoveryPort = o.Int("discoveryPort", s.DiscoveryPort);
        s.ListenPort = o.Int("listenPort", s.ListenPort);
        s.ShareGoogleAccounts = o.Bool("shareGoogleAccounts", s.ShareGoogleAccounts);
        s.StartWithWindows = o.Bool("startWithWindows", s.StartWithWindows);
        return s;
    }
}

public static class TransferStatus
{
    public const string Queued = "queued";
    public const string Active = "active";
    public const string Paused = "paused";
    public const string Done = "done";
    public const string Partial = "partial";
    public const string Failed = "failed";
    public const string Cancelled = "cancelled";
    public const string Skipped = "skipped";
}

public static class ItemStatus
{
    public const string Pending = "pending";
    public const string Active = "active";
    public const string Done = "done";
    public const string Failed = "failed";
    public const string Skipped = "skipped";
    public const string Cancelled = "cancelled";
}

public sealed class TransferItemState
{
    public int Index { get; set; }
    public string Name { get; set; }
    public string RelPath { get; set; }
    public long Size { get; set; }
    public long Mtime { get; set; }
    public string Status { get; set; } = ItemStatus.Pending;
    public long Bytes { get; set; }
    public string Sha256 { get; set; } = "";
    public string Error { get; set; } = "";
    public string Path { get; set; } = "";
    public string Src { get; set; } = "";

    public TransferItemState(int index, string name, string relPath, long size, long mtime)
    {
        Index = index; Name = name; RelPath = relPath; Size = size; Mtime = mtime;
    }

    public JsonObject ToJson() => new()
    {
        ["i"] = Index, ["name"] = Name, ["rel"] = RelPath, ["size"] = Size, ["mtime"] = Mtime, ["status"] = Status,
        ["bytes"] = Bytes, ["sha256"] = Sha256, ["error"] = Error, ["path"] = Path, ["src"] = Src,
    };

    public static TransferItemState From(JsonObject o)
    {
        var s = new TransferItemState(o.Int("i"), o.Str("name"), o.Str("rel"), o.Lng("size"), o.Lng("mtime"))
        {
            Status = o.Str("status", ItemStatus.Pending), Bytes = o.Lng("bytes"), Sha256 = o.Str("sha256"),
            Error = o.Str("error"), Path = o.Str("path"), Src = o.Str("src"),
        };
        return s;
    }
}

public sealed class TransferRecord
{
    public string Id { get; set; }
    public string PeerId { get; set; }
    public string PeerName { get; set; }
    public string Direction { get; set; }
    public string Kind { get; set; }
    public long CreatedAt { get; set; }
    public string Status { get; set; } = TransferStatus.Queued;
    public string Error { get; set; } = "";
    public List<TransferItemState> Items { get; set; } = new();

    public TransferRecord(string id, string peerId, string peerName, string direction, string kind, long createdAt)
    {
        Id = id; PeerId = peerId; PeerName = peerName; Direction = direction; Kind = kind; CreatedAt = createdAt;
    }

    public long TotalBytes => Items.Sum(i => i.Size);
    public long TransferredBytes => Items.Sum(i => i.Status == ItemStatus.Done ? i.Size : i.Bytes);
    public int DoneCount => Items.Count(i => i.Status == ItemStatus.Done || i.Status == ItemStatus.Skipped);
    public int FailedCount => Items.Count(i => i.Status == ItemStatus.Failed);

    public JsonObject ToJson() => new()
    {
        ["id"] = Id, ["peerId"] = PeerId, ["peerName"] = PeerName, ["direction"] = Direction, ["kind"] = Kind,
        ["createdAt"] = CreatedAt, ["status"] = Status, ["error"] = Error, ["items"] = Items.ToJsonArray(i => i.ToJson()),
    };

    public static TransferRecord From(JsonObject o)
    {
        var r = new TransferRecord(o.Str("id"), o.Str("peerId"), o.Str("peerName"), o.Str("direction"), o.Str("kind"), o.Lng("createdAt"))
        {
            Status = o.Str("status", TransferStatus.Queued), Error = o.Str("error"),
            Items = o.Arr("items").Objects().Select(TransferItemState.From).ToList(),
        };
        return r;
    }
}

public sealed record ClipEntry(string Id, string Text, long Ts, string From, string Direction)
{
    public JsonObject ToJson() => new() { ["id"] = Id, ["text"] = Text, ["ts"] = Ts, ["from"] = From, ["direction"] = Direction };
    public static ClipEntry Parse(JsonObject o) => new(o.Str("id"), o.Str("text"), o.Lng("ts"), o.Str("from"), o.Str("direction"));
}

public sealed record GalleryItem(string Id, string Name, string Kind, long Size, long Mtime, int Width = 0, int Height = 0, long DurationMs = 0)
{
    public JsonObject ToJson() => new()
    {
        ["id"] = Id, ["name"] = Name, ["kind"] = Kind, ["size"] = Size, ["mtime"] = Mtime, ["width"] = Width, ["height"] = Height, ["durationMs"] = DurationMs,
    };
    public static GalleryItem From(JsonObject o) => new(o.Str("id"), o.Str("name"), o.Str("kind"), o.Lng("size"), o.Lng("mtime"), o.Int("width"), o.Int("height"), o.Lng("durationMs"));
}

public sealed record GalleryPage(int Total, List<GalleryItem> Items)
{
    public JsonObject ToJson() => new() { ["total"] = Total, ["items"] = Items.ToJsonArray(i => i.ToJson()) };
    public static GalleryPage From(JsonObject o) => new(o.Int("total"), o.Arr("items").Objects().Select(GalleryItem.From).ToList());
}

public sealed record MoveCategory(string Id, string Title, int Count, long Bytes)
{
    public JsonObject ToJson() => new() { ["id"] = Id, ["title"] = Title, ["count"] = Count, ["bytes"] = Bytes };
    public static MoveCategory From(JsonObject o) => new(o.Str("id"), o.Str("title"), o.Int("count"), o.Lng("bytes"));
}

public sealed record MoveItem(string Id, string Name, string RelPath, long Size, long Mtime)
{
    public JsonObject ToJson() => new() { ["id"] = Id, ["name"] = Name, ["rel"] = RelPath, ["size"] = Size, ["mtime"] = Mtime };
    public static MoveItem From(JsonObject o) => new(o.Str("id"), o.Str("name"), o.Str("rel"), o.Lng("size"), o.Lng("mtime"));
}

public sealed record MoveItemsPage(int Total, List<MoveItem> Items)
{
    public JsonObject ToJson() => new() { ["total"] = Total, ["items"] = Items.ToJsonArray(i => i.ToJson()) };
    public static MoveItemsPage From(JsonObject o) => new(o.Int("total"), o.Arr("items").Objects().Select(MoveItem.From).ToList());
}

public sealed record MoveRef(string Category, string Id)
{
    public JsonObject ToJson() => new() { ["cat"] = Category, ["id"] = Id };
    public static MoveRef From(JsonObject o) => new(o.Str("cat"), o.Str("id"));
}

public sealed record GoogleAccount(string Email, string DisplayName = "")
{
    public JsonObject ToJson() => new() { ["email"] = Email, ["name"] = DisplayName };
    public static GoogleAccount From(JsonObject o) => new(o.Str("email"), o.Str("name"));
}

public sealed record ScreenshotNotice(string Id, string Name, long Size, long Mtime)
{
    public JsonObject ToJson() => new() { ["id"] = Id, ["name"] = Name, ["size"] = Size, ["mtime"] = Mtime };
    public static ScreenshotNotice From(JsonObject o) => new(o.Str("id"), o.Str("name"), o.Lng("size"), o.Lng("mtime"));
}

public static class Paths
{
    private static readonly char[] Illegal = "<>:\"|?*".ToCharArray();
    private static readonly HashSet<string> Reserved = new(StringComparer.OrdinalIgnoreCase)
    {
        "CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
        "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9",
    };

    public static string SafeSegment(string raw)
    {
        var chars = raw.Select(c => Illegal.Contains(c) || c < 32 ? '_' : c).ToArray();
        var s = new string(chars).Trim().TrimEnd('.', ' ');
        if (s.Length == 0) s = "file";
        var stem = s.Split('.')[0].ToUpperInvariant();
        if (Reserved.Contains(stem)) s = "_" + s;
        if (s.Length > 180)
        {
            var extPos = s.LastIndexOf('.');
            s = extPos > 0 ? s.Substring(0, 180 - (s.Length - extPos)) + s.Substring(extPos) : s.Substring(0, 180);
        }
        return s;
    }

    public static string? SafeRel(string raw)
    {
        var parts = raw.Replace('\\', '/').Split('/', StringSplitOptions.RemoveEmptyEntries).Where(p => p != ".").ToList();
        if (parts.Count == 0) return null;
        var clean = new List<string>();
        foreach (var p in parts)
        {
            if (p == "..") return null;
            if (p.Length >= 2 && char.IsLetter(p[0]) && p[1] == ':') return null;
            clean.Add(SafeSegment(p));
        }
        return string.Join("/", clean);
    }

    public static string UniqueTarget(string dir, string name)
    {
        var f = System.IO.Path.Combine(dir, name);
        if (!File.Exists(f)) return f;
        var dot = name.LastIndexOf('.');
        var @base = dot > 0 ? name.Substring(0, dot) : name;
        var ext = dot > 0 ? name.Substring(dot) : "";
        for (var n = 2; ; n++)
        {
            f = System.IO.Path.Combine(dir, $"{@base} ({n}){ext}");
            if (!File.Exists(f)) return f;
        }
    }
}

public static class ClipboardFilter
{
    private static readonly System.Text.RegularExpressions.Regex Otp = new(@"^\d{4,8}$");
    private static readonly System.Text.RegularExpressions.Regex CodeWithLabel = new(@"(?i)^(code|otp|pin|password|passcode)\s*[:=]?\s*\d{4,10}$");
    private static readonly string[] SecretWords =
    {
        "password", "passwd", "passphrase", "one-time code", "one time code", "verification code",
        "recovery code", "backup code", "seed phrase", "private key", "cvv", "security code", "2fa code",
    };

    public static bool LooksSensitive(string text)
    {
        var t = text.Trim();
        if (t.Length == 0) return false;
        if (Otp.IsMatch(t)) return true;
        if (CodeWithLabel.IsMatch(t)) return true;
        if (t.Length <= 400)
        {
            var lower = t.ToLowerInvariant();
            if (SecretWords.Any(lower.Contains)) return true;
        }
        return false;
    }
}
