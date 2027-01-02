#!/usr/bin/env python3
"""Cursor's limits by API key, against cursor-stub.py. No real key, no Keychain, nothing leaves this Mac.

    python3 test-cursor-limits.py [path of AINotch]      (default: .build/debug/AINotch)
"""
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
APP = sys.argv[1] if len(sys.argv) > 1 else str(ROOT / ".build/debug/AINotch")
KEY = "made-up-key-of-the-test"
folder = Path(tempfile.mkdtemp(prefix="cursor-limits-"))
state, log, port = folder / "state.json", folder / "requests.log", 18771
failed = 0


def check(name, ok):
    global failed
    print(("ok    " if ok else "FAIL  ") + name)
    failed += 0 if ok else 1


def environment(key):
    env = {**os.environ, "CLAUDE_NOTCH_CURSOR_API": f"http://127.0.0.1:{port}"}
    env.pop("CLAUDE_NOTCH_CURSOR_KEY", None)
    if key:
        env["CLAUDE_NOTCH_CURSOR_KEY"] = key
    return env


def run(key=KEY, **s):
    state.write_text(json.dumps({"key": KEY, **s}))
    log.write_text("")
    env = environment(key)
    began = time.time()
    out = subprocess.run([APP, "--limits-check", "cursor"], env=env, capture_output=True, text=True, timeout=60)
    text = out.stdout + out.stderr
    check("  the key is not printed", KEY not in text)
    return text, [json.loads(line) for line in log.read_text().splitlines()], time.time() - began


state.write_text(json.dumps({"key": KEY}))
server = subprocess.Popen([sys.executable, str(ROOT / "scripts/dev/cursor-stub.py"), str(state), str(port), str(log)])
try:
    for _ in range(50):
        try:
            urllib.request.urlopen(f"http://127.0.0.1:{port}/", timeout=1)
        except urllib.error.HTTPError:
            break
        except OSError:
            time.sleep(0.1)
    text, asked, _ = run()
    check("a plan with percentages", "Overall: used 41.2" in text and "Cursor models: used 72.9" in text and "Other models: used 12.0" in text)
    check("the key is exchanged, and only the token reads the usage", [(a["path"].rsplit("/", 1)[1], a["bearer"]) for a in asked] == [("exchange_user_api_key", "key"), ("GetCurrentPeriodUsage", "token")])
    check("the headers and the body", all(a["connect"] == "1" and a["client"] == "cli" and a["body"] == "{}" and a["method"] == "POST" and not a["cookie"] for a in asked))
    text, asked, _ = run(plan="team")
    check("a plan without percentages says so", "noPercent" in text)
    text, asked, _ = run(key="another-made-up-key")
    check("a key Cursor does not know", "badKey" in text and len(asked) == 1)
    text, asked, _ = run(key=None)
    check("no key: nothing is asked", "noKey" in text and not asked)
    state.write_text(json.dumps({"key": KEY}))
    later = folder / "key"
    app = subprocess.Popen([APP, "--limits-check", "cursor", "wait", "cursor"], env=environment(str(later)), stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    text = app.stdout.readline()
    later.write_text(KEY)
    check("a key that comes later is read, without a restart", "noKey" in text and "Overall: used 41.2" in app.communicate("\n", timeout=60)[0])
    for where in ("exchange", "usage"):
        text, asked, _ = run(**{where: "redirect"})
        check(f"a redirect of the {where} is refused", "offline" in text and not any("stolen" in a["path"] for a in asked))
        text, asked, _ = run(**{where: "error"})
        check(f"a server error of the {where}", "offline" in text)
    text, asked, _ = run(usage="refused")
    check("a token that is refused: one new one, then it stops", "badKey" in text and len(asked) == 4)
    text, asked, _ = run(plan="changed")
    check("a reply of another shape", "unreadable" in text)
    text, asked, took = run(usage="slow")
    check(f"no answer: given up after 20 seconds ({took:.0f} s)", "noAnswer" in text and 19 < took < 23)
finally:
    server.kill()
    server.wait()
    for file in folder.iterdir():
        file.unlink()
    folder.rmdir()
print("all passed" if not failed else f"{failed} failed")
sys.exit(1 if failed else 0)
