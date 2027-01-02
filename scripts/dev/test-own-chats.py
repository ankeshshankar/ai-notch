#!/usr/bin/env python3
"""Who started a chat, and runs whose process is gone: made-up agents (a small program copied to the paths the real ones
have) run the built hook the way the real ones do, and the app's own store says what it makes of the chats. Everything is in
a temp folder with its own home; only the processes started here are ended, by id."""
import json, os, shutil, signal, subprocess, sys, tempfile, time

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
build = os.path.join(root, ".build", sys.argv[1] if len(sys.argv) > 1 else "release")
hook, app = os.path.join(build, "ai-notch-hook"), os.path.join(build, "AINotch")
top = os.path.realpath(tempfile.mkdtemp(prefix="notch-own-"))
sessions, work, home = os.path.join(top, "sessions"), os.path.join(top, "work", "booking-app"), os.path.join(top, "home")
for d in (sessions, work, home): os.makedirs(d)
# Nothing of the chat or the terminal this runs in: the agents here have only the starters they are given.
base = {"HOME": home, "PATH": "/usr/bin:/bin", "TMPDIR": top + "/", "LANG": "en_US.UTF-8", "CLAUDE_NOTCH_SESSIONS": sessions,
        "CLAUDE_NOTCH_SOCKET": os.path.join(top, "own.sock")}
fails = checks = 0
started = []

def expect(ok, what):
    global fails, checks
    checks += 1
    if not ok:
        fails += 1
        print("FAIL", what)

# The stand-in: runs each shell script as a child, writes its own id down and stays until it is ended. As a shell it has no words
# but the shell's own: its note and its scripts are in STAND_IN.
SOURCE = r"""
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
int main(int argc, char **argv) {
    const char *scripts[16], *note = 0;
    int count = 0;
    char *own = getenv("STAND_IN") ? strdup(getenv("STAND_IN")) : 0;
    unsetenv("STAND_IN");
    if (own) {
        setpgid(0, 0);
        for (note = strsep(&own, ":"); own && count < 16;) scripts[count++] = strsep(&own, ":");
    }
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--script") && count < 16) scripts[count++] = argv[++i];
        else if (!strcmp(argv[i], "--note")) note = argv[++i];
        else if (!strcmp(argv[i], "--typed")) setpgid(0, 0);
        else if (!strcmp(argv[i], "--alone")) { if (fork()) _exit(0); setsid(); if (fork()) _exit(0); }
    }
    for (int i = 0; i < count; i++) if (!fork()) { execl("/bin/sh", "sh", scripts[i], (char *)0); _exit(1); }
    FILE *f = fopen(note, "w"); fprintf(f, "%d\n", getpid()); fclose(f);
    while (wait(0) > 0) {}
    pause();
}
"""
with open(os.path.join(top, "stand-in.c"), "w") as f: f.write(SOURCE)
subprocess.run(["cc", "-O1", "-o", os.path.join(top, "stand-in"), os.path.join(top, "stand-in.c")], check=True)

def program(path):
    full = os.path.join(top, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    if not os.path.exists(full): shutil.copy(os.path.join(top, "stand-in"), full)
    return full

TERMINAL = program("Terminal.app/Contents/MacOS/Terminal")
CODE = program("Visual Code.app/Contents/Frameworks/Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)")
CURSOR = program("Cursor.app/Contents/Frameworks/Cursor Helper (Plugin).app/Contents/MacOS/Cursor Helper (Plugin)")
CLAUDE, AGENT = program("home/.local/share/claude/versions/2.1.0"), program("home/.local/share/cursor-agent/versions/2026.12.1/node")
NPM = program("home/lib/node_modules/@anthropic-ai/claude-code/bin/claude.exe")
CODEX, PYTHON = program("home/bin/codex"), program("home/bin/python3.13")
CODEX_HOST, NODE, TMUX = program("home/bin/codex-code-mode-host"), program("home/bin/node"), program("home/bin/tmux")
ZSH, FISH = program("home/bin/zsh"), program("home/bin/fish")
# Agent Factory's service: in its app, out of a build, and installed on PATH (that one in no temporary folder).
beside = tempfile.mkdtemp(prefix="notch-own-", dir=os.path.join(os.path.realpath(root), ".build"))
FACTORY = {"app": program("Agent Factory.app/Contents/MacOS/factoryd"), "built": program("agent-factory/target/debug/factoryd"), "path": program(os.path.join(beside, "bin", "factoryd"))}

def quote(text): return "'" + text.replace("'", "'\\''") + "'"
def script(name, lines):
    path = os.path.join(top, name + ".sh")
    with open(path, "w") as f: f.write("\n".join(lines) + "\n")
    return path
def event(name, sid, args="", **extra):
    """One hook call, as the agent's own shell makes it."""
    key = "conversation_id" if args == "cursor" else "session_id"
    body = {"hook_event_name": name, key: sid, "cwd": work, **extra}
    if args == "cursor": body["workspace_roots"] = [work]
    return f"printf '%s' {quote(json.dumps(body))} | {quote(hook)} {args} >> {quote(os.path.join(top, 'said-' + sid))}; echo $? >> {quote(os.path.join(top, 'exits'))}"
def chat(sid, args="", prompt="Check the booking rules", **extra):
    """A chat's first two events, then a tool it is in."""
    if args == "cursor": return [event("sessionStart", sid, args), event("beforeSubmitPrompt", sid, args, prompt=prompt)]
    return [event("SessionStart", sid, args, source="startup", **extra), event("UserPromptSubmit", sid, args, prompt=prompt, **extra)]
def note(name, *lines):
    """A chat's own file, as Claude Code or Codex keeps it."""
    path = os.path.join(top, name + ".jsonl")
    with open(path, "w") as f: f.write("".join(json.dumps(line) + "\n" for line in lines))
    return {"transcript_path": path}
def thread(name, originator, kind=None): return note(name, {"type": "session_meta", "payload": {"id": name, "originator": originator, "source": "vscode", "thread_source": kind}})
def unnamed(name, entrypoint):
    """One prompt that says of nobody that he sent it: a script's, or VS Code's without the name."""
    at = time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime())
    return note(name, {"type": "user", "timestamp": at, "sessionId": name, "entrypoint": entrypoint, "promptSource": "sdk", "message": {"role": "user", "content": "Hi"}})
def agent(path, name, lines, flags="", env="", direct=False):
    """The line that starts an agent in the background: it runs these lines in a shell of its own and stays. `direct`: as the
    only child of the program that starts it, with no shell between."""
    started.append(name)
    line = f"{quote(path)} {flags} --script {quote(script(name, lines))} --note {quote(os.path.join(top, name + '.pid'))}"
    return f"{env} exec {line}" if direct else f"{env} {line} &"
def prompt(path, name, words, runs):
    """The line that becomes a shell someone types into, called as its terminal calls it. `runs`: what is typed there."""
    started.append(name)
    own = ":".join([os.path.join(top, name + ".pid")] + [script(f"{name}-{i}", [run]) for i, run in enumerate(runs)])
    return f"STAND_IN={quote(own)} exec {quote(path)} {words}"
def begin(path, name, lines, flags="", env=None, more=()):
    """An app or a service nobody here is above. `more`: lines for further children of its own."""
    started.append(name)
    scripts = [word for i, each in enumerate([lines, *more]) for word in ("--script", script(f"{name}-{i}", each))]
    subprocess.run([path, *flags.split(), "--alone", *scripts, "--note", os.path.join(top, name + ".pid")], env={**base, **(env or {})}, check=True, stderr=subprocess.DEVNULL)
def pid(name, wait=10.0):
    end = time.time() + wait
    while time.time() < end:
        try:
            with open(os.path.join(top, name + ".pid")) as f: return int(f.read())
        except (OSError, ValueError): time.sleep(0.05)
    return None
def finish(name):
    """Ends one that was started here, and waits until it is gone."""
    p = pid(name, 0.2)
    if not p: return
    try:
        os.kill(p, signal.SIGKILL)
        for _ in range(100): os.kill(p, 0); time.sleep(0.02)
    except ProcessLookupError: pass
def state(sid):
    try:
        with open(os.path.join(sessions, sid + ".json")) as f: return json.load(f)
    except OSError: return None
def put(sid, **change):
    path = os.path.join(sessions, sid + ".json")
    with open(path) as f: s = json.load(f)
    for k, v in change.items():
        if v is None: s.pop(k, None)
        else: s[k] = v
    with open(path, "w") as f: json.dump(s, f)
def logged(sid):
    """Who started it and out of which chat, by the last word in its day's log."""
    found = None
    for day in sorted(os.listdir(os.path.join(sessions, "history"))):
        try:
            with open(os.path.join(sessions, "history", day, sid + ".jsonl")) as f: lines = [json.loads(line) for line in f if line.strip()]
        except OSError: continue
        for line in lines:
            if line["k"] == "a": found = (line.get("n"), line.get("id"))
    return found
def until(what, done, wait=15.0):
    end = time.time() + wait
    while time.time() < end:
        if done(): return True
        time.sleep(0.1)
    print("  (waited in vain for " + what + ")")
    return False

store = None
def ask(line="look"):
    store.stdin.write(line + "\n"); store.stdin.flush()
    return json.loads(store.stdout.readline())

try:
    # Yours: a chat in VS Code, which started two runs from its shell; and one typed in a terminal, which has a run of its own.
    vs = {"CLAUDE_CODE_ENTRYPOINT": "claude-vscode", "__CFBundleIdentifier": "com.microsoft.VSCode"}
    claudes = "CLAUDE_CODE_SESSION_ID=t-vscode"
    sub = agent(PYTHON, "starter", [
        agent(CLAUDE, "sdk", chat("t-print"), "-p", "CLAUDE_CODE_ENTRYPOINT=sdk-cli"),
        # Cursor's command line runs Claude Code's hooks too: a second file of the same run.
        agent(AGENT, "cursor-run", chat("t-crun", "cursor") + ["unset CLAUDE_CODE_ENTRYPOINT", *chat("t-crun")], "-p"), "wait"], env=claudes)
    begin(CODE, "code", [agent(CLAUDE, "vscode", chat("t-vscode", prompt="Fix the booking page") + [sub, "wait"]), "wait"], env=vs)
    begin(TERMINAL, "terminal", [
        agent(CLAUDE, "typed", chat("t-term", prompt="Write the release note") + [agent(CODEX, "codex-run", chat("t-cexec", "codex"), "exec", "CODEX_THREAD_ID=t-cexec"), "wait"], "--typed", "CLAUDE_CODE_ENTRYPOINT=cli"),
        agent(AGENT, "cursor-typed", chat("t-cterm", "cursor", "Look at the tests"), "--typed"),
        agent(CODEX, "codex-typed", chat("t-cdx", "codex", "Look at the build"), "--typed"), "wait"])
    begin(CURSOR, "cursor-app", chat("t-capp", "cursor", "Change the colours") + ["wait"])
    # Scripts: the Agent SDK from a service, and command lines whose starter is gone.
    begin(PYTHON, "service", [agent(CLAUDE, "sdk-py", chat("t-sdk"), "", "CLAUDE_CODE_ENTRYPOINT=sdk-py"), "wait"])
    begin(AGENT, "left-known", chat("t-left", "cursor"), "-p", {"CLAUDE_CODE_SESSION_ID": "t-vscode"})
    begin(AGENT, "left-unknown", chat("t-unknown", "cursor"))
    everyone = ["t-vscode", "t-print", "cursor-t-crun", "t-term", "codex-t-cexec", "cursor-t-cterm", "codex-t-cdx", "cursor-t-capp", "t-sdk", "cursor-t-left", "cursor-t-unknown"]
    expect(until("the chats' files", lambda: all((state(i) or {}).get("turnStartedAt") for i in everyone)), "every chat has its file")
    until("the last hook", lambda: state("t-crun") is not None)
    time.sleep(0.5)

    # What the hook wrote.
    def by(sid): s = state(sid) or {}; return s.get("startedBy"), s.get("parentId")
    for sid in ("t-vscode", "t-term", "cursor-t-cterm", "codex-t-cdx", "cursor-t-capp", "cursor-t-unknown"):
        expect(by(sid)[0] not in ("chat", "script"), f"{sid} is yours: {by(sid)}")
    for sid, parent in (("t-print", "t-vscode"), ("cursor-t-crun", "t-vscode"), ("codex-t-cexec", "t-term"), ("cursor-t-left", "t-vscode")):
        expect(by(sid) == ("chat", parent), f"{sid} was started by {parent}: {by(sid)}")
    expect(by("t-sdk") == ("script", None), f"the Agent SDK's from a service: {by('t-sdk')}")
    for name, sid in (("vscode", "t-vscode"), ("cursor-run", "cursor-t-crun"), ("cursor-typed", "cursor-t-cterm"), ("codex-typed", "codex-t-cdx"), ("codex-run", "codex-t-cexec"), ("left-known", "cursor-t-left")):
        s = state(sid) or {}
        expect(s.get("pid") == pid(name) and abs(s.get("pidStartedAt", 0) - time.time()) < 120, f"{sid} names its process and when it began")
    expect((state("cursor-t-capp") or {}).get("pid") is None, "a chat in the Cursor app names no process")

    # What the app makes of it.
    store = subprocess.Popen([app, "--own-chats-selfcheck"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=base)
    ask("cursor open")
    mine = {"t-vscode", "t-term", "cursor-t-cterm", "codex-t-cdx", "cursor-t-capp", "cursor-t-unknown"}
    a = ask()
    expect(set(a["listed"]) == mine and set(a["shown"]) == mine and a["tree"] == 6 and a["working"] == 6, f"the notch lists your chats: {sorted(a['listed'])}, {a['tree']}")
    expect({c["id"] for c in a["chats"] if c["folded"]} == set(everyone) - mine, "the rest is folded, once each")
    expect(a["houses"] == {**{i: 0 for i in mine}, "t-vscode": 3, "t-term": 1} and a["others"] == 1, f"Today: a house for each of yours, with its runs: {a['houses']}, {a['others']}")
    expect(a["rows"]["t-vscode"] == ["cursor-t-crun", "cursor-t-left", "t-print"] and a["rows"]["t-term"] == ["codex-t-cexec"] and a["end"] == ["t-sdk"] and a["tab"] == 6, f"Agents: the same, and 6 on its tab: {a['tab']}")
    expect(all("/" not in c["name"] and not c["name"].startswith("private-") and c["place"] == "booking-app" for c in a["chats"]), "a chat is called by its name or its folder's last part")

    # A run asks for a permission: it stands among your chats until it is answered.
    asking = subprocess.Popen(["/bin/sh", script("permission", [event("PermissionRequest", "t-print", tool_name="Bash", tool_input={"command": "ls"})])], env={**base, "CLAUDE_CODE_ENTRYPOINT": "sdk-cli"})
    time.sleep(0.5)
    a = ask()
    expect(a["asking"] == ["t-print"] and set(a["listed"]) == mine | {"t-print"} and a["houses"].get("t-print") == 0 and a["houses"]["t-vscode"] == 2 and "t-print" in a["rows"] and a["tab"] == 7, "a run that asks is shown everywhere a chat is, and counted once")
    a = ask("deny t-print")
    asking.wait(10)
    with open(os.path.join(top, "said-t-print")) as f: said = f.read()
    expect('"deny"' in said and a["asking"] == [], "your answer reaches it")
    script_after = script("after", [event("PostToolUseFailure", "t-print", tool_name="Bash", tool_input={"command": "ls"}, error="denied")])
    subprocess.run(["/bin/sh", script_after], env={**base, "CLAUDE_CODE_ENTRYPOINT": "sdk-cli"})
    put("t-print", backgroundTasks=2)
    a = ask()
    expect(set(a["listed"]) == mine and a["houses"]["t-vscode"] == 3, "answered, it is folded again")
    expect(a["tasks"] == 2, f"what it left running is still counted among the tasks: {a['tasks']}")
    put("t-print", backgroundTasks=0)

    # Processes that go away without a word. The Cursor app is open all the time.
    for name in ("cursor-run", "cursor-typed", "codex-run", "sdk"): finish(name)
    gone = {"cursor-t-crun", "cursor-t-cterm", "codex-t-cexec", "t-print"}
    begun = time.time()
    while time.time() - begun < 30 and gone & {c["id"] for c in a["chats"]}: a = ask()
    expect(not gone & {c["id"] for c in a["chats"]}, f"a chat whose process is gone leaves: {time.time() - begun:.0f} s")
    print(f"ended {time.time() - begun:.0f} s after their processes")
    a = ask()
    expect({a["ends"].get(i) for i in gone} == {"stopped"}, f"and is over in the day, without success: {[a['ends'].get(i) for i in sorted(gone)]}")
    expect("cursor-t-cterm" in a["houses"] and "cursor-t-cterm" not in a["shown"] and a["houses"]["t-vscode"] == 3, "its house stays, and its run stays counted")
    expect("cursor-t-capp" in a["shown"] and "t-vscode" in a["shown"], "the chat in the Cursor app stays")

    # A number that another process has now; a file of before processes were noted.
    old = time.time() - 60
    put("codex-t-cdx", pid=pid("vscode"), pidStartedAt=old - 5000, updatedAt=old)
    put("cursor-t-unknown", pid=None, pidStartedAt=None, updatedAt=time.time() - 12, appBundleId="com.microsoft.VSCode")
    put("cursor-t-capp", updatedAt=old)
    a = ask()
    expect("codex-t-cdx" not in {c["id"] for c in a["chats"]}, "a process with the same number is not it")
    expect("cursor-t-unknown" in {c["id"] for c in a["chats"]}, "an old file: while the Cursor app is open it may be a chat there")
    a = ask("cursor closed"); a = ask()
    expect("cursor-t-unknown" in {c["id"] for c in a["chats"]}, "and while a command line that could be it still runs")
    finish("left-unknown"); finish("left-known")
    a = ask(); a = ask()
    expect("cursor-t-unknown" not in {c["id"] for c in a["chats"]}, "with neither it is over")
    expect("cursor-t-capp" in {c["id"] for c in a["chats"]}, "a file that names the Cursor app is not ended by this, also while the app is closed")
    a = ask("cursor open"); a = ask()
    expect({"t-vscode", "t-term"} <= set(a["shown"]), "your chats are still there")

    # Codex's service, first needed in a chat's shell that is long gone, runs the chats you type too.
    left = {"CLAUDE_CODE_SESSION_ID": "t-vscode"}
    begin(CODEX, "service-tui", chat("t-tui", "codex", **thread("tui", "codex-tui")), "app-server", left)
    begin(CODEX, "service-new", chat("t-new", "codex", **thread("new", "a later editor")), "app-server", left)
    begin(CODEX, "service-bare", chat("t-bare", "codex"), "app-server", left)
    begin(CODEX, "service-af", chat("t-af", "codex", **thread("af", "agent-factory")), "app-server")
    # A hook below Codex's own helper, in VS Code.
    begin(CODE, "code-codex", [agent(CODEX, "codex-vscode", [agent(CODEX_HOST, "helper", chat("t-helper", "codex", **thread("helper", "codex_vscode"))), "wait"], "app-server"), "wait"])
    # A program of its own in a chat's shell starts the service for itself; and an SDK's run has that chat's entrypoint.
    shell = "CLAUDE_CODE_SESSION_ID=t-vs2"
    begin(CODE, "code-2", [agent(CLAUDE, "vscode-2", chat("t-vs2", prompt="Test the driver") + [
        agent(PYTHON, "driver", [agent(CODEX, "driven", chat("t-driven", "codex", **thread("driven", "agent-factory")), "app-server", direct=True)], env=shell),
        agent(PYTHON, "driver-2", [agent(CLAUDE, "sdk-inherits", chat("t-inherits"), "--input-format stream-json", direct=True)], env=shell), "wait"], "--input-format stream-json", direct=True)], env=vs)
    # Claude Code keeps a chat of yours in the background.
    begin(CLAUDE, "background", [agent(CLAUDE, "kept", chat("t-kept", prompt="Go on in the background"), "--typed", "CLAUDE_CODE_ENTRYPOINT=cli"), "wait"])
    # Runs of a program, and VS Code's chat with one prompt that names nobody.
    begin(PYTHON, "service-2", [agent(CLAUDE, "killed", chat("t-killed"), "-p", "CLAUDE_CODE_ENTRYPOINT=sdk-cli"), agent(CLAUDE, "ended", chat("t-ended", **unnamed("ended", "sdk-cli")), "-p", "CLAUDE_CODE_ENTRYPOINT=sdk-cli"), "wait"])
    begin(CODE, "code-3", [agent(CLAUDE, "vscode-3", chat("t-one", prompt="Fix the date", **unnamed("one", "claude-vscode")), "--input-format stream-json", direct=True)], env=vs)
    yours, theirs = ["codex-t-tui", "codex-t-new", "codex-t-bare", "codex-t-helper", "t-vs2", "t-kept", "t-one"], ["codex-t-af", "codex-t-driven", "t-inherits", "t-killed", "t-ended"]
    expect(until("the later chats' files", lambda: all((state(i) or {}).get("turnStartedAt") for i in yours + theirs)), "every later chat has its file")
    time.sleep(0.5)
    a = ask(); a = ask()
    folded = {c["id"]: c["folded"] for c in a["chats"]}
    for sid, why in (("codex-t-tui", "a chat typed in Codex, whose service began in a chat's shell"), ("codex-t-new", "the same, by a program not known here"), ("codex-t-bare", "the same, by nobody knows whom"),
                     ("codex-t-helper", "Codex in VS Code, told of from below its helper"), ("t-kept", "a chat that Claude Code keeps in the background"), ("t-one", "a chat in VS Code"), ("t-vs2", "a chat in VS Code")):
        expect(folded.get(sid) is False and by(sid)[0] in (None, "person") and sid in a["houses"], f"yours: {why}: {by(sid)}, {folded.get(sid)}")
    expect((state("codex-t-helper") or {}).get("pid") == pid("codex-vscode"), "its process is Codex, not the helper")
    expect(by("codex-t-af") == ("script", None), f"Agent Factory's own thread: {by('codex-t-af')}")
    for sid in ("codex-t-driven", "t-inherits"): expect(by(sid) == ("chat", "t-vs2") and folded.get(sid), f"{sid} was started from t-vs2's shell: {by(sid)}")

    # You go on with a run by hand: one that was killed, and one that had ended.
    finish("killed")
    closing = script("closing", [event("Stop", "t-ended"), event("SessionEnd", "t-ended")])
    subprocess.run(["/bin/sh", closing], env=base)
    begin(TERMINAL, "terminal-2", [agent(CLAUDE, "killed-again", chat("t-killed", prompt="Go on with it"), "--typed", "CLAUDE_CODE_ENTRYPOINT=cli"),
                                   agent(CLAUDE, "ended-again", chat("t-ended", prompt="And with this", **unnamed("ended", "sdk-cli")), "--typed", "CLAUDE_CODE_ENTRYPOINT=cli"), "wait"])
    until("the chats in their new processes", lambda: all((state(i) or {}).get("pid") == pid(n) and (state(i) or {}).get("turnStartedAt") for i, n in (("t-killed", "killed-again"), ("t-ended", "ended-again"))))
    time.sleep(0.5)
    a = ask(); a = ask()
    for sid, why in (("t-killed", "killed and resumed at once"), ("t-ended", "ended and resumed")):
        expect(by(sid) == ("person", None) and sid in a["listed"] and sid in a["houses"], f"a run {why} by hand is yours: {by(sid)}, {state(sid).get('entrypoint')}")
    # A script goes on with a chat of yours, which stays yours; then all are closed, and stay in Today.
    subprocess.run(["/bin/sh", script("closing-2", [event("Stop", "t-killed"), event("SessionEnd", "t-killed")])], env=base)
    begin(PYTHON, "service-3", [agent(CLAUDE, "scripted", chat("t-killed", prompt="And once more"), "-p", "CLAUDE_CODE_ENTRYPOINT=sdk-cli"), "wait"])
    until("the script's turn", lambda: (state("t-killed") or {}).get("turnStartedAt"))
    a = ask(); a = ask()
    expect("t-killed" in a["listed"] and "t-killed" in a["houses"], "a script that goes on with your chat does not fold it")
    subprocess.run(["/bin/sh", script("closing-3", [event(e, sid) for sid in ("t-killed", "t-ended", "t-one") for e in ("Stop", "SessionEnd")])], env=base)
    a = ask(); a = ask()
    expect(not {"t-killed", "t-ended", "t-one"} & {c["id"] for c in a["chats"]}, "closed")
    for sid, why in (("t-one", "VS Code's with one prompt that names nobody"), ("t-killed", "killed and resumed"), ("t-ended", "ended and resumed")):
        expect(sid in a["houses"], f"your closed chat keeps its house: {why}")

    # Runs that nobody typed, where the user types too: in a tmux first started out of a chat's shell, out of a script in his
    # terminal that gives them groups of their own, and out of a chat's shell in the Cursor app.
    begin(TMUX, "tmux", [agent(AGENT, "tmux-cursor", chat("t-mcur", "cursor"), "-p --typed"), agent(CODEX, "tmux-codex", chat("t-mcdx", "codex"), "exec --typed"),
                         agent(CLAUDE, "tmux-claude", chat("t-mcla"), "-p --typed", "CLAUDE_CODE_ENTRYPOINT=claude-vscode"), "wait"], env=left)
    lines = script("in-tmux", [agent(AGENT, "tmux-typed", chat("t-mine", "cursor"), "-p --typed"), agent(CODEX, "tmux-typed-2", chat("t-mine2", "codex"), "--typed"), "wait"])
    begin(TMUX, "tmux-2", [f"exec /bin/sh -s < {quote(lines)}"], env=left)
    begin(TERMINAL, "terminal-3", [agent(PYTHON, "script-3", [agent(AGENT, "apart", chat("t-apart", "cursor"), "-p --typed"), agent(CODEX, "apart-2", chat("t-apart2", "codex"), "exec --typed"),
                                                              agent(AGENT, "flags", chat("t-flags", "cursor"), "-pf"), agent(CODEX, "short", chat("t-short", "codex"), "e"), "wait"], "--typed"), "wait"])
    app_ = "CURSOR_CONVERSATION_ID=t-capp"
    begin(CURSOR, "cursor-runs", [agent(CODEX, "app-codex", chat("t-xcdx", "codex"), "exec", app_), agent(CODEX, "app-codex-2", chat("t-xcdx2", "codex"), "exec --typed", app_),
                                  agent(AGENT, "app-cursor", chat("t-xcur", "cursor"), "-p --typed", app_), "wait"])
    # And typed in a terminal there: the window was opened out of that chat's shell ("cursor ."). Cursor and VS Code start fish
    # with a command of their own.
    def typed_in(name): return [agent(AGENT, name + "-cursor", chat("t-" + name, "cursor"), "-p --typed", direct=True), agent(CODEX, name + "-codex", chat("t-" + name, "codex"), "exec --typed", direct=True)]
    load = "--init-command 'source \"/x/shellIntegration.fish\"'"
    begin(CURSOR, "cursor-window", [prompt(ZSH, "window-zsh", "-il", typed_in("wzsh"))], env={"CURSOR_CONVERSATION_ID": "t-capp"}, more=[[prompt(FISH, "window-fish", "-l " + load, typed_in("wfish"))]])
    begin(CODE, "code-fish", [prompt(FISH, "code-fish-1", load, typed_in("cfish"))])
    # Codex writes down who asked for a thread after its first prompt: the second one tells.
    late = thread("late", "agent-factory", "agent-factory:script")
    os.rename(late["transcript_path"], late["transcript_path"] + ".soon")
    begin(FACTORY["app"], "factoryd-late", [agent(CODEX, "late-codex", chat("t-late", "codex", **late) + ["sleep 1", f"mv {quote(late['transcript_path'] + '.soon')} {quote(late['transcript_path'])}",
                                            event("UserPromptSubmit", "t-late", "codex", prompt="And now the rest", **late)], "app-server", direct=True)])
    tmuxed = ("chat", "t-vscode")
    sorted_ = {"cursor-t-mcur": tmuxed, "codex-t-mcdx": tmuxed, "t-mcla": tmuxed, "cursor-t-mine": ("person", None), "codex-t-mine2": ("person", None), "cursor-t-apart": ("script", None), "codex-t-apart2": ("script", None),
               "cursor-t-flags": ("script", None), "codex-t-short": ("script", None), "codex-t-xcdx": ("chat", "cursor-t-capp"), "codex-t-xcdx2": ("chat", "cursor-t-capp"), "cursor-t-xcur": ("chat", "cursor-t-capp"), "codex-t-late": ("script", None)} \
        | {f"{tool}-t-{name}": ("person", None) for tool in ("cursor", "codex") for name in ("wzsh", "wfish", "cfish")}
    until("the runs' files", lambda: all((state(i) or {}).get("turnStartedAt") for i in sorted_) and by("codex-t-late")[0])
    time.sleep(0.5)
    a = ask(); a = ask()
    folded = {c["id"]: c["folded"] for c in a["chats"]}
    for sid, who in sorted_.items():
        isMine = who[0] == "person"
        expect(by(sid) == who and logged(sid) == who and folded.get(sid) == (not isMine) and (sid in a["houses"]) == isMine, f"{sid}: {by(sid)}, in the log {logged(sid)}, for {who}; folded: {folded.get(sid)}")
    for name in ("cursor-runs", "app-codex", "app-codex-2", "app-cursor", "cursor-window"): finish(name)

    # You go on with a run in Claude Code's own background, which names nobody: one that was killed, one that had ended. A
    # program's run there stays one.
    for sid in ("t-bgk", "t-bge", "t-bgr"): begin(PYTHON, "service-" + sid, [agent(CLAUDE, sid, chat(sid), "-p", "CLAUDE_CODE_ENTRYPOINT=sdk-cli"), "wait"])
    expect(until("the runs", lambda: all(logged(i) == ("script", None) for i in ("t-bgk", "t-bge", "t-bgr"))), "three runs of a program")
    a = ask(); a = ask()
    expect(not {"t-bgk", "t-bge", "t-bgr"} & (set(a["houses"]) | set(a["listed"])), "automatic so far")
    subprocess.run(["/bin/sh", script("closing-bge", [event("Stop", "t-bge"), event("SessionEnd", "t-bge")])], env=base)
    for sid in ("t-bgk", "t-bge", "t-bgr"): finish(sid)
    begin(CLAUDE, "background-2", [agent(CLAUDE, sid + "-again", chat(sid, prompt="Go on with it"), "--typed", "CLAUDE_CODE_ENTRYPOINT=cli") for sid in ("t-bgk", "t-bge")]
          + [agent(CLAUDE, "t-bgr-again", chat("t-bgr", prompt="Go on with it"), "-p", "CLAUDE_CODE_ENTRYPOINT=sdk-cli"), "wait"])
    until("their new processes", lambda: all((state(i) or {}).get("pid") == pid(i + "-again") and (state(i) or {}).get("turnStartedAt") for i in ("t-bgk", "t-bge", "t-bgr")))
    time.sleep(0.5)
    a = ask(); a = ask()
    for sid, why in (("t-bgk", "killed"), ("t-bge", "ended")):
        expect(by(sid) == ("person", None) and logged(sid) == ("person", None) and sid in a["listed"] and sid in a["houses"], f"a run that was {why}, gone on with in the background, is yours: {by(sid)}, in the log {logged(sid)}")
    expect(by("t-bgr")[0] in ("chat", "script") and "t-bgr" not in a["houses"] and "t-bgr" not in a["listed"], f"one that a program goes on with is not: {by('t-bgr')}")

    # The Cursor app quits in the middle of a turn. One chat works, one is done; both were quiet for a while.
    begin(CURSOR, "cursor-app-2", chat("t-cquiet", "cursor", "Look at the colours") + [event("stop", "t-cquiet", "cursor", status="completed"), "wait"])
    until("the quiet chat", lambda: (state("cursor-t-cquiet") or {}).get("phase") == "idle")
    def there(sid): return sid in {c["id"] for c in a["chats"]}
    def quiet():
        for sid in ("cursor-t-capp", "cursor-t-cquiet"): put(sid, updatedAt=time.time() - 60)
    def looks(seconds, line="look"):
        global a
        end = time.time() + seconds
        while time.time() < end: a = ask(line); line = "look"
    finish("cursor-app")
    quiet()
    looks(12, "cursor closed")
    expect(there("cursor-t-capp"), "the system's list misses Cursor, but a process of it is there: nothing ends")
    finish("cursor-app-2")
    looks(3)
    begin(CURSOR, "cursor-app-3", ["wait"])
    looks(12, "cursor open")
    expect(there("cursor-t-capp"), "Cursor was started again: nothing ends")
    finish("cursor-app-3")
    looks(3, "cursor closed")
    time.sleep(6)
    looks(3)
    expect(there("cursor-t-capp"), "the Mac slept in between: it is looked for anew")
    begun = time.time()
    while time.time() - begun < 20 and there("cursor-t-capp"): a = ask()
    expect(not there("cursor-t-capp") and a["ends"].get("cursor-t-capp") == "stopped", f"Cursor is gone: the chat in the middle of its turn is over, as stopped: {a['ends'].get('cursor-t-capp')}")
    expect(there("cursor-t-cquiet") and a["ends"].get("cursor-t-cquiet") == "finished", "the one that was done stays, and ended well")
    expect({"t-vscode", "t-term"} <= set(a["shown"]), "and nobody else's ended")
    # Agent Factory: its service has nothing above it and runs each agent itself. What it says of a chat counts; without a word,
    # its place. Each case: where the service lies, its word, and who the chat is from.
    mine, script_, below = ("person", None), ("script", None), ("chat", "t-vscode")
    cases = [("app", None, mine), ("path", None, mine), ("built", None, script_), ("app", "person", mine), ("built", "person", mine), ("app", "script", script_), ("path", "script", script_),
             ("built", "script", script_), ("app", "chat:t-vscode", below), ("built", "chat:t-vscode", below), ("app", "moon", mine), ("path", "chat:", mine), ("built", "moon", script_)]
    due = {}
    for place, service in FACTORY.items():
        children = []
        for i, (_, word, who) in enumerate(c for c in cases if c[0] == place):
            # $PPID: the service, whose child this line becomes the agent.
            env = f"AI_NOTCH_STARTED_BY=$PPID:{word}" if word else ""
            claude, cursor, codex = f"t-f{place}{i}", f"cursor-t-f{place}{i}", f"codex-t-f{place}{i}"
            # A run out of the agent's own shell, which inherits the word.
            inner = agent(AGENT, claude + "-run", chat(claude + "-run", "cursor"), "-p", "CLAUDE_CODE_SESSION_ID=" + claude)
            children += [[agent(CLAUDE, claude, chat(claude) + [inner, "wait"], "-p --input-format stream-json", env + " CLAUDE_CODE_ENTRYPOINT=sdk-cli", direct=True)],
                         # Cursor tells of no start in this mode.
                         [agent(AGENT, cursor, [event("beforeSubmitPrompt", claude, "cursor", prompt="Check the list")], "acp", env, direct=True)],
                         [agent(CODEX, codex, chat(claude, "codex", **thread(codex, "agent-factory", word and "agent-factory:" + word)), "app-server", direct=True)]]
            due |= {claude: who, cursor: who, codex: who, f"cursor-{claude}-run": ("chat", claude)}
        # One service of Codex for chats of every kind, from npm.
        served = [(f"t-s{place}{i}", word, who) for i, (_, word, who) in enumerate(c for c in cases if c[0] == place)]
        lines = [line for sid, word, _ in served for line in chat(sid, "codex", **thread(sid, "agent-factory", word and "agent-factory:" + word))]
        children.append([agent(NODE, f"served-node-{place}", [agent(CODEX, f"served-{place}", lines, "app-server", direct=True)], direct=True)])
        due |= {"codex-" + sid: who for sid, _, who in served}
        for n in range(0, len(children), 16): begin(service, f"factoryd-{place}-{n}", children[n], more=children[n + 1:n + 16])
    # Claude Code from npm has another name; what it runs is no less its own.
    inner = agent(AGENT, "t-npm-run", chat("t-npm-run", "cursor"), "-p", "CLAUDE_CODE_SESSION_ID=t-npm")
    begin(FACTORY["app"], "factoryd-npm", [agent(NPM, "t-npm", chat("t-npm") + [inner, "wait"], "-p --input-format stream-json", "AI_NOTCH_STARTED_BY=$PPID:person CLAUDE_CODE_ENTRYPOINT=sdk-cli", direct=True)])
    # The service that a word names is gone, and the shell that the user types in has its number.
    typed = script("typed", ["export AI_NOTCH_STARTED_BY=$$:script", agent(CLAUDE, "t-stale", chat("t-stale"), "--typed", "CLAUDE_CODE_ENTRYPOINT=cli"), "wait"])
    begin(TERMINAL, "terminal-stale", [f"exec /bin/sh -s < {quote(typed)}"])
    due |= {"t-npm": mine, "cursor-t-npm-run": ("chat", "t-npm"), "t-stale": mine}
    expect(until("Agent Factory's chats", lambda: all((state(i) or {}).get("turnStartedAt") for i in due), 40), f"each of its {len(due)} chats has its file")
    time.sleep(0.5)
    def land(when):
        a = ask(); a = ask()
        folded = {c["id"]: c["folded"] for c in a["chats"]}
        for sid, who in due.items():
            isMine = who[0] == "person"
            expect(logged(sid) == who, f"{when}, {sid} in the day's log: {logged(sid)} for {who}")
            expect((sid in a["houses"]) == isMine, f"{when}, {sid}: {'a house' if isMine else 'no house'}")
            if when == "open": expect(by(sid) == who and folded.get(sid) == (not isMine), f"{sid}: {by(sid)} for {who}, folded: {folded.get(sid)}")
    land("open")
    # The user goes on with a run in the app, and a flow goes on with a chat of the user: both are the user's.
    for sid, place, word in (("t-fapp2", "app", "person"), ("t-fapp1", "app", "script")):
        finish(sid)
        begin(FACTORY[place], "again-" + sid, [agent(CLAUDE, sid + "-again", chat(sid, prompt="Go on"), "-p", f"AI_NOTCH_STARTED_BY=$PPID:{word} CLAUDE_CODE_ENTRYPOINT=sdk-cli", direct=True)])
        expect(until("its new process", lambda: (state(sid) or {}).get("pid") == pid(sid + "-again")), f"{sid} goes on")
    due["t-fapp2"] = mine
    # Codex keeps a thread's word for good: Agent Factory goes on with a run of its own, then the user does in VS Code.
    kept = chat("t-fapp2", "codex", prompt="Go on", **thread("codex-t-fapp2", "agent-factory", "agent-factory:script"))
    before = "codex-t-fapp2"
    for service, name, who in ((FACTORY["app"], "thread-factory", script_), (CODE, "thread-code", mine)):
        finish(before); before = name
        begin(service, "service-" + name, [agent(CODEX, name, kept, "app-server", direct=True)])
        expect(until("its new process", lambda: (state("codex-t-fapp2") or {}).get("pid") == pid(name)) and by("codex-t-fapp2") == who, f"a Codex thread goes on, {name}: {by('codex-t-fapp2')}")
    due["codex-t-fapp2"] = mine
    # A service of Codex runs on. A flow's thread of it is closed, you go on with that in VS Code and close it too; then the
    # service, older than all of this, has it once more.
    def long(prompt): return chat("t-long", "codex", prompt=prompt, **thread("long", "agent-factory", "agent-factory:script"))
    closed = [event(e, "t-long", "codex") for e in ("Stop", "SessionEnd")]
    begin(FACTORY["app"], "factoryd-long", [agent(CODEX, "long-service", [*long("Check the list"), *closed, f"while [ ! -e {quote(os.path.join(top, 'again'))} ]; do sleep 0.1; done", *long("And the rest")], "app-server", direct=True)])
    expect(until("the flow's thread", lambda: logged("codex-t-long") == script_ and not state("codex-t-long")), "a flow's thread, closed")
    begin(CODE, "code-long", [agent(CODEX, "long-taken", [*long("Go on with it"), *closed], "app-server", direct=True)])
    expect(until("your turn", lambda: logged("codex-t-long") == mine and not state("codex-t-long")), f"you went on with it: {logged('codex-t-long')}")
    open(os.path.join(top, "again"), "w").close()
    until("the service's turn", lambda: (state("codex-t-long") or {}).get("turnStartedAt"))
    time.sleep(0.5)
    a = ask(); a = ask()
    expect((state("codex-t-long") or {}).get("pid") == pid("long-service") and by("codex-t-long")[0] != "script" and logged("codex-t-long") == mine and "codex-t-long" in a["listed"] and "codex-t-long" in a["houses"],
           f"it stays yours: {by('codex-t-long')}, in the log {logged('codex-t-long')}")
    # A run that goes on in one process after another belongs to the chat that the last one names, or to none.
    for i, (word, who) in enumerate((("chat:t-vscode", below), ("script", script_), ("chat:t-term", ("chat", "t-term")))):
        finish(f"moved-{i - 1}")
        begin(FACTORY["app"], f"moving-{i}", [agent(CLAUDE, f"moved-{i}", chat("t-moved", prompt="Go on"), "-p", f"AI_NOTCH_STARTED_BY=$PPID:{word} CLAUDE_CODE_ENTRYPOINT=sdk-cli", direct=True)])
        until("its turn", lambda: (state("t-moved") or {}).get("pid") == pid(f"moved-{i}") and logged("t-moved") == who, 5)
        a = ask(); a = ask()
        under = [chat_ for chat_, runs in a["rows"].items() if "t-moved" in runs]
        expect(by("t-moved") == who and logged("t-moved") == who and under == ([who[1]] if who[1] else []), f"goes on as {word}: {by('t-moved')}, in the log {logged('t-moved')}, under {under}")
    due["t-moved"] = ("chat", "t-term")
    land("open")
    closing = [event(e, sid) for sid in due if "-" not in sid[2:] and not sid.startswith("c") for e in ("Stop", "SessionEnd")]
    closing += [event(e, sid[6:], "codex") for sid in due if sid.startswith("codex-") for e in ("Stop", "SessionEnd")]
    closing += [event("stop", sid[7:], "cursor", status="completed") + "; " + event("sessionEnd", sid[7:], "cursor") for sid in due if sid.startswith("cursor-")]
    subprocess.run(["/bin/sh", script("closing-4", closing)], env=base)
    expect(not [sid for sid in due if state(sid)], "all closed")
    land("closed")

    with open(os.path.join(top, "exits")) as f: expect(set(f.read().split()) == {"0"}, "every hook ended with 0")
    quiet = [n for n in os.listdir(top) if n.startswith("said-") and n not in ("said-t-print",)]
    for n in quiet:
        with open(os.path.join(top, n)) as f: expect(f.read().replace('{"continue":true}', "").strip() == "", f"{n}: no hook said anything")
finally:
    if store:
        store.stdin.close()
        try: store.wait(10)
        except subprocess.TimeoutExpired: store.kill()
    for name in reversed(started): finish(name)
    shutil.rmtree(top, ignore_errors=True)
    shutil.rmtree(beside, ignore_errors=True)
print(f"own chats: {checks - fails}/{checks} passed")
sys.exit(1 if fails else 0)
