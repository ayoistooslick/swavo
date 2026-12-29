using System.Buffers.Binary;
using System.Net.Sockets;
using System.Text;

namespace Swavo.Core;

/// <summary>
/// Minimal D-Bus client for the Freedesktop notification service (org.freedesktop.Notifications).
/// It speaks the D-Bus wire protocol over the session bus socket directly, so it needs no extra
/// package or helper binary and works inside a Flatpak sandbox with only the session bus exposed.
/// Only what SWAVO needs is implemented: EXTERNAL auth, Hello, Notify, CloseNotification,
/// GetCapabilities and the ActionInvoked / NotificationClosed signals.
/// </summary>
public sealed class FreedesktopBus : IDisposable
{
    private readonly Socket _socket;
    private readonly NetworkStream _stream;
    private readonly object _writeLock = new();
    private readonly object _waitLock = new();
    private readonly Dictionary<uint, TaskCompletionSource<DBusMessage>> _pending = new();
    private readonly Dictionary<uint, TaskCompletionSource<DBusMessage>> _signals = new();
    private uint _serial;
    private readonly Thread _reader;
    private volatile bool _closed;

    public string UniqueName { get; private set; } = "";
    public bool Connected => !_closed;
    public event Action<uint, string>? ActionInvoked;
    public event Action<uint, uint>? NotificationClosed;

    private FreedesktopBus(Socket socket)
    {
        _socket = socket;
        _stream = new NetworkStream(socket, ownsSocket: false);
        _reader = new Thread(ReadLoop) { IsBackground = true, Name = "swavo-dbus" };
    }

    private void StartReader() { if (!_reader.IsAlive) _reader.Start(); }

    /// <summary>Connects to the session bus named by DBUS_SESSION_BUS_ADDRESS. Returns null when unavailable.</summary>
    public static FreedesktopBus? TryConnect(string? address = null)
    {
        try
        {
            address ??= Environment.GetEnvironmentVariable("DBUS_SESSION_BUS_ADDRESS");
            if (string.IsNullOrWhiteSpace(address)) return null;
            foreach (var raw in address.Split(';', StringSplitOptions.RemoveEmptyEntries))
            {
                var entry = raw.Trim();
                if (!entry.StartsWith("unix:", StringComparison.OrdinalIgnoreCase)) continue;
                string? path = null;
                var abstractName = false;
                foreach (var pair in entry[5..].Split(',', StringSplitOptions.RemoveEmptyEntries))
                {
                    var i = pair.IndexOf('=');
                    if (i <= 0) continue;
                    var k = pair[..i];
                    var v = Uri.UnescapeDataString(pair[(i + 1)..]);
                    if (k == "path") path = v;
                    else if (k == "abstract") { path = v; abstractName = true; }
                }
                if (string.IsNullOrEmpty(path)) continue;
                var socket = new Socket(AddressFamily.Unix, SocketType.Stream, ProtocolType.Unspecified);
                try
                {
                    socket.Connect(new UnixDomainSocketEndPoint(abstractName ? "\0" + path : path));
                    var bus = new FreedesktopBus(socket);
                    if (!bus.Authenticate())
                    {
                        bus.Dispose();
                        continue;
                    }
                    bus.StartReader();
                    var hello = bus.Call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "Hello", "", Array.Empty<object?>(), 3000);
                    if (hello?.Body is { Length: > 0 } && hello.Body[0] is string name) bus.UniqueName = name;
                    if (string.IsNullOrEmpty(bus.UniqueName))
                    {
                        bus.Dispose();
                        continue;
                    }
                    // Subscribe to the signals SWAVO reacts to.
                    bus.Call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "AddMatch", "s",
                        new object?[] { "type='signal',interface='org.freedesktop.Notifications',member='ActionInvoked'" }, 3000);
                    bus.Call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "AddMatch", "s",
                        new object?[] { "type='signal',interface='org.freedesktop.Notifications',member='NotificationClosed'" }, 3000);
                    return bus;
                }
                catch (Exception ex)
                {
                    if (Environment.GetEnvironmentVariable("SWAVO_DBUS_DEBUG") == "1") Console.Error.WriteLine("dbus connect: " + ex);
                    try { socket.Dispose(); } catch { }
                }
            }
        }
        catch { }
        return null;
    }

    private bool Authenticate()
    {
        var uid = Environment.GetEnvironmentVariable("UID") ?? "";
        if (string.IsNullOrEmpty(uid))
        {
            try
            {
                foreach (var line in File.ReadLines("/proc/self/status"))
                {
                    if (line.StartsWith("Uid:", StringComparison.Ordinal))
                    {
                        uid = line.Trim()[4..].Split(new[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries)[1];
                        break;
                    }
                }
            }
            catch { }
        }
        if (string.IsNullOrEmpty(uid)) uid = "0";
        _socket.ReceiveTimeout = 4000;
        _socket.SendTimeout = 4000;
        var hex = Convert.ToHexString(Encoding.ASCII.GetBytes(uid)).ToLowerInvariant();
        var auth = new List<byte> { 0 };
        auth.AddRange(Encoding.ASCII.GetBytes($"AUTH EXTERNAL {hex}\r\n"));
        _socket.Send(auth.ToArray());
        var reply = ReadLine();
        if (reply.StartsWith("REJECTED", StringComparison.Ordinal))
        {
            var again = new List<byte> { 0 };
            again.AddRange(Encoding.ASCII.GetBytes("AUTH EXTERNAL\r\n"));
            _socket.Send(again.ToArray());
            reply = ReadLine();
        }
        if (Environment.GetEnvironmentVariable("SWAVO_DBUS_DEBUG") == "1") Console.Error.WriteLine("dbus auth reply: [" + reply + "]");
        if (!reply.StartsWith("OK", StringComparison.Ordinal)) return false;
        _socket.Send(Encoding.ASCII.GetBytes("BEGIN\r\n"));
        _socket.ReceiveTimeout = 0;
        _socket.SendTimeout = 4000;
        return true;
    }

    private string ReadLine()
    {
        var buf = new List<byte>();
        var one = new byte[1];
        while (buf.Count < 4096)
        {
            var n = _socket.Receive(one, 1, SocketFlags.None);
            if (n <= 0) break;
            if (one[0] == (byte)'\n') break;
            if (one[0] != (byte)'\r') buf.Add(one[0]);
        }
        return Encoding.ASCII.GetString(buf.ToArray());
    }

    private static int Align(int pos, int boundary) => (pos + boundary - 1) / boundary * boundary;

    private static void Pad(MemoryStream ms, int boundary)
    {
        while (ms.Length % boundary != 0) ms.WriteByte(0);
    }

    private static void WriteString(MemoryStream ms, string s)
    {
        var bytes = Encoding.UTF8.GetBytes(s);
        Pad(ms, 4);
        ms.Write(BitConverter.GetBytes((uint)bytes.Length));
        ms.Write(bytes);
        ms.WriteByte(0);
    }

    private static void WriteSignature(MemoryStream ms, string s)
    {
        var bytes = Encoding.UTF8.GetBytes(s);
        ms.WriteByte((byte)bytes.Length);
        ms.Write(bytes);
        ms.WriteByte(0);
    }

    private static void WriteValue(MemoryStream ms, string sig, object? value)
    {
        switch (sig)
        {
            case "y":
                ms.WriteByte(Convert.ToByte(value ?? (byte)0));
                break;
            case "b":
                Pad(ms, 4);
                ms.Write(BitConverter.GetBytes(Convert.ToBoolean(value ?? false) ? 1u : 0u));
                break;
            case "u":
                Pad(ms, 4);
                ms.Write(BitConverter.GetBytes(Convert.ToUInt32(value ?? 0u)));
                break;
            case "i":
                Pad(ms, 4);
                ms.Write(BitConverter.GetBytes(Convert.ToInt32(value ?? 0)));
                break;
            case "d":
                Pad(ms, 8);
                ms.Write(BitConverter.GetBytes(Convert.ToDouble(value ?? 0d)));
                break;
            case "s":
            case "o":
                WriteString(ms, Convert.ToString(value) ?? "");
                break;
            case "g":
                WriteSignature(ms, Convert.ToString(value) ?? "");
                break;
            case "as":
            {
                Pad(ms, 4);
                var lenPos = ms.Position;
                ms.Write(BitConverter.GetBytes(0u));
                var start = ms.Position;
                foreach (var item in (IEnumerable<string>)(value ?? Array.Empty<string>()))
                    WriteValue(ms, "s", item);
                Pad(ms, 4);
                var end = ms.Position;
                ms.Position = lenPos;
                ms.Write(BitConverter.GetBytes((uint)(end - start)));
                ms.Position = end;
                break;
            }
            case "a{sv}":
            {
                Pad(ms, 4);
                var lenPos = ms.Position;
                ms.Write(BitConverter.GetBytes(0u));
                var start = ms.Position;
                var dict = (IEnumerable<KeyValuePair<string, (string Type, object? Value)>>)(value ?? Array.Empty<KeyValuePair<string, (string, object?)>>());
                foreach (var kv in dict)
                {
                    Pad(ms, 8);
                    WriteValue(ms, "s", kv.Key);
                    WriteValue(ms, "g", kv.Value.Type);
                    WriteValue(ms, kv.Value.Type, kv.Value.Value);
                }
                Pad(ms, 4);
                var end = ms.Position;
                ms.Position = lenPos;
                ms.Write(BitConverter.GetBytes((uint)(end - start)));
                ms.Position = end;
                break;
            }
            case "v":
            {
                var tuple = ((string Type, object? Value))value!;
                WriteValue(ms, "g", tuple.Type);
                WriteValue(ms, tuple.Type, tuple.Value);
                break;
            }
            default:
                throw new NotSupportedException("D-Bus type " + sig);
        }
    }

    private static byte[] BuildMessage(byte type, byte flags, uint serial, string? path, string? iface, string? member, string? destination, string? signature, object?[] body, out uint bodyLength)
    {
        var header = new MemoryStream();
        header.WriteByte((byte)'l');
        header.WriteByte(type);
        header.WriteByte(flags);
        header.WriteByte(1);
        header.Write(new byte[4]);
        header.Write(BitConverter.GetBytes(serial));
        var fields = new MemoryStream();
        void Field(byte code, string sig, object? val)
        {
            Pad(fields, 8);
            fields.WriteByte(code);
            WriteValue(fields, "g", sig);
            WriteValue(fields, sig, val);
        }
        if (path != null) Field(1, "o", path);
        if (iface != null) Field(2, "s", iface);
        if (member != null) Field(3, "s", member);
        if (destination != null) Field(6, "s", destination);
        if (!string.IsNullOrEmpty(signature)) Field(8, "g", signature);
        var fieldBytes = fields.ToArray();
        header.Write(BitConverter.GetBytes((uint)fieldBytes.Length));
        header.Write(fieldBytes);
        Pad(header, 8);

        var bodyStream = new MemoryStream();
        if (!string.IsNullOrEmpty(signature))
        {
            // Walk the signature; only single complete types are used by SWAVO.
            var types = SplitSignature(signature);
            for (var idx = 0; idx < types.Length; idx++) WriteValue(bodyStream, types[idx], body[idx]);
        }
        var bodyBytes = bodyStream.ToArray();
        bodyLength = (uint)bodyBytes.Length;
        var bytes = header.ToArray();
        BinaryPrimitives.WriteUInt32LittleEndian(bytes.AsSpan(4, 4), bodyLength);
        var result = new byte[bytes.Length + bodyBytes.Length];
        Buffer.BlockCopy(bytes, 0, result, 0, bytes.Length);
        Buffer.BlockCopy(bodyBytes, 0, result, bytes.Length, bodyBytes.Length);
        return result;
    }

    private static string[] SplitSignature(string signature)
    {
        var list = new List<string>();
        var i = 0;
        while (i < signature.Length)
        {
            var start = i;
            i = SkipComplete(signature, i);
            list.Add(signature[start..i]);
        }
        return list.ToArray();
    }

    private static int SkipComplete(string sig, int i)
    {
        if (i >= sig.Length) return i;
        var c = sig[i];
        if (c == 'a') return SkipComplete(sig, i + 1);
        if (c == 'v') return i + 1;
        if (c == '(' || c == '{')
        {
            var close = c == '(' ? ')' : '}';
            i++;
            while (i < sig.Length && sig[i] != close) i = SkipComplete(sig, i);
            return i + 1;
        }
        return i + 1;
    }

    public DBusMessage? Call(string destination, string path, string iface, string member, string signature, object?[] body, int timeoutMs = 4000)
    {
        if (_closed) return null;
        DBusMessage? result = null;
        TaskCompletionSource<DBusMessage>? tcs = null;
        uint serial;
        lock (_writeLock)
        {
            serial = ++_serial;
            tcs = new TaskCompletionSource<DBusMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
            lock (_waitLock) _pending[serial] = tcs;
            var bytes = BuildMessage(1, 0, serial, path, iface, member, destination, signature, body, out _);
            try
            {
                _socket.Send(bytes);
            }
            catch
            {
                lock (_waitLock) _pending.Remove(serial);
                return null;
            }
        }
        if (tcs.Task.Wait(timeoutMs)) result = tcs.Task.Result;
        lock (_waitLock) _pending.Remove(serial);
        return result;
    }

    public uint Serial
    {
        get { lock (_writeLock) return _serial; }
    }

    private void ReadLoop()
    {
        try
        {
            while (!_closed)
            {
                var msg = ReadFromStream(_stream);
                if (msg == null) break;
                if (msg.Type == 2)
                {
                    TaskCompletionSource<DBusMessage>? tcs;
                    lock (_waitLock) _pending.TryGetValue(msg.ReplySerial, out tcs);
                    tcs?.TrySetResult(msg);
                }
                else if (msg.Type == 4 && msg.Member == "ActionInvoked")
                {
                    if (msg.Body.Length >= 2 && msg.Body[0] is uint id && msg.Body[1] is string action)
                        ActionInvoked?.Invoke(id, action);
                }
                else if (msg.Type == 4 && msg.Member == "NotificationClosed")
                {
                    if (msg.Body.Length >= 2 && msg.Body[0] is uint id && msg.Body[1] is uint reason)
                        NotificationClosed?.Invoke(id, reason);
                }
                else if (msg.Type == 3)
                {
                    lock (_waitLock) _pending.Remove(msg.ReplySerial);
                }
            }
        }
        catch (Exception ex) { if (Environment.GetEnvironmentVariable("SWAVO_DBUS_DEBUG") == "1") Console.Error.WriteLine("dbus reader: " + ex); }
    }

    private static uint ReadU32(Stream s)
    {
        var b = new byte[4];
        ReadExact(s, b, 4);
        return BitConverter.ToUInt32(b, 0);
    }

    private static void ReadExact(Stream s, byte[] buf, int n)
    {
        var got = 0;
        while (got < n)
        {
            var r = s.Read(buf, got, n - got);
            if (r <= 0) throw new EndOfStreamException();
            got += r;
        }
    }

    private static void Skip(Stream s, int n)
    {
        if (n <= 0) return;
        var buf = new byte[n];
        ReadExact(s, buf, n);
    }

    private static string ReadString(Stream s)
    {
        ReadPad(s, 4);
        var len = (int)ReadU32(s);
        var b = new byte[len];
        ReadExact(s, b, len);
        var nul = new byte[1];
        ReadExact(s, nul, 1);
        return Encoding.UTF8.GetString(b);
    }

    private static DBusMessage? ReadFromStream(Stream s)
    {
        var fixedHdr = new byte[16];
        try { ReadExact(s, fixedHdr, 16); } catch { return null; }
        if (fixedHdr[0] != (byte)'l') return null;
        var type = fixedHdr[1];
        var flags = fixedHdr[2];
        var bodyLen = BinaryPrimitives.ReadUInt32LittleEndian(fixedHdr.AsSpan(4, 4));
        var serial = BinaryPrimitives.ReadUInt32LittleEndian(fixedHdr.AsSpan(8, 4));
        var fieldsLen = BinaryPrimitives.ReadUInt32LittleEndian(fixedHdr.AsSpan(12, 4));
        var fields = new byte[fieldsLen];
        ReadExact(s, fields, (int)fieldsLen);
        // Header must be padded to 8 before the body.
        var headerEnd = 16 + (long)fieldsLen;
        var pad = (int)((8 - headerEnd % 8) % 8);
        Skip(s, pad);
        var bodyBytes = new byte[bodyLen];
        ReadExact(s, bodyBytes, (int)bodyLen);
        var bodyStream = new MemoryStream(bodyBytes);
        var msg = new DBusMessage { Type = type, Flags = flags, Serial = serial };
        var fms = new MemoryStream(fields);
        while (fms.Position < fms.Length)
        {
            if ((fms.Position & 7) != 0) Skip(fms, (int)(8 - (fms.Position & 7)));
            if (fms.Position >= fms.Length) break;
            var code = (byte)fms.ReadByte();
            var valSig = ReadSignature(fms);
            var val = ReadValue(fms, valSig);
            switch (code)
            {
                case 1: msg.Path = val as string; break;
                case 2: msg.Interface = val as string; break;
                case 3: msg.Member = val as string; break;
                case 5: msg.ReplySerial = Convert.ToUInt32(val ?? 0u); break;
                case 6: msg.Destination = val as string; break;
                case 8: msg.Signature = val as string; break;
                case 9: msg.ErrorName = val as string; break;
            }
        }
        if (!string.IsNullOrEmpty(msg.Signature))
        {
            var sigs = SplitSignature(msg.Signature);
            var values = new object?[sigs.Length];
            for (var i = 0; i < sigs.Length; i++) values[i] = ReadValue(bodyStream, sigs[i]);
            msg.Body = values;
        }
        return msg;
    }

    private static string ReadSignature(Stream s)
    {
        var len = s.ReadByte();
        if (len < 0) throw new EndOfStreamException();
        var b = new byte[len];
        ReadExact(s, b, len);
        var nul = new byte[1];
        ReadExact(s, nul, 1);
        return Encoding.UTF8.GetString(b);
    }

    private static void ReadPad(Stream s, int boundary)
    {
        if (s is MemoryStream ms)
        {
            var need = (boundary - (int)(ms.Position % boundary)) % boundary;
            if (need > 0) ms.Seek(Math.Min(need, ms.Length - ms.Position), SeekOrigin.Current);
        }
    }

    private static object? ReadValue(Stream s, string sig)
    {
        switch (sig)
        {
            case "y":
            {
                var b = s.ReadByte();
                if (b < 0) throw new EndOfStreamException();
                return (byte)b;
            }
            case "b":
            case "u":
            {
                ReadPad(s, 4);
                return ReadU32(s);
            }
            case "i":
            {
                ReadPad(s, 4);
                return (int)ReadU32(s);
            }
            case "d":
            {
                ReadPad(s, 8);
                var b = new byte[8];
                ReadExact(s, b, 8);
                return BitConverter.ToDouble(b, 0);
            }
            case "s":
            case "o":
                ReadPad(s, 4);
                return ReadString(s);
            case "g":
                return ReadSignature(s);
            case "as":
            {
                ReadPad(s, 4);
                var byteLen = (int)ReadU32(s);
                var data = new byte[byteLen];
                ReadExact(s, data, byteLen);
                var sub = new MemoryStream(data);
                var list = new List<string>();
                while (sub.Length - sub.Position >= 4) { var before = sub.Position; list.Add(ReadString(sub)); if (sub.Position <= before) break; }
                return list.ToArray();
            }
            case "a{sv}":
            {
                ReadPad(s, 4);
                var byteLen = (int)ReadU32(s);
                var data = new byte[byteLen];
                ReadExact(s, data, byteLen);
                var sub = new MemoryStream(data);
                var dict = new Dictionary<string, object?>();
                while (sub.Position < sub.Length)
                {
                    Pad(sub, 8);
                    var k = ReadString(sub);
                    var vsig = ReadSignature(sub);
                    dict[k] = ReadValue(sub, vsig);
                }
                return dict;
            }
            case "v":
            {
                var vsig = ReadSignature(s);
                return ReadValue(s, vsig);
            }
            default:
            {
                // Unknown composite: cannot safely skip, stop parsing.
                throw new NotSupportedException("D-Bus read type " + sig);
            }
        }
    }

    public void Dispose()
    {
        if (_closed) return;
        _closed = true;
        try { _stream.Dispose(); } catch { }
        try { _socket.Shutdown(SocketShutdown.Both); } catch { }
        try { _socket.Dispose(); } catch { }
    }
}

public sealed class DBusMessage
{
    public byte Type { get; set; }
    public byte Flags { get; set; }
    public uint Serial { get; set; }
    public uint ReplySerial { get; set; }
    public string? Path { get; set; }
    public string? Interface { get; set; }
    public string? Member { get; set; }
    public string? Destination { get; set; }
    public string? Signature { get; set; }
    public string? ErrorName { get; set; }
    public object?[] Body { get; set; } = Array.Empty<object?>();
    public bool IsError => Type == 3;
}

/// <summary>
/// Freedesktop desktop notification sink (org.freedesktop.Notifications). Used by the Linux
/// desktop app and by the notification tests. Actions are sent as D-Bus action keys; deep links
/// and grouping travel in hints and in ActionInvoked signals.
/// </summary>
public sealed class FreedesktopNotificationSink : INotificationSink, IDisposable
{
    private readonly FreedesktopBus? _bus;
    private readonly Dictionary<string, uint> _ids = new();
    private readonly Dictionary<uint, string> _keys = new();
    private readonly object _lock = new();
    public string? LastError { get; private set; }
    public int Sent { get; private set; }
    public bool Available => _bus != null && _bus.Connected;

    public event Action<string, string>? ActionInvoked;

    public FreedesktopNotificationSink(FreedesktopBus? bus)
    {
        _bus = bus;
        if (_bus != null) _bus.ActionInvoked += OnAction;
    }

    private void OnAction(uint id, string action)
    {
        string? key;
        lock (_lock) _keys.TryGetValue(id, out key);
        if (key != null) ActionInvoked?.Invoke(key, action);
    }

    public void Show(SwavoNotification n)
    {
        if (_bus == null) { LastError = "no session bus"; return; }
        uint replaces = 0;
        lock (_lock) if (_ids.TryGetValue(n.Key, out var old)) replaces = old;
        var actions = new List<string> { "default", "Open" };
        foreach (var a in n.Actions)
        {
            if (a.Id == "open") continue;
            actions.Add(a.Id);
            actions.Add(a.Title);
        }
        var urgency = n.Priority switch { NotificationPriority.Low => (byte)0, NotificationPriority.Default => (byte)1, _ => (byte)2 };
        var hints = new List<KeyValuePair<string, (string, object?)>>
        {
            new("desktop-entry", ("s", "app.swavo.Swavo")),
            new("urgency", ("y", urgency)),
            new("category", ("s", n.Group)),
            new("x-swavo-key", ("s", n.Key)),
            new("x-swavo-group", ("s", n.Group)),
            new("x-swavo-deeplink", ("s", n.DeepLink)),
            new("x-swavo-kind", ("s", n.Kind.ToString())),
            new("x-swavo-silent", ("b", n.Silent || n.Priority == NotificationPriority.Low)),
        };
        if (n.IsProgress) hints.Add(new("x-swavo-progress", ("d", n.Progress)));
        var timeout = n.IsProgress ? 0 : (n.Priority == NotificationPriority.High ? 8000 : 5000);
        var reply = _bus.Call("org.freedesktop.Notifications", "/org/freedesktop/Notifications", "org.freedesktop.Notifications",
            "Notify", "susssasa{sv}i",
            new object?[] { "SWAVO", replaces, "app.swavo.Swavo", n.Title, n.Body, actions.ToArray(), hints, timeout }, 3000);
        if (reply == null || reply.IsError || reply.Body.Length == 0)
        {
            LastError = reply?.ErrorName ?? "no reply";
            return;
        }
        var id = Convert.ToUInt32(reply.Body[0]);
        if (id == 0) id = replaces;
        lock (_lock)
        {
            if (_ids.TryGetValue(n.Key, out var prev)) _keys.Remove(prev);
            _ids[n.Key] = id;
            _keys[id] = n.Key;
        }
        Sent++;
    }

    public void Close(string key)
    {
        if (_bus == null) return;
        uint id;
        lock (_lock)
        {
            if (!_ids.TryGetValue(key, out id)) return;
            _ids.Remove(key);
            _keys.Remove(id);
        }
        _bus.Call("org.freedesktop.Notifications", "/org/freedesktop/Notifications", "org.freedesktop.Notifications",
            "CloseNotification", "u", new object?[] { id }, 2000);
    }

    public string[] GetCapabilities()
    {
        if (_bus == null) return Array.Empty<string>();
        var r = _bus.Call("org.freedesktop.Notifications", "/org/freedesktop/Notifications", "org.freedesktop.Notifications",
            "GetCapabilities", "", Array.Empty<object?>(), 2000);
        return r?.Body is { Length: > 0 } && r.Body[0] is string[] caps ? caps : Array.Empty<string>();
    }

    public void Dispose()
    {
        if (_bus != null) _bus.ActionInvoked -= OnAction;
    }
}
