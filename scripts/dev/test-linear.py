#!/usr/bin/env python3
"""Tests the Linear sign-in and read end to end against linear-stub.py, headless.

    python3 scripts/dev/test-linear.py        (swift build -c release first)

Runs `.build/release/AINotch --linear-auth ...` with the token and the last list in a scratch
folder (never the Keychain) and a fake browser. Checks: only `read` is asked for and only read
tools are called; the renamed tools with paging, and the old ones; a changed server, a server
error and an ended sign-in each keep the last list and say which it is; a denied reconnect keeps
the old sign-in; a wider grant is known. The log (one of its own, never the app's) says why a read was
not understood, in names and types only.
"""
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
APP = os.path.join(ROOT, ".build/release/AINotch")
work = tempfile.mkdtemp(prefix="notch-linear-")
state_file, log_file, browser_file = (os.path.join(work, n) for n in ("state.json", "requests.log", "browser.txt"))
results, outputs = [], []


def check(name, ok, detail=""):
    results.append(ok)
    print(f"{'PASS' if ok else 'FAIL'}  {name}{('  -- ' + detail) if detail and not ok else ''}")


def set_state(**s):
    with open(state_file + ".new", "w") as f:
        json.dump(s, f)
    os.replace(state_file + ".new", state_file)


with socket.socket() as s:
    s.bind(("127.0.0.1", 0))
    PORT = s.getsockname()[1]
set_state()
stub = subprocess.Popen([sys.executable, os.path.join(ROOT, "scripts/dev/linear-stub.py"), state_file, str(PORT), log_file],
                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
for _ in range(50):
    try:
        socket.create_connection(("127.0.0.1", PORT), timeout=0.2).close()
        break
    except OSError:
        time.sleep(0.1)
ENV = dict(os.environ, CLAUDE_NOTCH_LINEAR_STUB=f"http://127.0.0.1:{PORT}", CLAUDE_NOTCH_LINEAR_DIR=work,
           CLAUDE_NOTCH_LINEAR_TEST_BROWSER=browser_file, CLAUDE_NOTCH_NO_KEYCHAIN="1",
           CLAUDE_NOTCH_BUILDS_CONFIG=os.path.join(work, "none.json"), CLAUDE_NOTCH_SESSIONS=os.path.join(work, "notch", "sessions"))
os.makedirs(ENV["CLAUDE_NOTCH_SESSIONS"])


def run(command):
    p = subprocess.run([APP, "--linear-auth", command], env=ENV, capture_output=True, text=True, timeout=60)
    outputs.append(p.stdout + p.stderr)
    return p.stdout


def sign_in():
    """The app signs in; a fake browser follows the page it opened back to the app's listener."""
    if os.path.exists(browser_file):
        os.remove(browser_file)

    def browser():
        for _ in range(200):
            if os.path.exists(browser_file):
                urllib.request.urlopen(open(browser_file).read().split()[0], timeout=10).read()
                return
            time.sleep(0.05)
    t = threading.Thread(target=browser, daemon=True)
    t.start()
    out = run("sign-in")
    t.join(5)
    return out


def notes():
    """What the app wrote to its log."""
    file = os.path.join(work, "notch", "notch.log")
    return open(file).read() if os.path.exists(file) else ""


def requests():
    return [json.loads(line) for line in open(log_file)]


try:
    check("signed out to begin with", "signed out" in run("status"))
    check("nothing read without a sign-in", "state needsKey" in run("read"))
    check("the sign-in completes", "signed in, scopes read," in sign_in())

    set_state(count=120)
    out = run("read")
    check("renamed tools: every page read", "state ok" in out and "list 120 of 120, new" in out and "started priority 2" in out, out)
    check("in pages of 50", [r["skip"] for r in requests() if r.get("tool") == "ListIssues"] == [0, 50, 100])
    set_state(count=100)
    out = run("read")
    check("no count, the last page full: Linear's word that it is the last one", "list 100 of 100, new" in out and [r["skip"] for r in requests() if r.get("tool") == "ListIssues"][-2:] == [0, 50], out)
    set_state(count=120, wire="stream")
    check("an event stream with U+2028 in a title", "list 120 of 120, new" in run("read"))
    set_state(count=120, shape="text")
    check("JSON text with a count, as it was", "list 120 of 120, new" in run("read"))
    set_state(count=120, refuseSelect=True)
    check("a server that refuses the fuller fields is still read", "list 120 of 120, new" in run("read"))
    set_state(count=4, tools="old")
    check("the old tool still works", "list 4 of 4, new" in run("read"))
    set_state(count=230, tools="old")
    check("the old tool: every page read", "list 230 of 230, new" in run("read"))
    set_state(count=1500, shape="text")
    check("a cut list says so", "list 1000 of 1500" in run("read"))
    set_state(count=1500)
    check("a cut list without a count too", "list 1000 of more" in run("read"))
    set_state(count=4)
    run("read")

    set_state(tools="changed")
    out = run("read")
    check("changed: last list kept, an update asked for", "state outdated" in out and "list 4 of 4, kept" in out and "Update AI Notch. reconnect=false" in out, out)
    check("the log names the tools it was given", "linear: it no longer lists a tool this version knows; 1 tools [FindIssues]; no ListIssues; initialize: json" in notes(), notes())
    set_state(count=4, shape="words")
    out = run("read")
    check("words alone: not a list", "state outdated" in out and "list 4 of 4, kept" in out, out)
    check("the log says what came instead", "linear: its answer is not readable; 3 tools [CreateIssue GetCurrentUser ListIssues]; ListIssues has view" in notes()
          and "GetCurrentUser: json, result [content], content 1: text not json" in notes(), notes())
    set_state(mcp="error")
    out = run("read")
    check("server error: last list kept", "state failed" in out and "list 4 of 4, kept" in out and "reconnect=false" in out, out)

    set_state(consent="deny")
    out = sign_in()
    check("a denied reconnect keeps the old sign-in", "signed in, scopes read," in out, out)
    set_state(count=5)
    check("and the old sign-in still reads", "list 5 of 5, new" in run("read"))
    set_state(count=0)
    check("a real empty list is one", "state ok" in run("read") and "list 0 of 0, new" in run("read"))
    set_state(count=5)
    run("read")

    set_state(grant="read write")
    check("a wider grant is known", "scopes read write" in sign_in())

    # The access token issued just now is refused only once it is old enough, so the stored one is made to need renewing.
    token_file = os.path.join(work, "token.json")
    token = json.load(open(token_file))
    token["expiry"] = time.time() - 10
    json.dump(token, open(token_file, "w"))
    set_state(refresh="refused")
    out = run("read")
    check("ended: last list kept, reconnect offered", "state signInEnded" in out and "list 5 of 5, kept" in out and "reconnect=true" in out, out)
    set_state(count=6)
    check("reconnecting after it ended works", "signed in, scopes read," in sign_in() and "list 6 of 6, new" in run("read"))

    log = requests()
    check("only read was ever asked for", {r["scope"] for r in log if "scope" in r} == {"read"})
    check("only read tools were ever called", {r["tool"] for r in log if r.get("tool")} == {"ListIssues", "GetCurrentUser", "list_issues"})
    secrets = [json.load(open(token_file))[k] for k in ("access", "refresh")]
    check("no token in the output", not any(s in o for s in secrets for o in outputs))
    check("no token, issue or account detail in the log", notes() and not any(s in notes() for s in secrets + ["Sample", "ENG-", "00000000-"]))
    check("the last list is only mine to read", oct(os.stat(os.path.join(work, "linear-last.json")).st_mode & 0o777) == "0o600")
    run("sign-out")
    check("signing out forgets the list", not os.path.exists(os.path.join(work, "linear-last.json")))
finally:
    stub.terminate()
    stub.wait()
    shutil.rmtree(work, ignore_errors=True)
print(f"{sum(results)}/{len(results)} passed")
sys.exit(0 if all(results) else 1)
