#!/usr/bin/env python3
"""A question through the built hook, answered by a stand-in app on its own socket in a temp folder.

  python3 scripts/dev/test-question.py [hook] [older hook]

Checks what the hook tells the app (each option with what Claude wrote about it) and that Claude Code gets back its own
input plus the label picked. With an older hook as well, both must print the same bytes and leave the same state."""
import json, os, shutil, socket, subprocess, sys, tempfile, threading

here = os.path.dirname(os.path.abspath(__file__))
hooks = sys.argv[1:] or [os.path.join(here, "..", "..", ".build", "release", "ai-notch-hook")]
fails = checks = 0

def expect(ok, what):
    global fails, checks
    checks += 1
    if not ok:
        fails += 1
        print("FAIL", what)

def ask(hook, tool_input, reply):
    """What the hook sent the app, what it printed, its exit code and the state it left."""
    folder = tempfile.mkdtemp(prefix="nq-", dir="/tmp")
    path, sent = os.path.join(folder, "a.sock"), []
    # The same order of keys in every run, so two hooks can be compared byte for byte.
    env = dict(os.environ, CLAUDE_NOTCH_SESSIONS=os.path.join(folder, "sessions"), CLAUDE_NOTCH_SOCKET=path, SWIFT_DETERMINISTIC_HASHING="1")
    os.makedirs(env["CLAUDE_NOTCH_SESSIONS"])
    server = socket.socket(socket.AF_UNIX)
    server.bind(path); os.chmod(path, 0o600); server.listen(1); server.settimeout(10)
    def app():
        try: c, _ = server.accept()
        except OSError: return
        with c, c.makefile("rb") as lines:
            sent.append(json.loads(lines.readline()))
            c.sendall(json.dumps(dict(reply, id=sent[0]["id"])).encode() + b"\n")
    thread = threading.Thread(target=app); thread.start()
    try:
        base = dict(session_id="t-question", cwd="/tmp/x")
        subprocess.run([hook], input=json.dumps(dict(base, hook_event_name="UserPromptSubmit", prompt="hi")), text=True, env=env, timeout=10)
        event = dict(base, hook_event_name="PermissionRequest", tool_name="AskUserQuestion", tool_input=tool_input)
        r = subprocess.run([hook], input=json.dumps(event).encode(), capture_output=True, env=env, timeout=15)
        thread.join()
        state = json.load(open(os.path.join(env["CLAUDE_NOTCH_SESSIONS"], "t-question.json")))
        return (sent[0] if sent else {}), r.stdout, r.returncode, {k: v for k, v in state.items() if not isinstance(v, float) and not k.endswith("At")}
    finally:
        server.close(); shutil.rmtree(folder, ignore_errors=True)

def option(label, about=None): return {"label": label} if about is None else {"label": label, "description": about}
def question(text, options, multi=False): return {"question": text, "header": "Pick", "multiSelect": multi, "options": options}

one = {"questions": [question("Which \u201cone\u201d?", [option("Fast", "Costs more,\nready today"), option("Slow", "Cheaper")])]}
bare = {"questions": [question("Which?", [option("Fast"), option("Slow")])]}
three = {"questions": [question("A?", [option("x", "about x"), option("y")]), question("B?", [option("1"), option("2", "two"), option("3")], True), question("C?", [option("on"), option("off")])]}
cases = [
    ("one question", one, {"decision": "answer", "answers": [["Slow"]]}, {"Which \u201cone\u201d?": "Slow"}),
    ("no descriptions", bare, {"decision": "answer", "answer": "Fast"}, {"Which?": "Fast"}),
    ("three questions, several picks", three, {"decision": "answer", "answers": [["y"], ["3", "1"], ["off"]]}, {"A?": "y", "B?": "1, 3", "C?": "off"}),
    ("a description is not an answer", one, {"decision": "answer", "answers": [["Cheaper"]]}, None),
    ("allow never reaches a question", one, {"decision": "allow"}, None),
]
hook = hooks[0]
for name, tool_input, reply, answers in cases:
    sent, out, code, state = ask(hook, tool_input, reply)
    expect(code == 0, f"{name}: exit 0")
    if answers is None: expect(out == b"", f"{name}: nothing printed")
    else:
        decision = json.loads(out)["hookSpecificOutput"]["decision"]
        expect(decision == {"behavior": "allow", "updatedInput": dict(tool_input, answers=answers)}, f"{name}: the input handed back with the answer")
    if len(hooks) > 1:
        older = ask(hooks[1], tool_input, reply)
        expect(older[1] == out, f"{name}: the same bytes as the older hook")
        expect(older[2] == code and older[3].keys() == state.keys(), f"{name}: the same state as the older hook")
sent = ask(hook, one, cases[0][2])[0]
expect(sent["questions"][0].get("descriptions") == ["Costs more, ready today", "Cheaper"], "the app is told about each option")
expect("descriptions" not in ask(hook, bare, cases[1][2])[0]["questions"][0], "nothing is added when Claude wrote nothing")
print(f"question: {checks - fails}/{checks} passed")
sys.exit(1 if fails else 0)
