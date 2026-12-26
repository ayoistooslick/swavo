using System.Text;
using System.Text.Json.Nodes;
using Swavo.Core;

namespace Swavo.Cli;

/// <summary>
/// swavo-link-cli: a scriptable SWAVO node running the same core as the Windows app.
/// Mirrors android/cli so the interop test suite can drive one side against the other.
/// </summary>
internal static class Program
{
    private static readonly object OutLock = new();

    private static void Emit(JsonObject o)
    {
        lock (OutLock)
        {
            Console.Out.WriteLine(o.ToJsonString());
            Console.Out.Flush();
        }
    }

    private static JsonObject Ev(string name) => new() { ["event"] = name };

    private static JsonNode PeerJson(PeerRecord? p) => p == null
        ? null!
        : new JsonObject { ["deviceId"] = p.DeviceId, ["name"] = p.Name, ["platform"] = p.Platform, ["fingerprint"] = p.Fingerprint };

    private static JsonObject TransferJson(TransferRecord t) => new()
    {
        ["id"] = t.Id, ["direction"] = t.Direction, ["kind"] = t.Kind, ["peerId"] = t.PeerId, ["peerName"] = t.PeerName,
        ["status"] = t.Status, ["error"] = t.Error, ["done"] = t.DoneCount, ["total"] = t.Items.Count,
        ["transferred"] = t.TransferredBytes, ["totalBytes"] = t.TotalBytes,
        ["items"] = t.Items.ToJsonArray(i => new JsonObject
        {
            ["i"] = i.Index, ["name"] = i.Name, ["rel"] = i.RelPath, ["size"] = i.Size, ["status"] = i.Status,
            ["bytes"] = i.Bytes, ["path"] = i.Path, ["sha256"] = i.Sha256, ["error"] = i.Error,
        }),
    };

    /// <summary>CLI-only test hook: slows reads so tests can interrupt a transfer at a known point.</summary>
    private sealed class ThrottledSource : ITransferSource
    {
        private readonly ITransferSource _inner;
        private readonly int _delayMs;
        public ThrottledSource(ITransferSource inner, int delayMs) { _inner = inner; _delayMs = delayMs; }
        public string Name => _inner.Name;
        public string RelPath => _inner.RelPath;
        public long Size => _inner.Size;
        public long Mtime => _inner.Mtime;
        public string Ref => _inner.Ref;
        public Stream Open(long offset = 0) => new ThrottledStream(_inner.Open(offset), _delayMs);
    }

    private sealed class ThrottledStream : Stream
    {
        private readonly Stream _inner;
        private readonly int _delayMs;
        public ThrottledStream(Stream inner, int delayMs) { _inner = inner; _delayMs = delayMs; }
        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() { }
        public override int Read(byte[] buffer, int offset, int count)
        {
            var n = _inner.Read(buffer, offset, count);
            if (n > 0 && _delayMs > 0) Thread.Sleep(_delayMs);
            return n;
        }
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        protected override void Dispose(bool disposing) { if (disposing) _inner.Dispose(); base.Dispose(disposing); }
    }

    private sealed class CliListener : INodeListener
    {
        public SwavoNode Node = null!;
        public bool Verbose;
        public void OnLog(string line) { if (Verbose) Emit(Ev("log").With("msg", line)); }
        public void OnPeersChanged(IReadOnlyList<PeerRecord> peers) => Emit(Ev("peers").With("peers", peers.ToJsonArray(PeerJson)));
        public void OnPairingSession(PairingSession? session)
        {
            if (session == null) { var e = Ev("pairing_session"); e["active"] = false; Emit(e); }
            else { var e = Ev("pairing_session"); e["active"] = true; e["sessionId"] = session.SessionId; e["code"] = session.Code; Emit(e); }
        }
        public void OnPairingAnnounce(DeviceInfo device, string address, int port, string sessionId) =>
            Emit(Ev("pairing_announce").With("device", device.ToJson()).With("address", address).With("port", port).With("sessionId", sessionId));
        public void OnPairingResult(bool ok, PeerRecord? peer, string error) =>
            Emit(Ev("pairing_result").With("ok", ok).With("peer", PeerJson(peer)).With("error", error));
        public void OnPaired(PeerRecord peer) => Emit(Ev("paired").With("peer", PeerJson(peer)));
        public void OnConnection(PeerRecord peer, bool connected) =>
            Emit(Ev("connection").With("connected", connected).With("peer", PeerJson(peer)));
        public void OnTransfer(TransferRecord transfer) => Emit(Ev("transfer").With("transfer", TransferJson(transfer)));
        public void OnOffer(TransferRecord transfer) =>
            Emit(Ev("offer").With("id", transfer.Id).With("peerId", transfer.PeerId).With("kind", transfer.Kind).With("transfer", TransferJson(transfer)));
        public void OnClipboard(ClipEntry entry, bool incoming) =>
            Emit(Ev("clipboard").With("direction", incoming ? "in" : "out").With("id", entry.Id).With("text", entry.Text).With("from", entry.From).With("ts", entry.Ts));
        public void OnScreenshot(string peerId, ScreenshotNotice notice)
        {
            Emit(Ev("screenshot_notify").With("peerId", peerId).With("id", notice.Id).With("name", notice.Name).With("size", notice.Size).With("mtime", notice.Mtime));
            if (Node.Settings.ScreenshotAutoAccept)
            {
                var tid = Node.RequestScreenshot(peerId, notice);
                var e = Ev("pull_result"); e["kind"] = "screenshot"; e["transferId"] = tid; Emit(e);
            }
        }
    }

    private static List<string> Tokenize(string line)
    {
        var list = new List<string>();
        var cur = new StringBuilder();
        var quoted = false;
        foreach (var c in line)
        {
            if (c == '"') quoted = !quoted;
            else if (char.IsWhiteSpace(c) && !quoted) { if (cur.Length > 0) { list.Add(cur.ToString()); cur.Clear(); } }
            else cur.Append(c);
        }
        if (cur.Length > 0) list.Add(cur.ToString());
        return list;
    }

    private static int Main(string[] args)
    {
        var opts = new Dictionary<string, string>();
        var flags = new HashSet<string>();
        var boolFlags = new HashSet<string> { "auto-accept", "auto-screenshot", "clipboard", "verbose" };
        for (var i = 0; i < args.Length; i++)
        {
            if (!args[i].StartsWith("--")) continue;
            var key = args[i].Substring(2);
            if (boolFlags.Contains(key)) flags.Add(key);
            else if (i + 1 < args.Length) opts[key] = args[++i];
        }
        var dir = opts.TryGetValue("dir", out var d) ? d : Environment.GetEnvironmentVariable("SWAVO_CLI_DIR") ?? "./swavo-cli-data";
        var platform = opts.TryGetValue("platform", out var pl) ? pl : "windows";
        var name = opts.TryGetValue("name", out var nm) ? nm : (platform == "windows" ? "Windows PC" : "Android phone");
        var store = new StateStore(dir);
        var throttleMs = opts.TryGetValue("throttle", out var th) && int.TryParse(th, out var thv) ? thv : 0;
        var listener = new CliListener { Verbose = flags.Contains("verbose") };
        var gallery = opts.TryGetValue("gallery-dir", out var gd) ? new FsGallery(gd) : null;
        var move = opts.TryGetValue("move-dir", out var md) ? new FsMove(md) : null;
        Func<List<GoogleAccount>>? accounts = null;
        if (opts.TryGetValue("accounts", out var acc))
        {
            var list = acc.Split(',', StringSplitOptions.RemoveEmptyEntries).Select(a => new GoogleAccount(a.Trim())).ToList();
            accounts = () => list;
        }
        var node = new SwavoNode(store, platform, name, listener, gallery, move, accounts);
        listener.Node = node;
        node.UpdateSettings(s =>
        {
            if (opts.TryGetValue("dest", out var dest)) s.DestDir = Path.GetFullPath(dest);
            if (opts.TryGetValue("listen", out var lp) && int.TryParse(lp, out var lpi)) s.ListenPort = lpi;
            if (opts.TryGetValue("discovery", out var dp) && int.TryParse(dp, out var dpi)) s.DiscoveryPort = dpi;
            if (opts.TryGetValue("shot-dir", out var sd)) s.ScreenshotDir = Path.GetFullPath(sd);
            if (accounts != null) s.ShareGoogleAccounts = true;
            if (flags.Contains("auto-accept")) s.AutoAcceptFiles = true;
            if (flags.Contains("auto-screenshot")) s.ScreenshotAutoAccept = true;
            if (flags.Contains("clipboard")) s.ClipboardEnabled = true;
        });
        node.Start();

        void Hello()
        {
            var e = Ev("hello");
            e["deviceId"] = node.Identity.DeviceId; e["fingerprint"] = node.Identity.Fingerprint;
            e["name"] = node.Settings.DeviceName; e["platform"] = platform; e["port"] = node.Settings.ListenPort; e["dest"] = node.DestRoot();
            Emit(e);
        }
        Hello();

        string? FirstPeer() => node.ConnectedPeers().FirstOrDefault() ?? node.Peers.FirstOrDefault()?.DeviceId;

        string? line;
        while ((line = Console.In.ReadLine()) != null)
        {
            var t = line.Trim();
            if (t.Length == 0) continue;
            var tok = Tokenize(t);
            var cmd = tok[0].ToLowerInvariant();
            try
            {
                switch (cmd)
                {
                    case "hello": Hello(); break;
                    case "status":
                        {
                            var e = Ev("status");
                            e["deviceId"] = node.Identity.DeviceId; e["fingerprint"] = node.Identity.Fingerprint; e["platform"] = platform;
                            e["settings"] = node.Settings.ToJson();
                            e["peers"] = node.Peers.ToJsonArray(PeerJson);
                            e["connected"] = new JsonArray(node.ConnectedPeers().Select(c => (JsonNode?)JsonValue.Create(c)).ToArray());
                            e["clipboardHistory"] = node.ClipHistory.ToJsonArray(c => c.ToJson());
                            Emit(e);
                            break;
                        }
                    case "nearby":
                        {
                            var e = Ev("nearby");
                            e["devices"] = node.Nearby().ToJsonArray(n => new JsonObject
                            {
                                ["device"] = n.Device.ToJson(), ["address"] = n.Address, ["port"] = n.Port, ["pairing"] = n.PairingSession ?? "", ["paired"] = n.Paired,
                            });
                            Emit(e);
                            break;
                        }
                    case "pair-host": node.StartPairing(); break;
                    case "pair-cancel": node.CancelPairing(); break;
                    case "pair-join":
                        if (tok.Count < 5) Emit(Ev("error").With("msg", "pair-join <addr> <port> <session> <code>"));
                        else
                        {
                            var a = tok[1]; var p = int.Parse(tok[2]); var sid = tok[3]; var code = tok[4];
                            new Thread(() => node.JoinPairing(a, p, sid, code)) { IsBackground = true }.Start();
                        }
                        break;
                    case "send":
                        if (tok.Count < 4) Emit(Ev("error").With("msg", "send <peerId|auto> <kind> <path>..."));
                        else
                        {
                            var peerId = tok[1] == "auto" ? FirstPeer() : tok[1];
                            if (peerId == null) Emit(Ev("error").With("msg", "no peer"));
                            else
                            {
                                var raw = FileExpansion.Expand(tok.Skip(3));
                                var sources = throttleMs > 0 ? raw.Select(src => (ITransferSource)new ThrottledSource(src, throttleMs)).ToList() : raw;
                                if (sources.Count == 0) Emit(Ev("error").With("msg", "no files"));
                                else
                                {
                                    var rec = node.QueueTransfer(peerId, tok[2], sources);
                                    Emit(Ev("queued").With("id", rec.Id).With("peerId", peerId).With("total", rec.Items.Count).With("bytes", rec.TotalBytes));
                                }
                            }
                        }
                        break;
                    case "clip":
                        {
                            var idx = t.IndexOf(' ');
                            var text = idx < 0 ? "" : t.Substring(idx + 1);
                            Emit(Ev("clip_send").With("ok", node.SendClipboard(text)));
                            break;
                        }
                    case "gallery":
                        {
                            var peer = FirstPeer();
                            var page = peer == null ? null : node.GalleryList(peer, tok.Count > 1 && int.TryParse(tok[1], out var o1) ? o1 : 0, tok.Count > 2 && int.TryParse(tok[2], out var l1) ? l1 : 50, tok.Count > 3 ? tok[3] : null);
                            if (page == null) Emit(Ev("error").With("msg", "gallery failed"));
                            else Emit(Ev("gallery_page").With("page", page.ToJson()));
                            break;
                        }
                    case "thumb":
                        {
                            var peer = FirstPeer();
                            if (tok.Count < 3 || peer == null) Emit(Ev("error").With("msg", "thumb <mediaId> <outPath>"));
                            else
                            {
                                var bytes = node.GalleryThumb(peer, tok[1], tok.Count > 3 && int.TryParse(tok[3], out var px) ? px : 256);
                                if (bytes == null) Emit(Ev("error").With("msg", "thumb failed"));
                                else
                                {
                                    File.WriteAllBytes(tok[2], bytes);
                                    Emit(Ev("thumb").With("path", Path.GetFullPath(tok[2])).With("bytes", bytes.Length).With("sha256", Crypto.Sha256Hex(bytes)));
                                }
                            }
                            break;
                        }
                    case "move-cats":
                        {
                            var peer = FirstPeer();
                            var cats = peer == null ? null : node.MoveCategories(peer);
                            if (cats == null) Emit(Ev("error").With("msg", "move-cats failed"));
                            else Emit(Ev("move_cats").With("categories", cats.ToJsonArray(c => c.ToJson())));
                            break;
                        }
                    case "move-items":
                        {
                            var peer = FirstPeer();
                            var page = tok.Count < 2 || peer == null ? null : node.MoveItems(peer, tok[1], tok.Count > 2 && int.TryParse(tok[2], out var o2) ? o2 : 0, tok.Count > 3 && int.TryParse(tok[3], out var l2) ? l2 : 100);
                            if (page == null) Emit(Ev("error").With("msg", "move-items failed"));
                            else Emit(Ev("move_items").With("page", page.ToJson()));
                            break;
                        }
                    case "pull":
                        {
                            var peer = FirstPeer();
                            if (tok.Count < 3 || peer == null) Emit(Ev("error").With("msg", "pull <kind> <cat:id>..."));
                            else
                            {
                                var refs = tok.Skip(2).Select(r => { var i = r.IndexOf(':'); return i < 0 ? new MoveRef(r, "") : new MoveRef(r.Substring(0, i), r.Substring(i + 1)); }).ToList();
                                var tid = node.Pull(peer, tok[1], refs);
                                var e = Ev("pull_result"); e["kind"] = tok[1]; e["transferId"] = tid; Emit(e);
                            }
                            break;
                        }
                    case "screenshot-request":
                        {
                            var peer = FirstPeer();
                            if (tok.Count < 5 || peer == null) Emit(Ev("error").With("msg", "screenshot-request <id> <name> <size> <mtime>"));
                            else
                            {
                                var notice = new ScreenshotNotice(tok[1], tok[2], long.Parse(tok[3]), long.Parse(tok[4]));
                                var tid = node.RequestScreenshot(peer, notice);
                                var e = Ev("pull_result"); e["kind"] = "screenshot"; e["transferId"] = tid; Emit(e);
                            }
                            break;
                        }
                    case "screenshot-notify":
                        if (tok.Count < 5) Emit(Ev("error").With("msg", "screenshot-notify <id> <name> <size> <mtime>"));
                        else Emit(Ev("screenshot_sent").With("ok", node.NotifyScreenshot(new ScreenshotNotice(tok[1], tok[2], long.Parse(tok[3]), long.Parse(tok[4])))));
                        break;
                    case "accept": node.RespondToOffer(tok.Count > 1 ? tok[1] : "", true); break;
                    case "reject": node.RespondToOffer(tok.Count > 1 ? tok[1] : "", false); break;
                    case "cancel": node.CancelTransfer(tok.Count > 1 ? tok[1] : ""); break;
                    case "retry":
                        {
                            var rec = node.RetryTransfer(tok.Count > 1 ? tok[1] : "");
                            var e = Ev("queued"); e["id"] = rec?.Id; e["retry"] = true; Emit(e);
                            break;
                        }
                    case "revoke": node.RevokePeer(tok.Count > 1 ? tok[1] : ""); Emit(Ev("revoked").With("deviceId", tok.Count > 1 ? tok[1] : "")); break;
                    case "accounts":
                        {
                            var peer = FirstPeer();
                            var list = peer == null ? null : node.GoogleAccounts(peer);
                            Emit(Ev("accounts").With("accounts", list == null ? null : list.ToJsonArray(a => a.ToJson())));
                            break;
                        }
                    case "transfers": Emit(Ev("transfers").With("transfers", node.Transfers.ToJsonArray(t => TransferJson(t)))); break;
                    case "clips": Emit(Ev("clips").With("clips", node.ClipHistory.ToJsonArray(c => c.ToJson()))); break;
                    case "clear-clips": node.ClearClipboardHistory(); Emit(Ev("clips_cleared")); break;
                    case "sleep": Thread.Sleep(tok.Count > 1 && int.TryParse(tok[1], out var ms) ? ms : 100); break;
                    case "quit":
                    case "exit":
                        node.Stop();
                        return 0;
                    default: Emit(Ev("error").With("msg", "unknown command: " + cmd)); break;
                }
            }
            catch (Exception e)
            {
                Emit(Ev("error").With("msg", e.Message));
            }
        }
        node.Stop();
        return 0;
    }
}
