#!/usr/bin/env python3
"""Codex's limits and sign-in, against a made-up `codex` in a made-up home. Nothing is asked of the real one, and nothing
leaves this Mac. Takes about a minute and a half: two cases wait for a time limit.

    python3 test-codex-limits.py [path of AINotch]      (default: .build/debug/AINotch)
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
APP = sys.argv[1] if len(sys.argv) > 1 else str(ROOT / ".build/debug/AINotch")
home = Path(os.path.realpath(tempfile.mkdtemp(prefix="codex-limits-")))
work, state, pids = home / "work", home / "state.json", home / "pids"
failed = 0

# Answers the two requests in the order `first` says, each as the state says: "silent" never answers.
FAKE = f"""#!{sys.executable}
import json, os, sys, time
state = json.load(open({str(state)!r}))
open({str(pids)!r}, "a").write(str(os.getpid()) + "\\n")
if "--version" in sys.argv:
    time.sleep(state.get("version_takes", 0))
    print("codex-cli 999.0.0", flush=True)
    sys.exit()
ACCOUNT = {{
    "out": {{"result": {{"account": None, "requiresOpenaiAuth": True}}}},
    "in": {{"result": {{"account": {{"type": "chatgpt", "email": "sam@example.com", "planType": "plus"}}, "requiresOpenaiAuth": True}}}},
    "key": {{"result": {{"account": {{"type": "apiKey"}}, "requiresOpenaiAuth": True}}}},
}}
LIMITS = {{
    "refused": {{"error": {{"code": -32600, "message": "made-up refusal"}}}},
    "good": {{"result": {{"rateLimits": {{"limitId": "codex", "planType": "plus", "primary": {{"usedPercent": 16, "windowDurationMins": 300}}}}}}}},
}}
waiting = {{}}
for line in sys.stdin:
    m = json.loads(line)
    if m["method"] == "initialize":
        print(json.dumps({{"id": m["id"], "result": {{}}}}), flush=True)
    elif m["method"].startswith("account/"):
        waiting["limits" if "rateLimits" in m["method"] else "account"] = m["id"]
        if len(waiting) == 2:
            for what in (["limits", "account"] if state["first"] == "limits" else ["account", "limits"]):
                body = (ACCOUNT if what == "account" else LIMITS).get(state[what])
                if body:
                    print(json.dumps({{"id": waiting[what], **body}}), flush=True)
                    time.sleep(0.2)
"""


def check(name, ok):
    global failed
    print(("ok    " if ok else "FAIL  ") + name, flush=True)
    failed += 0 if ok else 1


def start(words, **s):
    state.write_text(json.dumps({"first": "limits", "account": "in", "limits": "good", **s}))
    pids.write_text("")
    env = {**os.environ, "CFFIXED_USER_HOME": str(home)}
    return subprocess.Popen([APP, "--limits-check", *words], env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)


def run(**s):
    began = time.time()
    text = start([f"codex={work}"], **s).communicate(timeout=60)[0]
    return text, time.time() - began


def none_left():
    time.sleep(0.2)
    for pid in pids.read_text().split():
        try:
            os.kill(int(pid), 0)
            return False
        except OSError:
            pass
    return True


fake = home / ".local/bin/codex"
fake.parent.mkdir(parents=True)
work.mkdir()
fake.write_text(FAKE)
fake.chmod(0o755)
try:
    for first in ("limits", "account"):
        text, _ = run(first=first)
        check(f"signed in, {first} first: the numbers", "plan plus" in text and "5-hour: used 16.0" in text)
        text, _ = run(first=first, account="out", limits="refused")
        check(f"signed out and the limits refused, {first} first: signed out", "signedOut" in text)
        text, _ = run(first=first, account="in", limits="refused")
        check(f"signed in and the limits refused, {first} first: could not be reached", "offline" in text)
        text, _ = run(first=first, account="key", limits="refused")
        check(f"an API key and the limits refused, {first} first: an API key", "apiKey" in text)
    text, took = run(account="silent", limits="refused")
    check(f"refused and nothing about the account: given up after 20 seconds ({took:.0f} s)", "noAnswer" in text and 19 < took < 24)
    check("  and no process is left", none_left())

    if any(Path(p).exists() for p in ("/opt/homebrew/bin/codex", "/usr/local/bin/codex")):
        print("left out: this Mac has a codex every home finds, so a slow one is not the only one")
    else:
        app = start([f"codex={work}", "wait", f"codex={work}"], version_takes=30)
        text = app.stdout.readline()
        check("a codex too slow to say its version: no answer, not \"not on this Mac\"", "noAnswer" in text)
        state.write_text(json.dumps({"first": "limits", "account": "in", "limits": "good"}))
        time.sleep(31)
        text = app.communicate("\n", timeout=60)[0]
        check("  and it is asked again later, without a restart", "5-hour: used 16.0" in text)
        check("  and no process is left", none_left())
finally:
    shutil.rmtree(home)
print("all passed" if not failed else f"{failed} failed")
sys.exit(1 if failed else 0)
