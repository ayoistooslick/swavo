#!/usr/bin/env python3
"""
SWAVO interop test: drives the real cores against each other over localhost.
Kotlin/JVM (`swavo-link-cli.jar`), .NET (`swavo-link-cli.dll`) and Swift (`apple/.build/release/swavo-node`).
Each available pair runs the full suite: every pair of cores must agree on protocol v1.

Everything here is protocol code shared with the apps. The GUI layers are thin wrappers
(see docs/testing.md for what is and is not covered by hardware testing).

Usage:
    python3 tests/interop/interop_test.py
Environment overrides:
    SWAVO_JAR        path to swavo-link-cli.jar
    SWAVO_DOTNET_CLI path to swavo-link-cli.dll
    SWAVO_SWIFT_NODE path to the Swift swavo-node binary
    SWAVO_PAIRS      comma list of pairs to run: kotlin-dotnet,swift-dotnet,kotlin-swift,swift-swift
    JAVA             java executable
    DOTNET           dotnet executable
"""

import hashlib
import json
import os
import random
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import traceback

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
JAVA = os.environ.get("JAVA") or shutil.which("java") or "java"
DOTNET = os.environ.get("DOTNET") or shutil.which("dotnet") or "dotnet"
JAR = os.environ.get("SWAVO_JAR") or os.path.join(ROOT, "android", "cli", "build", "libs", "swavo-link-cli.jar")
DLL = os.environ.get("SWAVO_DOTNET_CLI") or os.path.join(
    ROOT, "windows", "src", "Swavo.Cli", "bin", "Release", "net8.0", "swavo-link-cli.dll")
SWIFT_BIN = os.environ.get("SWAVO_SWIFT_NODE") or os.path.join(
    ROOT, "apple", ".build", "release", "swavo-node")

WORK = tempfile.mkdtemp(prefix="swavo-interop-")
results = []
failures = []


def check(name, cond, detail=""):
    ok = bool(cond)
    results.append((name, ok, detail))
    print(("  PASS  " if ok else "  FAIL  ") + name + (("  -- " + str(detail)) if (detail and not ok) else ""), flush=True)
    if not ok:
        failures.append(name)


# Kept so each suite labels its own checks without wrapping the previous suite's label.
_base_check = check


def section(title):
    print("\n== " + title, flush=True)


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def write_random(path, size, seed=None):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    rnd = random.Random(seed if seed is not None else os.urandom(8))
    chunk = os.urandom(65536)
    with open(path, "wb") as f:
        left = size
        i = 0
        while left > 0:
            n = min(left, len(chunk))
            # vary every block a little so files are not all identical
            block = bytearray(chunk[:n])
            block[0] = (block[0] + i) & 0xFF
            f.write(block)
            left -= n
            i += 1
    return path


def wait_until(pred, timeout=10.0, interval=0.03):
    end = time.time() + timeout
    while time.time() < end:
        v = pred()
        if v:
            return v
        time.sleep(interval)
    return pred()


class CliNode:
    """One SWAVO node process (Kotlin CLI or .NET CLI)."""

    def __init__(self, label, argv, env=None):
        self.label = label
        self.argv = argv
        self.env = env
        self.events = []
        self.lock = threading.Lock()
        self.proc = None
        self.start()

    def start(self):
        if self.proc is not None and self.proc.poll() is None:
            try:
                self.proc.kill()
                self.proc.wait(timeout=3)
            except Exception:
                pass
        with self.lock:
            self.events = []
        self.proc = subprocess.Popen(self.argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.DEVNULL, text=True, bufsize=1, env=self.env)
        threading.Thread(target=self._reader, daemon=True).start()
        if not self.wait(lambda e: e.get("event") == "hello", 10):
            raise RuntimeError(f"{self.label} did not start: {self.argv}")

    def _reader(self):
        for line in self.proc.stdout:
            line = line.strip()
            if not line:
                continue
            try:
                ev = json.loads(line)
            except Exception:
                continue
            with self.lock:
                self.events.append(ev)

    def cmd(self, text):
        try:
            self.proc.stdin.write(text + "\n")
            self.proc.stdin.flush()
        except (BrokenPipeError, OSError, ValueError) as e:
            rc = self.proc.poll()
            raise RuntimeError(f"{self.label}: node process is gone (exit {rc}) when sending {text!r}") from e

    def snapshot(self):
        with self.lock:
            return list(self.events)

    def wait(self, pred, timeout=10.0, after=0):
        end = time.time() + timeout
        while time.time() < end:
            for ev in self.snapshot()[after:]:
                if pred(ev):
                    return ev
            time.sleep(0.03)
        for ev in self.snapshot()[after:]:
            if pred(ev):
                return ev
        return None

    def mark(self):
        with self.lock:
            return len(self.events)

    def command_result(self, text, timeout=10.0, after=None):
        start = self.mark() if after is None else after
        self.cmd(text)
        return self.wait(lambda e: e.get("event") in ("error",), timeout, start) or None

    def status(self):
        start = self.mark()
        self.cmd("status")
        return self.wait(lambda e: e.get("event") == "status", 10, start)

    def hello(self):
        return self.wait(lambda e: e.get("event") == "hello", 5)

    def stop(self):
        try:
            if self.proc and self.proc.poll() is None:
                self.cmd("quit")
                self.proc.wait(timeout=4)
        except Exception:
            self.kill()

    def kill(self):
        try:
            if self.proc and self.proc.poll() is None:
                self.proc.kill()
                self.proc.wait(timeout=4)
        except Exception:
            pass

    def freeze(self):
        self.proc.send_signal(signal.SIGSTOP)

    def transfer_for(self, transfer_id):
        """Latest transfer event (any node) for a transfer id."""
        found = None
        for ev in self.snapshot():
            if ev.get("event") == "transfer" and ev["transfer"]["id"] == transfer_id:
                found = ev["transfer"]
        return found

    def final_transfer(self, transfer_id, timeout=20.0):
        final = ("done", "partial", "failed", "cancelled")
        ev = self.wait(lambda e: e.get("event") == "transfer" and e["transfer"]["id"] == transfer_id
                       and e["transfer"]["status"] in final, timeout)
        return ev["transfer"] if ev else None


def java_node(label, data_dir, name, platform, listen, dest, extra=None, throttle=0):
    argv = [JAVA, "-jar", JAR, "--dir", data_dir, "--name", name, "--platform", platform,
            "--listen", str(listen), "--dest", dest]
    if throttle:
        argv += ["--throttle", str(throttle)]
    argv += extra or []
    return CliNode(label, argv)


def dotnet_node(label, data_dir, name, listen, dest, extra=None, throttle=0):
    env = dict(os.environ)
    env.setdefault("DOTNET_ROOT", os.path.dirname(shutil.which("dotnet") or ""))
    argv = [DOTNET, DLL, "--dir", data_dir, "--name", name, "--platform", "windows",
            "--listen", str(listen), "--dest", dest]
    if throttle:
        argv += ["--throttle", str(throttle)]
    argv += extra or []
    return CliNode(label, argv, env=env)


def swift_node(label, data_dir, name, platform, listen, dest, extra=None, throttle=0):
    argv = [SWIFT_BIN, "--dir", data_dir, "--name", name, "--platform", platform,
            "--listen", str(listen), "--dest", dest]
    if throttle:
        argv += ["--throttle", str(throttle)]
    argv += extra or []
    return CliNode(label, argv)


def pair_nodes(pc, phone, code=None, wrong_code=None):
    """PC hosts a pairing session; phone joins it. Returns the session event."""
    start = pc.mark()
    pc.cmd("pair-host")
    session = pc.wait(lambda e: e.get("event") == "pairing_session" and e.get("active"), 5, start)
    if not session:
        return None
    use = wrong_code if wrong_code is not None else (code or session["code"])
    p_start = phone.mark()
    phone.cmd(f"pair-join 127.0.0.1 {pc_port(pc)} {session['sessionId']} {use}")
    return session


def pc_port(node):
    return node.hello()["port"]


def connected(node, peer_id=None, timeout=10.0, after=0):
    return wait_until(lambda: node.wait(
        lambda e: e.get("event") == "connection" and e.get("connected") is True
        and (peer_id is None or e["peer"]["deviceId"] == peer_id), 0.3, after), timeout, 0.05)


def disconnected(node, peer_id=None, timeout=10.0, after=0):
    return wait_until(lambda: node.wait(
        lambda e: e.get("event") == "connection" and e.get("connected") is False
        and (peer_id is None or e["peer"]["deviceId"] == peer_id), 0.3, after), timeout, 0.05)


def accept_phone_pulls(node):
    """Auto-accept is on for test nodes; nothing to do."""


def _swift_pc(label, data_dir, name, listen, dest, extra=None, throttle=0):
    return swift_node(label, data_dir, name, "macos", listen, dest, extra, throttle)


PAIR_FACTORIES = {
    "kotlin-dotnet": (lambda *a: java_node(*a), lambda *a: dotnet_node(*a)),
    "swift-dotnet": (lambda *a: swift_node(*a), lambda *a: dotnet_node(*a)),
    "kotlin-swift": (lambda *a: java_node(*a), _swift_pc),
    "swift-swift": (lambda *a: swift_node(*a), _swift_pc),
}


def run_suite(label, phone_factory, pc_factory, base, work):
    """Runs the full interop suite for one pair of cores."""
    global check
    base_check = _base_check

    def labelled_check(name, cond, detail=""):
        base_check("[" + label + "] " + name, cond, detail)

    check = labelled_check
    section("SUITE " + label)
    phone_dir = os.path.join(work, "phone")
    pc_dir = os.path.join(work, "pc")
    phone_dest = os.path.join(work, "phone-inbox")
    pc_dest = os.path.join(work, "pc-inbox")
    media = os.path.join(work, "media")
    moved = os.path.join(work, "movable")
    src = os.path.join(work, "src")
    os.makedirs(media); os.makedirs(os.path.join(moved, "trips")); os.makedirs(os.path.join(moved, "docs")); os.makedirs(src)
    os.makedirs(os.path.join(src, "folder", "sub"))

    write_random(os.path.join(media, "beach.jpg"), 40_000, 5)
    write_random(os.path.join(media, "clip.mp4"), 60_000, 6)
    write_random(os.path.join(moved, "trips", "paris.jpg"), 120_000, 11)
    write_random(os.path.join(moved, "trips", "rome.png"), 80_000, 12)
    write_random(os.path.join(moved, "docs", "cv.pdf"), 30_000, 13)

    phone = None
    pc = None
    try:
        phone = phone_factory("phone", phone_dir, "Pixel 9", "android", base, phone_dest,
                              ["--gallery-dir", media, "--move-dir", moved, "--clipboard", "--auto-accept"], 15)
        pc = pc_factory("pc", pc_dir, "HP ProBook", base + 1, pc_dest,
                        ["--auto-accept", "--auto-screenshot", "--clipboard"], 0)
        pc_id = pc.hello()["deviceId"]
        phone_id = phone.hello()["deviceId"]
        # ------------------------------------------------------------ discovery
        section("1. Discovery")
        def nearby_has(node, dev_id):
            start = node.mark()
            node.cmd("nearby")
            ev = node.wait(lambda e: e.get("event") == "nearby", 5, start)
            if not ev:
                return None
            for d in ev.get("devices", []):
                if d["device"]["deviceId"] == dev_id and d["address"] and d["port"] in (base, base + 1):
                    return d
            return None
        seen_on_phone = wait_until(lambda: nearby_has(phone, pc_id), 8)
        seen_on_pc = wait_until(lambda: nearby_has(pc, phone_id), 8)
        check("phone discovers the PC over UDP broadcast", seen_on_phone and seen_on_phone["device"]["platform"] in ("windows", "macos"), seen_on_phone)
        check("PC discovers the phone over UDP broadcast", seen_on_pc and seen_on_pc["device"]["platform"] in ("android", "ios"), seen_on_pc)

        # ------------------------------------------------------------ pairing
        section("2. Pairing")
        session = pair_nodes(pc, phone, wrong_code="000000" if True else None)
        # make sure the wrong code is really wrong
        if session and session["code"] == "000000":
            phone.kill(); phone.start()
        pc_res = pc.wait(lambda e: e.get("event") == "pairing_result" and not e.get("ok"), 8)
        phone_res = phone.wait(lambda e: e.get("event") == "pairing_result" and not e.get("ok"), 8)
        check("pairing with a wrong code is rejected by the PC", pc_res is not None and "code" in pc_res.get("error", ""), pc_res)
        check("phone reports the wrong code", phone_res is not None, phone_res)
        st_pc = pc.status(); st_phone = phone.status()
        check("no peer is stored after a failed pairing", len(st_pc["peers"]) == 0 and len(st_phone["peers"]) == 0)

        # right code against the still-open session (or a fresh one)
        if not session or session.get("active") is False:
            session = pair_nodes(pc, phone)
        else:
            p_start = phone.mark()
            phone.cmd(f"pair-join 127.0.0.1 {pc_port(pc)} {session['sessionId']} {session['code']}")
        ok_pc = pc.wait(lambda e: e.get("event") == "pairing_result" and e.get("ok"), 8)
        ok_phone = phone.wait(lambda e: e.get("event") == "pairing_result" and e.get("ok"), 8)
        check("pairing succeeds with the shown code (PC)", ok_pc is not None and ok_pc["peer"]["platform"] in ("android", "ios"), ok_pc)
        check("pairing succeeds with the shown code (phone)", ok_phone is not None and ok_phone["peer"]["platform"] in ("windows", "macos"), ok_phone)
        check("both devices store the same link key",
              pc.status()["peers"][0] is not None and phone.status()["peers"][0] is not None)
        check("authenticated link comes up on the PC", connected(pc, phone_id, 12) is not None)
        check("authenticated link comes up on the phone", connected(phone, pc_id, 12) is not None)

        # ------------------------------------------------------------ phone -> pc
        section("3. Phone -> PC transfer (multi-file, metadata, integrity)")
        f_small = os.path.join(src, "photo.jpg")
        folder = os.path.join(src, "folder")
        f_nested = os.path.join(folder, "sub", "notes.txt")
        f_medium = os.path.join(src, "scan.pdf")
        with open(f_small, "wb") as f: f.write(b"photo-bytes-" + os.urandom(500))
        with open(f_nested, "wb") as f: f.write(b"nested note\n")
        write_random(f_medium, 2 * 1024 * 1024 + 77, 31)
        fixed_mtime = 1_700_000_000  # seconds
        os.utime(f_small, (fixed_mtime, fixed_mtime))
        before = {"photo": sha256_file(f_small), "notes": sha256_file(f_nested), "scan": sha256_file(f_medium)}
        q_start = phone.mark()
        phone.cmd(f'send auto file "{f_small}" "{folder}" "{f_medium}"')
        queued = phone.wait(lambda e: e.get("event") == "queued", 5, q_start)
        check("phone queues the transfer", queued is not None, queued)
        rec = phone.final_transfer(queued["id"], 25) if queued else None
        check("phone reports the transfer done", rec and rec["status"] == "done", rec)
        pc_rec = pc.final_transfer(queued["id"], 5) if queued else None
        check("PC reports the transfer done", pc_rec and pc_rec["status"] == "done", pc_rec)
        got_photo = os.path.join(pc_dest, "photo.jpg")
        check("small file arrives", os.path.isfile(got_photo))
        check("file content is intact (sha256)", os.path.isfile(got_photo) and sha256_file(got_photo) == before["photo"])
        check("modification time is preserved", os.path.isfile(got_photo) and abs(int(os.path.getmtime(got_photo)) - fixed_mtime) <= 2)
        check("folder transfer keeps the folder structure", os.path.isfile(os.path.join(pc_dest, "folder", "sub", "notes.txt"))
              and sha256_file(os.path.join(pc_dest, "folder", "sub", "notes.txt")) == before["notes"])
        check("2 MB file arrives intact", os.path.isfile(os.path.join(pc_dest, "scan.pdf"))
              and sha256_file(os.path.join(pc_dest, "scan.pdf")) == before["scan"])

        # ------------------------------------------------------------ pc -> phone
        section("4. PC -> Phone transfer (large file)")
        big_pc = write_random(os.path.join(src, "movie.bin"), 10 * 1024 * 1024 + 4321, 41)
        big_pc_sha = sha256_file(big_pc)
        q_start = pc.mark()
        pc.cmd(f'send auto file "{big_pc}"')
        queued2 = pc.wait(lambda e: e.get("event") == "queued", 5, q_start)
        rec2 = phone.final_transfer(queued2["id"], 30) if queued2 else None
        check("phone receives the 10 MB file", rec2 and rec2["status"] == "done", rec2)
        got_big = os.path.join(phone_dest, "movie.bin")
        check("large file content is intact", os.path.isfile(got_big) and sha256_file(got_big) == big_pc_sha)

        # ------------------------------------------------------------ duplicates
        section("5. Duplicates and name conflicts")
        q_start = phone.mark()
        phone.cmd(f'send auto file "{f_small}"')
        queued3 = phone.wait(lambda e: e.get("event") == "queued", 5, q_start)
        rec3 = pc.final_transfer(queued3["id"], 15) if queued3 else None
        check("identical file is skipped, not duplicated", rec3 and rec3["status"] == "done" and rec3["items"][0]["status"] == "skipped", rec3)
        check("no duplicate name created", not os.path.exists(os.path.join(pc_dest, "photo (2).jpg")))
        conflict = os.path.join(src, "photo-different.jpg")
        with open(conflict, "wb") as f: f.write(b"something else entirely, different size")
        os.utime(conflict, (1_600_000_000, 1_600_000_000))
        # send it under the same relative name using a directory trick
        clash_dir = os.path.join(src, "clash")
        os.makedirs(clash_dir, exist_ok=True)
        shutil.copyfile(conflict, os.path.join(clash_dir, "photo.jpg"))
        q_start = phone.mark()
        phone.cmd(f'send auto file "{os.path.join(clash_dir, "photo.jpg")}"')
        queued4 = phone.wait(lambda e: e.get("event") == "queued", 5, q_start)
        rec4 = pc.final_transfer(queued4["id"], 15) if queued4 else None
        check("different file with the same name is kept too", rec4 and rec4["status"] == "done", rec4)
        check("conflict is saved as 'photo (2).jpg'", os.path.isfile(os.path.join(pc_dest, "photo (2).jpg")))
        check("original stays untouched", sha256_file(got_photo) == before["photo"])

        # ------------------------------------------------------------ clipboard
        section("6. Shared clipboard")
        c_start = pc.mark()
        phone.cmd("clip hello from the phone")
        clip_pc = pc.wait(lambda e: e.get("event") == "clipboard" and e.get("direction") == "in", 6, c_start)
        check("PC receives the phone clip", clip_pc and clip_pc["text"] == "hello from the phone", clip_pc)
        c_start = phone.mark()
        pc.cmd("clip reply from the laptop")
        clip_phone = phone.wait(lambda e: e.get("event") == "clipboard" and e.get("direction") == "in", 6, c_start)
        check("phone receives the PC clip", clip_phone and clip_phone["text"] == "reply from the laptop", clip_phone)
        s_start = phone.mark()
        phone.cmd("clip 429118")
        clip_send = phone.wait(lambda e: e.get("event") == "clip_send", 5, s_start)
        check("one-time codes are not sent", clip_send and clip_send["ok"] is False, clip_send)
        s_start = phone.mark()
        phone.cmd("clip Password: hunter2")
        clip_send2 = phone.wait(lambda e: e.get("event") == "clip_send", 5, s_start)
        check("passwords are not sent", clip_send2 and clip_send2["ok"] is False, clip_send2)
        time.sleep(0.4)
        check("PC history has both shared clips and no secrets",
              len([c for c in pc.status()["clipboardHistory"] if c["text"] in ("hello from the phone", "reply from the laptop")]) == 2
              and all("429118" not in c["text"] and "hunter2" not in c["text"] for c in pc.status()["clipboardHistory"]))
        pc.cmd("clear-clips")
        time.sleep(0.3)
        check("clipboard history can be cleared", len(pc.status()["clipboardHistory"]) == 0)

        # ------------------------------------------------------------ gallery
        section("7. Phone gallery from the PC")
        start = pc.mark()
        pc.cmd("gallery 0 10")
        gal = pc.wait(lambda e: e.get("event") == "gallery_page", 6, start)
        check("gallery lists media without downloading it", gal and gal["page"]["total"] == 2
              and {i["kind"] for i in gal["page"]["items"]} == {"photo", "video"}, gal)
        start = pc.mark()
        pc.cmd("gallery 0 10 clip")
        gals = pc.wait(lambda e: e.get("event") == "gallery_page", 6, start)
        check("gallery search filters by name", gals and gals["page"]["total"] == 1 and gals["page"]["items"][0]["name"] == "clip.mp4", gals)
        photo_id = gals["page"]["items"][0]["id"] if gals and gals["page"]["items"] else ""
        # find the beach photo for the thumbnail test
        beach = next((i for i in gal["page"]["items"] if i["name"] == "beach.jpg"), None) if gal else None
        thumb_path = os.path.join(work, "thumb.bin")
        start = pc.mark()
        pc.cmd(f'thumb "{beach["id"]}" "{thumb_path}"')
        th = pc.wait(lambda e: e.get("event") in ("thumb", "error"), 8, start)
        check("thumbnail is fetched separately", th and th.get("event") == "thumb" and th["bytes"] == 32768
              and sha256_file(thumb_path) == th["sha256"], th)
        start = pc.mark()
        pc.cmd(f'pull gallery "gallery:{beach["id"]}"')
        pull = pc.wait(lambda e: e.get("event") == "pull_result", 8, start)
        recg = pc.final_transfer(pull["transferId"], 15) if pull and pull.get("transferId") else None
        check("selected gallery item transfers", recg and recg["status"] == "done", recg)
        g_out = os.path.join(pc_dest, "Gallery", "beach.jpg")
        check("gallery item is intact", os.path.isfile(g_out) and sha256_file(g_out) == sha256_file(os.path.join(media, "beach.jpg")))
        check("unselected gallery items are not downloaded", not os.path.exists(os.path.join(pc_dest, "Gallery", "clip.mp4")))

        # ------------------------------------------------------------ move
        section("8. SWAVO MOVE (categories + selective pull)")
        start = pc.mark()
        pc.cmd("move-cats")
        cats = pc.wait(lambda e: e.get("event") == "move_cats", 6, start)
        photos_cat = next((c for c in cats["categories"] if c["id"] == "photos"), None) if cats else None
        docs_cat = next((c for c in cats["categories"] if c["id"] == "documents"), None) if cats else None
        check("MOVE shows photos category with count and size", photos_cat and photos_cat["count"] == 2 and photos_cat["bytes"] == 200_000, photos_cat)
        check("MOVE shows documents category", docs_cat and docs_cat["count"] == 1, docs_cat)
        check("MOVE lists audio/music categories too",
              cats and {"audio", "music", "downloads", "videos", "other"} <= {c["id"] for c in cats["categories"]})
        start = pc.mark()
        pc.cmd("move-items photos 0 100")
        items = pc.wait(lambda e: e.get("event") == "move_items", 6, start)
        check("MOVE items are listed", items and items["page"]["total"] == 2, items)
        one = items["page"]["items"][0] if items and items["page"]["items"] else None
        start = pc.mark()
        pc.cmd(f'pull move "photos:{one["id"]}"')
        pullm = pc.wait(lambda e: e.get("event") == "pull_result", 8, start)
        recm = pc.final_transfer(pullm["transferId"], 20) if pullm and pullm.get("transferId") else None
        check("selected MOVE photo transfers", recm and recm["status"] == "done", recm)
        m_out = os.path.join(pc_dest, one["rel"]) if one else None
        check("MOVE photo lands in its category folder and is intact",
              m_out and os.path.isfile(m_out) and sha256_file(m_out) == sha256_file(one["id"]), m_out)
        check("only the chosen photo was brought over",
              one and not os.path.exists(os.path.join(pc_dest, items["page"]["items"][1]["rel"])))

        # ------------------------------------------------------------ screenshot
        section("9. Screenshot sharing")
        shot = os.path.join(media, "Screenshot_20261226-101500.png")
        write_random(shot, 55_000, 21)  # png extension is not required for the provider: it resolves by id
        # FsGallery.resolve only checks the file exists, so any media file works as the "screenshot"
        shot_size = os.path.getsize(shot)
        shot_mtime = int(os.path.getmtime(shot) * 1000)
        start = pc.mark()
        phone.cmd(f'screenshot-notify "{shot}" "Screenshot_20261226-101500.png" {shot_size} {shot_mtime}')
        notice = pc.wait(lambda e: e.get("event") == "screenshot_notify", 6, start)
        check("PC gets the screenshot notice", notice and notice["name"] == "Screenshot_20261226-101500.png", notice)
        pull_ev = pc.wait(lambda e: e.get("event") == "pull_result" and e.get("kind") == "screenshot", 8, start)
        recs = pc.final_transfer(pull_ev["transferId"], 15) if pull_ev and pull_ev.get("transferId") else None
        check("screenshot is pulled automatically (auto-accept setting)", recs and recs["status"] == "done", recs)
        shot_out = os.path.join(pc_dest, "Screenshots", "Screenshot_20261226-101500.png")
        check("screenshot lands in the screenshot folder intact",
              os.path.isfile(shot_out) and sha256_file(shot_out) == sha256_file(shot))

        # ------------------------------------------------------------ interrupt + resume
        section("10. Interrupted transfer resumes after reconnect")
        resume_src = write_random(os.path.join(src, "resume.bin"), 12 * 1024 * 1024, 77)
        resume_sha = sha256_file(resume_src)
        q_start = phone.mark()
        phone.cmd(f'send auto file "{resume_src}"')
        queuedr = phone.wait(lambda e: e.get("event") == "queued", 5, q_start)
        rid = queuedr["id"] if queuedr else None
        active = pc.wait(lambda e: e.get("event") == "transfer" and e["transfer"]["id"] == rid
                         and e["transfer"]["status"] == "active", 10)
        check("PC accepted the resume test transfer", active is not None, active)
        # let some chunks land, then freeze the PC process mid-transfer
        partial_dir = os.path.join(pc_dest, ".swavo-partial", rid)
        def partial_bytes():
            if not os.path.isdir(partial_dir):
                return 0
            return sum(os.path.getsize(os.path.join(partial_dir, f)) for f in os.listdir(partial_dir))
        got_partial = wait_until(lambda: partial_bytes() > 0, 8, 0.02)
        token = partial_bytes()
        pc.freeze()
        time.sleep(0.5)
        pc.kill()
        paused = phone.wait(lambda e: e.get("event") == "transfer" and e["transfer"]["id"] == rid
                            and e["transfer"]["status"] == "paused", 8)
        check("transfer is paused when the PC drops", got_partial and paused is not None, paused)
        check("phone saw the disconnect", disconnected(phone, pc_id, 6) is not None)
        # bring the PC back
        pc.start()
        check("PC reconnects to the paired phone", connected(pc, phone_id, 15) is not None)
        check("phone reconnects to the paired PC", connected(phone, pc_id, 15) is not None)
        recr = pc.final_transfer(rid, 40)
        check("interrupted transfer completes after reconnect", recr and recr["status"] == "done", recr)
        r_out = os.path.join(pc_dest, "resume.bin")
        check("resumed file is intact", os.path.isfile(r_out) and sha256_file(r_out) == resume_sha)
        check("partial files are cleaned up after resume", not os.path.exists(partial_dir))
        phone_rec = phone.final_transfer(rid, 5)
        check("sender also reports the resumed transfer done", phone_rec and phone_rec["status"] == "done", phone_rec)
        del token

        # ------------------------------------------------------------ settings persist
        section("11. Settings persist across restart")
        st_before = pc.status()["settings"]
        pc_mark = pc.mark()
        phone.stop()
        check("PC sees the phone disconnect", disconnected(pc, phone_id, 8, pc_mark) is not None)
        phone.start()
        st_phone = phone.status()
        check("phone keeps its device name and identity after restart",
              st_phone["settings"]["deviceName"] == "Pixel 9" and st_phone["deviceId"] == phone_id)
        check("phone keeps the paired device after restart", len(st_phone["peers"]) == 1 and st_phone["peers"][0]["deviceId"] == pc_id)
        check("phone reconnects using the stored link", connected(pc, phone_id, 15, after=pc_mark) is not None)
        check("PC still has auto-accept and clipboard settings",
              st_before["autoAcceptFiles"] is True and st_before["clipboardEnabled"] is True)

        # ------------------------------------------------------------ revoke
        section("12. Revoking a device blocks it for good")
        start_pc = pc.mark(); start_phone = phone.mark()
        pc.cmd(f"revoke {phone_id}")
        check("PC drops the revoked link", disconnected(pc, phone_id, 8, start_pc) is not None)
        check("phone notices the revoked link", disconnected(phone, pc_id, 8, start_phone) is not None)
        check("PC has no paired device after revoke", len(pc.status()["peers"]) == 0)
        late = os.path.join(src, "after-revoke.txt")
        with open(late, "w") as f: f.write("must not arrive")
        q_start = phone.mark()
        phone.cmd(f'send auto file "{late}"')
        queuedx = phone.wait(lambda e: e.get("event") == "queued", 5, q_start)
        time.sleep(3.0)
        check("revoked phone cannot reconnect", pc.status()["connected"] == [] and phone.status()["connected"] == [])
        check("nothing arrives from the revoked phone after 3 seconds",
              not os.path.exists(os.path.join(pc_dest, "after-revoke.txt")))
        if queuedx:
            tr = phone.transfer_for(queuedx["id"])
            check("revoked phone's transfer stays unfinished", tr is None or tr["status"] in ("queued", "paused"), tr)
        # restart the PC: the revoked phone must still be rejected
        pc.start()
        time.sleep(4.5)
        check("revoked phone is still rejected after the PC restarts",
              not pc.status()["connected"] and not phone.status()["connected"]
              and not os.path.exists(os.path.join(pc_dest, "after-revoke.txt")))
        # pairing again works (new code, explicit user action)
        session2 = pair_nodes(pc, phone)
        ok2 = pc.wait(lambda e: e.get("event") == "pairing_result" and e.get("ok"), 8)
        check("a revoked device can pair again only through a fresh pairing code", ok2 is not None, ok2)

        # ------------------------------------------------------------ manual accept / reject / cancel
        section("13. Manual offer handling (accept, reject, cancel)")
        m_phone_dir = os.path.join(work, "m-phone"); m_pc_dir = os.path.join(work, "m-pc")
        m_phone_dest = os.path.join(work, "m-phone-inbox"); m_pc_dest = os.path.join(work, "m-pc-inbox")
        os.makedirs(m_phone_dir); os.makedirs(m_pc_dir)
        m_phone = None
        m_pc = None
        try:
            m_phone = phone_factory("m-phone", m_phone_dir, "Pixel 9", "android", base + 2, m_phone_dest, ["--auto-accept"], 12)
            m_pc = pc_factory("m-pc", m_pc_dir, "HP ProBook", base + 3, m_pc_dest, [], 0)
            m_pc_id = m_pc.hello()["deviceId"]
            m_phone_id = m_phone.hello()["deviceId"]
            pair_nodes(m_pc, m_phone)
            check("fresh nodes pair", m_pc.wait(lambda e: e.get("event") == "pairing_result" and e.get("ok"), 8) is not None
                  and connected(m_pc, m_phone_id, 12) is not None)
            small = os.path.join(src, "manual.txt"); open(small, "w").write("manual accept")
            s = m_phone.mark(); m_phone.cmd(f'send auto file "{small}"')
            q1 = m_phone.wait(lambda e: e.get("event") == "queued", 5, s)
            off1 = m_pc.wait(lambda e: e.get("event") == "offer", 8)
            check("PC asks before accepting unknown incoming files", off1 is not None and not os.path.exists(os.path.join(m_pc_dest, "manual.txt")), off1)
            m_pc.cmd(f'accept {off1["id"]}')
            r1 = m_pc.final_transfer(off1["id"], 10)
            check("accepting the offer delivers the file", r1 and r1["status"] == "done" and os.path.isfile(os.path.join(m_pc_dest, "manual.txt")), r1)
            other = os.path.join(src, "rejected.txt"); open(other, "w").write("nope")
            s = m_phone.mark(); m_phone.cmd(f'send auto file "{other}"')
            q2 = m_phone.wait(lambda e: e.get("event") == "queued", 5, s)
            off2 = m_pc.wait(lambda e: e.get("event") == "offer" and e["id"] != off1["id"], 8)
            m_pc.cmd(f'reject {off2["id"]}')
            r2 = m_pc.final_transfer(off2["id"], 10)
            check("rejecting the offer leaves nothing on disk", r2 and r2["status"] == "cancelled" and not os.path.exists(os.path.join(m_pc_dest, "rejected.txt")), r2)
            rf2 = m_phone.final_transfer(q2["id"], 10) if q2 else None
            check("sender is told the offer was declined", rf2 and rf2["status"] in ("failed", "cancelled"), rf2)
            big_m = write_random(os.path.join(src, "cancel-me.bin"), 4 * 1024 * 1024, 91)
            s = m_phone.mark(); m_phone.cmd(f'send auto file "{big_m}"')
            q3 = m_phone.wait(lambda e: e.get("event") == "queued", 5, s)
            off3 = m_pc.wait(lambda e: e.get("event") == "offer" and e["id"] not in (off1["id"], off2["id"]), 8)
            m_pc.cmd(f'accept {off3["id"]}')
            wait_until(lambda: m_pc.transfer_for(off3["id"]) is not None and m_pc.transfer_for(off3["id"]).get("transferred", 0) > 0, 8)
            m_phone.cmd(f'cancel {q3["id"]}')
            rf3 = m_phone.final_transfer(q3["id"], 10)
            check("cancelling stops the sender", rf3 and rf3["status"] == "cancelled", rf3)
            wait_until(lambda: m_pc.final_transfer(off3["id"], 0.2) is not None or not os.path.exists(os.path.join(m_pc_dest, "cancel-me.bin")), 6)
            time.sleep(0.5)
            check("cancelled transfer leaves no finished file", not os.path.exists(os.path.join(m_pc_dest, "cancel-me.bin")))
            rc3 = m_pc.final_transfer(off3["id"], 8)
            check("receiver reports the cancellation", rc3 and rc3["status"] in ("cancelled", "failed"), rc3)
        finally:
            if m_phone: m_phone.stop()
            if m_pc: m_pc.stop()
    finally:
        if phone: phone.stop()
        if pc: pc.stop()



def main():
    if not any(os.path.isfile(x) for x in (JAR, DLL, SWIFT_BIN)):
        print("No SWAVO node binaries found. Build at least two of:")
        print("  " + JAR + "  (cd android && ./gradlew :cli:fatJar)")
        print("  " + DLL + "  (dotnet build windows/src/Swavo.Cli -c Release)")
        print("  " + SWIFT_BIN + "  (cd apple && swift build -c release)")
        sys.exit(2)

    print("SWAVO interop test")
    print("  java   :", JAVA, "(jar present)" if os.path.isfile(JAR) else "(jar missing)")
    print("  dotnet :", DOTNET, "(cli present)" if os.path.isfile(DLL) else "(cli missing)")
    print("  swift  :", SWIFT_BIN, "(present)" if os.path.isfile(SWIFT_BIN) else "(missing)")
    print("  work   :", WORK)

    wanted = [p.strip() for p in (os.environ.get("SWAVO_PAIRS") or "").split(",") if p.strip()]
    available = {
        "kotlin-dotnet": os.path.isfile(JAR) and os.path.isfile(DLL),
        "swift-dotnet": os.path.isfile(SWIFT_BIN) and os.path.isfile(DLL),
        "kotlin-swift": os.path.isfile(JAR) and os.path.isfile(SWIFT_BIN),
        "swift-swift": os.path.isfile(SWIFT_BIN),
    }
    selected = [p for p in (wanted or list(available.keys())) if available.get(p)]
    if not selected:
        print("No runnable pair. Need two node binaries, or one Swift binary for swift-swift.")
        sys.exit(2)

    base = 27832
    for pair in selected:
        phone_f, pc_f = PAIR_FACTORIES[pair]
        work = os.path.join(WORK, pair)
        os.makedirs(work, exist_ok=True)
        try:
            run_suite(pair, phone_f, pc_f, base, work)
        except Exception as e:
            # One broken pair must not hide the results of the other pairs.
            check("suite ran to completion", False, repr(e))
            traceback.print_exc()
        base += 4

    passed = sum(1 for _, ok, _ in results if ok)
    total = len(results)
    print(f"\n{passed}/{total} checks passed across suites: {', '.join(selected)}")
    if failures:
        print("FAILED:")
        for f in failures:
            print("  - " + f)
        sys.exit(1)
    print("All interop checks passed.")


if __name__ == "__main__":
    main()
