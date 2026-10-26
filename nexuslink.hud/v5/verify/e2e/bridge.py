#!/usr/bin/env python3
"""bridge.py - run real commands for the QML test harness.

The QML test harness (qmltestrunner) has no process API and cannot load the
Quickshell module, so FileOps.qml's runner seam and the explorer's launch seam
are served by this local HTTP endpoint. Everything the tests "do" as a user
therefore really executes: bash feeds/fileops.sh with the argv FileOps built,
and a stubbed xdg-open / wl-copy that records its own argv.

Endpoints:
  GET /run?a=<urlencoded JSON argv>   -> body "exitcode\\n" + child stdout
  GET /calls                          -> every argv run, one JSON object per line
  GET /stop                           -> shutdown

Children run with cwd = the e2e tree and a PATH whose first entry is the stub
bin dir. HOME stays the real home (fileops.sh requires paths under $HOME or
/run/media/$USER); XDG_DATA_HOME and XDG_STATE_HOME are redirected into the run
dir so the freedesktop trash and the undo journal stay inside the scratch tree.
"""
import json
import os
import subprocess
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

RUN = os.environ["E2E_RUN"]
BIN = os.environ["E2E_STUB_BIN"]
TREE = os.environ["E2E_TREE"]
LOG = os.path.join(RUN, "calls.jsonl")
LOCK = threading.Lock()


def child_env():
    e = dict(os.environ)
    e["PATH"] = BIN + ":/usr/bin:/bin"
    e["XDG_DATA_HOME"] = os.path.join(RUN, "xdg-data")
    e["XDG_STATE_HOME"] = os.path.join(RUN, "xdg-state")
    e["XDG_RUNTIME_DIR"] = os.path.join(RUN, "run")
    e["E2E_CLIP"] = os.path.join(RUN, "clipboard")
    e["E2E_PLACES"] = os.path.join(RUN, "opened.log")
    return e


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def _send(self, body):
        raw = body.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        u = urlparse(self.path)
        q = parse_qs(u.query)
        if u.path == "/run":
            try:
                argv = json.loads(q["a"][0])
            except Exception as exc:  # a bad request is a harness bug, say so
                self._send("127\nbridge: bad argv: %s" % exc)
                return
            code, out = 127, ""
            try:
                p = subprocess.run(argv, cwd=TREE, env=child_env(),
                                   capture_output=True, text=True, timeout=180)
                code, out = p.returncode, p.stdout
            except Exception as exc:
                out = "bridge: %s" % exc
            with LOCK:
                with open(LOG, "a") as f:
                    f.write(json.dumps({"argv": argv, "code": code}) + "\n")
            self._send("%d\n%s" % (code, out))
        elif u.path == "/calls":
            text = open(LOG).read() if os.path.exists(LOG) else ""
            self._send(text)
        elif u.path == "/stop":
            self._send("bye")
            threading.Thread(target=self.server.shutdown, daemon=True).start()
        else:
            self._send("bridge: unknown path")

    def log_message(self, *a):
        pass


def main():
    os.makedirs(os.path.join(RUN, "run"), exist_ok=True)
    os.makedirs(os.path.join(RUN, "xdg-data"), exist_ok=True)
    os.makedirs(os.path.join(RUN, "xdg-state"), exist_ok=True)
    srv = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    base = "http://127.0.0.1:%d" % srv.server_address[1]
    env = dict(os.environ)
    env["base"] = base
    env["script"] = os.environ["E2E_SCRIPT"]
    with open(os.path.join(RUN, "env.json"), "w") as f:
        json.dump(env, f)
    print("bridge %s tree=%s" % (base, TREE), flush=True)
    srv.serve_forever()


if __name__ == "__main__":
    main()
