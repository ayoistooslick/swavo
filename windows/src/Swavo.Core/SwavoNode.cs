using System.Buffers.Binary;
using System.Collections.Concurrent;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;

namespace Swavo.Core;

public interface INodeListener
{
    void OnNearby(IReadOnlyList<NearbyDevice> devices) { }
    void OnPeersChanged(IReadOnlyList<PeerRecord> peers) { }
    void OnPairingSession(PairingSession? session) { }
    void OnPairingAnnounce(DeviceInfo device, string address, int port, string sessionId) { }
    void OnPairingResult(bool ok, PeerRecord? peer, string error) { }
    void OnPaired(PeerRecord peer) { }
    void OnConnection(PeerRecord peer, bool connected) { }
    void OnTransfer(TransferRecord transfer) { }
    void OnOffer(TransferRecord transfer) { }
    void OnClipboard(ClipEntry entry, bool incoming) { }
    void OnScreenshot(string peerId, ScreenshotNotice notice) { }
    void OnLog(string line) { }
}

/// <summary>
/// One SWAVO node on Windows: identity, discovery, TLS listener, pairing, authenticated links,
/// transfers, clipboard, gallery and MOVE client calls.
/// Mirror: android/core/src/main/kotlin/app/swavo/core/Node.kt.
/// </summary>
public sealed class SwavoNode
{
    public StateStore Store { get; }
    public string Platform { get; }
    public Identity Identity { get; private set; }
    public Settings Settings { get; private set; }
    public List<PeerRecord> Peers { get; } = new();
    public List<TransferRecord> Transfers { get; } = new();
    public List<ClipEntry> ClipHistory { get; } = new();
    public List<ManifestEntry> Manifest { get; } = new();

    private readonly INodeListener? _listener;
    private readonly IGalleryProvider? _gallery;
    private readonly IMoveProvider? _move;
    private readonly Func<List<GoogleAccount>>? _accounts;
    public Func<string, ITransferSource?>? SourceResolver { get; set; }

    private volatile bool _running;
    private readonly object _stateLock = new();
    private readonly ConcurrentDictionary<string, Link> _links = new();
    private readonly ConcurrentDictionary<string, byte> _connecting = new();
    private readonly ConcurrentDictionary<string, NearbyDevice> _nearby = new();
    private readonly ConcurrentDictionary<string, PendingOffer> _pendingOffers = new();
    private readonly ConcurrentDictionary<string, byte> _expectedIncoming = new();
    private readonly ConcurrentDictionary<string, TaskCompletionSource<JsonObject>> _requests = new();
    private readonly ConcurrentDictionary<string, ITransferSource> _sourceCache = new();

    private volatile PairingSession? _pairSession;
    private TcpListener? _listener2;
    private UdpClient? _discovery;
    private Thread? _acceptThread;
    private Thread? _discoveryThread;
    private Timer? _tickTimer;
    private Timer? _heartbeatTimer;

    public sealed record Ctl(int Type, JsonObject Json);

    private sealed record PendingOffer(TransferRecord Record, Link Link, HashSet<int> Indexes);

    public sealed class IncomingFile
    {
        public TransferItemState Item { get; }
        public string Part { get; }
        public string Target { get; }
        public string RelForManifest { get; }
        public FileStream? Out { get; set; }
        public IncrementalHash? Digest { get; set; }
        public long Written { get; set; }
        public IncomingFile(TransferItemState item, string part, string target, string relForManifest)
        {
            Item = item; Part = part; Target = target; RelForManifest = relForManifest;
        }
    }

    public sealed class IncomingState
    {
        public TransferRecord Record { get; }
        public Dictionary<int, IncomingFile> Files { get; } = new();
        public long LastNotify;
        public bool Aborted;
        public IncomingState(TransferRecord record) { Record = record; }
    }

    public sealed class Link
    {
        public PeerRecord Peer { get; }
        public TlsConn Conn { get; }
        public bool Client { get; }
        public FrameStream Frames => Conn.Frames;
        public object OutLock { get; } = new();
        private readonly object _controlLock = new();
        private readonly LinkedList<Ctl> _control = new();
        public volatile bool Alive = true;
        public long LastRead;
        public IncomingState? ActiveIncoming;

        public Link(PeerRecord peer, TlsConn conn, bool client)
        {
            Peer = peer; Conn = conn; Client = client; LastRead = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        }

        public void Send(int type, byte[] payload) => Frames.Write(type, payload);
        public void SendJson(int type, JsonObject obj) => Frames.WriteJson(type, obj);

        public Ctl? AwaitControl(long timeoutMs, Func<Ctl, bool> pred)
        {
            var deadline = Environment.TickCount64 + timeoutMs;
            lock (_controlLock)
            {
                while (true)
                {
                    for (var node = _control.First; node != null; node = node.Next)
                    {
                        if (pred(node.Value)) { _control.Remove(node); return node.Value; }
                    }
                    var remain = deadline - Environment.TickCount64;
                    if (remain <= 0) return null;
                    Monitor.Wait(_controlLock, (int)Math.Min(remain, 400));
                }
            }
        }

        public void Route(Ctl c)
        {
            lock (_controlLock)
            {
                _control.AddLast(c);
                Monitor.PulseAll(_controlLock);
            }
        }

        public void Close()
        {
            if (!Alive) return;
            Alive = false;
            try { Frames.Close(); } catch { }
            try { Conn.Close(); } catch { }
            lock (_controlLock) { Monitor.PulseAll(_controlLock); }
        }
    }

    public SwavoNode(StateStore store, string platform, string defaultName, INodeListener? listener = null,
        IGalleryProvider? gallery = null, IMoveProvider? move = null, Func<List<GoogleAccount>>? accounts = null)
    {
        Store = store; Platform = platform; _listener = listener; _gallery = gallery; _move = move; _accounts = accounts;
        Identity = store.LoadIdentity(defaultName, platform);
        Settings = store.LoadSettings();
        if (string.IsNullOrWhiteSpace(Settings.DeviceName) || Settings.DeviceName == "SWAVO device") Settings.DeviceName = defaultName;
        Identity.Name = Settings.DeviceName;
        Peers.AddRange(store.LoadPeers());
        Transfers.AddRange(store.LoadTransfers());
        ClipHistory.AddRange(store.LoadClipboardHistory());
        Manifest.AddRange(store.LoadManifest());
    }

    private void Safe(Action a)
    {
        try { a(); } catch (Exception e) { try { _listener?.OnLog("listener: " + e.Message); } catch { } }
    }

    private static long Now => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();

    // ------------------------------------------------------------------ lifecycle

    public bool IsRunning => _running;

    public void Start()
    {
        if (_running) return;
        _running = true;
        try
        {
            var l = new TcpListener(IPAddress.Any, Settings.ListenPort);
            l.Server.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.ReuseAddress, true);
            l.Start();
            _listener2 = l;
            Safe(() => _listener?.OnLog($"listening on {Settings.ListenPort}"));
        }
        catch (Exception e)
        {
            _running = false;
            Safe(() => _listener?.OnLog($"cannot listen on {Settings.ListenPort}: {e.Message}"));
            return;
        }
        _acceptThread = new Thread(AcceptLoop) { IsBackground = true, Name = "swavo-accept" };
        _acceptThread.Start();
        _discoveryThread = new Thread(DiscoveryLoop) { IsBackground = true, Name = "swavo-discovery" };
        _discoveryThread.Start();
        _tickTimer = new Timer(_ => Tick(), null, 2000, 2000);
        _heartbeatTimer = new Timer(_ => Heartbeat(), null, 8000, 8000);
        new Thread(() => { try { BroadcastAnnounce(); } catch { } }) { IsBackground = true }.Start();
    }

    public void Stop()
    {
        if (!_running) return;
        _running = false;
        _pairSession = null;
        try { _listener2?.Stop(); } catch { }
        try { _discovery?.Close(); } catch { }
        _tickTimer?.Dispose();
        _heartbeatTimer?.Dispose();
        foreach (var l in _links.Values.ToList()) l.Close();
        _links.Clear();
        foreach (var t in _requests.Values) t.TrySetCanceled();
        _requests.Clear();
    }

    private void Tick()
    {
        try
        {
            var ps = _pairSession;
            if (ps != null && ps.Expired(Now)) { _pairSession = null; Safe(() => _listener?.OnPairingSession(null)); }
            foreach (var p in Peers.ToList()) if (!_links.ContainsKey(p.DeviceId)) MaybeConnect(p);
            foreach (var kv in _nearby) if (Now - kv.Value.SeenAt > 15_000) _nearby.TryRemove(kv.Key, out _);
            Safe(() => _listener?.OnNearby(_nearby.Values.OrderBy(n => n.Device.Name).ToList()));
        }
        catch { }
    }

    private void Heartbeat()
    {
        foreach (var link in _links.Values.ToList())
        {
            try
            {
                if (!link.Alive) continue;
                if (Now - link.LastRead > 35_000) { LinkClosed(link); continue; }
                link.SendJson(Msg.Ping, new JsonObject { ["n"] = Crypto.RandomHex(4) });
            }
            catch { try { LinkClosed(link); } catch { } }
        }
    }

    private void AcceptLoop()
    {
        var l = _listener2;
        if (l == null) return;
        while (_running)
        {
            TcpClient client;
            try { client = l.AcceptTcpClient(); }
            catch { if (!_running) break; continue; }
            new Thread(() => HandleIncoming(client)) { IsBackground = true }.Start();
        }
    }

    private void HandleIncoming(TcpClient client)
    {
        TlsConn? conn = null;
        try
        {
            client.NoDelay = true;
            conn = Tls.StartServer(client, Identity);
            var f = conn.Frames.Read();
            if (f == null) { conn.Close(); return; }
            var hello = FrameStream.ToJson(f);
            if (f.Type != Msg.Hello || hello.Int("v") != Protocol.Version)
            {
                try { conn.Frames.WriteJson(Msg.AuthFail, new JsonObject { ["reason"] = "bad-hello" }); } catch { }
                conn.Close(); return;
            }
            switch (hello.Str("mode"))
            {
                case "pair": HandlePairServer(conn, hello); break;
                case "link": HandleLinkServer(conn, hello); break;
                default:
                    try { conn.Frames.WriteJson(Msg.AuthFail, new JsonObject { ["reason"] = "bad-mode" }); } catch { }
                    conn.Close(); break;
            }
        }
        catch
        {
            try { conn?.Close(); } catch { }
        }
    }

    // ------------------------------------------------------------------ pairing

    public PairingSession StartPairing()
    {
        var code = RandomNumberGenerator.GetInt32(1_000_000).ToString("D6");
        var session = new PairingSession(Guid.NewGuid().ToString(), code, Now, Now + 120_000);
        _pairSession = session;
        Safe(() => _listener?.OnPairingSession(session));
        new Thread(() => { try { BroadcastAnnounce(); } catch { } }) { IsBackground = true }.Start();
        return session;
    }

    public PairingSession? CurrentPairing => _pairSession;

    public void CancelPairing()
    {
        if (_pairSession != null)
        {
            _pairSession = null;
            Safe(() => _listener?.OnPairingSession(null));
        }
    }

    private void HandlePairServer(TlsConn conn, JsonObject hello)
    {
        var session = _pairSession;
        var sessionId = hello.Str("session");
        if (session == null || session.Expired(Now) || sessionId != session.SessionId)
        {
            try { conn.Frames.WriteJson(Msg.AuthFail, new JsonObject { ["reason"] = "no-session" }); } catch { }
            conn.Close(); return;
        }
        var fpClient = conn.RemoteFingerprint;
        var fpServer = Identity.Fingerprint;
        var clientProof = Crypto.HmacHex(Encoding.UTF8.GetBytes(session.Code), $"swavo-pair-v1|client|{sessionId}|{fpClient}|{fpServer}|{hello.Str("eph")}|{hello.Str("nonce")}");
        if (!Crypto.ConstEqStr(clientProof, hello.Str("proof")))
        {
            try { conn.Frames.WriteJson(Msg.AuthFail, new JsonObject { ["reason"] = "bad-code" }); } catch { }
            Safe(() => _listener?.OnPairingResult(false, null, "wrong code"));
            conn.Close(); return;
        }
        using var eph = Crypto.NewEcdh();
        var ephB64 = Crypto.B64(eph.ExportSubjectPublicKeyInfo());
        var nonceS = Crypto.RandomHex(16);
        var serverProof = Crypto.HmacHex(Encoding.UTF8.GetBytes(session.Code), $"swavo-pair-v1|server|{sessionId}|{fpServer}|{fpClient}|{ephB64}|{nonceS}|{hello.Str("eph")}|{hello.Str("nonce")}");
        var shared = Crypto.Ecdh(eph, hello.Str("eph"));
        var linkKey = Crypto.Hkdf(shared, Encoding.UTF8.GetBytes(sessionId), Encoding.UTF8.GetBytes("swavo-link-v1"), 32);
        var peer = new PeerRecord(hello.Str("deviceId"), hello.Str("name"), hello.Str("platform"), fpClient, Crypto.Hex(linkKey), Now, conn.RemoteAddress, hello.Int("port", Protocol.ListenPort), Now);
        conn.Frames.WriteJson(Msg.Hello, new JsonObject
        {
            ["v"] = Protocol.Version, ["mode"] = "pair", ["session"] = sessionId, ["deviceId"] = Identity.DeviceId,
            ["name"] = Identity.Name, ["platform"] = Identity.Platform, ["eph"] = ephB64, ["nonce"] = nonceS,
            ["proof"] = serverProof, ["port"] = Settings.ListenPort,
        });
        try { conn.Client.ReceiveTimeout = 5000; conn.Frames.Read(); } catch { }
        _pairSession = null;
        Safe(() => _listener?.OnPairingSession(null));
        AddOrUpdatePeer(peer);
        Safe(() => _listener?.OnPairingResult(true, peer, ""));
        Safe(() => _listener?.OnPaired(peer));
        conn.Close();
        new Thread(() => MaybeConnect(peer)) { IsBackground = true }.Start();
    }

    /// <summary>Joins a pairing session started on another device. Blocking.</summary>
    public PeerRecord? JoinPairing(string address, int port, string sessionId, string code)
    {
        TlsConn? conn = null;
        try
        {
            conn = Tls.Connect(address, port, Identity, 6000);
            var fpClient = Identity.Fingerprint;
            var fpServer = conn.RemoteFingerprint;
            using var eph = Crypto.NewEcdh();
            var ephB64 = Crypto.B64(eph.ExportSubjectPublicKeyInfo());
            var nonceC = Crypto.RandomHex(16);
            var proof = Crypto.HmacHex(Encoding.UTF8.GetBytes(code), $"swavo-pair-v1|client|{sessionId}|{fpClient}|{fpServer}|{ephB64}|{nonceC}");
            conn.Frames.WriteJson(Msg.Hello, new JsonObject
            {
                ["v"] = Protocol.Version, ["mode"] = "pair", ["session"] = sessionId, ["deviceId"] = Identity.DeviceId,
                ["name"] = Identity.Name, ["platform"] = Identity.Platform, ["eph"] = ephB64, ["nonce"] = nonceC,
                ["proof"] = proof, ["port"] = Settings.ListenPort,
            });
            conn.Client.ReceiveTimeout = 8000;
            var f = conn.Frames.Read() ?? throw new IOException("no reply from host");
            var o = FrameStream.ToJson(f);
            if (f.Type == Msg.AuthFail)
            {
                var reason = o.Str("reason", "failed");
                Safe(() => _listener?.OnPairingResult(false, null, reason == "bad-code" ? "wrong code" : reason));
                conn.Close(); return null;
            }
            if (f.Type != Msg.Hello || o.Str("mode") != "pair") throw new IOException("unexpected reply");
            var expected = Crypto.HmacHex(Encoding.UTF8.GetBytes(code), $"swavo-pair-v1|server|{sessionId}|{fpServer}|{fpClient}|{o.Str("eph")}|{o.Str("nonce")}|{ephB64}|{nonceC}");
            if (!Crypto.ConstEqStr(expected, o.Str("proof"))) throw new IOException("host failed verification");
            var shared = Crypto.Ecdh(eph, o.Str("eph"));
            var linkKey = Crypto.Hkdf(shared, Encoding.UTF8.GetBytes(sessionId), Encoding.UTF8.GetBytes("swavo-link-v1"), 32);
            var peer = new PeerRecord(o.Str("deviceId"), o.Str("name"), o.Str("platform"), fpServer, Crypto.Hex(linkKey), Now, address, o.Int("port", port), Now);
            try { conn.Frames.WriteJson(Msg.AuthOk, new JsonObject()); } catch { }
            AddOrUpdatePeer(peer);
            Safe(() => _listener?.OnPairingResult(true, peer, ""));
            Safe(() => _listener?.OnPaired(peer));
            try { conn.Close(); } catch { }
            new Thread(() => MaybeConnect(peer)) { IsBackground = true }.Start();
            return peer;
        }
        catch (Exception e)
        {
            try { conn?.Close(); } catch { }
            Safe(() => _listener?.OnPairingResult(false, null, e.Message));
            return null;
        }
    }

    private void AddOrUpdatePeer(PeerRecord peer)
    {
        lock (_stateLock)
        {
            Peers.RemoveAll(p => p.DeviceId == peer.DeviceId);
            Peers.Add(peer);
            Store.SavePeers(Peers);
        }
        Safe(() => _listener?.OnPeersChanged(Peers.ToList()));
    }

    public void RevokePeer(string deviceId)
    {
        // Removing the peer and grabbing its link happens under the state lock that OnLinkReady also
        // uses, so a handshake finishing at the same moment cannot leave an orphan link behind.
        Link? toClose;
        bool removed;
        lock (_stateLock)
        {
            removed = Peers.RemoveAll(p => p.DeviceId == deviceId) > 0;
            if (removed) Store.SavePeers(Peers);
            _links.TryGetValue(deviceId, out toClose);
        }
        if (toClose != null) LinkClosed(toClose);
        if (removed)
        {
            Safe(() => _listener?.OnPeersChanged(Peers.ToList()));
            Safe(() => _listener?.OnLog("revoked " + deviceId));
        }
    }

    // ------------------------------------------------------------------ links

    private void HandleLinkServer(TlsConn conn, JsonObject hello)
    {
        var deviceId = hello.Str("deviceId");
        var peer = Peers.FirstOrDefault(p => p.DeviceId == deviceId);
        if (peer == null || !Crypto.ConstEqStr(peer.Fingerprint, conn.RemoteFingerprint))
        {
            try { conn.Frames.WriteJson(Msg.AuthFail, new JsonObject { ["reason"] = "unknown-device" }); } catch { }
            Safe(() => _listener?.OnLog($"rejected link from unknown device {deviceId}"));
            conn.Close(); return;
        }
        var nonceC = hello.Str("nonce");
        var nonceS = Crypto.RandomHex(16);
        var key = Crypto.Unhex(peer.LinkKey);
        var transcript = $"{conn.RemoteFingerprint}|{Identity.Fingerprint}";
        var serverProof = Crypto.HmacHex(key, $"swavo-auth-v1|server|{nonceC}|{nonceS}|{transcript}");
        conn.Frames.WriteJson(Msg.AuthChallenge, new JsonObject { ["nonce"] = nonceS, ["proof"] = serverProof });
        conn.Client.ReceiveTimeout = 8000;
        Frame? f;
        try { f = conn.Frames.Read(); } catch { f = null; }
        if (f == null || f.Type != Msg.AuthProof)
        {
            try { conn.Frames.WriteJson(Msg.AuthFail, new JsonObject { ["reason"] = "bad-proof" }); } catch { }
            conn.Close(); return;
        }
        conn.Client.ReceiveTimeout = 0;
        var expected = Crypto.HmacHex(key, $"swavo-auth-v1|client|{nonceC}|{nonceS}|{transcript}");
        if (!Crypto.ConstEqStr(expected, FrameStream.ToJson(f).Str("proof")))
        {
            try { conn.Frames.WriteJson(Msg.AuthFail, new JsonObject { ["reason"] = "bad-proof" }); } catch { }
            conn.Close(); return;
        }
        conn.Frames.WriteJson(Msg.AuthOk, new JsonObject { ["deviceId"] = Identity.DeviceId, ["name"] = Identity.Name, ["platform"] = Identity.Platform });
        lock (_stateLock)
        {
            peer.Name = hello.Str("name", peer.Name);
            peer.Platform = hello.Str("platform", peer.Platform);
            peer.LastAddress = conn.RemoteAddress;
            peer.LastPort = hello.Int("port", peer.LastPort);
            peer.LastSeen = Now;
            Store.SavePeers(Peers);
        }
        OnLinkReady(new Link(peer, conn, false));
    }

    private void HandleLinkClient(PeerRecord peer)
    {
        var address = peer.LastAddress ?? throw new IOException("no address");
        var conn = Tls.Connect(address, peer.LastPort, Identity, 4000);
        if (!Crypto.ConstEqStr(conn.RemoteFingerprint, peer.Fingerprint))
        {
            conn.Close();
            throw new IOException("certificate mismatch");
        }
        var nonceC = Crypto.RandomHex(16);
        conn.Frames.WriteJson(Msg.Hello, new JsonObject
        {
            ["v"] = Protocol.Version, ["mode"] = "link", ["deviceId"] = Identity.DeviceId, ["name"] = Identity.Name,
            ["platform"] = Identity.Platform, ["nonce"] = nonceC, ["port"] = Settings.ListenPort,
        });
        conn.Client.ReceiveTimeout = 8000;
        var f1 = conn.Frames.Read();
        if (f1 == null) { conn.Close(); throw new IOException("no challenge"); }
        var o1 = FrameStream.ToJson(f1);
        if (f1.Type != Msg.AuthChallenge) { conn.Close(); throw new IOException(o1.Str("reason", "rejected")); }
        var nonceS = o1.Str("nonce");
        var key = Crypto.Unhex(peer.LinkKey);
        var transcript = $"{Identity.Fingerprint}|{peer.Fingerprint}";
        var expectedS = Crypto.HmacHex(key, $"swavo-auth-v1|server|{nonceC}|{nonceS}|{transcript}");
        if (!Crypto.ConstEqStr(expectedS, o1.Str("proof"))) { conn.Close(); throw new IOException("server authentication failed"); }
        var proofC = Crypto.HmacHex(key, $"swavo-auth-v1|client|{nonceC}|{nonceS}|{transcript}");
        conn.Frames.WriteJson(Msg.AuthProof, new JsonObject { ["proof"] = proofC });
        var f2 = conn.Frames.Read();
        if (f2 == null) { conn.Close(); throw new IOException("no auth result"); }
        if (f2.Type != Msg.AuthOk) { conn.Close(); throw new IOException(FrameStream.ToJson(f2).Str("reason", "rejected")); }
        conn.Client.ReceiveTimeout = 0;
        lock (_stateLock)
        {
            peer.LastSeen = Now;
            Store.SavePeers(Peers);
        }
        OnLinkReady(new Link(peer, conn, true));
    }

    private void MaybeConnect(PeerRecord peer)
    {
        if (!_running || _links.ContainsKey(peer.DeviceId)) return;
        if (string.IsNullOrEmpty(peer.LastAddress)) return;
        // Only the device with the smaller id dials. That prevents two paired devices from opening
        // two links at the same moment and dropping both.
        if (string.CompareOrdinal(Identity.DeviceId, peer.DeviceId) > 0) return;
        if (!_connecting.TryAdd(peer.DeviceId, 0)) return;
        new Thread(() =>
        {
            try
            {
                if (_running && !_links.ContainsKey(peer.DeviceId)) HandleLinkClient(peer);
            }
            catch (Exception e)
            {
                Safe(() => _listener?.OnLog($"connect {peer.Name} failed: {e.Message}"));
            }
            finally { _connecting.TryRemove(peer.DeviceId, out _); }
        }) { IsBackground = true }.Start();
    }

    public bool ConnectPeer(string deviceId)
    {
        var peer = Peers.FirstOrDefault(p => p.DeviceId == deviceId);
        if (peer == null) return false;
        if (_links.ContainsKey(deviceId)) return true;
        try { HandleLinkClient(peer); return true; } catch { return false; }
    }

    private void OnLinkReady(Link newLink)
    {
        var rejected = false;
        lock (_stateLock)
        {
            var known = Peers.FirstOrDefault(p => p.DeviceId == newLink.Peer.DeviceId);
            _links.TryGetValue(newLink.Peer.DeviceId, out var existing);
            if (known == null || !Crypto.ConstEqStr(known.Fingerprint, newLink.Peer.Fingerprint))
            {
                rejected = true; // revoked while the handshake was running
            }
            else if (existing != null && existing.Alive && !ReferenceEquals(existing, newLink))
            {
                rejected = true; // duplicate link, keep the one that is already up
            }
            else
            {
                _links[newLink.Peer.DeviceId] = newLink;
                newLink.Peer.LastSeen = Now;
                Store.SavePeers(Peers);
            }
        }
        if (rejected)
        {
            newLink.Close();
            Safe(() => _listener?.OnLog($"dropped link for {newLink.Peer.Name}"));
            return;
        }
        new Thread(() => ReadLoop(newLink)) { IsBackground = true, Name = "swavo-read" }.Start();
        Safe(() => _listener?.OnConnection(newLink.Peer, true));
        Safe(() => _listener?.OnLog($"connected: {newLink.Peer.Name} ({(newLink.Client ? "out" : "in")})"));
    }

    private void ReadLoop(Link link)
    {
        try
        {
            while (link.Alive)
            {
                var f = link.Frames.Read();
                if (f == null) break;
                link.LastRead = Now;
                Dispatch(link, f);
            }
        }
        catch { }
        finally { LinkClosed(link); }
    }

    private void Dispatch(Link link, Frame f)
    {
        switch (f.Type)
        {
            case Msg.Ping:
                link.SendJson(Msg.Pong, new JsonObject { ["n"] = FrameStream.ToJson(f).Lng("n") });
                break;
            case Msg.Pong: break;
            case Msg.Offer: HandleOffer(link, FrameStream.ToJson(f)); break;
            case Msg.Chunk: HandleChunk(link, f.Payload); break;
            case Msg.ItemDone: HandleItemDone(link, FrameStream.ToJson(f)); break;
            case Msg.TransferDone: HandleTransferDone(link, FrameStream.ToJson(f)); break;
            case Msg.Cancel: HandleCancel(link, FrameStream.ToJson(f)); break;
            case Msg.GalleryList: HandleGalleryList(link, FrameStream.ToJson(f)); break;
            case Msg.ThumbReq: HandleThumbReq(link, FrameStream.ToJson(f)); break;
            case Msg.MoveCatsReq: HandleMoveCats(link, FrameStream.ToJson(f)); break;
            case Msg.MoveItemsReq: HandleMoveItems(link, FrameStream.ToJson(f)); break;
            case Msg.PullReq: HandlePullReq(link, FrameStream.ToJson(f)); break;
            case Msg.AccountsReq: HandleAccountsReq(link, FrameStream.ToJson(f)); break;
            case Msg.ClipPush: HandleClipPush(link, FrameStream.ToJson(f)); break;
            case Msg.Accept:
            case Msg.Reject:
            case Msg.ItemResult:
            case Msg.PullFail:
            case Msg.PullOk:
            case Msg.ClipAck:
            case Msg.ScreenNotify:
            case Msg.Thumb:
            case Msg.ThumbFail:
            case Msg.GalleryPage:
            case Msg.MoveCats:
            case Msg.MoveItems:
            case Msg.Accounts:
                HandleControl(link, f.Type, FrameStream.ToJson(f));
                break;
            default: break; // unknown message types are ignored so future versions can add messages
        }
    }

    private void LinkClosed(Link link)
    {
        if (!link.Alive)
        {
            _links.TryRemove(new KeyValuePair<string, Link>(link.Peer.DeviceId, link));
            return;
        }
        link.Close();
        _links.TryRemove(new KeyValuePair<string, Link>(link.Peer.DeviceId, link));
        var st = link.ActiveIncoming;
        if (st != null)
        {
            AbortIncomingFiles(st);
            link.ActiveIncoming = null;
            st.Record.Status = TransferStatus.Paused;
            PersistTransfers();
            Safe(() => _listener?.OnTransfer(st.Record));
        }
        Safe(() => _listener?.OnConnection(link.Peer, false));
    }

    public bool IsConnected(string peerId) => _links.TryGetValue(peerId, out var l) && l.Alive;
    public List<string> ConnectedPeers() => _links.Keys.ToList();

    // ------------------------------------------------------------------ settings and paths

    public void UpdateSettings(Action<Settings> change)
    {
        lock (_stateLock)
        {
            change(Settings);
            if (string.IsNullOrWhiteSpace(Settings.DeviceName)) Settings.DeviceName = "SWAVO device";
            Store.SaveSettings(Settings);
            Identity.Name = Settings.DeviceName;
        }
        new Thread(() => { try { BroadcastAnnounce(); } catch { } }) { IsBackground = true }.Start();
    }

    public string DestRoot()
    {
        var d = string.IsNullOrEmpty(Settings.DestDir) ? Path.Combine(Store.Dir, "received") : Settings.DestDir;
        Directory.CreateDirectory(d);
        return Path.GetFullPath(d);
    }

    public string ScreenshotDir()
    {
        var d = string.IsNullOrEmpty(Settings.ScreenshotDir) ? Path.Combine(DestRoot(), "Screenshots") : Settings.ScreenshotDir;
        Directory.CreateDirectory(d);
        return Path.GetFullPath(d);
    }

    // ------------------------------------------------------------------ discovery

    private JsonObject AnnounceJson() => new()
    {
        ["swavo"] = "swavo", ["v"] = Protocol.Version, ["t"] = "announce", ["deviceId"] = Identity.DeviceId,
        ["name"] = Identity.Name, ["platform"] = Identity.Platform, ["port"] = Settings.ListenPort,
        ["pairing"] = _pairSession?.SessionId ?? "",
    };

    private void DiscoveryLoop()
    {
        try
        {
            var udp = new UdpClient();
            udp.Client.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.ReuseAddress, true);
            udp.EnableBroadcast = true;
            udp.Client.Bind(new IPEndPoint(IPAddress.Any, Settings.DiscoveryPort));
            udp.Client.ReceiveTimeout = 1000;
            _discovery = udp;
            var lastAnnounce = 0L;
            while (_running)
            {
                try
                {
                    if (Now - lastAnnounce > 2000) { lastAnnounce = Now; SendAnnounce(udp); }
                    var remote = new IPEndPoint(IPAddress.Any, 0);
                    var data = udp.Receive(ref remote);
                    HandleDatagram(data, remote, udp);
                }
                catch (SocketException)
                {
                    if (!_running) break;
                }
                catch { if (!_running) break; }
            }
        }
        catch (Exception e)
        {
            Safe(() => _listener?.OnLog("discovery stopped: " + e.Message));
        }
    }

    private void SendAnnounce(UdpClient udp)
    {
        var bytes = Encoding.UTF8.GetBytes(AnnounceJson().ToJsonString());
        var targets = new HashSet<IPAddress>();
        try
        {
            foreach (var ni in System.Net.NetworkInformation.NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != System.Net.NetworkInformation.OperationalStatus.Up) continue;
                if (ni.NetworkInterfaceType == System.Net.NetworkInformation.NetworkInterfaceType.Loopback) continue;
                foreach (var ua in ni.GetIPProperties().UnicastAddresses)
                {
                    if (ua.Address.AddressFamily != AddressFamily.InterNetwork || ua.IPv4Mask == null) continue;
                    var ip = ua.Address.GetAddressBytes();
                    var mask = ua.IPv4Mask.GetAddressBytes();
                    var bcast = new byte[4];
                    for (var i = 0; i < 4; i++) bcast[i] = (byte)(ip[i] | ~mask[i]);
                    targets.Add(new IPAddress(bcast));
                }
            }
        }
        catch { }
        targets.Add(IPAddress.Broadcast);
        foreach (var t in targets)
        {
            try { udp.Send(bytes, bytes.Length, new IPEndPoint(t, Settings.DiscoveryPort)); } catch { }
        }
    }

    private void BroadcastAnnounce()
    {
        try
        {
            using var udp = new UdpClient();
            udp.EnableBroadcast = true;
            SendAnnounce(udp);
        }
        catch { }
    }

    private void HandleDatagram(byte[] data, IPEndPoint remote, UdpClient udp)
    {
        JsonObject o;
        try { o = JsonNode.Parse(data)?.AsObject() ?? new JsonObject(); } catch { return; }
        if (o.Str("swavo") != "swavo") return;
        var deviceId = o.Str("deviceId");
        if (deviceId.Length == 0 || deviceId == Identity.DeviceId) return;
        var address = remote.Address.ToString();
        if (o.Str("t") == "probe")
        {
            try
            {
                var reply = Encoding.UTF8.GetBytes(AnnounceJson().ToJsonString());
                udp.Send(reply, reply.Length, new IPEndPoint(remote.Address, remote.Port));
            }
            catch { }
            return;
        }
        if (o.Str("t") != "announce") return;
        var device = new DeviceInfo(deviceId, o.Str("name"), o.Str("platform"));
        var port = o.Int("port", Protocol.ListenPort);
        var pairing = o.Str("pairing").Length == 0 ? null : o.Str("pairing");
        var peer = Peers.FirstOrDefault(p => p.DeviceId == deviceId);
        if (peer != null)
        {
            var changed = peer.LastAddress != address || peer.LastPort != port;
            lock (_stateLock)
            {
                peer.LastAddress = address;
                peer.LastPort = port;
                if (changed) Store.SavePeers(Peers);
            }
            if (!_links.ContainsKey(deviceId)) MaybeConnect(peer);
        }
        _nearby[deviceId] = new NearbyDevice(device, address, port, pairing, peer != null, Now);
        if (pairing != null && peer == null) Safe(() => _listener?.OnPairingAnnounce(device, address, port, pairing));
    }

    public List<NearbyDevice> Nearby() => _nearby.Values.OrderBy(n => n.Device.Name).ToList();

    // ------------------------------------------------------------------ transfer helpers

    private void PersistTransfers()
    {
        lock (_stateLock)
        {
            while (Transfers.Count > 200) Transfers.RemoveAt(0);
            Store.SaveTransfers(Transfers);
        }
    }

    private TransferRecord? FindTransfer(string id)
    {
        lock (_stateLock) return Transfers.FirstOrDefault(t => t.Id == id);
    }

    private void AddTransfer(TransferRecord record)
    {
        lock (_stateLock)
        {
            Transfers.RemoveAll(t => t.Id == record.Id);
            Transfers.Add(record);
        }
        PersistTransfers();
        Safe(() => _listener?.OnTransfer(record));
    }

    private (string Target, string RelForManifest) TargetFor(string kind, string rel, string name)
    {
        if (kind == "screenshot")
        {
            var root = Path.GetFullPath(ScreenshotDir()).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
            var safe = Paths.SafeSegment(name);
            var t = Path.GetFullPath(Path.Combine(root, safe));
            if (!t.StartsWith(root, StringComparison.Ordinal)) throw new IOException("unsafe path");
            return (t, safe);
        }
        {
            var root = Path.GetFullPath(DestRoot()).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
            var t = Path.GetFullPath(Path.Combine(root, rel));
            if (!t.StartsWith(root, StringComparison.OrdinalIgnoreCase)) throw new IOException("unsafe path");
            return (t, rel);
        }
    }

    private ITransferSource? SourceFor(TransferItemState item)
    {
        if (_sourceCache.TryGetValue(item.Src, out var cached)) return cached;
        if (item.Src.Length == 0) return null;
        var resolved = SourceResolver?.Invoke(item.Src);
        if (resolved != null) return resolved;
        return File.Exists(item.Src) ? new FileSource(item.Src, item.RelPath) : null;
    }

    // ------------------------------------------------------------------ transfers: sending

    public TransferRecord QueueTransfer(string peerId, string kind, List<ITransferSource> sources, string? forcedId = null)
    {
        var record = new TransferRecord(forcedId ?? Guid.NewGuid().ToString(), peerId, Peers.FirstOrDefault(p => p.DeviceId == peerId)?.Name ?? "", "out", kind, Now);
        for (var i = 0; i < sources.Count; i++)
        {
            var s = sources[i];
            var item = new TransferItemState(i, s.Name, Paths.SafeRel(s.RelPath) ?? Paths.SafeSegment(s.Name), s.Size, s.Mtime) { Src = s.Ref };
            record.Items.Add(item);
            _sourceCache[s.Ref] = s;
        }
        AddTransfer(record);
        new Thread(() => PumpOutgoing(record.Id)) { IsBackground = true }.Start();
        return record;
    }

    private void PumpOutgoing(string transferId)
    {
        while (_running)
        {
            var record = FindTransfer(transferId);
            if (record == null) return;
            if (record.Status is TransferStatus.Cancelled or TransferStatus.Done or TransferStatus.Partial or TransferStatus.Failed) return;
            if (!_links.TryGetValue(record.PeerId, out var link) || !link.Alive)
            {
                if (record.Status != TransferStatus.Paused && record.Status != TransferStatus.Queued)
                {
                    record.Status = TransferStatus.Paused;
                    PersistTransfers();
                    Safe(() => _listener?.OnTransfer(record));
                }
                Thread.Sleep(150);
                continue;
            }
            try
            {
                if (!Monitor.TryEnter(link.OutLock, 400)) continue;
                try { RunOutgoing(link, record); }
                finally { Monitor.Exit(link.OutLock); }
                if (record.Status is TransferStatus.Cancelled or TransferStatus.Done or TransferStatus.Partial or TransferStatus.Failed) return;
            }
            catch
            {
                if (record.Status == TransferStatus.Cancelled) { FinishTransfer(record, TransferStatus.Cancelled, "cancelled"); return; }
                record.Status = TransferStatus.Paused;
                record.Error = "";
                PersistTransfers();
                Safe(() => _listener?.OnTransfer(record));
                Thread.Sleep(250);
            }
        }
    }

    private void RunOutgoing(Link link, TransferRecord record)
    {
        var pending = record.Items.Where(i => i.Status != ItemStatus.Done && i.Status != ItemStatus.Skipped).ToList();
        if (pending.Count == 0)
        {
            try { link.SendJson(Msg.TransferDone, new JsonObject { ["id"] = record.Id }); } catch { }
            FinishTransfer(record, TransferStatus.Done, "");
            return;
        }
        var offer = new JsonObject
        {
            ["id"] = record.Id, ["kind"] = record.Kind,
            ["items"] = pending.ToJsonArray(i => new JsonObject { ["i"] = i.Index, ["name"] = i.Name, ["rel"] = i.RelPath, ["size"] = i.Size, ["mtime"] = i.Mtime }),
        };
        link.SendJson(Msg.Offer, offer);
        record.Status = TransferStatus.Active;
        record.Error = "";
        PersistTransfers();
        Safe(() => _listener?.OnTransfer(record));

        var resp = link.AwaitControl(600_000, c => c.Json.Str("id") == record.Id && (c.Type == Msg.Accept || c.Type == Msg.Reject))
                   ?? throw new IOException("no answer to offer");
        if (resp.Type == Msg.Reject)
        {
            FinishTransfer(record, TransferStatus.Failed, resp.Json.Str("reason", "declined"));
            return;
        }
        var accepts = new Dictionary<int, JsonObject>();
        foreach (var a in resp.Json.Arr("items").Objects()) accepts[a.Int("i")] = a;

        foreach (var item in pending)
        {
            if (record.Status == TransferStatus.Cancelled) return;
            if (!accepts.TryGetValue(item.Index, out var acc))
            {
                item.Status = ItemStatus.Failed; item.Error = "not accepted"; PersistTransfers(); Safe(() => _listener?.OnTransfer(record));
                continue;
            }
            if (acc.Bool("skip"))
            {
                item.Status = ItemStatus.Skipped; item.Bytes = item.Size; item.Error = ""; PersistTransfers(); Safe(() => _listener?.OnTransfer(record));
                continue;
            }
            var src = SourceFor(item);
            if (src == null)
            {
                item.Status = ItemStatus.Failed; item.Error = "source missing"; PersistTransfers(); Safe(() => _listener?.OnTransfer(record));
                continue;
            }
            var offset = Math.Clamp(acc.Lng("offset"), 0, item.Size);
            item.Status = ItemStatus.Active;
            item.Bytes = offset;
            item.Error = "";
            PersistTransfers();
            Safe(() => _listener?.OnTransfer(record));
            using var digest = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            var lastNotify = 0L;
            using (var full = src.Open(0))
            {
                var pos = 0L;
                var buf = new byte[Protocol.ChunkSize];
                if (offset > 0)
                {
                    while (pos < offset)
                    {
                        var n = full.Read(buf, 0, (int)Math.Min(buf.Length, offset - pos));
                        if (n <= 0) throw new IOException("source shrank");
                        digest.AppendData(buf, 0, n);
                        pos += n;
                    }
                }
                while (pos < item.Size)
                {
                    if (record.Status == TransferStatus.Cancelled || !link.Alive) throw new IOException("cancelled");
                    var n = full.Read(buf, 0, (int)Math.Min(buf.Length, item.Size - pos));
                    if (n <= 0) throw new IOException("source shrank");
                    digest.AppendData(buf, 0, n);
                    var header = ChunkHeader(record.Id, item.Index, pos);
                    var payload = new byte[header.Length + n];
                    Buffer.BlockCopy(header, 0, payload, 0, header.Length);
                    Buffer.BlockCopy(buf, 0, payload, header.Length, n);
                    link.Send(Msg.Chunk, payload);
                    pos += n;
                    item.Bytes = pos;
                    var now = Now;
                    if (now - lastNotify > 200)
                    {
                        lastNotify = now;
                        Safe(() => _listener?.OnTransfer(record));
                    }
                }
            }
            var sha = Crypto.Hex(digest.GetHashAndReset());
            link.SendJson(Msg.ItemDone, new JsonObject { ["id"] = record.Id, ["i"] = item.Index, ["sha256"] = sha });
            var res = link.AwaitControl(120_000, c => c.Type == Msg.ItemResult && c.Json.Str("id") == record.Id && c.Json.Int("i") == item.Index)
                      ?? throw new IOException("no item result");
            if (res.Json.Bool("ok"))
            {
                item.Status = ItemStatus.Done;
                item.Sha256 = res.Json.Str("sha256", sha);
                item.Path = res.Json.Str("path");
                item.Bytes = item.Size;
                item.Error = "";
            }
            else
            {
                item.Status = ItemStatus.Failed;
                item.Error = res.Json.Str("error", "failed");
            }
            PersistTransfers();
            Safe(() => _listener?.OnTransfer(record));
        }
        if (record.Status == TransferStatus.Cancelled) return;
        try { link.SendJson(Msg.TransferDone, new JsonObject { ["id"] = record.Id }); } catch { }
        var allDone = record.Items.All(i => i.Status == ItemStatus.Done || i.Status == ItemStatus.Skipped);
        var status = allDone ? TransferStatus.Done : record.DoneCount > 0 ? TransferStatus.Partial : TransferStatus.Failed;
        FinishTransfer(record, status, status == TransferStatus.Failed ? record.Items.FirstOrDefault(i => i.Error.Length > 0)?.Error ?? "" : "");
    }

    private void FinishTransfer(TransferRecord record, string status, string error)
    {
        record.Status = status;
        if (error.Length > 0) record.Error = error;
        foreach (var item in record.Items) _sourceCache.TryRemove(item.Src, out _);
        PersistTransfers();
        Safe(() => _listener?.OnTransfer(record));
    }

    private static byte[] ChunkHeader(string id, int index, long offset)
    {
        var idBytes = Encoding.UTF8.GetBytes(id);
        var outBuf = new byte[2 + idBytes.Length + 2 + 8];
        BinaryPrimitives.WriteUInt16BigEndian(outBuf.AsSpan(0, 2), (ushort)idBytes.Length);
        Buffer.BlockCopy(idBytes, 0, outBuf, 2, idBytes.Length);
        var p = 2 + idBytes.Length;
        BinaryPrimitives.WriteUInt16BigEndian(outBuf.AsSpan(p, 2), (ushort)index);
        BinaryPrimitives.WriteInt64BigEndian(outBuf.AsSpan(p + 2, 8), offset);
        return outBuf;
    }

    public void CancelTransfer(string id)
    {
        var record = FindTransfer(id);
        if (record == null || record.Status == TransferStatus.Done || record.Status == TransferStatus.Cancelled) return;
        record.Status = TransferStatus.Cancelled;
        record.Error = "cancelled";
        if (_links.TryGetValue(record.PeerId, out var link))
        {
            try { link.SendJson(Msg.Cancel, new JsonObject { ["id"] = id }); } catch { }
        }
        PersistTransfers();
        Safe(() => _listener?.OnTransfer(record));
    }

    public TransferRecord? RetryTransfer(string id)
    {
        var old = FindTransfer(id);
        if (old == null) return null;
        var failed = old.Items.Where(i => i.Status is ItemStatus.Failed or ItemStatus.Pending or ItemStatus.Active or ItemStatus.Cancelled).ToList();
        if (failed.Count == 0) return null;
        var record = new TransferRecord(Guid.NewGuid().ToString(), old.PeerId, old.PeerName, "out", old.Kind, Now);
        for (var n = 0; n < failed.Count; n++)
        {
            var it = failed[n];
            record.Items.Add(new TransferItemState(n, it.Name, it.RelPath, it.Size, it.Mtime) { Src = it.Src });
        }
        AddTransfer(record);
        new Thread(() => PumpOutgoing(record.Id)) { IsBackground = true }.Start();
        return record;
    }

    // ------------------------------------------------------------------ transfers: receiving

    private void HandleOffer(Link link, JsonObject o)
    {
        var id = o.Str("id");
        var kind = o.Str("kind", "file");
        var offerItems = o.Arr("items").Objects().ToList();
        var indexes = offerItems.Select(it => it.Int("i")).ToHashSet();
        TransferRecord record;
        var existing = FindTransfer(id);
        if (existing != null && existing.Direction == "in")
        {
            record = existing;
            record.Kind = kind;
            record.PeerId = link.Peer.DeviceId;
            record.PeerName = link.Peer.Name;
            record.Error = "";
            foreach (var it in offerItems)
            {
                var i = it.Int("i");
                var cur = record.Items.FirstOrDefault(x => x.Index == i);
                if (cur == null) record.Items.Add(new TransferItemState(i, it.Str("name"), it.Str("rel"), it.Lng("size"), it.Lng("mtime")));
                else { cur.Name = it.Str("name"); cur.RelPath = it.Str("rel"); cur.Size = it.Lng("size"); cur.Mtime = it.Lng("mtime"); }
            }
            record.Items.Sort((a, b) => a.Index.CompareTo(b.Index));
            PersistTransfers();
            Safe(() => _listener?.OnTransfer(record));
        }
        else
        {
            record = new TransferRecord(id, link.Peer.DeviceId, link.Peer.Name, "in", kind, Now);
            foreach (var it in offerItems) record.Items.Add(new TransferItemState(it.Int("i"), it.Str("name"), it.Str("rel"), it.Lng("size"), it.Lng("mtime")));
            AddTransfer(record);
        }
        var auto = Settings.AutoAcceptFiles || _expectedIncoming.TryRemove(id, out _);
        if (auto) AcceptIncoming(link, record, indexes);
        else
        {
            _pendingOffers[id] = new PendingOffer(record, link, indexes);
            Safe(() => _listener?.OnOffer(record));
        }
    }

    public void RespondToOffer(string id, bool accept)
    {
        if (!_pendingOffers.TryRemove(id, out var p)) return;
        if (!p.Link.Alive) return;
        if (accept) AcceptIncoming(p.Link, p.Record, p.Indexes);
        else
        {
            try { p.Link.SendJson(Msg.Reject, new JsonObject { ["id"] = id, ["reason"] = "declined" }); } catch { }
            p.Record.Status = TransferStatus.Cancelled;
            p.Record.Error = "declined";
            PersistTransfers();
            Safe(() => _listener?.OnTransfer(p.Record));
        }
    }

    public List<TransferRecord> PendingOffers() => _pendingOffers.Values.Select(p => p.Record).ToList();

    private void AcceptIncoming(Link link, TransferRecord record, HashSet<int> indexes)
    {
        try
        {
            var state = new IncomingState(record);
            var acceptItems = new JsonArray();
            var partialDir = Path.Combine(DestRoot(), ".swavo-partial", record.Id);
            foreach (var item in record.Items.Where(i => indexes.Contains(i.Index)))
            {
                var rel = Paths.SafeRel(item.RelPath.Length == 0 ? item.Name : item.RelPath) ?? throw new IOException("bad path");
                item.RelPath = rel;
                var (target, manifestRel) = TargetFor(record.Kind, rel, item.Name);
                var same = File.Exists(target) && new FileInfo(target).Length == item.Size &&
                           Math.Abs(new DateTimeOffset(File.GetLastWriteTimeUtc(target)).ToUnixTimeMilliseconds() - item.Mtime) <= 2000;
                var inManifest = File.Exists(target) && Manifest.Any(m => m.Rel == manifestRel && m.Size == item.Size && m.Mtime == item.Mtime);
                if (same || inManifest)
                {
                    item.Status = ItemStatus.Skipped;
                    item.Bytes = item.Size;
                    item.Path = target;
                    acceptItems.Add(new JsonObject { ["i"] = item.Index, ["skip"] = true });
                    continue;
                }
                if (File.Exists(target))
                {
                    target = Paths.UniqueTarget(Path.GetDirectoryName(target)!, Path.GetFileName(target));
                    if (record.Kind == "screenshot") manifestRel = Path.GetFileName(target);
                    else manifestRel = Path.GetRelativePath(DestRoot(), target).Replace('\\', '/');
                }
                Directory.CreateDirectory(partialDir);
                var part = Path.Combine(partialDir, $"{item.Index}_{item.Size}.part");
                if (File.Exists(part) && new FileInfo(part).Length > item.Size) File.Delete(part);
                var offset = File.Exists(part) ? Math.Min(new FileInfo(part).Length, item.Size) : 0L;
                item.Status = ItemStatus.Active;
                item.Bytes = offset;
                state.Files[item.Index] = new IncomingFile(item, part, target, manifestRel) { Written = offset };
                acceptItems.Add(new JsonObject { ["i"] = item.Index, ["offset"] = offset });
            }
            lock (link) { link.ActiveIncoming = state; }
            record.Status = TransferStatus.Active;
            record.Error = "";
            PersistTransfers();
            Safe(() => _listener?.OnTransfer(record));
            link.SendJson(Msg.Accept, new JsonObject { ["id"] = record.Id, ["items"] = acceptItems });
        }
        catch (Exception e)
        {
            try { link.SendJson(Msg.Reject, new JsonObject { ["id"] = record.Id, ["reason"] = "cannot write: " + e.Message }); } catch { }
            record.Status = TransferStatus.Failed;
            record.Error = e.Message;
            PersistTransfers();
            Safe(() => _listener?.OnTransfer(record));
        }
    }

    private void HandleChunk(Link link, byte[] payload)
    {
        if (payload.Length < 12) return;
        var state = link.ActiveIncoming;
        if (state == null || state.Aborted) return;
        var idLen = BinaryPrimitives.ReadUInt16BigEndian(payload.AsSpan(0, 2));
        if (payload.Length < 2 + idLen + 10) return;
        var id = Encoding.UTF8.GetString(payload, 2, idLen);
        if (id != state.Record.Id) return;
        var p = 2 + idLen;
        var index = BinaryPrimitives.ReadUInt16BigEndian(payload.AsSpan(p, 2));
        p += 2;
        var offset = BinaryPrimitives.ReadInt64BigEndian(payload.AsSpan(p, 8));
        p += 8;
        if (!state.Files.TryGetValue(index, out var file)) return;
        if (file.Written != offset)
        {
            state.Aborted = true;
            file.Item.Status = ItemStatus.Failed;
            file.Item.Error = "stream out of sync";
            PersistTransfers();
            Safe(() => _listener?.OnTransfer(state.Record));
            return;
        }
        try
        {
            if (file.Out == null)
            {
                var digest = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
                if (offset > 0 && File.Exists(file.Part))
                {
                    using var ins = File.OpenRead(file.Part);
                    var buf = new byte[Protocol.ChunkSize];
                    var left = offset;
                    while (left > 0)
                    {
                        var n = ins.Read(buf, 0, (int)Math.Min(buf.Length, left));
                        if (n <= 0) break;
                        digest.AppendData(buf, 0, n);
                        left -= n;
                    }
                }
                file.Digest = digest;
                Directory.CreateDirectory(Path.GetDirectoryName(file.Part)!);
                file.Out = new FileStream(file.Part, FileMode.OpenOrCreate, FileAccess.Write, FileShare.None);
                file.Out.Seek(offset, SeekOrigin.Begin);
            }
            file.Out.Write(payload, p, payload.Length - p);
            file.Digest!.AppendData(payload, p, payload.Length - p);
            file.Written += payload.Length - p;
            file.Item.Bytes = file.Written;
            var now = Now;
            if (now - state.LastNotify > 200)
            {
                state.LastNotify = now;
                PersistTransfers();
                Safe(() => _listener?.OnTransfer(state.Record));
            }
        }
        catch (Exception e)
        {
            state.Aborted = true;
            file.Item.Status = ItemStatus.Failed;
            file.Item.Error = e.Message;
            try { file.Out?.Close(); } catch { }
            file.Out = null;
            PersistTransfers();
            Safe(() => _listener?.OnTransfer(state.Record));
        }
    }

    private static string Sha256File(string path)
    {
        using var fs = File.OpenRead(path);
        return Crypto.Hex(SHA256.HashData(fs));
    }

    private void HandleItemDone(Link link, JsonObject o)
    {
        var id = o.Str("id");
        var index = o.Int("i");
        var state = link.ActiveIncoming;
        if (state == null || state.Record.Id != id)
        {
            try { link.SendJson(Msg.ItemResult, new JsonObject { ["id"] = id, ["i"] = index, ["ok"] = false, ["error"] = "no active transfer" }); } catch { }
            return;
        }
        if (!state.Files.TryGetValue(index, out var file))
        {
            try { link.SendJson(Msg.ItemResult, new JsonObject { ["id"] = id, ["i"] = index, ["ok"] = false, ["error"] = "unknown item" }); } catch { }
            return;
        }
        var item = file.Item;
        try
        {
            try { file.Out?.Close(); } catch { }
            file.Out = null;
            var computed = file.Digest != null ? Crypto.Hex(file.Digest.GetHashAndReset()) : Sha256File(file.Part);
            var expected = o.Str("sha256");
            if (state.Aborted || file.Written != item.Size || computed != expected)
            {
                try { File.Delete(file.Part); } catch { }
                item.Status = ItemStatus.Failed;
                item.Error = state.Aborted ? (item.Error.Length > 0 ? item.Error : "write failed") : "checksum mismatch";
                PersistTransfers();
                Safe(() => _listener?.OnTransfer(state.Record));
                link.SendJson(Msg.ItemResult, new JsonObject { ["id"] = id, ["i"] = index, ["ok"] = false, ["error"] = item.Error });
                return;
            }
            var target = file.Target;
            Directory.CreateDirectory(Path.GetDirectoryName(target)!);
            if (File.Exists(target)) File.Delete(target);
            try { File.Move(file.Part, target, true); }
            catch { File.Copy(file.Part, target, true); try { File.Delete(file.Part); } catch { } }
            File.SetLastWriteTimeUtc(target, DateTimeOffset.FromUnixTimeMilliseconds(item.Mtime).UtcDateTime);
            item.Status = ItemStatus.Done;
            item.Bytes = item.Size;
            item.Sha256 = computed;
            item.Path = target;
            item.Error = "";
            ManifestAdd(computed, file.RelForManifest, item.Size, item.Mtime);
            PersistTransfers();
            Safe(() => _listener?.OnTransfer(state.Record));
            link.SendJson(Msg.ItemResult, new JsonObject { ["id"] = id, ["i"] = index, ["ok"] = true, ["sha256"] = computed, ["path"] = target });
        }
        catch (Exception e)
        {
            item.Status = ItemStatus.Failed;
            item.Error = e.Message;
            PersistTransfers();
            Safe(() => _listener?.OnTransfer(state.Record));
            try { link.SendJson(Msg.ItemResult, new JsonObject { ["id"] = id, ["i"] = index, ["ok"] = false, ["error"] = item.Error }); } catch { }
        }
    }

    private void ManifestAdd(string sha, string rel, long size, long mtime)
    {
        lock (_stateLock)
        {
            Manifest.RemoveAll(m => m.Sha256 == sha && m.Rel == rel);
            Manifest.Add(new ManifestEntry(sha, rel, size, mtime, Now));
            while (Manifest.Count > 5000) Manifest.RemoveAt(0);
            Store.SaveManifest(Manifest);
        }
    }

    private void HandleTransferDone(Link link, JsonObject o)
    {
        var id = o.Str("id");
        var state = link.ActiveIncoming;
        TransferRecord? record;
        if (state != null && state.Record.Id == id) record = state.Record;
        else record = FindTransfer(id) is { Direction: "in" } found ? found : null;
        if (record == null) return;
        if (state != null && state.Record.Id == id)
        {
            AbortIncomingFiles(state);
            lock (link) { if (ReferenceEquals(link.ActiveIncoming, state)) link.ActiveIncoming = null; }
            try { Directory.Delete(Path.Combine(DestRoot(), ".swavo-partial", id), true); } catch { }
        }
        var allDone = record.Items.All(i => i.Status == ItemStatus.Done || i.Status == ItemStatus.Skipped);
        record.Status = allDone ? TransferStatus.Done : record.DoneCount > 0 ? TransferStatus.Partial : TransferStatus.Failed;
        record.Error = record.Status == TransferStatus.Done ? "" : record.Items.FirstOrDefault(i => i.Error.Length > 0)?.Error ?? "";
        PersistTransfers();
        Safe(() => _listener?.OnTransfer(record));
    }

    private void HandleCancel(Link link, JsonObject o)
    {
        var id = o.Str("id");
        var state = link.ActiveIncoming;
        if (state != null && state.Record.Id == id)
        {
            AbortIncomingFiles(state);
            lock (link) { if (ReferenceEquals(link.ActiveIncoming, state)) link.ActiveIncoming = null; }
            try { Directory.Delete(Path.Combine(DestRoot(), ".swavo-partial", id), true); } catch { }
            state.Record.Status = TransferStatus.Cancelled;
            state.Record.Error = "cancelled";
            foreach (var it in state.Record.Items)
                if (it.Status == ItemStatus.Active || it.Status == ItemStatus.Pending) it.Status = ItemStatus.Cancelled;
            PersistTransfers();
            Safe(() => _listener?.OnTransfer(state.Record));
            return;
        }
        var record = FindTransfer(id);
        if (record != null && record.Direction == "out" && record.Status != TransferStatus.Done)
        {
            record.Status = TransferStatus.Cancelled;
            record.Error = "cancelled by peer";
            PersistTransfers();
            Safe(() => _listener?.OnTransfer(record));
        }
        link.Route(new Ctl(Msg.Cancel, o));
    }

    private static void AbortIncomingFiles(IncomingState state)
    {
        foreach (var f in state.Files.Values)
        {
            try { f.Out?.Close(); } catch { }
            f.Out = null;
        }
    }

    // ------------------------------------------------------------------ control messages / requests

    private void HandleControl(Link link, int type, JsonObject o)
    {
        if (o.TryGetPropertyValue("reqId", out var reqNode) && reqNode != null)
        {
            if (_requests.TryRemove(o.Str("reqId"), out var tcs)) tcs.TrySetResult(o);
        }
        switch (type)
        {
            case Msg.ScreenNotify:
                {
                    // Run on a worker thread: the listener will usually call RequestScreenshot() straight away,
                    // which waits for a reply that only this reader thread can deliver.
                    var notice = ScreenshotNotice.From(o);
                    var pid = link.Peer.DeviceId;
                    ThreadPool.QueueUserWorkItem(_ => Safe(() => _listener?.OnScreenshot(pid, notice)));
                    break;
                }
            case Msg.ClipAck:
            case Msg.PullOk:
            case Msg.PullFail:
            case Msg.Thumb:
            case Msg.ThumbFail:
            case Msg.GalleryPage:
            case Msg.MoveCats:
            case Msg.MoveItems:
            case Msg.Accounts:
                break;
            default:
                link.Route(new Ctl(type, o));
                break;
        }
    }

    private T? Request<T>(Link? link, int type, JsonObject body, long timeoutMs, Func<JsonObject, T?> map) where T : class
    {
        if (link == null || !link.Alive) return null;
        var reqId = Guid.NewGuid().ToString();
        var tcs = new TaskCompletionSource<JsonObject>(TaskCreationOptions.RunContinuationsAsynchronously);
        _requests[reqId] = tcs;
        try
        {
            body["reqId"] = reqId;
            link.SendJson(type, body);
            if (!tcs.Task.Wait((int)timeoutMs)) return null;
            return map(tcs.Task.Result);
        }
        catch { return null; }
        finally { _requests.TryRemove(reqId, out _); }
    }

    public GalleryPage? GalleryList(string peerId, int offset, int limit, string? query = null) =>
        Request(_links.TryGetValue(peerId, out var l) ? l : null, Msg.GalleryList,
            new JsonObject { ["offset"] = offset, ["limit"] = limit, ["query"] = query ?? "" }, 10_000,
            o => o.ContainsKey("error") ? null : GalleryPage.From(o));

    private sealed record BytesBox(byte[] Data);

    public byte[]? GalleryThumb(string peerId, string mediaId, int px = 256) =>
        Request(_links.TryGetValue(peerId, out var l) ? l : null, Msg.ThumbReq, new JsonObject { ["id"] = mediaId, ["px"] = px }, 15_000,
            o => o.ContainsKey("error") ? null : new BytesBox(Crypto.UnB64(o.Str("data"))))?.Data;

    private sealed record ListBox<T>(List<T> Items);

    public List<MoveCategory>? MoveCategories(string peerId) =>
        Request(_links.TryGetValue(peerId, out var l) ? l : null, Msg.MoveCatsReq, new JsonObject(), 10_000,
            o => o.ContainsKey("error") ? null : new ListBox<MoveCategory>(o.Arr("categories").Objects().Select(MoveCategory.From).ToList()))?.Items;

    public MoveItemsPage? MoveItems(string peerId, string category, int offset, int limit) =>
        Request(_links.TryGetValue(peerId, out var l) ? l : null, Msg.MoveItemsReq,
            new JsonObject { ["cat"] = category, ["offset"] = offset, ["limit"] = limit }, 10_000,
            o => o.ContainsKey("error") ? null : MoveItemsPage.From(o));

    public string? Pull(string peerId, string kind, List<MoveRef> refs)
    {
        if (!_links.TryGetValue(peerId, out var link)) return null;
        var transferId = Guid.NewGuid().ToString();
        _expectedIncoming[transferId] = 0;
        var body = new JsonObject { ["transferId"] = transferId, ["kind"] = kind, ["refs"] = refs.ToJsonArray(r => r.ToJson()) };
        var ok = Request(link, Msg.PullReq, body, 20_000, o => (object)(!o.ContainsKey("error") && o.Bool("ok", true))) != null;
        if (!ok) _expectedIncoming.TryRemove(transferId, out _);
        return ok ? transferId : null;
    }

    public List<GoogleAccount>? GoogleAccounts(string peerId) =>
        Request(_links.TryGetValue(peerId, out var l) ? l : null, Msg.AccountsReq, new JsonObject(), 8_000,
            o => o.ContainsKey("error") ? null : new ListBox<GoogleAccount>(o.Arr("accounts").Objects().Select(GoogleAccount.From).ToList()))?.Items;

    // ------------------------------------------------------------------ server handlers

    private void HandleGalleryList(Link link, JsonObject o)
    {
        var reqId = o.Str("reqId");
        GalleryPage? page = null;
        try { page = _gallery?.List(o.Int("offset"), o.Int("limit", 50), o.Str("query").Length == 0 ? null : o.Str("query")); } catch { }
        if (page == null)
        {
            link.SendJson(Msg.GalleryPage, new JsonObject { ["reqId"] = reqId, ["error"] = "gallery unavailable", ["total"] = 0, ["items"] = new JsonArray() });
        }
        else
        {
            var j = page.ToJson();
            j["reqId"] = reqId;
            link.SendJson(Msg.GalleryPage, j);
        }
    }

    private void HandleThumbReq(Link link, JsonObject o)
    {
        var reqId = o.Str("reqId");
        byte[]? bytes = null;
        try { bytes = _gallery?.Thumb(o.Str("id"), o.Int("px", 256)); } catch { }
        if (bytes == null) link.SendJson(Msg.ThumbFail, new JsonObject { ["reqId"] = reqId, ["error"] = "no thumbnail" });
        else link.SendJson(Msg.Thumb, new JsonObject { ["reqId"] = reqId, ["data"] = Crypto.B64(bytes) });
    }

    private void HandleMoveCats(Link link, JsonObject o)
    {
        var reqId = o.Str("reqId");
        List<MoveCategory>? cats = null;
        try { cats = _move?.Categories(); } catch { }
        if (cats == null) link.SendJson(Msg.MoveCats, new JsonObject { ["reqId"] = reqId, ["error"] = "move unavailable" });
        else link.SendJson(Msg.MoveCats, new JsonObject { ["reqId"] = reqId, ["categories"] = cats.ToJsonArray(c => c.ToJson()) });
    }

    private void HandleMoveItems(Link link, JsonObject o)
    {
        var reqId = o.Str("reqId");
        MoveItemsPage? page = null;
        try { page = _move?.Items(o.Str("cat"), o.Int("offset"), o.Int("limit", 100)); } catch { }
        if (page == null) link.SendJson(Msg.MoveItems, new JsonObject { ["reqId"] = reqId, ["error"] = "move unavailable" });
        else
        {
            var j = page.ToJson();
            j["reqId"] = reqId;
            link.SendJson(Msg.MoveItems, j);
        }
    }

    private void HandlePullReq(Link link, JsonObject o)
    {
        var reqId = o.Str("reqId");
        var kind = o.Str("kind", "file");
        var transferId = o.Str("transferId", Guid.NewGuid().ToString());
        try
        {
            var refs = o.Arr("refs").Objects().Select(MoveRef.From).ToList();
            var sources = kind == "move"
                ? _move?.Resolve(refs) ?? new List<ITransferSource>()
                : _gallery?.Resolve(refs.Select(r => r.Id)) ?? new List<ITransferSource>();
            if (sources.Count == 0)
            {
                link.SendJson(Msg.PullFail, new JsonObject { ["reqId"] = reqId, ["error"] = "nothing to send" });
                return;
            }
            link.SendJson(Msg.PullOk, new JsonObject { ["reqId"] = reqId, ["ok"] = true, ["transferId"] = transferId });
            QueueTransfer(link.Peer.DeviceId, kind, sources, transferId);
        }
        catch (Exception e)
        {
            link.SendJson(Msg.PullFail, new JsonObject { ["reqId"] = reqId, ["error"] = e.Message });
        }
    }

    private void HandleAccountsReq(Link link, JsonObject o)
    {
        var reqId = o.Str("reqId");
        if (!Settings.ShareGoogleAccounts)
        {
            link.SendJson(Msg.Accounts, new JsonObject { ["reqId"] = reqId, ["error"] = "not authorised" });
            return;
        }
        List<GoogleAccount>? list = null;
        try { list = _accounts?.Invoke(); } catch { }
        if (list == null) link.SendJson(Msg.Accounts, new JsonObject { ["reqId"] = reqId, ["error"] = "unavailable" });
        else link.SendJson(Msg.Accounts, new JsonObject { ["reqId"] = reqId, ["accounts"] = list.ToJsonArray(a => a.ToJson()) });
    }

    // ------------------------------------------------------------------ clipboard

    public bool SendClipboard(string text, string? peerId = null)
    {
        if (!Settings.ClipboardEnabled) return false;
        if (text.Length == 0 || text.Length > 200_000) return false;
        if (ClipboardFilter.LooksSensitive(text)) return false;
        var targets = peerId != null
            ? (_links.TryGetValue(peerId, out var one) ? new List<Link> { one } : new List<Link>())
            : _links.Values.ToList();
        if (targets.Count == 0) return false;
        var entry = new ClipEntry(Guid.NewGuid().ToString(), text, Now, "this device", "out");
        var sent = false;
        foreach (var link in targets)
        {
            if (!link.Alive) continue;
            try
            {
                link.SendJson(Msg.ClipPush, new JsonObject { ["id"] = entry.Id, ["text"] = entry.Text, ["ts"] = entry.Ts });
                sent = true;
            }
            catch { }
        }
        if (sent)
        {
            if (Settings.ClipboardHistoryEnabled)
            {
                lock (_stateLock)
                {
                    ClipHistory.Insert(0, entry);
                    while (ClipHistory.Count > 60) ClipHistory.RemoveAt(ClipHistory.Count - 1);
                    Store.SaveClipboardHistory(ClipHistory);
                }
                Safe(() => _listener?.OnClipboard(entry, false));
            }
        }
        return sent;
    }

    private void HandleClipPush(Link link, JsonObject o)
    {
        var id = o.Str("id");
        var text = o.Str("text");
        if (!Settings.ClipboardEnabled)
        {
            link.SendJson(Msg.ClipAck, new JsonObject { ["id"] = id, ["accepted"] = false, ["reason"] = "clipboard is off" });
            return;
        }
        if (text.Length == 0 || text.Length > 200_000 || ClipboardFilter.LooksSensitive(text))
        {
            link.SendJson(Msg.ClipAck, new JsonObject { ["id"] = id, ["accepted"] = false, ["reason"] = "filtered" });
            return;
        }
        var entry = new ClipEntry(id.Length == 0 ? Guid.NewGuid().ToString() : id, text, o.Lng("ts", Now), link.Peer.Name, "in");
        if (Settings.ClipboardHistoryEnabled)
        {
            lock (_stateLock)
            {
                if (ClipHistory.All(c => c.Id != entry.Id))
                {
                    ClipHistory.Insert(0, entry);
                    while (ClipHistory.Count > 60) ClipHistory.RemoveAt(ClipHistory.Count - 1);
                    Store.SaveClipboardHistory(ClipHistory);
                }
            }
        }
        Safe(() => _listener?.OnClipboard(entry, true));
        link.SendJson(Msg.ClipAck, new JsonObject { ["id"] = id, ["accepted"] = true });
    }

    public void ClearClipboardHistory()
    {
        lock (_stateLock)
        {
            ClipHistory.Clear();
            Store.SaveClipboardHistory(ClipHistory);
        }
    }

    // ------------------------------------------------------------------ screenshot notices

    public bool NotifyScreenshot(ScreenshotNotice notice, string? peerId = null)
    {
        var targets = peerId != null
            ? (_links.TryGetValue(peerId, out var one) ? new List<Link> { one } : new List<Link>())
            : _links.Values.ToList();
        var sent = false;
        foreach (var link in targets)
        {
            if (!link.Alive) continue;
            try { link.SendJson(Msg.ScreenNotify, notice.ToJson()); sent = true; } catch { }
        }
        return sent;
    }

    public string? RequestScreenshot(string peerId, ScreenshotNotice notice) =>
        Pull(peerId, "screenshot", new List<MoveRef> { new("screenshot", notice.Id) });
}
