#!/usr/bin/env python3
"""Tests a sign-in's renewal that ends after a sign-out or after a new sign-in, headless.

    python3 scripts/dev/test-renewal-race.py [path to the AINotch binary]    (swift build first)

For Datadog, PostHog and Linear: the app signs in against the stub below (127.0.0.1 only), a request
starts a renewal, the stub holds its answer back, the app signs out or signs in again, and only then
does the answer come: the new tokens, or a refusal. The late answer must change nothing: after a
sign-out no token is stored, after a new sign-in the new one stays. "nothing" is the control: without
either, the renewal is taken. Tokens are files in a scratch folder, never the Keychain.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlencode, urlparse

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
APP = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, ".build/debug/AINotch")
work = tempfile.mkdtemp(prefix="notch-race-")
case = {"dir": work, "refuse": False, "made": 0}
failed = 0


class Stub(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, body, headers=None):
        data = json.dumps(body).encode()
        self.send_response(status)
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        url = urlparse(self.path)
        if not url.path.rstrip("/").endswith("authorize"):
            return self.reply(200, {})
        q = parse_qs(url.query)
        self.reply(302, {}, {"Location": q["redirect_uri"][0] + "?" + urlencode({"code": "code", "state": q["state"][0]})})

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
        path = urlparse(self.path).path.rstrip("/")
        if path.endswith("register"):
            return self.reply(201, {"client_id": "client", "redirect_uris": json.loads(body)["redirect_uris"]})
        if not path.endswith("token"):
            return self.reply(200, {})
        if parse_qs(body)["grant_type"][0] == "refresh_token":
            held, go = os.path.join(case["dir"], "held"), os.path.join(case["dir"], "go")
            open(held, "w").close()
            for _ in range(400):
                if os.path.exists(go):
                    break
                time.sleep(0.025)
            if case["refuse"]:
                return self.reply(400, {"error": "invalid_grant"})
            return self.reply(200, {"access_token": "renewed", "refresh_token": "renewed-refresh", "expires_in": 3600, "scope": "read", "token_type": "Bearer"})
        case["made"] += 1
        # The first sign-in ends soon, so the next request renews it; a second one lasts.
        self.reply(200, {"access_token": f"sign-in-{case['made']}", "refresh_token": f"refresh-{case['made']}",
                         "expires_in": 60 if case["made"] == 1 else 3600, "scope": "read", "token_type": "Bearer"})


server = ThreadingHTTPServer(("127.0.0.1", 0), Stub)
threading.Thread(target=server.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{server.server_port}"
with open(os.path.join(work, "builds.json"), "w") as f:
    f.write("{}")


def browser(path, stop):
    """Follows each sign-in page the app opens back to the app's listener."""
    done = 0
    while not stop.is_set():
        lines = open(path).read().split("\n")[:-1] if os.path.exists(path) else []
        for line in lines[done:]:
            urllib.request.urlopen(line, timeout=10).read()
        done = len(lines)
        time.sleep(0.03)


def run(service, action, refuse):
    global failed
    folder = os.path.join(work, f"{service}-{action}-{'refused' if refuse else 'granted'}")
    os.makedirs(os.path.join(folder, "notch", "sessions"))
    case.update(dir=folder, refuse=refuse, made=0)
    pages = os.path.join(folder, "pages.txt")
    env = dict(os.environ, CLAUDE_NOTCH_NO_KEYCHAIN="1", CLAUDE_NOTCH_BUILDS_CONFIG=os.path.join(work, "builds.json"),
               CLAUDE_NOTCH_SESSIONS=os.path.join(folder, "notch", "sessions"),
               CLAUDE_NOTCH_DATADOG_API=BASE, CLAUDE_NOTCH_DATADOG_OAUTH_DIR=folder, CLAUDE_NOTCH_DATADOG_TEST_BROWSER=pages,
               CLAUDE_NOTCH_POSTHOG_STUB=BASE, CLAUDE_NOTCH_POSTHOG_DIR=folder, CLAUDE_NOTCH_POSTHOG_TEST_BROWSER=pages,
               CLAUDE_NOTCH_LINEAR_STUB=BASE, CLAUDE_NOTCH_LINEAR_DIR=folder, CLAUDE_NOTCH_LINEAR_TEST_BROWSER=pages)
    stop = threading.Event()
    threading.Thread(target=browser, args=(pages, stop), daemon=True).start()
    p = subprocess.run([APP, "--renewal-race", service, action, folder], env=env, capture_output=True, text=True, timeout=60)
    stop.set()
    said = dict(line.split(": ", 1) for line in p.stdout.splitlines() if ": " in line)
    token = os.path.join(folder, "token.json")
    stored = json.load(open(token)) if os.path.exists(token) else None
    access = stored and stored["access"]
    last = said.get("after a restart", "")
    raced = os.path.exists(os.path.join(folder, "held")) and said.get("signed in", "").startswith("signed in")
    if action == "sign-out":
        ok = stored is None and last.startswith("signed out") and said["after"].startswith("signed out")
    elif action == "sign-in":
        ok = access == "sign-in-2" and last.startswith("signed in") and said["the request got a token"] == "true"
    else:
        ok = (access == "" and last.startswith("sign in again")) if refuse else (access == "renewed" and last.startswith("signed in"))
    failed += not (ok and raced and p.returncode == 0)
    print(f"{'PASS' if ok and raced and p.returncode == 0 else 'FAIL'}  {service}: {action}, then the renewal is {'refused' if refuse else 'granted'}"
          + ("" if ok and raced else f"  -- stored {'nothing' if stored is None else repr(access)}; {last or p.stderr.strip()[:200]}"))


for service in ("datadog", "posthog", "linear"):
    for action in ("nothing", "sign-out", "sign-in"):
        for refuse in (False, True):
            run(service, action, refuse)
server.shutdown()
shutil.rmtree(work, ignore_errors=True)
print(f"{18 - failed} of 18 passed")
sys.exit(1 if failed else 0)
