using System.Text;
using System.Text.Json.Nodes;

namespace Swavo.Core;

public sealed record Frame(int Type, byte[] Payload);

/// <summary>Length-prefixed frames over a stream: [u32 length][u8 type][payload]. Writes are serialised.</summary>
public sealed class FrameStream
{
    private readonly Stream _in;
    private readonly Stream _out;
    private readonly object _writeLock = new();
    private volatile bool _closed;

    public bool Closed => _closed;

    public FrameStream(Stream input, Stream output) { _in = input; _out = output; }

    public Frame? Read()
    {
        var header = new byte[5];
        if (!ReadFully(header)) return null;
        var len = ((header[0] & 0xff) << 24) | ((header[1] & 0xff) << 16) | ((header[2] & 0xff) << 8) | (header[3] & 0xff);
        if (len < 0 || len > Protocol.MaxFrame) throw new IOException($"frame too large: {len}");
        var payload = new byte[len];
        if (len > 0 && !ReadFully(payload)) return null;
        return new Frame(header[4] & 0xff, payload);
    }

    private bool ReadFully(byte[] buf)
    {
        var off = 0;
        while (off < buf.Length)
        {
            var n = _in.Read(buf, off, buf.Length - off);
            if (n <= 0) return false;
            off += n;
        }
        return true;
    }

    public void Write(int type, byte[] payload)
    {
        if (payload.Length > Protocol.MaxFrame) throw new IOException($"payload too large: {payload.Length}");
        lock (_writeLock)
        {
            if (_closed) throw new IOException("stream closed");
            var len = payload.Length;
            var header = new byte[5]
            {
                (byte)(len >> 24), (byte)(len >> 16), (byte)(len >> 8), (byte)len, (byte)type,
            };
            _out.Write(header, 0, 5);
            if (len > 0) _out.Write(payload, 0, len);
            _out.Flush();
        }
    }

    public void WriteJson(int type, JsonObject obj) => Write(type, Encoding.UTF8.GetBytes(obj.ToJsonString()));

    public static JsonObject ToJson(Frame f) => JsonNode.Parse(f.Payload)?.AsObject() ?? new JsonObject();

    public void Close()
    {
        _closed = true;
        try { _out.Dispose(); } catch { }
        try { _in.Dispose(); } catch { }
    }
}
