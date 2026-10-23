#!/usr/bin/env python3
"""game_mode_watch.py - the game mode detector (Linux, HUD v5).

Watches the Hyprland event socket and writes the pause-heavy flag the HUD reads:

    $HOME/.local/state/nexuslink/game_mode.json
    {"gaming": bool, "pause_heavy": bool, "since": iso|null, "updated_at": iso,
     "class": str}

This is the flag WRITER only. It is not a HUD hook: nothing in the deck calls
it, it is one more generator of the same file the fleet contract already names
(portal: v5/f3-gamemode, feeds/GAME_MODE_CONTRACT.md; that branch is not in this
one, so the field list in this docstring is the contract for now). The HUD side
reads the file through the GameMode singleton, so this process and the HUD share
no code, no socket and no state beyond one JSON object.

Signal: $XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock, the
event socket. Events used: activewindow (class), activewindowv2 (address),
fullscreen (0 none, 1..3 fullscreen or maximized), closewindow (the paused
window going away without a fullscreen 0).

A game is a fullscreen CLIENT on the output, never the shell itself: the HUD
namespace and quickshell are on a skip list, and an empty class never pauses.

Timing: the file is rewritten when the answer changes, and once every
--heartbeat seconds (default 60) while paused. The heartbeat is what keeps
updated_at inside the reader's 300 s staleness window: without it a long quiet
game would look like a dead detector and the HUD would come back.

Writes are atomic (temp file in the same directory, fsync, os.replace), so a
reader never sees half an object. Stdlib only, Python 3.9+.

Usage:
  game_mode_watch.py                     watch the live socket, write the flag
  game_mode_watch.py --socket PATH --out PATH --heartbeat 5
  game_mode_watch.py --once --socket PATH --out PATH   one connection, no loop
  game_mode_watch.py --self-check        hermetic socket + file round trip
"""

import argparse
import datetime
import json
import os
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

PROGRAM = "game_mode_watch.py"
FLAG_NAME = "game_mode.json"
HEARTBEAT_S = 60.0
CONNECT_RETRY_S = 2.0
# Layer surfaces never become the active window, but a dev harness or a nested
# shell can. None of these is a game.
SHELL_CLASSES = frozenset((
    "nexuslink-hud", "nexuslink-hud-v5", "nexuslink-background",
    "quickshell", "omarchy", "waybar",
))


def utc_now_iso(ts=None):
    when = datetime.datetime.now(datetime.timezone.utc) if ts is None else \
        datetime.datetime.fromtimestamp(ts, datetime.timezone.utc)
    return when.strftime("%Y-%m-%dT%H:%M:%SZ")


def default_state_dir():
    return Path.home() / ".local" / "state" / "nexuslink"


def default_socket():
    runtime = os.environ.get("XDG_RUNTIME_DIR") or ""
    sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE") or ""
    if not runtime or not sig:
        return None
    return str(Path(runtime) / "hypr" / sig / ".socket2.sock")


def atomic_write_json(path, obj):
    """temp file in the same directory, fsync, os.replace. Returns (ok, error)."""
    path = Path(path)
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp = tempfile.mkstemp(prefix="." + path.name + ".", dir=str(path.parent))
    except OSError as e:
        return False, str(e)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(obj, fh, indent=2)
            fh.write("\n")
            fh.flush()
            os.fsync(fh.fileno())
        os.chmod(tmp, 0o644)
        os.replace(tmp, str(path))
        return True, None
    except OSError as e:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        return False, str(e)


class Tracker(object):
    """The whole decision: last active class, last fullscreen value, run start.

    feed() takes one event socket line and returns the flag object, so the
    self-check exercises the same code the live socket does. No clock is read
    unless the caller leaves now unset.
    """

    def __init__(self):
        self.cls = ""
        self.addr = ""
        self.fullscreen = 0
        self.since = None            # ISO start of the current paused run
        self.dirty = True            # something worth writing

    @property
    def pause_heavy(self):
        if not self.cls or self.fullscreen <= 0:
            return False
        return self.cls.lower() not in SHELL_CLASSES

    def flag(self, now):
        paused = self.pause_heavy
        if paused and self.since is None:
            self.since = utc_now_iso(now)
        elif not paused:
            self.since = None
        return {
            "gaming": paused,
            "pause_heavy": paused,
            "since": self.since,
            "updated_at": utc_now_iso(now),
            "class": self.cls,
        }

    def feed(self, line, now=None):
        """One event line. Returns the flag object (never None)."""
        now = time.time() if now is None else now
        was = self.pause_heavy
        name, _, data = (line or "").strip().partition(">>")
        if name == "activewindow":
            self.cls = data.split(",")[0].strip()
            self.dirty = True
        elif name == "activewindowv2":
            self.addr = data.strip()
        elif name == "fullscreen":
            try:
                self.fullscreen = int((data or "0").strip())
            except ValueError:
                self.fullscreen = 0
            self.dirty = True
        elif name == "closewindow":
            # a game that closes without unfullscreening first
            if data.strip() and data.strip() == self.addr:
                self.fullscreen = 0
                self.dirty = True
        elif name in ("openwindow", "closewindow", "workspace", "focusedmon"):
            self.dirty = True
        if self.pause_heavy != was:
            self.dirty = True
        return self.flag(now)


def write_flag(out, doc):
    ok, err = atomic_write_json(out, doc)
    if not ok:
        sys.stderr.write("%s: write failed: %s\n" % (PROGRAM, err))
    return ok


def run(sock_path, out_path, heartbeat, once=False, quiet=False):
    """Connect, read lines, write the flag. Reconnects until killed."""
    while True:
        try:
            conn = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            conn.settimeout(heartbeat)
            conn.connect(sock_path)
        except OSError as e:
            if once:
                sys.stderr.write("%s: cannot connect to %s: %s\n" % (PROGRAM, sock_path, e))
                return 1
            time.sleep(CONNECT_RETRY_S)
            continue
        if not quiet:
            sys.stderr.write("%s: watching %s -> %s\n" % (PROGRAM, sock_path, out_path))
        tracker = Tracker()
        buf = b""
        last_write = 0.0
        try:
            while True:
                try:
                    chunk = conn.recv(4096)
                except socket.timeout:
                    # quiet socket: keep updated_at alive while paused
                    if tracker.pause_heavy:
                        write_flag(out_path, tracker.flag(time.time()))
                        last_write = time.time()
                    continue
                if not chunk:
                    break                       # compositor went away
                buf += chunk
                while b"\n" in buf:
                    raw, buf = buf.split(b"\n", 1)
                    doc = tracker.feed(raw.decode("utf-8", "replace"))
                    if tracker.dirty and (time.time() - last_write) > 0.05:
                        if write_flag(out_path, doc):
                            tracker.dirty = False
                            last_write = time.time()
                    if not quiet:
                        sys.stderr.write("%s: %s class=%r fullscreen=%d paused=%s\n" % (
                            PROGRAM, raw.decode("utf-8", "replace")[:80],
                            tracker.cls, tracker.fullscreen, doc["pause_heavy"]))
        except OSError as e:
            if not quiet:
                sys.stderr.write("%s: socket error: %s\n" % (PROGRAM, e))
        finally:
            conn.close()
        if once:
            return 0
        time.sleep(CONNECT_RETRY_S)


# --------------------------------------------------------------------------
# self-check
# --------------------------------------------------------------------------

class Checks(object):
    def __init__(self):
        self.failed = 0
        self.ran = 0

    def eq(self, label, got, want):
        self.ran += 1
        if got == want:
            print("ok   %s = %r" % (label, got))
        else:
            self.failed += 1
            print("FAIL %s: got %r want %r" % (label, got, want))

    def true(self, label, value, note=""):
        self.ran += 1
        if value:
            print("ok   %s" % label)
        else:
            self.failed += 1
            print("FAIL %s %s" % (label, note))

    def summary(self):
        print("\n%d checks, %d failed" % (self.ran, self.failed))
        return 1 if self.failed else 0


def self_check(script_path):
    checks = Checks()

    # ---- 1. the decision, without a socket -------------------------------
    tr = Tracker()
    doc = tr.feed("activewindow>>ArcRaiders,ARC RAIDERS", now=1000.0)
    checks.eq("no fullscreen yet", doc["pause_heavy"], False)
    doc = tr.feed("fullscreen>>1", now=1001.0)
    checks.eq("game fullscreen pauses", doc["pause_heavy"], True)
    checks.eq("class passes through", doc["class"], "ArcRaiders")
    checks.eq("since is the run start", doc["since"], utc_now_iso(1001.0))
    doc = tr.feed("fullscreen>>1", now=1060.0)
    checks.eq("since is stable across events", doc["since"], utc_now_iso(1001.0))
    checks.eq("updated_at moves", doc["updated_at"], utc_now_iso(1060.0))
    doc = tr.feed("fullscreen>>0", now=1070.0)
    checks.eq("unfullscreen resumes", doc["pause_heavy"], False)
    checks.eq("since cleared on resume", doc["since"], None)

    tr = Tracker()
    tr.feed("activewindow>>nexuslink-hud,", now=1.0)
    checks.eq("the shell never pauses", tr.feed("fullscreen>>1", now=2.0)["pause_heavy"], False)
    tr = Tracker()
    tr.feed("activewindow>>Quickshell,quickshell", now=1.0)
    checks.eq("quickshell never pauses", tr.feed("fullscreen>>2", now=2.0)["pause_heavy"], False)
    tr = Tracker()
    checks.eq("empty class never pauses", tr.feed("fullscreen>>1", now=2.0)["pause_heavy"], False)
    tr = Tracker()
    tr.feed("activewindow>>PioneerGame,", now=1.0)
    tr.feed("activewindowv2>>0xabc123", now=1.5)
    tr.feed("fullscreen>>2", now=2.0)
    checks.eq("maximized fullscreen pauses", tr.pause_heavy, True)
    doc = tr.feed("closewindow>>0xabc123", now=3.0)
    checks.eq("paused window closing resumes", doc["pause_heavy"], False)
    tr = Tracker()
    tr.feed("activewindow>>PioneerGame,", now=1.0)
    tr.feed("activewindowv2>>0xaaa", now=1.5)
    tr.feed("fullscreen>>1", now=2.0)
    checks.eq("another window closing keeps the pause",
              tr.feed("closewindow>>0xbbb", now=3.0)["pause_heavy"], True)
    tr = Tracker()
    checks.eq("junk line is not a crash", tr.feed("garbage-without-arrow", now=1.0)["pause_heavy"], False)
    tr = Tracker()
    tr.feed("activewindow>>ArcRaiders,", now=1.0)
    checks.eq("bad fullscreen value reads as off",
              tr.feed("fullscreen>>nope", now=2.0)["pause_heavy"], False)

    # ---- 2. the live loop: real unix socket, real file --------------------
    # A short path: unix socket paths cap at 104 bytes, so not $TMPDIR.
    tmp = Path(tempfile.mkdtemp(prefix="gm-", dir="/tmp"))
    sock_path = tmp / "s.sock"
    out_path = tmp / "game_mode.json"
    server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    server.bind(str(sock_path))
    server.listen(1)
    proc = None
    try:
        proc = subprocess.Popen(
            [sys.executable, script_path, "--socket", str(sock_path),
             "--out", str(out_path), "--heartbeat", "1"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        server.settimeout(10.0)
        conn, _ = server.accept()
        conn.sendall(b"activewindow>>ArcRaiders,ARC RAIDERS\n")
        conn.sendall(b"fullscreen>>1\n")

        def wait_flag(want, timeout=8.0):
            end = time.time() + timeout
            last = None
            while time.time() < end:
                if out_path.exists():
                    try:
                        last = json.loads(out_path.read_text(encoding="utf-8"))
                    except ValueError:
                        last = None
                    if last and last.get("pause_heavy") == want:
                        return last
                time.sleep(0.05)
            return last

        first = wait_flag(True)
        checks.eq("live socket pauses", (first or {}).get("pause_heavy"), True)
        checks.eq("live class", (first or {}).get("class"), "ArcRaiders")
        checks.true("live since is stamped", bool((first or {}).get("since")),
                    str(first))
        checks.eq("live doc has gaming", (first or {}).get("gaming"), True)

        # heartbeat: updated_at has to advance with no event at all
        time.sleep(2.4)
        beat = json.loads(out_path.read_text(encoding="utf-8"))
        checks.true("heartbeat advances updated_at",
                    beat.get("updated_at") != (first or {}).get("updated_at"),
                    "%r vs %r" % (beat.get("updated_at"), (first or {}).get("updated_at")))
        checks.eq("heartbeat keeps since", beat.get("since"), (first or {}).get("since"))

        conn.sendall(b"fullscreen>>0\n")
        off = wait_flag(False)
        checks.eq("live socket resumes", (off or {}).get("pause_heavy"), False)
        checks.eq("live resume clears since", (off or {}).get("since"), None)

        # malformed mid-stream must not kill the loop
        conn.sendall(b"\n>>\nfullscreen>>1\n")
        again = wait_flag(True)
        checks.eq("garbage on the socket keeps the loop alive",
                  (again or {}).get("pause_heavy"), True)
        checks.eq("flag is one %s object" % "utf-8",
                  sorted(json.loads(out_path.read_text(encoding="utf-8")).keys()),
                  ["class", "gaming", "pause_heavy", "since", "updated_at"])
        conn.close()
    finally:
        if proc is not None:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
        server.close()
        for p in tmp.glob("*"):
            p.unlink()
        tmp.rmdir()

    print("\nfixtures under a /tmp scratch dir, removed")
    return checks.summary()


def main(argv):
    ap = argparse.ArgumentParser(prog=PROGRAM,
                                 description="Hyprland fullscreen client to pause-heavy flag (HUD v5 game mode)")
    ap.add_argument("--socket", help="Hyprland event socket (default: $XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock)")
    ap.add_argument("--out", help="flag path (default: ~/.local/state/nexuslink/game_mode.json)")
    ap.add_argument("--heartbeat", type=float, default=HEARTBEAT_S,
                    help="seconds between keep-alive rewrites while paused (default 60)")
    ap.add_argument("--once", action="store_true", help="one connection, then exit")
    ap.add_argument("--quiet", action="store_true", help="no per-event stderr lines")
    ap.add_argument("--self-check", action="store_true", help="hermetic, non-zero on failure")
    args = ap.parse_args(argv)

    if args.self_check:
        return self_check(os.path.abspath(__file__))
    sock_path = args.socket or default_socket()
    if not sock_path:
        sys.stderr.write("%s: no socket: set HYPRLAND_INSTANCE_SIGNATURE (or pass --socket)\n" % PROGRAM)
        return 2
    out_path = args.out or str(default_state_dir() / FLAG_NAME)
    if not os.path.exists(sock_path):
        # start clean: a stale true flag from a previous session must not pin
        # the HUD dark while the compositor comes up
        write_flag(out_path, {"gaming": False, "pause_heavy": False, "since": None,
                              "updated_at": utc_now_iso(), "class": ""})
        if not args.once:
            sys.stderr.write("%s: waiting for %s\n" % (PROGRAM, sock_path))
    return run(sock_path, out_path, max(1.0, args.heartbeat),
               once=args.once, quiet=args.quiet)


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except KeyboardInterrupt:
        sys.exit(130)
