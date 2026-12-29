#!/usr/bin/env python3
"""Tiny mock of the Freedesktop notification service (org.freedesktop.Notifications).

Speaks just enough of the D-Bus wire protocol for SWAVO's FreedesktopNotificationSink tests:
EXTERNAL auth, Hello, AddMatch, Notify, CloseNotification, GetCapabilities, and can emit
ActionInvoked signals. It listens on a Unix socket and prints each Notify call as one JSON line.
Run: python3 mock_dbus.py /tmp/swavo-dbus.sock /tmp/swavo-notifications.jsonl
"""
import json
import os
import socket
import struct
import sys
import threading

SOCK, LOG = sys.argv[1], sys.argv[2]
serial_lock = threading.Lock()
next_serial = [1]
conns = []


def align(buf, n):
    while len(buf) % n:
        buf.append(0)


def w_str(buf, s):
    b = s.encode()
    align(buf, 4)
    buf += struct.pack("<I", len(b)) + b + b"\0"


def w_sig(buf, s):
    b = s.encode()
    buf.append(len(b))
    buf += b + b"\0"


def w_val(buf, sig, val):
    if sig == "u":
        align(buf, 4); buf += struct.pack("<I", val & 0xFFFFFFFF)
    elif sig == "y":
        buf.append(val & 0xFF)
    elif sig == "s" or sig == "o":
        w_str(buf, val)
    elif sig == "g":
        w_sig(buf, val)
    elif sig == "as":
        align(buf, 4)
        lnpos = len(buf); buf += struct.pack("<I", 0); start = len(buf)
        for item in val:
            w_val(buf, "s", item)
        align(buf, 4)
        buf[lnpos:lnpos + 4] = struct.pack("<I", len(buf) - start)
    elif sig == "a{sv}":
        align(buf, 4)
        lnpos = len(buf); buf += struct.pack("<I", 0); start = len(buf)
        for k, (t, v) in val.items():
            align(buf, 8)
            w_val(buf, "s", k); w_sig(buf, t); w_val(buf, t, v)
        align(buf, 4)
        buf[lnpos:lnpos + 4] = struct.pack("<I", len(buf) - start)
    elif sig == "v":
        t, v = val
        w_sig(buf, t); w_val(buf, t, v)
    else:
        raise ValueError("write unsupported " + sig)


def skip_complete(sig, i):
    if i >= len(sig): return i
    c = sig[i]
    if c == "a": return skip_complete(sig, i + 1)
    if c in "({":
        close = ")" if c == "(" else "}"
        i += 1
        while i < len(sig) and sig[i] != close:
            i = skip_complete(sig, i)
        return i + 1
    return i + 1


def split_sig(sig):
    out, i = [], 0
    while i < len(sig):
        j = skip_complete(sig, i)
        out.append(sig[i:j]); i = j
    return out


def build_msg(mtype, body_sig, body, path=None, iface=None, member=None, dest=None, reply_serial=None, serial=None):
    with serial_lock:
        if serial is None:
            serial = next_serial[0]; next_serial[0] += 1
    fields = bytearray()
    def field(code, sig, val):
        align(fields, 8)
        fields.append(code); w_sig(fields, sig); w_val(fields, sig, val)
    if path is not None: field(1, "o", path)
    if iface is not None: field(2, "s", iface)
    if member is not None: field(3, "s", member)
    if reply_serial is not None: field(5, "u", reply_serial)
    if dest is not None: field(6, "s", dest)
    if body_sig: field(8, "g", body_sig)
    bodybuf = bytearray()
    sigs = split_sig(body_sig)
    for sig, val in zip(sigs, body):
        w_val(bodybuf, sig, val)
    hdr = bytearray(b"l" + bytes([mtype, 0, 1]) + struct.pack("<I", len(bodybuf)) + struct.pack("<I", serial))
    hdr += struct.pack("<I", len(fields)) + fields
    while len(hdr) % 8: hdr.append(0)
    return bytes(hdr + bodybuf), serial


def reader(stream):
    def r(n):
        buf = b""
        while len(buf) < n:
            c = stream.recv(n - len(buf))
            if not c: raise EOFError()
            buf += c
        return buf
    def u32():
        return struct.unpack("<I", r(4))[0]
    def rstr():
        n = u32(); b = r(n); r(1); return b.decode()
    def rsig():
        n = r(1)[0]; b = r(n); r(1); return b.decode()
    return r, u32, rstr, rsig


def r_val(stream, r, u32, rstr, rsig, sig):
    if sig == "y": return r(1)[0]
    if sig == "u": return u32()
    if sig == "i": return struct.unpack("<i", r(4))[0]
    if sig == "b": return bool(u32())
    if sig == "d": return struct.unpack("<d", r(8))[0]
    if sig in ("s", "o"): return rstr()
    if sig == "g": return rsig()
    if sig == "as":
        n = u32(); data = r(n)
        out, pos = [], 0
        while pos + 4 <= len(data):
            pos = (pos + 3) // 4 * 4
            if pos + 4 > len(data): break
            ln = struct.unpack("<I", data[pos:pos + 4])[0]; pos += 4
            out.append(data[pos:pos + ln].decode()); pos += ln + 1
        return out
    if sig == "a{sv}":
        n = u32(); data = r(n)
        out, pos = {}, 0
        def pad8(p):
            return (p + 7) // 8 * 8
        while pos < len(data):
            pos = pad8(pos)
            ln = struct.unpack("<I", data[pos:pos + 4])[0]; pos += 4
            k = data[pos:pos + ln].decode(); pos += ln + 1
            sl = data[pos]; pos += 1
            vsig = data[pos:pos + sl].decode(); pos += sl + 1
            if vsig == "s":
                ln2 = struct.unpack("<I", data[pos:pos + 4])[0]; pos += 4
                out[k] = data[pos:pos + ln2].decode(); pos += ln2 + 1
            elif vsig == "y":
                out[k] = data[pos]; pos += 1
            elif vsig == "b":
                pos = (pos + 3) // 4 * 4; out[k] = bool(struct.unpack("<I", data[pos:pos + 4])[0]); pos += 4
            elif vsig == "d":
                pos = (pos + 7) // 8 * 8; out[k] = struct.unpack("<d", data[pos:pos + 8])[0]; pos += 8
            elif vsig == "u":
                pos = (pos + 3) // 4 * 4; out[k] = struct.unpack("<I", data[pos:pos + 4])[0]; pos += 4
            else:
                break
        return out
    raise ValueError("read unsupported " + sig)


def handle(conn):
    logf = open(LOG, "a", buffering=1)
    try:
        # auth
        conn.recv(1)
        line = b""
        while not line.endswith(b"\n"):
            line += conn.recv(1)
        conn.sendall(b"OK 0123456789abcdef0123456789abcdef\r\n")
        line = b""
        while not line.endswith(b"\n"):
            line += conn.recv(1)
        conn.sendall(b"AGREE_UNIX_FD\r\n") if line.startswith(b"NEGOTIATE") else None
        r, u32, rstr, rsig = reader(conn)
        while True:
            hdr = r(16)
            if hdr[0:1] != b"l":
                return
            mtype = hdr[1]
            body_len = struct.unpack("<I", hdr[4:8])[0]
            serial = struct.unpack("<I", hdr[8:12])[0]
            fields_len = struct.unpack("<I", hdr[12:16])[0]
            fields = r(fields_len)
            pad = (8 - (16 + fields_len) % 8) % 8
            if pad: r(pad)
            body = r(body_len)
            fpath = fiface = fmember = fdest = fsig = None
            pos = 0
            def fpad(n):
                return (pos + n - 1) // n * n
            while pos < len(fields):
                pos = fpad(8)
                if pos >= len(fields): break
                code = fields[pos]; pos += 1
                sl = fields[pos]; pos += 1
                vsig = fields[pos:pos + sl].decode(); pos += sl + 1
                if vsig in ("s", "o"):
                    ln = struct.unpack("<I", fields[pos:pos + 4])[0]; pos += 4
                    val = fields[pos:pos + ln].decode(); pos += ln + 1
                elif vsig == "g":
                    ln = fields[pos]; pos += 1
                    val = fields[pos:pos + ln].decode(); pos += ln + 1
                elif vsig == "u":
                    pos = fpad(4); val = struct.unpack("<I", fields[pos:pos + 4])[0]; pos += 4
                else:
                    break
                if code == 1: fpath = val
                elif code == 2: fiface = val
                elif code == 3: fmember = val
                elif code == 5: pass
                elif code == 6: fdest = val
                elif code == 8: fsig = val

            import io
            bs = io.BytesIO(body)
            def br(n):
                b = bs.read(n)
                if len(b) < n: raise EOFError()
                return b
            def bu32():
                while bs.tell() % 4: br(1)
                return struct.unpack("<I", br(4))[0]
            def brstr():
                while bs.tell() % 4: br(1)
                n = bu32(); b = br(n); br(1); return b.decode()
            def brsig():
                n = br(1)[0]; b = br(n); br(1); return b.decode()
            def bval(sig):
                if sig == "y": return br(1)[0]
                if sig == "u": return bu32()
                if sig == "i": return struct.unpack("<i", struct.pack("<I", bu32()))[0]
                if sig == "b": return bool(bu32())
                if sig == "d":
                    while bs.tell() % 8: br(1)
                    return struct.unpack("<d", br(8))[0]
                if sig in ("s", "o"): return brstr()
                if sig == "g": return brsig()
                if sig == "as":
                    n = bu32(); data = br(n); out, p = [], 0
                    while p + 4 <= len(data):
                        p = (p + 3) // 4 * 4
                        if p + 4 > len(data): break
                        ln = struct.unpack("<I", data[p:p + 4])[0]; p += 4
                        out.append(data[p:p + ln].decode()); p += ln + 1
                    return out
                if sig == "a{sv}":
                    n = bu32(); data = br(n); base = bs.tell() - n; out, p = {}, 0
                    def alignp(a):
                        nonlocal p
                        p += (-(base + p)) % a
                    while True:
                        alignp(8)
                        if p + 8 > len(data): break
                        ln = struct.unpack("<I", data[p:p + 4])[0]; p += 4
                        k = data[p:p + ln].decode(); p += ln + 1
                        sl = data[p]; p += 1
                        vs = data[p:p + sl].decode(); p += sl + 1
                        if vs == "s":
                            alignp(4)
                            ln2 = struct.unpack("<I", data[p:p + 4])[0]; p += 4
                            out[k] = data[p:p + ln2].decode(); p += ln2 + 1
                        elif vs == "y": out[k] = data[p]; p += 1
                        elif vs == "b":
                            alignp(4); out[k] = bool(struct.unpack("<I", data[p:p + 4])[0]); p += 4
                        elif vs == "d":
                            alignp(8); out[k] = struct.unpack("<d", data[p:p + 8])[0]; p += 8
                        elif vs == "u":
                            alignp(4); out[k] = struct.unpack("<I", data[p:p + 4])[0]; p += 4
                        else:
                            break
                    return out
                raise ValueError("body read " + sig)
            sigs = split_sig(fsig or "")
            args = [bval(s) for s in sigs]

            if fmember == "Hello":
                msg, _ = build_msg(2, "s", [":1.42"], reply_serial=serial, dest=fdest)
                conn.sendall(msg); continue
            if fmember == "AddMatch":
                msg, _ = build_msg(2, "", [], reply_serial=serial, dest=fdest)
                conn.sendall(msg); continue
            if fmember == "GetCapabilities":
                msg, _ = build_msg(2, "as", [["actions", "body", "body-markup", "icon-static", "persistence"]], reply_serial=serial, dest=fdest)
                conn.sendall(msg); continue
            if fmember == "Notify":
                app_name, replaces, icon, summary, nbody, actions, hints, timeout = args
                logf.write(json.dumps({
                    "method": "Notify", "app_name": app_name, "replaces_id": replaces, "app_icon": icon,
                    "summary": summary, "body": nbody, "actions": actions, "hints": hints, "timeout": timeout,
                }) + "\n")
                nid = replaces if replaces else next_serial[0]
                msg, _ = build_msg(2, "u", [nid], reply_serial=serial, dest=fdest)
                conn.sendall(msg); continue
            if fmember == "CloseNotification":
                logf.write(json.dumps({"method": "CloseNotification", "id": args[0]}) + "\n")
                msg, _ = build_msg(2, "", [], reply_serial=serial, dest=fdest)
                conn.sendall(msg); continue
            msg, _ = build_msg(2, "", [], reply_serial=serial, dest=fdest)
            conn.sendall(msg)
    except Exception as e:
        import traceback; print(traceback.format_exc(), flush=True)
    finally:
        try: conn.close()
        except Exception: pass


def main():
    try: os.unlink(SOCK)
    except FileNotFoundError: pass
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(SOCK)
    srv.listen(8)
    print("READY", flush=True)
    while True:
        c, _ = srv.accept()
        threading.Thread(target=handle, args=(c,), daemon=True).start()


if __name__ == "__main__":
    main()
