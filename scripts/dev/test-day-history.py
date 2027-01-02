#!/usr/bin/env python3
"""Pipes a chat's events (Claude Code, Cursor, Codex, a review run) through the built hook into a temp sessions folder
(CLAUDE_NOTCH_SESSIONS) and checks the day's log it leaves: `<folder>/history/<day>/<chat>.jsonl`. Touches nothing else."""
import glob, json, os, re, shutil, stat, subprocess, tempfile, time

hook = os.path.join(os.path.dirname(__file__), "..", "..", ".build", "release", "ai-notch-hook")
folder = tempfile.mkdtemp(prefix="notch-day-")
# A socket nobody listens on: a permission prompt here must never reach the installed app.
env = dict(os.environ, CLAUDE_NOTCH_SESSIONS=folder, CLAUDE_NOTCH_SOCKET=os.path.join(folder, "none.sock"))
for key in ("AI_NOTCH_REVIEW", "AI_NOTCH_NO_APPROVALS"): env.pop(key, None)
fails = checks = 0

def send(event, sid="t-day", args=(), extra_env=None, **extra):
    key = "conversation_id" if args == ("cursor",) else "session_id"
    payload = {"hook_event_name": event, key: sid, "cwd": "/tmp", **extra}
    r = subprocess.run([hook, *args], input=json.dumps(payload), capture_output=True, text=True, env=dict(env, **(extra_env or {})), timeout=20)
    expect(r.returncode == 0, f"{event} exits 0")
    return r

def files(sid):
    sid = {"t-cur": "cursor-", "t-cdx": "codex-", "t-gem": "gemini-"}.get(sid, "") + sid
    return sorted(glob.glob(os.path.join(folder, "history", "*", sid + ".jsonl")))

def log(sid="t-day"):
    out = []
    for path in files(sid):
        with open(path) as f:
            out += [json.loads(line) for line in f if line.strip()]
    return out

def expect(ok, what):
    global fails, checks
    checks += 1
    if not ok:
        fails += 1
        print("FAIL", what)

SECRET = "sk-ant-Zz9Yy8Xx7"
try:
    send("SessionStart", source="startup")
    expect(files("t-day") == [], "opening a chat nobody used writes nothing")
    r = send("UserPromptSubmit", prompt=f"fix the search box on the home screen, the key is {SECRET}")
    expect(r.stdout == "", "a prompt prints nothing")
    send("PreToolUse", tool_name="Bash", tool_use_id="u1", tool_input={"command": f"cd /tmp/private && TOKEN={SECRET} swift test"})
    r = send("PostToolUse", tool_name="Bash", tool_use_id="u1", tool_input={"command": f"cd /tmp/private && TOKEN={SECRET} swift test"}, tool_response={"stdout": SECRET}, duration_ms=1500)
    expect(r.stdout == "", "a tool's end prints nothing")
    send("PreToolUse", tool_name="Read", tool_use_id="u2", tool_input={"file_path": f"/tmp/{SECRET}.txt"})
    send("PostToolUseFailure", tool_name="Read", tool_use_id="u2", tool_input={"file_path": f"/tmp/{SECRET}.txt"}, error=SECRET)
    send("PreToolUse", tool_name="Edit", tool_use_id="u3", tool_input={"file_path": "/tmp/a.swift"})
    send("PermissionRequest", tool_name="Edit", tool_input={"file_path": "/tmp/a.swift"})
    send("PermissionDenied", tool_name="Edit", tool_use_id="u3", tool_input={"file_path": "/tmp/a.swift"})
    send("Stop")
    # Who started it ("a", after the header) depends on who runs this script; test-own-chats.py checks it.
    lines = [e for e in log() if e["k"] != "a"]
    kinds = [e["k"] for e in lines]
    expect(kinds[:2] == ["b", "r"] and lines[0]["id"] == "t-day", "the file begins with the chat, then the request")
    expect(lines[1].get("x", "").startswith("Search box"), "the request has a short title")
    by = {(e["k"], e.get("id")): e for e in lines}
    expect(by.get(("s", "u1"), {}).get("x") == "Running tests", "a step has plain words")
    end = by.get(("e", "u1"), {})
    expect(end.get("o") == "finished" and 1.4 < end["t"] - end["b"] < 1.6, "its end says how, and when it really began")
    expect(by.get(("e", "u2"), {}).get("o") == "failed" and by.get(("e", "u3"), {}).get("o") == "stopped", "failed and refused calls")
    waits = [e for e in lines if e["k"] in "wv"]
    expect([e["k"] for e in waits] == ["w", "v"] and "Edit" in waits[0].get("x", ""), "a prompt is one wait, with its end")
    expect(kinds[-1] == "z" and lines[-1]["o"] == "finished", "the turn's end")
    raw = "".join(open(p).read() for p in files("t-day"))
    expect(SECRET not in raw and "/tmp" not in raw and "swift test" not in raw, "no secret, path or command in the log")
    path = files("t-day")[0]
    expect(stat.S_IMODE(os.stat(path).st_mode) == 0o600 and stat.S_IMODE(os.stat(os.path.dirname(path)).st_mode) == 0o700, "readable by you only")

    # Subagents: one step each, by the call that started it; their own calls are inside it.
    send("UserPromptSubmit", sid="t-agent", prompt="review the login flow")
    send("PreToolUse", sid="t-agent", tool_name="Agent", tool_use_id="g1", tool_input={"subagent_type": "x", "description": "y", "prompt": "z", "run_in_background": True})
    send("SubagentStart", sid="t-agent", agent_id="s1", agent_type="x")
    send("PostToolUse", sid="t-agent", tool_name="Agent", tool_use_id="g1", tool_input={"subagent_type": "x"}, tool_response={"status": "async_launched", "isAsync": True, "agentId": "s1"})
    send("PreToolUse", sid="t-agent", agent_id="s1", agent_type="x", tool_name="Read", tool_use_id="in1", tool_input={"file_path": "/tmp/a"})
    send("PostToolUse", sid="t-agent", agent_id="s1", agent_type="x", tool_name="Read", tool_use_id="in1", tool_input={"file_path": "/tmp/a"})
    send("Stop", sid="t-agent", background_tasks=[{"id": "s1", "status": "running", "agent_type": "x"}])
    send("SubagentStop", sid="t-agent", agent_id="s1", agent_type="x")
    send("UserPromptSubmit", sid="t-agent", prompt="<task-notification>\n<status>completed</status></task-notification>")
    lines = log("t-agent")
    expect([e["id"] for e in lines if e["k"] == "s"] == ["g1"], "a subagent is one step, by its call")
    ends = [i for i, e in enumerate(lines) if e["k"] == "e" and e["id"] == "g1"]
    turn = [i for i, e in enumerate(lines) if e["k"] == "z"]
    expect(len(ends) == 1 and ends[0] > turn[0], "a background agent ends after the turn")
    expect(len([e for e in lines if e["k"] == "r"]) == 1 and lines[-1]["k"] == "c", "its report is not a new request")

    # Many hooks at once: parallel calls of one chat, and of several.
    send("UserPromptSubmit", sid="t-many", prompt="check the export button")
    procs = []
    for i in range(24):
        p = subprocess.Popen([hook], stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env)
        p.stdin.write(json.dumps(dict(hook_event_name="PreToolUse", session_id=f"t-many{'' if i % 2 else '-b'}", cwd="/tmp", tool_name="Read", tool_use_id=f"p{i}", tool_input={})).encode())
        procs.append(p)
    for p in procs: p.stdin.close()
    codes = [p.wait(timeout=30) for p in procs]
    seen = {e["id"] for e in log("t-many") + log("t-many-b") if e["k"] == "s"}
    expect(codes == [0] * 24 and len(seen) == 24, f"24 hooks at once lose nothing ({len(seen)})")

    # A crash in mid-write, then the chat goes on; the folder gone; the folder not writable.
    with open(path, "a") as f: f.write('\n{"k":"s","t":17')
    send("UserPromptSubmit", prompt="show the total amount")
    good = 0
    for line in open(files("t-day")[0]):
        try: good += json.loads(line)["k"] == "r"
        except Exception: pass
    expect(good == 2, "a line cut short spoils only itself")
    os.chmod(os.path.join(folder, "history"), 0o500)
    shutil.rmtree(os.path.dirname(path), ignore_errors=True)
    os.chmod(os.path.dirname(path), 0o500) if os.path.isdir(os.path.dirname(path)) else None
    r = send("PreToolUse", tool_name="Read", tool_use_id="u9", tool_input={})
    expect(r.stdout == "" and r.stderr == "", "a log it cannot write says nothing")
    expect(json.load(open(os.path.join(folder, "t-day.json")))["phase"] == "working", "and the state is still kept")
    os.chmod(os.path.join(folder, "history"), 0o700)
    for d in glob.glob(os.path.join(folder, "history", "*")): os.chmod(d, 0o700)

    # Resumed and closed.
    send("UserPromptSubmit", sid="t-agent", prompt="review the login flow")
    send("SessionStart", sid="t-agent", source="resume")
    send("SessionStart", sid="t-agent", source="compact")
    send("SessionEnd", sid="t-agent", reason="other")
    expect([e["k"] for e in log("t-agent")][-2:] == ["o", "q"], "a resume and a close are told, a compaction is not")

    # Cursor: its prompt, its tools once they are over, its subagents once they stop.
    r = send("beforeSubmitPrompt", sid="t-cur", args=("cursor",), prompt="clean the invoice table", workspace_roots=["/tmp"])
    expect(json.loads(r.stdout) == {"continue": True}, "Cursor's prompt gets its one answer")
    send("postToolUse", sid="t-cur", args=("cursor",), tool_name="Shell", tool_use_id="k1", tool_input={"command": "npx jest"}, duration=2000, workspace_roots=["/tmp"])
    send("subagentStop", sid="t-cur", args=("cursor",), subagent_id="cs1", subagent_type="x", status="completed", duration_ms=5000, workspace_roots=["/tmp"])
    send("stop", sid="t-cur", args=("cursor",), status="aborted", workspace_roots=["/tmp"])
    lines = log("t-cur")
    expect(lines[0].get("n") == "cursor-agent", "the log knows a Cursor chat")
    step = next((e for e in lines if e.get("id") == "k1"), {})
    expect(step.get("x") == "Running tests" and 1.9 < step["t"] - step["b"] < 2.1, "a Cursor tool has its start and end")
    agent = next((e for e in lines if e.get("c") == "agent"), {})
    expect(agent.get("o") == "finished" and 4.9 < agent["t"] - agent["b"] < 5.1, "a Cursor subagent has its start and end")
    expect(lines[-1]["k"] == "z" and lines[-1]["o"] == "stopped", "a stopped Cursor turn")

    # Codex: the same events as Claude Code.
    send("UserPromptSubmit", sid="t-cdx", args=("codex",), prompt="add the filter menu")
    send("PreToolUse", sid="t-cdx", args=("codex",), tool_name="Bash", tool_use_id="x1", tool_input={"command": "cargo build"})
    send("PermissionRequest", sid="t-cdx", args=("codex",), tool_name="Bash", tool_input={"command": "cargo build"})
    send("PostToolUse", sid="t-cdx", args=("codex",), tool_name="Bash", tool_use_id="x1", tool_input={"command": "cargo build"})
    send("Stop", sid="t-cdx", args=("codex",))
    lines = [e for e in log("t-cdx") if e["k"] != "a"]
    expect([e["k"] for e in lines if e["k"] not in "wv"] == ["b", "r", "s", "e", "z"], "a Codex turn is told whole")
    expect([e["k"] for e in lines if e["k"] in "wv"] == ["w", "v"], "and its wait")

    # Gemini: its prompt's words name the command, which stays out.
    send("BeforeAgent", sid="t-gem", args=("gemini",), prompt="add the filter menu")
    send("BeforeTool", sid="t-gem", args=("gemini",), tool_name="run_shell_command", tool_input={"command": f"frob {SECRET}"})
    send("Notification", sid="t-gem", args=("gemini",), notification_type="ToolPermission", message=f"frob {SECRET}")
    send("AfterTool", sid="t-gem", args=("gemini",), tool_name="run_shell_command", tool_input={"command": f"frob {SECRET}"})
    send("AfterAgent", sid="t-gem", args=("gemini",))
    kinds = [e["k"] for e in log("t-gem") if e["k"] != "a"]
    expect(kinds[:3] == ["b", "r", "s"] and "w" in kinds and "v" in kinds and "z" in kinds, f"a Gemini turn and its wait ({kinds})")
    expect(SECRET not in "".join(open(p).read() for p in files("t-gem")), "and no command in its reason")

    # A review the app runs itself is only marked.
    send("UserPromptSubmit", sid="t-rev", prompt="review this", extra_env={"AI_NOTCH_REVIEW": "1"})
    send("PreToolUse", sid="t-rev", tool_name="Read", tool_use_id="v1", tool_input={}, extra_env={"AI_NOTCH_REVIEW": "1"})
    expect([e["k"] for e in log("t-rev")] == ["b", "h"], "the app's own review is marked, not recorded")
finally:
    shutil.rmtree(folder, ignore_errors=True)
print(f"{checks - fails}/{checks} day history hook checks passed")
raise SystemExit(1 if fails else 0)
