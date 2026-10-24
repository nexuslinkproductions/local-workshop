#!/usr/bin/env python3
"""occlusion-mock.py - gate the HUD occlusion rule against a MOCKED Hyprland.

The live compositor cannot be driven from a gate (moving Marcel's windows is
forbidden), so this script owns the other end of the Hyprland sockets instead:
it creates a fake
    <tmp>/hypr/<sig>/.socket.sock    request socket (j/status, j/monitors, ...)
    <tmp>/hypr/<sig>/.socket2.sock   event socket  (one line per event)
pts HYPRLAND_INSTANCE_SIGNATURE at it and runs the real QML against it.

Probe under test:
    default  v5/verify/occlusion_probe.qml      -> v4/OcclusionTracker.qml
    --old    v5/verify/occlusion_probe_old.qml  -> the pre-fix HudV4 block

Every scenario mutates the mock state, sends the event Hyprland would send and
asserts the output flips within its budget. `--old` is expected to FAIL the
move and un-maximise cases: that is the reproduction.

Usage: tools/linux/occlusion-mock.py [--old] [--probe PATH] [-v]
Exit: 0 every scenario as expected, 1 a scenario failed, 2 setup error.
"""

import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
SIG = "occl-mock_1700000000_1"
VERDICT = re.compile(r"VERDICT (\S+) ([01]) (\d+)")

# real geometry of this desktop (hyprctl monitors -j, 2026-10-24)
DP1 = ("DP-1", 2560, 0, 1920, 1200)
DP2 = ("DP-2", 0, 0, 2560, 1440)
HDMI = ("HDMI-A-5", -1920, 0, 1920, 1200)


# ---------------------------------------------------------------- fixtures ---
def monitor(spec, wsid, focused=False):
    name, x, y, w, h = spec
    return {
        "id": 0 if name == "DP-1" else (1 if name == "DP-2" else 2),
        "name": name, "description": name + " mock", "make": "mock",
        "model": name, "serial": "", "width": w, "height": h, "refreshRate": 60.0,
        "x": x, "y": y, "scale": 1.0, "transform": 0,
        "activeWorkspace": {"id": wsid, "name": str(wsid)},
        "specialWorkspace": {"id": 0, "name": ""}, "reserved": [0, 26, 0, 0],
        "focused": focused, "dpmsStatus": True, "vrr": False, "disabled": False,
    }


def workspace(wid, mon, windows=0):
    return {"id": wid, "name": str(wid), "monitor": mon, "monitorID": 0,
            "windows": windows, "hasfullscreen": False,
            "lastwindow": "0x0", "lastwindowtitle": ""}


def client(addr, cls, rect, wsid, mapped=True, hidden=False):
    x, y, w, h = rect
    return {"address": addr, "mapped": mapped, "hidden": hidden,
            "at": [x, y], "size": [w, h],
            "workspace": {"id": wsid, "name": str(wsid)},
            "class": cls, "title": cls, "initialClass": cls, "initialTitle": cls,
            "monitor": 0, "floating": False, "fullscreen": 0, "pinned": False,
            "focusHistoryID": 0}


def baseline_state(dp2_covered=True, hdmi_covered=False):
    """The measured desktop: DP-1 covered by Hermes, DP-2 by a maximised
    chromium on ws 4, HDMI with two small windows on ws 1."""
    monitors = [monitor(DP1, 7), monitor(DP2, 4), monitor(HDMI, 1, focused=True)]
    workspaces = [workspace(7, "DP-1", 1),
                  workspace(4, "DP-2", 1 if dp2_covered else 0),
                  workspace(1, "HDMI-A-5", 3)]
    clients = [client(HERMES, "hermes", (2572, 38, 1896, 1150), 7),
               client(NAUTILUS, "nautilus", (-1908, 38, 941, 1150), 1),
               client("0x56360193ee30", "discord", (-953, 38, 941, 568), 1),
               client("0x56360193ee31", "chat", (-953, 620, 941, 568), 1)]
    if dp2_covered:
        clients.append(client(CHROMIUM, "chromium", (12, 38, 2536, 1390), 4))
    if hdmi_covered:
        clients.append(client("0x56360193ee40", "video", (-1908, 38, 1896, 1150), 1))
    return monitors, workspaces, clients


HERMES = "0x56360176fc30"       # 1896x1150 on DP-1 ws 7 -> covers DP-1
CHROMIUM = "0x56360153bb40"     # maximised on DP-2 ws 4 in the covered fixture
NAUTILUS = "0x5636018ad310"     # 941x1150 on HDMI ws 1


class Mock:
    """The compositor end of both Hyprland sockets."""

    def __init__(self, base):
        self.dir = os.path.join(base, "hypr", SIG)
        os.makedirs(self.dir)
        self.lock = threading.Lock()
        self.monitors = []
        self.workspaces = []
        self.clients = []
        self.requests = {}
        self.event_clients = []
        self.stop = threading.Event()
        self.req_srv = self._listen(".socket.sock")
        self.evt_srv = self._listen(".socket2.sock")
        threading.Thread(target=self._accept_requests, daemon=True).start()
        threading.Thread(target=self._accept_events, daemon=True).start()

    def _listen(self, name):
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.bind(os.path.join(self.dir, name))
        s.listen(8)
        return s

    def _accept_requests(self):
        while not self.stop.is_set():
            try:
                conn, _ = self.req_srv.accept()
            except OSError:
                return
            threading.Thread(target=self._serve, args=(conn,), daemon=True).start()

    def _serve(self, conn):
        try:
            req = conn.recv(8192).decode("utf8", "replace").strip()
            with self.lock:
                self.requests[req] = self.requests.get(req, 0) + 1
            body = self._reply(req)
            conn.sendall(body)
        except OSError:
            pass
        finally:
            conn.close()

    def _reply(self, req):
        with self.lock:
            if req == "j/status":
                return json.dumps({"configProvider": "hyprlang"}).encode()
            if req == "j/monitors":
                return json.dumps(self.monitors).encode()
            if req == "j/workspaces":
                return json.dumps(self.workspaces).encode()
            if req == "j/clients":
                return json.dumps(self.clients).encode()
        return b"ok"

    def _accept_events(self):
        while not self.stop.is_set():
            try:
                conn, _ = self.evt_srv.accept()
            except OSError:
                return
            with self.lock:
                self.event_clients.append(conn)

    def set_state(self, monitors, workspaces, clients):
        with self.lock:
            self.monitors = monitors
            self.workspaces = workspaces
            self.clients = clients

    def emit(self, line):
        data = (line + "\n").encode()
        with self.lock:
            targets = list(self.event_clients)
        for conn in targets:
            try:
                conn.sendall(data)
            except OSError:
                pass

    def count(self, route):
        with self.lock:
            return self.requests.get(route, 0)

    def close(self):
        self.stop.set()
        for s in (self.req_srv, self.evt_srv):
            try:
                s.close()
            except OSError:
                pass


class Probe:
    """The QML side: one offscreen quickshell, verdicts parsed from stdout."""

    def __init__(self, qml, base, qs_bin, verbose):
        self.state = {}
        self.lines = []
        self.verbose = verbose
        env = dict(os.environ)
        env.update({
            "HYPRLAND_INSTANCE_SIGNATURE": SIG,
            "XDG_RUNTIME_DIR": base,
            "XDG_CONFIG_HOME": os.path.join(base, "config"),
            "XDG_CACHE_HOME": os.path.join(base, "cache"),
            "XDG_DATA_HOME": os.path.join(base, "data"),
            "XDG_STATE_HOME": os.path.join(base, "state"),
            "QT_QPA_PLATFORM": "offscreen",
            "QT_QUICK_BACKEND": "software",
            "QSG_RHI_BACKEND": "software",
        })
        for d in ("config", "cache", "data", "state"):
            os.makedirs(os.path.join(base, d), exist_ok=True)
        self.proc = subprocess.Popen(
            [qs_bin, "-p", qml], stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, text=True, bufsize=1, env=env)
        self.thread = threading.Thread(target=self._read, daemon=True)
        self.thread.start()

    def _read(self):
        for line in self.proc.stdout:
            line = line.rstrip("\n")
            self.lines.append(line)
            if self.verbose:
                print("  qs| " + line)
            m = VERDICT.search(line)
            if m:
                self.state[m.group(1)] = (int(m.group(2)), int(m.group(3)))

    def wait_ready(self, budget=8.0):
        end = time.time() + budget
        while time.time() < end:
            if any("READY" in l for l in self.lines):
                return True
            time.sleep(0.02)
        return False

    def verdict(self, out):
        return self.state.get(out, (None, None))[0]

    def wait(self, out, want, budget=2.0):
        end = time.time() + budget
        while time.time() < end:
            if self.verdict(out) == want:
                return True
            time.sleep(0.005)
        return False

    def stop(self):
        self.proc.terminate()
        try:
            self.proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            self.proc.kill()


# ---------------------------------------------------------------- scenarios ---
class Suite:
    """One fresh quickshell per scenario: the startup snapshot is the 'before'.

    A live shell reads the compositor once at start, which is exactly when the
    pre-fix block latches, so each transition needs its own cold start.
    """

    def __init__(self, spawn, mock, expect_fail):
        self.spawn = spawn
        self.mock = mock
        self.expect_fail = expect_fail
        self.probe = None
        self.rows = []
        self.fails = 0

    def begin(self, dp2_covered=True, hdmi_covered=False):
        if self.probe:
            self.probe.stop()
        monitors, workspaces, clients = baseline_state(dp2_covered, hdmi_covered)
        self.mock.set_state(monitors, workspaces, clients)
        self.probe = self.spawn()
        if not self.probe.wait_ready():
            raise SystemExit("occlusion-mock: probe never reported READY")
        self.probe.wait("DP-2", 1 if dp2_covered else 0, 3.0)
        self.probe.wait("HDMI-A-5", 1 if hdmi_covered else 0, 3.0)
        return self.probe

    def check(self, name, out, want, budget_ms, since_ms):
        p = self.probe
        got = p.verdict(out)
        lat = p.state.get(out, (None, None))[1]
        delta = (lat - since_ms) if lat else None
        ok = got == want
        if ok and budget_ms and delta is not None and delta > budget_ms:
            ok = False
        verdict = "PASS" if ok else "FAIL"
        if self.expect_fail and name in ("move-to-other-workspace", "un-maximise",
                                                 "monitor-hotplug"):
            verdict = "FAIL(exp)" if not ok else "PASS(unexpected)"
            ok = not ok
        if not ok:
            self.fails += 1
        self.rows.append((verdict, name, out, want, got,
                          "n/a" if delta is None else "%d ms" % delta))
        print("  %-16s %-28s %-8s want=%d got=%s %s"
              % (verdict, name, out, want, got,
                 "n/a" if delta is None else "%d ms" % delta))
        return ok

    def run(self):
        m = self.mock

        # 1. covered -> the window moves to another workspace
        self.begin()
        clients = [c for c in m.clients if c["address"] != CHROMIUM]
        moved = client(CHROMIUM, "chromium", (12, 38, 2536, 1390), 2)
        now = int(time.time() * 1000)
        m.set_state(m.monitors, m.workspaces + [workspace(2, "DP-2", 1)],
                    clients + [moved])
        m.emit("movewindowv2>>%s,2,2" % CHROMIUM)
        self.probe.wait("DP-2", 0, 2.0)
        self.check("move-to-other-workspace", "DP-2", 0, 150, now)

        # 2. covered -> the window closes
        self.begin()
        clients = [c for c in m.clients if c["address"] != CHROMIUM]
        now = int(time.time() * 1000)
        m.set_state(m.monitors, m.workspaces, clients)
        m.emit("closewindow>>%s" % CHROMIUM)
        self.probe.wait("DP-2", 0, 2.0)
        self.check("close-covering-window", "DP-2", 0, 150, now)

        # 3. covered -> un-maximise (Hyprland emits fullscreen,0 for that)
        self.begin()
        clients = [c for c in m.clients if c["address"] != CHROMIUM]
        smaller = client(CHROMIUM, "chromium", (12, 38, 1280, 720), 4)
        now = int(time.time() * 1000)
        m.set_state(m.monitors, m.workspaces, clients + [smaller])
        m.emit("fullscreen>>0")
        self.probe.wait("DP-2", 0, 2.0)
        self.check("un-maximise", "DP-2", 0, 150, now)

        # 4. covered -> the output switches to an empty workspace
        self.begin()
        monitors = [monitor(DP1, 7), monitor(DP2, 5), monitor(HDMI, 1, focused=True)]
        workspaces = [workspace(7, "DP-1", 1), workspace(4, "DP-2", 1),
                      workspace(5, "DP-2", 0), workspace(1, "HDMI-A-5", 3)]
        workspaces = [w for w in m.workspaces if w["id"] != 4] + [workspace(5, "DP-2", 0)]
        now = int(time.time() * 1000)
        m.set_state(monitors, workspaces, m.clients)
        m.emit("focusedmon>>DP-2,5")
        m.emit("workspacev2>>5,5")
        self.probe.wait("DP-2", 0, 2.0)
        self.check("workspace-switch-empty", "DP-2", 0, 150, now)

        # 5. a toplevel with no lastIpcObject yet (openwindow, no refresh) is
        #    unknown state and must NOT count as covering
        self.begin(dp2_covered=False)
        now = int(time.time() * 1000)
        m.emit("openwindow>>0xdeadbeef,4,chromium,new window")
        time.sleep(0.4)
        self.check("stale-missing-ipcobject", "DP-2", 0, 0, now)

        # 6. two outputs: HDMI covered by its own window, DP-2 empty
        self.begin(dp2_covered=False, hdmi_covered=True)
        now = int(time.time() * 1000)
        self.check("second-output-covered", "HDMI-A-5", 1, 0, now)
        self.check("second-output-independent", "DP-2", 0, 0, now)

        # 7. monitor hotplug: the output disappears, so its state is unknown
        self.begin(hdmi_covered=True)
        monitors = [monitor(DP1, 7), monitor(DP2, 4)]
        now = int(time.time() * 1000)
        m.set_state(monitors, m.workspaces, m.clients)
        m.emit("monitorremoved>>HDMI-A-5")
        self.probe.wait("HDMI-A-5", 0, 2.0)
        self.check("monitor-hotplug", "HDMI-A-5", 0, 300, now)

        # 8. no flapping: an unrelated event on a covered output keeps it covered
        self.begin()
        now = int(time.time() * 1000)
        m.emit("windowtitle>>%s,chromium" % CHROMIUM)
        time.sleep(0.4)
        self.check("no-false-uncover", "DP-2", 1, 0, now)
        self.check("no-false-uncover-dp1", "DP-1", 1, 0, now)

        if self.probe:
            self.probe.stop()
        return self.fails


def main(argv):
    old = "--old" in argv
    verbose = "-v" in argv
    probe_path = os.path.join(ROOT, "nexuslink.hud", "v5", "verify",
                              "occlusion_probe_old.qml" if old else "occlusion_probe.qml")
    if "--probe" in argv:
        probe_path = argv[argv.index("--probe") + 1]
    qs_bin = shutil.which("qs")
    if not qs_bin:
        print("occlusion-mock: qs not on PATH", file=sys.stderr)
        return 2
    if not os.path.isfile(probe_path):
        print("occlusion-mock: missing probe " + probe_path, file=sys.stderr)
        return 2

    base = tempfile.mkdtemp(prefix="occl-mock-")
    os.makedirs(os.path.join(base, "run"), mode=0o700)
    os.chmod(base, 0o700)
    # a config dir, not a single file: Quickshell refuses imports that leave the
    # config root (they resolve to qrc:/qs-blackhole), and the probe imports
    # v4/coverage.js. Same shape as qs-probe.sh.
    plugin = os.path.join(base, "plugin")
    shutil.copytree(os.path.join(ROOT, "nexuslink.hud"), plugin)
    shutil.copy(probe_path, os.path.join(plugin, "shell.qml"))
    mock = Mock(os.path.join(base, "run"))
    monitor0, ws0, cl0 = baseline_state()
    mock.set_state(monitor0, ws0, cl0)
    shell = os.path.join(plugin, "shell.qml")
    run = os.path.join(base, "run")

    def spawn():
        return Probe(shell, run, qs_bin, verbose)

    code = 2
    try:
        print("occlusion-mock: %s, mock sockets in %s"
              % ("pre-fix block (expect FAIL on 2)" if old else "OcclusionTracker", mock.dir))
        fails = Suite(spawn, mock, expect_fail=old).run()
        print("occlusion-mock: %s (%d unexpected)"
              % ("PASS" if fails == 0 else "FAIL", fails))
        code = 0 if fails == 0 else 1
    finally:
        mock.close()
        if code != 0 and "-k" in argv:
            print("occlusion-mock: kept " + base)
        else:
            shutil.rmtree(base, ignore_errors=True)
    return code


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
