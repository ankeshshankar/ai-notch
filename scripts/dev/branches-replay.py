#!/usr/bin/env python3
"""Plays recorded chats again as if they were at work now, for measuring the Branches view.

  branches-replay.py <empty folder> <chat log>.jsonl@<UTC time, 2026-12-14T09:20> [more ...]

Copies each chat and its agents up to that time into the folder with the times moved to now, prints the chats' ids, and
then adds every later line when its time comes, with the chat's state file written once a second as the hooks do. Point
the app at it with CLAUDE_NOTCH_SESSIONS=<folder>/sessions. Reads the recorded chats, writes only in the folder. It ends
by itself after 10 minutes; the folder then holds chat text, so delete it."""
import datetime, glob, json, os, re, shutil, sys, time

out, chats = sys.argv[1], sys.argv[2:]
assert chats and not (os.path.exists(out) and os.listdir(out)), "the folder has to be empty"
STAMP = re.compile(r'"timestamp":"([^"]+)"')
at = lambda s: datetime.datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()
iso = lambda t: datetime.datetime.fromtimestamp(t, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"
begin = time.time() + 1
waiting, states = [], []
os.makedirs(out + "/sessions")

for i, chat in enumerate(chats):
    log, when = chat.rsplit("@", 1)
    zero = at(when + ":00+00:00")
    move = begin - zero
    sid = "t-replay-%d" % (i + 1)
    logs = out + "/logs"
    os.makedirs(logs + "/" + sid + "/subagents")
    agents = []
    for path in [log] + sorted(glob.glob(log[:-6] + "/subagents/agent-*.jsonl")):
        isChat = path == log
        to = logs + "/" + sid + (".jsonl" if isChat else "/subagents/" + os.path.basename(path))
        first = last = None
        early, late = [], []
        t = None
        for line in open(path, errors="ignore"):
            found = STAMP.findall(line)
            if found: t = at(found[-1])
            if t is None: continue
            # A chat's older turns are left out: six hours are more than the view goes back.
            if t < zero - 6 * 3600: continue
            first, last = first or t, t
            line = STAMP.sub(lambda m: '"timestamp":"%s"' % iso(at(m[1]) + move), line)
            if t <= zero: early.append(line); shown = t
            elif t < zero + 660: late.append((t + move, to, line))
        if first is None or (not isChat and not early and not late): continue
        meta = path[:-6] + ".meta.json"
        note = json.load(open(meta)) if os.path.exists(meta) else {}
        if not isChat:
            agents.append(dict(id=os.path.basename(path)[6:-6], type=note.get("agentType", "agent"), description=note.get("description"), toolUseId=note.get("toolUseId"), startedAt=first + move, ends=last + move, toolCount=0, mcp={}, meta=(to[:-6] + ".meta.json", note)))
            if note and early: json.dump(dict(note, finished=last <= zero), open(to[:-6] + ".meta.json", "w"))
        if early:
            open(to, "w").writelines(early)
            os.utime(to, (first + move, first + move)); os.utime(to, (shown + move, shown + move))
        waiting += late
    states.append(dict(sid=sid, log=logs + "/" + sid + ".jsonl", agents=agents))

waiting.sort(key=lambda w: w[0])


def write(s, now):
    agents = []
    for a in s["agents"]:
        if a["startedAt"] > now: continue
        b = {k: v for k, v in a.items() if k not in ("ends", "meta") and v is not None}
        if a["ends"] <= now:
            b["endedAt"] = a["ends"]
            if a["meta"][1] and not a.get("told"): a["told"] = True; json.dump(dict(a["meta"][1], finished=True), open(a["meta"][0], "w"))
        elif a["meta"][1] and not os.path.exists(a["meta"][0]): json.dump(dict(a["meta"][1], finished=False), open(a["meta"][0], "w"))
        agents.append(b)
    s["count"] = s.get("count", 0) + 1
    state = dict(id=s["sid"], cwd="/tmp", phase="working", startedAt=begin - 6 * 3600, turnStartedAt=begin - 3600, updatedAt=now, toolCount=s["count"], backgroundTasks=0, mcp={}, transcriptPath=s["log"], agents=agents, pid=os.getpid())
    path = "%s/sessions/%s.json" % (out, s["sid"])
    json.dump(state, open(path + ".tmp", "w")); os.replace(path + ".tmp", path)


time.sleep(max(0, begin - time.time()))
for s in states: write(s, time.time())
print(",".join(s["sid"] for s in states), flush=True)
written = 0
for k in range(6000):
    now = time.time()
    while waiting and waiting[0][0] <= now:
        _, to, line = waiting.pop(0); written += 1
        with open(to, "a") as f: f.write(line)
    if k % 10 == 0:
        for s in states: write(s, now)
    if k % 600 == 599: print("%d lines in %d min, %d agents at work" % (written, (k + 1) // 600, sum(1 for s in states for a in s["agents"] if a["startedAt"] <= now < a["ends"])), flush=True)
    time.sleep(0.1)
