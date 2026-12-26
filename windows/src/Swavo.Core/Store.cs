using System.Text;
using System.Text.Json.Nodes;

namespace Swavo.Core;

public sealed record ManifestEntry(string Sha256, string Rel, long Size, long Mtime, long At)
{
    public JsonObject ToJson() => new() { ["sha256"] = Sha256, ["rel"] = Rel, ["size"] = Size, ["mtime"] = Mtime, ["at"] = At };
    public static ManifestEntry From(JsonObject o) => new(o.Str("sha256"), o.Str("rel"), o.Lng("size"), o.Lng("mtime"), o.Lng("at"));
}

/// <summary>Local persistent state in %LOCALAPPDATA%\SWAVO (or a directory chosen by the caller).</summary>
public sealed class StateStore
{
    public string Dir { get; }
    private readonly object _lock = new();

    public StateStore(string dir)
    {
        Dir = dir;
        Directory.CreateDirectory(dir);
    }

    private JsonObject? ReadJson(string name)
    {
        try
        {
            var f = Path.Combine(Dir, name);
            return File.Exists(f) ? JsonNode.Parse(File.ReadAllText(f, Encoding.UTF8)) as JsonObject : null; // ReadAllText strips a BOM if present
        }
        catch { return null; }
    }

    private void WriteJson(string name, JsonObject obj)
    {
        lock (_lock)
        {
            var text = obj.ToJsonString();
            var dst = Path.Combine(Dir, name);
            var tmp = Path.Combine(Dir, name + ".tmp");
            File.WriteAllText(tmp, text, new UTF8Encoding(false));
            File.Move(tmp, dst, true);
        }
    }

    public Identity LoadIdentity(string defaultName, string platform)
    {
        var o = ReadJson("identity.json");
        if (o != null)
        {
            try
            {
                var key = Crypto.NewEcdsa();
                key.ImportPkcs8PrivateKey(Crypto.UnB64(o.Str("privateKey")), out _);
                return new Identity(o.Str("deviceId"), defaultName, platform, key, Crypto.UnB64(o.Str("cert")));
            }
            catch { }
        }
        var id = Identity.Create(platform, defaultName);
        SaveIdentity(id);
        return id;
    }

    public void SaveIdentity(Identity id)
    {
        var o = new JsonObject
        {
            ["deviceId"] = id.DeviceId, ["platform"] = id.Platform,
            ["privateKey"] = Crypto.B64(id.Key.ExportPkcs8PrivateKey()), ["cert"] = Crypto.B64(id.CertDer),
        };
        WriteJson("identity.json", o);
    }

    public Settings LoadSettings()
    {
        var o = ReadJson("settings.json");
        return o != null ? Settings.From(o) : new Settings();
    }

    public void SaveSettings(Settings s) => WriteJson("settings.json", s.ToJson());

    public List<PeerRecord> LoadPeers()
    {
        var o = ReadJson("peers.json");
        return o == null ? new List<PeerRecord>() : o.Arr("peers").Objects().Select(PeerRecord.From).ToList();
    }

    public void SavePeers(IEnumerable<PeerRecord> peers) =>
        WriteJson("peers.json", new JsonObject { ["peers"] = peers.ToJsonArray(p => p.ToJson()) });

    public List<TransferRecord> LoadTransfers()
    {
        var o = ReadJson("transfers.json");
        return o == null ? new List<TransferRecord>() : o.Arr("transfers").Objects().Select(TransferRecord.From).ToList();
    }

    public void SaveTransfers(IEnumerable<TransferRecord> transfers) =>
        WriteJson("transfers.json", new JsonObject { ["transfers"] = transfers.ToJsonArray(t => t.ToJson()) });

    public List<ClipEntry> LoadClipboardHistory()
    {
        var o = ReadJson("clipboard.json");
        return o == null ? new List<ClipEntry>() : o.Arr("clips").Objects().Select(ClipEntry.Parse).ToList();
    }

    public void SaveClipboardHistory(IEnumerable<ClipEntry> clips) =>
        WriteJson("clipboard.json", new JsonObject { ["clips"] = clips.ToJsonArray(c => c.ToJson()) });

    public List<ManifestEntry> LoadManifest()
    {
        var o = ReadJson("manifest.json");
        return o == null ? new List<ManifestEntry>() : o.Arr("entries").Objects().Select(ManifestEntry.From).ToList();
    }

    public void SaveManifest(IEnumerable<ManifestEntry> entries) =>
        WriteJson("manifest.json", new JsonObject { ["entries"] = entries.ToJsonArray(e => e.ToJson()) });
}
