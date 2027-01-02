#!/usr/bin/env python3
"""Cursor's usage events by API key, against cursor-stub.py: a made-up key, a made-up home folder whose Cursor sign-in is
sealed, and a ledger of its own. Nothing leaves this Mac and no real file is written.

    python3 test-cursor-usage.py [path of AINotch] [copy of a ledger]      (default: .build/debug/AINotch)

With a copy of a real ledger: the stub then tells what that ledger holds, as requests, and made-up ones in the month after.
"""
import datetime
import json
import os
import random
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
import types
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
APP = str(Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / ".build/debug/AINotch")
KEY, port = "made-up-key-of-the-test", 18772
folder = Path(tempfile.mkdtemp(prefix="cursor-usage-"))
state, log, events, home, ledger = folder / "state.json", folder / "requests.log", folder / "events.json", folder / "home", folder / "ledger.json"
failed = 0
dice = random.Random(7)
# The launches since the last check, for one that fails.
launches = []


class Held(dict):
    """What the ledger holds of Cursor. A field that is not there is empty, so that a check of it fails and the rest still runs."""
    def __missing__(self, key):
        return Held()


def check(name, ok):
    global failed
    print(("ok    " if ok else "FAIL  ") + name, flush=True)
    if not ok:
        print("\n".join("      " + line for line in launches), flush=True)
        failed += 1
    launches.clear()


def at(month, day, hour=12, minute=0, second=0):
    return int(datetime.datetime(2026, month, day, hour, minute, second).timestamp() * 1000)


def row(stamp, model="composer-2", tokens=(1000, 200, 30000, 400), cents=12.5, kind="USAGE_EVENT_KIND_INCLUDED_IN_PRO", name=None):
    return {"timestamp": str(stamp), "model": model, "kind": kind, "conversationId": name or f"talk-{dice.randrange(10**9)}", "chargedCents": cents,
            "tokenUsage": dict(zip(("inputTokens", "outputTokens", "cacheReadTokens", "cacheWriteTokens"), tokens), totalCents=cents)}


def some(month, day, count):
    return [row(at(month, day, 9) + dice.randrange(8 * 3_600_000), dice.choice(["composer-2", "gpt-5.5", "claude-opus-5.6"]), [dice.randrange(1, 90000) for _ in range(4)], dice.randrange(1, 9000) / 100,
                dice.choice(["USAGE_EVENT_KIND_INCLUDED_IN_PRO", "USAGE_EVENT_KIND_USAGE_BASED", "USAGE_EVENT_KIND_ERRORED_NOT_CHARGED"])) for _ in range(count)]


def sums(rows):
    """By day and model, each request once at its largest."""
    best, out = {}, {}
    for r in rows:
        cost = 0 if r["kind"].endswith("NOT_CHARGED") else r["chargedCents"] / 100
        key = (r["conversationId"], r["model"], r["timestamp"])
        best[key] = max(best.get(key, (-1, 0)), (cost, r["tokenUsage"]["outputTokens"], r["tokenUsage"]["inputTokens"]))
    for (_, model, stamp), (cost, output, inp) in best.items():
        day = datetime.datetime.fromtimestamp(int(stamp) / 1000).strftime("%Y-%m-%d")
        old = out.setdefault(day, {}).setdefault(model, [0, 0, 0.0])
        out[day][model] = [old[0] + inp, old[1] + output, old[2] + cost]
    return out


def same(held, wanted, days):
    for day in days:
        a, b = held.get(day, {}), wanted.get(day, {})
        if set(a) != set(b):
            return False
        for m in b:
            if (a[m]["input"], a[m]["output"]) != (b[m][0], b[m][1]) or abs(a[m]["cost"] - b[m][2]) > 1e-6:
                return False
    return True


def run(rows, *args, key=KEY, file=ledger, zone=None, api=port, until=None, script=None, **s):
    """One launch of the app, with what `readCursorOnce` takes besides the ledger. `until`: when that is so, the app is killed;
    any other end than a good one fails, also when something else on this Mac stopped it.
    `script`: how the first listings are answered (see cursor-stub.py). A minute is a second here, where nothing else is said."""
    if script:
        s["script"] = [script, str(dice.random())]
    if "--minute" not in args:
        args += ("--minute", 1)
    state.write_text(json.dumps({"key": KEY, "events": str(events), **s}))
    events.write_text(json.dumps(rows))
    log.write_text("")
    env = {**os.environ, "CLAUDE_NOTCH_CURSOR_API": f"http://127.0.0.1:{api}", "CFFIXED_USER_HOME": str(home)}
    env.pop("CLAUDE_NOTCH_CURSOR_KEY", None)
    if key:
        env["CLAUDE_NOTCH_CURSOR_KEY"] = key
    if zone:
        env["TZ"] = zone
    command = [APP, "--cursor-usage-run", str(file), *map(str, args)]
    if until:
        app = subprocess.Popen(command, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        while app.poll() is None and not until():
            time.sleep(0.002)
        code = app.poll() or 0
        app.kill()
        out = types.SimpleNamespace(**dict(zip(("stdout", "stderr"), app.communicate())))
    else:
        out = subprocess.run(command, env=env, capture_output=True, text=True, timeout=300)
        code = out.returncode
    asked = [json.loads(line) for line in log.read_text().splitlines()]
    if KEY in out.stdout + out.stderr or KEY in file.read_text() or any(a["cookie"] for a in asked):
        check("no key is printed or written, and no cookie is sent", False)
    # Without a body: the app was killed while it asked.
    pages = [json.loads(a["body"]) for a in asked if a["path"].endswith("GetFilteredUsageEvents") and a["body"]]
    held = json.loads(file.read_text(), object_hook=Held).get("cursor") or Held()
    launches.append(f"{' / '.join(out.stdout.split(chr(10))[:3])[:200]} | pages {[p['page'] for p in pages][:12]} | " + str({k: held.get(k) for k in ("events", "newestAt", "floor", "run", "failures", "partial")}))
    if code:
        check(f"the app ends well, and not with {code}" + (" (something stopped it)" if code < 0 else ""), False)
    return out.stdout, pages, held


def copies(file=ledger):
    return list(file.parent.glob(file.name + ".bak-cursor-key-*"))


def stub_is_up():
    for _ in range(50):
        try:
            urllib.request.urlopen(f"http://127.0.0.1:{port}/", timeout=1)
        except urllib.error.HTTPError:
            return
        except OSError:
            time.sleep(0.1)


store = home / "Library/Application Support/Cursor/User/globalStorage"
store.mkdir(parents=True)
with sqlite3.connect(store / "state.vscdb") as db:
    db.execute("CREATE TABLE ItemTable (key TEXT, value BLOB)")
    db.execute("INSERT INTO ItemTable VALUES ('cursorAuth/accessToken', 'cursor-safe-storage:made-up')")
db.close()
state.write_text(json.dumps({"key": KEY}))
server = subprocess.Popen([sys.executable, str(ROOT / "scripts/dev/cursor-stub.py"), str(state), str(port), str(log)])
SEALED = "Cursor no longer lets other apps read its sign-in"
try:
    stub_is_up()
    november = [r for day, n in ((3, 20), (20, 35), (25, 30), (26, 60), (28, 45), (29, 70)) for r in some(11, day, n)]
    november += [row(at(11, 30, 9), cents=50), row(at(11, 30, 12, 50), cents=70, name="late"), row(at(11, 30, 13, 44), cents=90, name="last")]
    # One request seen twice while it streamed.
    twice = dict(november[100], tokenUsage={**november[100]["tokenUsage"], "outputTokens": 0}, chargedCents=0)
    november.append(twice)
    december = some(12, 1, 40) + some(12, 7, 90) + some(12, 11, 25)
    wanted = sums(november + december)

    ledger.write_text("{}")
    text, asked, held = run(november, key=None)
    check("no key: the reason is the sign-in, and nothing is asked", SEALED in text and not asked)
    ledger.write_text("{}")
    text, asked, held = run(november)
    check("an empty ledger has no floor: the whole history is read", "status: ok" in text and held["complete"] and same(held["byDay"], wanted, sums(november)) and asked[0]["startDate"] == "1672531200000" and "floor" not in held)
    check("each request once", held["events"] == len(november) - 1)

    # The ledger as it was when the sign-in was sealed: read to 30 November, and nobody has used a key.
    before = json.loads(ledger.read_text())
    before["cursor"].pop("byKey", None)
    before["cursor"]["run"] = {"page": 1, "cutoff": before["cursor"]["newestAt"] - 3600}
    before["cursor"]["failures"] = 3
    for file in copies():
        file.unlink()
    newest, hour = at(11, 30, 13, 44), 3_600_000

    def again(held=None):
        ledger.write_text(json.dumps({**before, "cursor": held or before["cursor"]}))
        for file in copies():
            file.unlink()

    def untouched(held):
        return held == before["cursor"] and not copies()

    def added(held, rows, base=before["cursor"]):
        """What was there is as it was, to the last digit on a day without a new request, and these are in it, and nothing else."""
        new, old = sums(rows), base["byDay"]
        whole = {d: {m: [t["input"], t["output"], t["cost"]] for m, t in old.get(d, {}).items()} for d in new}
        for d in new:
            for m, t in new[d].items():
                whole[d][m] = [a + b for a, b in zip(whole[d].get(m, [0, 0, 0.0]), t)]
        return all(held["byDay"].get(d) == old[d] for d in old if d not in new) and same(held["byDay"], whole, whole) and set(held["byDay"]) == set(old) | set(new) \
            and held["events"] == base["events"] + len({(r["conversationId"], r["model"], r["timestamp"]) for r in rows})

    def done(text, held, rows, base=before["cursor"], marked=False):
        """Read to its end. `marked`: and it says that something may be missing."""
        return ("status: partial" if marked else "status: ok") in text and added(held, rows, base) and "run" not in held and held["partial"] is marked

    def pages(asked):
        return [a["page"] for a in asked]

    def named(talk, *rows):
        return [dict(r, conversationId=f"{talk}-{k}") for k, r in enumerate(rows)]

    def edge(start, talk="edge"):
        """Just before a time, at it, and just after it."""
        return named(talk, row(start - 1), row(start), row(start + 1, cents=33))

    print("Only what came after the newest request")
    again()
    text, asked, held = run(november + december)
    check("December is added, the days before are as they were, to the last digit", done(text, held, december) and held.get("byKey") is True and held.get("floor") == newest / 1000)
    check("it is asked from that request on, to its last page and no further", pages(asked) == [1, 2, 3, 4] and {a["startDate"] for a in asked} == {str(newest)} and len({a["endDate"] for a in asked}) == 1)
    check("only dates and pages are asked", all(set(a) == {"teamId", "startDate", "endDate", "page", "pageSize"} for a in asked))
    check("the file as it was is kept beside it", len(copies()) == 1 and json.loads(copies()[0].read_text()) == before)
    text, asked, held = run(november + december)
    check("the next launch: an hour back, and nothing is copied or counted twice", done(text, held, december) and "changed" not in text and asked[0]["startDate"] == str(int(max(r["timestamp"] for r in december)) - hour) and len(asked) == 1 and len(copies()) == 1)
    text, asked, held = run(november + december, zone="America/New_York")
    check("nor in another time zone", added(held, december))
    other = some(11, 27, 60) + some(12, 5, 80) + some(12, 20, 30)
    theirs = other + edge(newest)
    late = [r for r in theirs if int(r["timestamp"]) > newest]
    again()
    text, asked, held = run(theirs)
    check("another account: only its requests strictly after that one", done(text, held, late) and len(late) == 111 and held.get("floor") == newest / 1000)
    text, asked, held = run(theirs)
    check("  and after a restart", done(text, held, late))
    again()
    run(november + december)
    held = run(other)[2]
    check("another account after a restart, and the key not changed here: nothing from before the floor", held["byDay"].items() >= before["cursor"]["byDay"].items())
    again()
    soon = named("soon", row(newest + 60_000), row(newest + 600_000, cents=10))
    run(november + soon)
    soon[1]["chargedCents"] = 80
    text, asked, held = run(november + soon)
    check("the hour read again never goes below the floor, and takes the larger reading of a request", done(text, held, soon) and asked[0]["startDate"] == str(newest))
    again()
    text, asked, held = run([])
    check("a key without any use: nothing is added", done(text, held, []) and len(asked) == 1)
    text, asked, held = run(november + december)
    check("  and when there is some, all of it", done(text, held, december))

    print("A long reading that breaks off")

    def arrive(count):
        """Requests made while the app reads or is not running: they are newer than the range it was in."""
        now = int(time.time() * 1000)
        return [dict(r, timestamp=str(now - k)) for k, r in enumerate(some(12, 31, count))]

    everything = len(december)
    for how in ("error", "limit", "drop", "changed", "short", "again", "empty"):
        for page in (1, 2, 4):
            if (how, page) == ("again", 1):
                continue
            again()
            text, asked, first = run(november + december, script=["ok"] * (page - 1) + [how])
            # An empty object on the first page is an answer: there is nothing.
            stopped = not first["partial"] and (text.startswith("status: ok") and added(first, []) if (how, page) == ("empty", 1) else
                                                "unavailable" in text and first["events"] <= before["cursor"]["events"] + everything and (page == 1 or first["run"]["page"] == page))
            fresh = arrive(30)
            text, asked, held = run(november + december + fresh, "--polls", 2)
            check(f"{how} on page {page}: it goes on there later, and ends complete", stopped and done(text, held, december + fresh) and (page == 1 or asked[0]["page"] == page) and len(copies()) == 1)
    again()
    text, asked, first = run(november + december, script=["ok", "hang"])
    text2, asked, held = run(november + december)
    check("no answer on page 2: the same", "took too long" in text and first["run"]["page"] == 2 and done(text2, held, december))
    again()
    text, asked, first = run(november + december, listing="ignores")
    check("always the first page, whichever is asked: not taken for the end", "the same page again" in text and first["run"]["page"] == 2 and not first["partial"])
    text, asked, held = run(november + december)
    check("  and complete when that is over", done(text, held, december))
    again()
    text, asked, first = run(november + december, "--polls", 9, "--minute", 0.02, script=["ok", "ok"] + ["error"] * 7)
    text, asked, held = run(november + december)
    check("a page that fails many times: the range begins again at its first page, and nothing is given up", done(text, held, december))
    again()
    text, asked, held = run(november + december, "--polls", 40, "--minute", 0.1, short_at=2)
    check("a request that never comes: the pages after it are read all the same, and it stays marked", "status: partial" in text and held["partial"] and "run" not in held and held["events"] == before["cursor"]["events"] + everything - 1)

    # More than the forty pages that are read at a time.
    many = [r for day in range(2, 28) for r in some(12, day, 100)]
    again()
    text, asked, first = run(november + many, "--minute", 2, until=lambda: "byKey" in ledger.read_text())
    check("the app is killed after the first forty pages: they are written, with where to go on", first["events"] > before["cursor"]["events"] + 1900 and first["run"]["page"] == 41 and first["floor"] == newest / 1000 and first["newestAt"] > at(12, 27, 0) / 1000)
    fresh = arrive(60)
    text, asked, second = run(november + many + fresh, wait=0.01, until=lambda: log.read_text().count("GetFilteredUsageEvents") > 5)
    check("  and again in the rest of them: that is read once more", second == first and asked[0]["page"] == 41)
    text, asked, held = run(november + many + fresh, "--polls", 2)
    check("  the third start ends complete", done(text, held, many + fresh) and len(copies()) == 1)
    again()
    text, asked, first = run(november + many, wait=0.005, until=lambda: log.read_text().count("GetFilteredUsageEvents") > 12)
    check("killed before anything was written: the ledger is as it was", untouched(first) and len(asked) > 12)
    text, asked, held = run(november + many)
    check("  and the next start reads all of it", done(text, held, many))
    for seed in range(12):
        dice.seed(seed)
        again()
        rows, breaks, marked = [r for day in (3, 9, 17) for r in some(12, day, dice.randrange(20, 160))], 0, False
        for _ in range(dice.randrange(3, 10)):
            script = [dice.choice(["ok", "ok", "ok", "error", "drop", "empty", "short", "again", "changed"]) for _ in range(20)]
            enough = dice.randrange(1, 12)
            kill = (lambda: log.read_text().count("GetFilteredUsageEvents") >= enough) if dice.random() < 0.3 else None
            text, asked, held = run(november + rows, "--polls", dice.randrange(1, 5), "--minute", 0.02, script=script, until=kill)
            breaks += "status: ok" not in text
            if dice.random() < 0.3:
                # Only a range begun by key: before that, the ledger has one of the sign-in's.
                marked = marked or held.get("byKey") is True and "run" in held
                run(november + rows, "--key-changed", "--polls", 0)
            if dice.random() < 0.6:
                rows += arrive(dice.randrange(1, 90))
        text, asked, held = run(november + rows, "--polls", 3)
        check(f"by chance ({seed}): {breaks} launches broke off, {len(rows)} requests, all there and once", done(text, held, rows, marked=marked))

    print("The key is changed")
    again()
    run(november + december)
    full = json.loads(ledger.read_text())["cursor"]
    text, asked, held = run(november + december, "--key-changed", "--polls", 0)
    check("changed while the app runs: the new floor is written at once, before anything is asked", not asked and held["floor"] == full["newestAt"] and held["byDay"] == full["byDay"])
    strange = some(12, 9, 60) + named("strange", *edge(round(full["newestAt"] * 1000)))
    text, asked, held = run(strange)
    check("another account: only its requests after the newest one held then", done(text, held, strange[-1:], full) and len(copies()) == 1)
    again()
    run(november + december)
    run([], "--key-changed", "--polls", 0)
    fresh = arrive(70)
    text, asked, held = run(november + december + fresh)
    check("a new key of the same account: nothing twice, and it goes on", done(text, held, december + fresh))
    again()
    first = run(november + december, script=["ok", "ok", "drop"])[2]
    text, asked, held = run(november + december, "--key-changed")
    check("a new key of the same account in the middle of a long reading: the rest of it is not lost", first["run"]["page"] == 3 and done(text, held, december, marked=True) and asked[0]["page"] == 1)
    again()
    first = run(november + december, script=["ok", "ok", "drop"])[2]
    text, asked, held = run(theirs, "--key-changed")
    check("another account's then: nothing twice, nothing from before the floor, and it says that the first one's rest may be missing", done(text, held, late, first, marked=True))
    text, asked, held = run(november + december, "--key-changed")
    check("  and still says so with the first key again", "status: partial" in text and held["partial"] and held["events"] < before["cursor"]["events"] + len(december) + len(late))

    # While a scan holds the scanner's queue: the number of the key is raised at once, the ledger hears of it afterwards.
    # The other account has more requests, so that its page 3 looks like the next one; what is on its first two is older than the
    # newest request held then, so no later poll would ask for it.
    more = some(12, 2, 120) + some(12, 9, 100)
    for when in ("before", "after"):
        again()
        first = run(november + december, script=["ok", "ok", "drop"])[2]
        text, asked, held = run(more, "--key-changes-at-poll", when, "--polls", 2)
        check(f"changed just {when} a poll took what the ledger holds: the new key does not go on at the old page, and its first pages are read", first["run"]["page"] == 3 and pages(asked) == [1, 2, 3, 4, 5] and done(text, held, more, first, marked=True))

    # In the middle of a poll: the file holds the other key by then.
    holder, strangers = folder / "key", folder / "theirs.json"
    strangers.write_text(json.dumps(other))
    for what, start in (("before anything was read by key", None), ("later on", full)):
        again(start)
        holder.write_text(KEY)
        asking = threading.Timer(1.2, lambda: holder.write_text("the-other-key"))
        asking.start()
        fresh = arrive(90) if start else []
        text, asked, held = run(november + december + fresh, "--key-changes-in", 1.6, key=str(holder), others={"the-other-key": str(strangers)}, wait=1)
        exchanged = [line for line in log.read_text().splitlines() if "exchange_user_api_key" in line]
        check(f"changed in the middle of a poll, {what}: no page of it is read with the new key, and none counts",
              len(asked) == 2 and len(exchanged) == 1 and added(held, december if start else []) and held["events"] == (start or before["cursor"])["events"])
        text, asked, held = run(november + december, key=str(holder), others={"the-other-key": str(strangers)})
        since = (start or before["cursor"])["newestAt"] * 1000
        check("  the next poll reads with it, from its own floor", done(text, held, [r for r in other if int(r["timestamp"]) > since], start or before["cursor"]) and asked[0]["page"] == 1)

    print("Cursor says no, or can't be reached")
    for how, words in (("closed", "does not give its usage for this API key"), ("redirect", "does not give its usage for this API key"), ("limit", "slow down"), ("error", "HTTP 500"), ("changed", "sent an answer this app")):
        again()
        text, asked, held = run(november + december, listing=how)
        check(f"the listing is {how}: nothing is added, and it says why", words in text and untouched(held) and not any("stolen" in line for line in log.read_text().splitlines()))
    again()
    text, asked, held = run(november + december, key="another-made-up-key")
    check("a key Cursor does not know: the same", "did not accept the API key" in text and untouched(held) and not asked)
    again()
    text, asked, held = run(november + december, "--polls", 8, "--minute", 0.2, api=9)
    check("no connection, however often: the same", "t reach Cursor" in text and untouched(held))
    text, asked, held = run(november + december)
    check("  and then there is one: December is added", done(text, held, december))
    again()
    text, asked, held = run(november + december, forget=1)
    check("a token that ran out is renewed", done(text, held, december))
    again()
    text, asked, held = run(november + december, "--polls", 30, "--minute", 0.25, listing="error")
    times = [json.loads(line)["at"] for line in log.read_text().splitlines() if "GetFilteredUsageEvents" in line]
    gaps = [b - a for a, b in zip(times, times[1:])]
    # 1, 2, 4, 8, then always 16 minutes, each five seconds early. A busy Mac makes a wait longer, never shorter.
    rule = [(2 ** min(i, 4) - 1 / 12) * 0.25 for i in range(len(gaps))]
    check(f"errors: it waits longer each time, up to 16 minutes ({', '.join(f'{g:.1f}' for g in gaps)} s, for a minute of 0.25 s)", untouched(held) and len(gaps) >= 3 and all(g > r - 0.05 for g, r in zip(gaps, rule)))

    print("A page that is not whole")
    for what, how in (("an empty object on page 2", {"empty_at": 2}), ("a request missing on page 2", {"short_at": 2}), ("a request missing on page 1", {"short_at": 1})):
        again()
        text, asked, first = run(november + december, after=newest - 2 * hour, **how)
        check(f"{what}: not the end, and it says so", "left requests out" in text and first["events"] < before["cursor"]["events"] + everything and first.get("run", {}).get("page") == list(how.values())[0] and not first["partial"])
        text, asked, held = run(november + december)
        check("  the next good poll completes it", done(text, held, december))
    for count in (49, 99):
        for past in ("count", "empty"):
            again()
            rows = some(12, 3, count)
            text, asked, held = run(november + rows, past=past)
            check(f"{count + 1} requests, full pages only: the next one is asked as well, and with nothing on it ({past}) that is the end", done(text, held, rows) and pages(asked) == list(range(1, (count + 1) // 50 + 2)))
    for what, how in (("7 too low", {"less": 7}), ("never above 100", {"most": 100})):
        again()
        text, asked, held = run(november + december, **how)
        check(f"Cursor's count is {what}, for {len(december) + 1} requests: all of them are read", done(text, held, december) and pages(asked) == [1, 2, 3, 4])
        again()
        first = run(november + december, script=["ok", "ok", "drop"], **how)[2]
        text, asked, held = run(november + december, **how)
        check("  also when it breaks off after that count", first["run"]["page"] == 3 and done(text, held, december) and pages(asked)[0] == 3)

    if len(sys.argv) > 2:
        file = folder / "real.json"
        shutil.copyfile(sys.argv[2], file)
        whole = json.loads(file.read_text())
        real = whole["cursor"]
        rows = []
        for name, r in real["recent"].items():
            talk, model, stamp = name.split("\0")
            rows.append(row(stamp, model, [r["tally"][k] for k in ("input", "output", "cacheRead", "cacheWrite")], r["tally"]["cost"] * 100, name=talk))
        for day, models in real["byDay"].items():
            start = int(datetime.datetime.strptime(day, "%Y-%m-%d").timestamp() * 1000) + 3_600_000
            for model, t in models.items():
                left = {k: t[k] - sum(r["tally"][k] for r in real["recent"].values() if (r["day"], r["model"]) == (day, model)) for k in ("input", "output", "cacheRead", "cacheWrite", "cost")}
                if any(left[k] for k in ("input", "output", "cacheRead", "cacheWrite")):
                    rows.append(row(start, model, [left[k] for k in ("input", "output", "cacheRead", "cacheWrite")], max(left["cost"], 0) * 100))
        text, asked, held = run(rows + many, file=file, script=["ok"] * 7 + ["drop"])
        check("a real ledger's copy: the long reading breaks off", held["run"]["page"] == 8 and held["floor"] == real["newestAt"])
        text, asked, held = run(rows + many, file=file)
        now = json.loads(file.read_text())
        check("  and goes on: every request after its newest is added", "status: ok" in text and "run" not in held and same(held["byDay"], sums(many), sums(many)))
        check("  none of its days changed", all(held["byDay"][d] == real["byDay"][d] for d in real["byDay"]) and held["events"] == real["events"] + len(many))
        check("  and nothing else in the file", all(now.get(k) == whole.get(k) for k in set(now) | set(whole) if k != "cursor"))
finally:
    server.kill()
    server.wait()
    shutil.rmtree(folder)
print("all passed" if not failed else f"{failed} failed")
sys.exit(1 if failed else 0)
