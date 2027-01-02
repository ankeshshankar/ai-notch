# AI Notch guide

The full detail for AI Notch. The [README](../README.md) is the short version.

## Contents

- [Overview](#overview)
  - [Layout](#layout)
- [Install](#install)
  - [The first open](#the-first-open)
- [Set Up](#set-up)
- [How it works](#how-it-works)
  - [Chat titles](#chat-titles)
  - [Each chat's day](#each-chats-day)
  - [Permission prompts and questions](#permission-prompts-and-questions)
  - [Keyboard shortcuts](#keyboard-shortcuts)
  - [Stop, pause and notes](#stop-pause-and-notes)
  - [Background tasks](#background-tasks)
  - [Notifications](#notifications)
  - [Stuck-agent alerts](#stuck-agent-alerts)
  - [Remind me](#remind-me)
  - [Limit alerts](#limit-alerts)
  - [Tokens and cost](#tokens-and-cost)
  - [Limits, burn rate and the prompt cache](#limits-burn-rate-and-the-prompt-cache)
  - [Cursor's own agent](#cursors-own-agent)
  - [What a Claude Code row shows](#what-a-claude-code-row-shows)
  - [Other agents](#other-agents)
  - [Builds and pipelines](#builds-and-pipelines)
  - [Pull requests](#pull-requests)
  - [Dashboard](#dashboard)
  - [The closed notch](#the-closed-notch)
  - [Production health (Datadog)](#production-health-datadog)
  - [Production's numbers and deploy check](#productions-numbers-and-deploy-check)
  - [Machine guard](#machine-guard)
  - [VPN (OpenVPN)](#vpn-openvpn)
  - [Sounds](#sounds)
  - [Dictation](#dictation)
  - [Keeping the Mac awake](#keeping-the-mac-awake)
  - [Light and dark](#light-and-dark)
- [Desktop widget](#desktop-widget)
- [Uninstall](#uninstall)
- [Building from source](#building-from-source)
- [Known limits](#known-limits)
- [License](#license)

## Overview

A macOS app that shows your coding agents' sessions in the MacBook notch: Claude Code, Cursor's
agent, Codex and Gemini CLI through their hooks, and other agents (Aider, Goose, Amp, Copilot CLI,
OpenCode and more) as processes (see [Other agents](#other-agents)).

Hover the notch and it opens into a small room at the hour of the day: each agent is a character at a bench, and what
needs you stands on a board with its buttons on a counter below. You can answer Claude Code's permission prompts and
single-choice questions there. The notch is for what needs you now; everything you go and read is on the
[dashboard](#dashboard), and the things in the room open its pages.

The dashboard's **Agents** page lists every open session in VS Code, Cursor and the terminal: the
chat's title, the project, the model, whether it is working, waiting for you or idle, the tool or
MCP server it is using now, and its helpers (subagents) with their own clocks. Open a chat's window from there;
**All details…** in its "…" menu shows everything else it recorded.

- A small lantern hangs beside the notch, and a sound plays, when a session needs your answer or permission.
- The line under the notch turns green for a moment when a turn finishes; turns longer than 20 seconds also play a sound.
- The Usage page shows tokens and cost per day and model for Claude Code, Codex, Qwen Code,
  OpenCode and Cursor, and what is left of each Claude Code, Codex and Cursor account's limits.
- The Code page shows the lines Claude Code and its subagents wrote: the lines added per day, and each
  repository's lines beside what was committed to git there (see [its page](#the-dashboards-code-page)).
- Optionally, it follows your EAS builds and Bitbucket Pipelines runs: how many run, what failed,
  and a notification when one of yours ends (see [Builds and pipelines](#builds-and-pipelines)).
- With Bitbucket set up, your open pull requests and the ones waiting for your review are on one
  **Pull requests** page (see [Pull requests](#pull-requests)). A chat's details link to its pull request.
- Optionally, **Production** shows your Datadog monitors and incidents (see
  [Production health](#production-health-datadog)).
- **VPN** connects your OpenVPN profiles from the notch, with nothing else
  to install (see [VPN](#vpn-openvpn)).
- The **Machine** page shows free memory and the dev processes holding it (Metro, Jest,
  `make verify`, the emulator, the Simulator, Gradle), and closes idle ones on request (see
  [Machine guard](#machine-guard)).

### Layout

The open notch is one room:

- **The bench**: up to eight agents, each a character that always belongs to the same chat. What it holds says what it
  does (reads, writes, tests, builds, looks something up, waits for its helpers). One that waits for you puts its hand up, a failed one is
  red, a finished one rests beside a parcel until you have looked. Point at one for its name, its step and how long;
  click it to open the chat, or to bring its question to the board. "2 more" opens the dashboard's Agents page.
- **The board**: the first thing that needs you, with its command, file change, plan or question, still and sharp. A
  long text fades at the lower edge while more follows; scroll it. With several, "1 of 3" and its arrows, or a click on a waiting character,
  turn to the others. Two sheets behind the board mean the same chat asks more.
- **The counter**: the buttons. An answer counts from 0.6 seconds after an item appears, so a click meant for the last one never
  answers the next.
- **The light along the top**: what is left of the weekly limit, and of the 5-hour limit when that is the one to watch.
  Point at it for the numbers; a click opens the dashboard's Usage page.
- **The window**: the sky at this hour. Its lighthouse is production (steady, red while an alert is open, dark while snoozed); a boat is a release on its way.
  A click opens the dashboard's Production page.
- **The reel on the bench**: background tasks. A click opens the dashboard's Tasks page.
- **The notch's own character**, in the middle under the window: says in one sentence what needs you, or how long all has been quiet. A click opens the dashboard's Today page.

The notch closes when it opens a page of the dashboard, so the page is never behind it.

What counts as needing you, in this order: open production alerts (one item for all of them), an agent waiting for
your answer, a stuck agent, a reminder that is due, an agent stopped by an error, and a failed test or deploy of your own work. Failed tests
of a pull request count for 7 days (see Today). Nothing else: reviews and old issues do not.

A failed item has **Open the log** and **Hide**. When the build of one of your pull requests failed and exactly one
Claude Code chat works on its branch, in the middle of a request, it also has **Send to agent**: one click queues the
failed step and the last 40 lines of its log (secrets masked) for that chat's next step, the same way as the button in
the chat's details, and the button then says **Sent**. If the chat finishes first the text is on the clipboard and the button says
**Copied, open chat**. A stopped agent has **Open chat** and **Hide**. Hide takes it out of the count until the same work fails, or the same agent stops, again. A stopped agent
also leaves when its chat goes on or is closed, and one stopped on the branch of a failed step is
part of that item. A production alert has **Open the alert**, which opens the dashboard's Production page with that
alert first and marked (the first one, when there are several), **Open in Datadog** and **Snooze 1 h**. It cannot be hidden: it leaves when it
closes, or while Production is snoozed. The window then says "1 alert, snoozed". An alert that
opens during the snooze counts at once, and the old one counts again when the snooze ends. A button
acts on the item you see: when the list changes at that moment, the item on screen stays, and one
that is gone takes no click.

A dropped VPN, low memory, running reviews and builds each get one short line at the top; they are not in the "needs
you" count. A click on one opens where it can be read: the dashboard's Machine page, the pull request under review (the Pull
requests page when there are several), its Releases page, or the notch's own VPN page.

The **…** menu has what has no page on the dashboard: VPN (when it is on), Setup and Quit. Setup is also in the dashboard's bar;
Quit is nowhere else. VPN is the one page the notch has: it takes the board's place, and the arrow at its
top left goes back. The notch stays open while the menu shows and for three seconds after. Opened
again, it shows the board, unless the VPN page was left less than 20 seconds ago and nothing needs you.

**Keys.** ⌃⌥Space opens and closes the notch. Opened that way, ← and → turn to the next thing that needs you and Esc goes one step back (menu,
page, notch), until the pointer comes in. Hold ⌥ for every name and the keys of the buttons.

The room is drawn by the graphics chip at the display's own rate while something moves, and not at all when the notch is
closed, covered or still, or the display sleeps. Opening and closing are one spring that can be turned round half way.
**Reduce Motion** shows the same room without movement, **Reduce Transparency** makes the outline and the notices solid,
and **Increase Contrast** draws stronger lines and words. VoiceOver reads the board and its buttons first, then the characters from left to right, the window, the light and the reel,
then the top row. A Mac on which the graphics chip cannot be used gets the same board and buttons on a plain dark ground.

Requires macOS 26 (Tahoe) or later and is made for MacBooks with a notch.

## Install

With Homebrew:

```sh
brew install --cask ankeshshankar/tap/ai-notch
```

Or download `AI-Notch-<version>.dmg` from the
[Releases page](https://github.com/ankeshshankar/ai-notch/releases), open it, and drag AI Notch to
Applications.

### The first open

The app is signed ad hoc and not notarized, so macOS blocks it the first time:

1. Open AI Notch from Applications. macOS says it cannot verify it; click **Done**.
2. Open System Settings → Privacy & Security, scroll to Security, and click **Open Anyway** next to
   the message about AI Notch. The button is there for about an hour after the attempt.
3. Confirm with your login password, then **Open**.
4. If the setup window then says **macOS is blocking AI Notch's helper**, copy the command it
   shows, run it in Terminal, and click **Check again**. For the usual place that is:

   ```sh
   xattr -dr com.apple.quarantine "/Applications/AINotch.app"
   ```

   It removes the download's quarantine from AI Notch only. The app never does this itself.

Right-click → Open no longer skips this check for apps that are not notarized.

## Set Up

The first launch shows a setup window. Nothing is written until you click **Set Up**. It first
checks that macOS lets the helper run (`ai-notch-hook --probe`, which exits at once and touches
nothing; no answer within 3 seconds counts as blocked). While it is blocked, Set Up connects
nothing and shows the command above. Then it:

- adds the hook to 16 Claude Code events in `~/.claude/settings.json` (the permission event waits
  up to 1800 s for a click in the notch) and wraps your status line as
  `ai-notch-hook statusline '<your command>'`, which prints exactly what your command prints;
- adds the hook to 8 events of Cursor's own agent in `~/.cursor/hooks.json`, when `~/.cursor`
  exists (none of Cursor's permission events);
- adds the hook to 10 Codex events in `~/.codex/hooks.json`, when `~/.codex` exists, and to 7
  Gemini CLI events in `~/.gemini/settings.json`, when `~/.gemini` exists (see
  [Other agents](#other-agents));
- writes the login item `~/Library/LaunchAgents/info.ankeshshiv.notch.plist`, which starts the
  app at login and restarts it after a crash;
- optionally asks for notifications and for Accessibility (to raise a session's exact window).

The hooks point at the app's own `Contents/MacOS/ai-notch-hook`. Setup merges into your files: it
moves existing AI Notch entries to this copy in place (entries of the older `claude-notch-hook`
name included), never adds a second one, and leaves every other hook, setting and your permissions
as they were. Each file it changes is first backed up as `<file>.bak-setup-<time>` and written
atomically; a file that would not change is not touched. Run from the disk image or from a
quarantined copy macOS has moved to a temporary folder, it writes nothing and asks you to move it
to Applications first.

If the helper of a copy that is already connected stops running, the window opens at launch with
the same command, and **Disconnect…** to take the hooks out meanwhile.

Reopen the window from the notch's menu (**Setup**) or by opening the app again. Only one copy
runs: a second launch hands over to the running one and quits. The window looks like the dashboard: its pages at the
left, a page of boxes at the right, each box about one thing. It opens centred on the screen with the notch; a long
page scrolls, with the buttons kept in view, and the arrow keys move through the pages. It can be resized, zoomed and
made full screen (Control-Command-F).

| Page | What it sets |
| --- | --- |
| General | the agents that report to the notch, open at login, jump to window, shortcuts, the four-finger tap, the widget |
| Alerts and sounds | notifications about agents and the plan limit; the sounds and their volume |
| Look | the plan limit beside the closed notch |
| Power | keep the Mac awake while an agent works |
| Accounts | your Claude Code and Codex accounts, Cursor's API key, Linear and PostHog |
| Builds | `builds.json`, EAS, Bitbucket Pipelines |
| Pull requests | reading them, which news notifies, reviews |
| Production | Datadog, which alerts notify, and how |
| Machine | the memory watch, background tasks |
| VPN | the helper and the profiles |
| Dictation | the switch, speech, text, what macOS must allow |

## How it works

Claude Code and Cursor run `ai-notch-hook` on each hook event. It folds the event into
`~/.claude/notch/sessions/<session-id>.json` under a file lock, so parallel tool calls are safe. It
never prints and always exits 0, so it cannot block or change a session; if another event holds
the lock for more than about 300 ms it skips its own. The app reads those files twice a second and
drops a session when its process is gone. It is slow to do so: the process must be missing on two
reads at least 1.5 s apart, and the session must have reported nothing for 10 s, so a single bad
read never removes a live session. A pid now held by a newer process (started after the
session's last report) counts as gone. Agents found only as processes go after two scans (6 s)
without them, and a scan that cannot read the process list changes nothing.

The spinners and the closed notch's lantern are Core Animation layers that move in the
render server at no more than 30 fps, so the app does no work per frame. The open notch's room is Metal; its shaders are compiled
when the app starts, and nothing is drawn while nothing moves.

### Chat titles

Each row, card, notification and widget row names its chat the way the editor's chat list does.
Claude Code: your rename, else Claude Code's AI title, else your first prompt, else the project,
read from the session transcript (only what was added since the last read). Cursor's agent: the
chat's name in Cursor's state database (`state.vscdb`, one row, read only), else the first prompt.

### Each chat's day

What each chat was asked today, with its steps and the times it waited for you (`DayHistoryStore`). Today draws it,
and the open notch takes each agent's step from it.

- **Recorded**: the hook appends each request, step and wait to `~/.claude/notch/history/<day>/<chat>.jsonl` (readable
  by you only, today and the seven days before). It only appends, so hooks running at once lose nothing.
- **What is in it**: plain words and times. Never a prompt, command, path or output: a request's title is two to four
  ordinary words of what you typed, a step's phrase comes from a fixed list or the command's own plain description, by
  fixed rules on this Mac. A step with no plain words has none. A title is made when the request is recorded, so an older
  one keeps the words it was given.
- **Hours before it was recorded**: for Claude Code, read back from its transcripts (read only). They tell of every
  request and step, but of few waits: a question or plan, and a prompt you allowed once when the transcript says when the
  call began. The rest is not guessed, and such a chat says that its waits are not complete.
- **Steps are joined** until an hour is readable (at most about six for each hour of a request), with their true start and end.
- **By tool**: Claude Code and Codex tell of requests, steps, waits and subagents. Cursor tells of a step once it is over
  and never of a wait. OpenCode, agents seen only as processes and those that use `ai-notch-hook report` have no history.
  Codex and Cursor have none from before it was recorded.

Dev checks: `AINotch --day-history-selfcheck` and `python3 scripts/dev/test-day-history.py`.

### Permission prompts and questions

When a Claude Code session asks for permission, the notch's page (and the dashboard's Agents page) shows
the tool and what it acts on, with **Allow once**, **Allow for this chat** and **Deny**. The editor's or terminal's own prompt stays up
at the same time; whichever you answer first counts, and the other closes.

The `PermissionRequest` hook records the prompt, releases the session's lock and asks the app over
`~/.claude/notch/approvals.sock` (mode 0600; both ends check the other runs as you), then waits.
Only a click prints an answer. No app, no socket, the app quitting, the editor answering first, or
the timeout: it exits with no output and Claude Code asks as usual.

A headless run can opt out: with `AI_NOTCH_NO_APPROVALS=1` in its environment the `PermissionRequest` hook
records nothing, never touches the socket and exits at once, so Claude Code's own handling (for example
`--permission-prompts none`) decides. Other events of that session are tracked as usual.

- There is no "always allow". **Allow for this chat** appears only when Claude Code itself suggests
  rules for the prompt and none of your `permissions.ask` rules covers it; the rules are rewritten
  to last for the session, never saved.
- The hook reads your ask rules (managed, user, project and local settings) and matches them the
  way Claude Code does, including each part of a compound command (`a && b | c`, `$(…)`,
  `sh -c '…'`), after `VAR=value`s and wrappers such as `timeout`, `env`, `sudo` and `xargs`. It
  errs towards a match, so commands you ask about get only Allow once and Deny.
- Buttons take a click only 0.6 s after they appear. Each answer is a line in
  `~/.claude/notch/notch.log` (the tool's name only, never its input).

A question (AskUserQuestion) shows in the notch with its options, and under each what the agent wrote about it (two
lines, all of it on hover). One single-choice question: a click on an option answers. Two to four questions, or any multiple-choice question: the options are
toggles (pick one, or any number for multiple choice), several questions come one after the other,
and **Send** takes a click only once every question has an answer. Picks are kept while you page away
and back. A multiple-choice answer is its picked labels joined
with `, `, as the editor sends it. A typed answer (Other) can only be given in the editor, which
keeps its own prompt up; whichever you answer first counts. A call the notch can't lay out (more
than four questions, a question with fewer than two or more than six options, or two questions
with the same text) is left to the editor. ⌃⌥Y and ⌃⌥N never answer a question.

Each thread asks on its own. When the chat and a subagent (or two background subagents) wait at the
same time, the row shows the oldest prompt with `+N more`; a subagent's card names its type. One
answered, in the notch or in the editor, leaves the others up, and the row stays "Needs you" until
every one is answered. A subagent's question shows the same way if Claude Code raises one (its
docs say subagents cannot ask yet).

When Claude finishes planning, its first lines show with **Approve plan** (and **Approve, accept
edits** when Claude Code offers it) or **Keep planning**, which sends it back to plan mode.
Edit, MultiEdit and Write prompts show a few lines of the change: removed lines in red, added
lines in green. While Claude keeps a to-do list, the row shows how far down it is (`3/7`) and the
item under way; Details lists them all.

### Keyboard shortcuts

- **⌃⌥Space** opens the notch, or closes it.
- **⌃⌥J** jumps to the session that needs you: one waiting first, else the one that finished last.
- While a prompt waits: **⌃⌥Y** answers with Allow once (Approve plan for a plan), **⌃⌥N** with
  Deny (Keep planning). With the notch open on its page they answer the prompt you see, and nothing
  when it is not one; otherwise the oldest prompt. Questions are skipped: they take a pick, not a yes or no. These two
  are taken only while a prompt waits.

They are global hot keys (no Accessibility permission). One another app already holds stays
with it. Setup → General → Keyboard shortcuts turns them off.

### Stop, pause and notes

Open a working session's Details and three small buttons sit beside **Less**:

- **Note** (speech bubble): a small window takes a line ("use pnpm, not npm"); Claude gets it with
  its next tool call, as context, without stopping.
- **Pause**: Claude's next tool call waits until you click **Resume** (at most 30 minutes, then it
  goes on). What it is writing at that moment finishes first.
- **Stop**: Claude stops before its next tool call, as if you pressed Esc then.

They work through the hooks: the app leaves `~/.claude/notch/sessions/<id>.control`, the hook reads
it at each tool call and clears it as it acts; a turn's end clears it too. Pause needs the
`PreToolUse` hook's longer timeout (30 minutes), so after updating, Setup shows the hooks as
needing an update once. A paused or stopping row keeps its buttons and says so.

Agents found as processes (Aider, Goose…) get Pause, which stops their processes (SIGSTOP; a reply
being streamed may time out) and Resume, and Stop, which quits them (SIGTERM) on a second click.
Codex and Gemini rows have no controls yet.

### Background tasks

The reel on the open notch's bench counts what runs in the background and opens the dashboard's
[Tasks page](#the-dashboards-tasks-page), which lists:

- what agents run: Claude Code's background and long Bash commands and its monitors (shown once
  they have run 5 seconds, without Claude Code's wrapper), a watched agent's shells, each under its
  chat's name;
- what an agent's command left running after the agent (or its shell) ended, such as a dev server
  started with `&`, listed as "<chat> (ended)" for as long as it runs;
- what has run a minute in your terminals (Terminal, iTerm, an editor's terminal): dev servers,
  watch builds. Editors, pagers, shells, REPLs and agents are left out.

A chat's tasks are **commands**, **monitors** and **helpers**. They are read from
the transcripts of the chat and its helpers, so no hook is involved: Bash with `run_in_background`, a command that
Claude Code moved to the background later (it took too long, or a message came), the Monitor tool, and Agent with
`run_in_background`. Each shows Claude's own line for it, the command in grey
(masked), its age, its ports, and **Stop** (commands only, found by the process holding
`tasks/<id>.output` open for writing) or **Show** (a helper has no process: it brings its chat forward). A program that only
reads that file, such as `tail` or an editor, is never taken for the task. When it is not certain who writes it (two
programs that do not belong together, one that began after the chat was told of the task, or more than 300 processes under the
chat), the row says **No Stop**, and its tooltip why. So does a command that sends its output to a file of its own, and every
monitor: a monitor writes to Claude Code itself and not to that file, so only the time it began tells its process. What runs a
task is not listed a second time as a long command; where only the time tells, that holds when its words are the task's too. A
task ends at
its task-notification (completed, failed, killed, stopped), a TaskStop call, a monitor's timeout, or its
process going away; it then stays as a faint line for 3 minutes. A helper that had finished runs again when a message resumes it,
or when its own log goes on after its end (its background command woke it). A chat's details say "2 commands, 1 monitor, 1 helper". When one of these
transcripts could not be read, a chat without a known task keeps the Stop event's `backgroundTasks` count ("N background tasks"):
zero is said only when they were all read. A chat whose log could not be read and that has nothing else to go by gets no
number at all, and the Tasks page says how many chats that is.
A command that sends its output to a file of its own leaves the task's file to nobody: it is known by the process that began under the
chat as the chat was told of it (after its call, for one that was moved), and has no Stop; its tooltip says why.

Each other line: the command, who runs it, how long, CPU and memory (everything under it counted), the
folder, its ports (a click opens `http://localhost:<port>`), and **Stop**, which takes a second
click within 5 s (a key held down is not one): SIGTERM to it and what it runs, SIGKILL 4 s later to what is left.
An agent or an editor under a command of your terminals is left alone, with what it runs.
Claude Code sees its command end and carries on. Setup → Machine → List background tasks turns it off.

### Notifications

Only while the screen is locked: a session that needs you, or a turn longer than a minute
finishing, sends a macOS notification with the chat's title, the project and what happened. So do
your pipelines' finishes, news on your pull requests (comments, approvals, merged, ready to merge;
see [Pull requests](#pull-requests)) and
memory critical for 30 seconds (see [Machine guard](#machine-guard)). A health check that turns to
Watch or Act now is told once, with the Production alert sound, and again only after it was fine for
15 minutes in a row or when it goes from Watch to Act now; a click opens All checks. Production's Datadog news is the
exception: it notifies while the screen is unlocked too (see [Production health](#production-health-datadog)).
A finished review notifies while the screen is unlocked too, when it says something new: the first result of a
pull request, a changed verdict, a changed number of findings that must or should be fixed, or new
replies. The same result on the next commit stays silent; the notch still shows it.
**Open** unlocks to the session. What the lock screen shows follows System Settings →
Notifications → Show previews. Clicking a notification does what it says (jumps to the session,
opens the run, pull request, Datadog page, All checks, or the dashboard's Usage or Machine page, shows the notch's VPN page) and
never opens Setup.
Each click, and each time the app is opened again, is written to `~/.claude/notch/notch.log`
(Setup opens only when you open the app yourself).

### Stuck-agent alerts

The notch tells you when an agent looks stuck (quiet for 10 minutes with nothing running under it) and
when a question has waited on you for 10 minutes, with the dashboard closed too. It opens once with one
sentence and **See why** (Branches, at that agent), or with the question and its options, where one click answers, and
**Not now**. A question comes before
a stuck agent, and agents that stop within a minute of each other share one line. One alert per stop,
never repeated, not after a restart either; it does not open over a full-screen app. While the screen is
locked it is a macOS notification instead.

A stuck agent counts in "Needs you". **Not now** takes it out of the number, the board and Today's
cards until the agent moves again. A question stays counted
until it is answered. Time the Mac slept does not count as quiet. Only Claude Code agents can look stuck:
the others write no log to read.

Setup → Alerts and sounds has the switch (Agent looks stuck) and the minutes (5, 10, 20 or 30). Branches marks an agent stuck at 10
minutes whatever the choice.

### Remind me

Point at a pull request row or an agent row and click **Remind me**: in 30 min, in 2 h, or tomorrow morning
(9:00 AM). The bell and the time stay on the row; click the bell to change the time or remove the reminder.
In a narrow window an agent's row shows the bell alone.

When the time is up the row's bell turns amber and says **Now**, with **Done** beside it, and the reminder is in the
notch and on Today, where it counts in "Needs you". The notch opens once for it, unless it is already open or a
full-screen app is in front; while the screen is locked it is a macOS notification instead. It stays until you press
**Done**, open it from the reminder, or pick a new time. If the Mac was asleep at that time it comes as soon as the Mac
is back and says from when ("From 9:00 AM").

A pull request that was merged or declined first drops its reminder without a word. To know that, the app asks
Bitbucket once at the reminder's time (it only reads), and waits at most 10 seconds: with no answer the reminder comes.
Reminders stay on this Mac, survive a restart of the app, and send nothing to anyone.

### Limit alerts

When a limit of an account passes 80%, and again at 95%, a notification says so (while you are at the Mac too): "Codex,
Work: 18% left of the week", with when it resets and, when the readings before it tell a pace, when this one would run out.
The tools give whole numbers, so one point more is no pace, nor is anything within ten minutes. It goes for every account on
Setup's Accounts page, added ones by their names:

- **Claude Code** and **Codex**: the 5-hour and the weekly limit (a model's own weekly limit is on the Usage page only). Codex's free plan and a credit limit: the month.
- **Cursor**: the month, Cursor's own models and the other models.

Each mark is told once, and again only after the limit reset, also when the tool moves the reset by a few minutes or the
app starts anew. Limits of one account that pass in one reading are one notification, and a jump past both marks is told as 95%.
A limit that does not say when it resets has done so once its length has passed, or once 10% less of it is used.
What is over a mark in an account's first reading, or while the switch is off, is not told: that is no news. Nor is a
reading over 15 minutes old, or the numbers that stay after one failed.

So an alert comes with the next reading, and that can be late:

- **Claude Code's own account, in a terminal**: within seconds, from the status line. Chats in an editor have none.
- **Everything else**, so Codex, Cursor, added accounts and Claude Code in an editor: up to 15 minutes late. Each is asked every
  15 minutes while its tool works, every 3 minutes while the Usage page is open, and else not at all. A try that failed makes it
  later. Codex's own logs are used only when Codex could not be asked.

A click opens the Usage page. Setup → Alerts and sounds → Plan limit at 80% and 95% turns it off for all of them.

### Tokens and cost

The app reads Claude Code's transcripts (`~/.claude/projects/**/*.jsonl`, subagents included) in
the background, counting each API reply once by its message id, and prices it at Anthropic's API
rates for its model (input, output, cache reads, and cache writes at 1.25× input for the 5-minute
cache or 2× for the 1-hour cache, doubled for fast mode). Only lines added since the last read are
parsed. Running totals live in `~/.claude/notch/usage-ledger.json`, which also keeps the daily
totals of transcripts Claude Code has since deleted, so the history grows past Claude Code's 30
days. A forked subagent or chat begins its file with a copy of the replies it continues from: each still counts once,
in the file that began first, also after that file is deleted (the ledger keeps a 6-byte hash per reply for this).
On a subscription the cost is what the usage would cost at API prices, not what you pay.
The ledger also keeps tokens per local hour (the last 8 days, for "Today by hour") and Claude Code's cost per
repository per day, split by the repository the agent acted in when each reply was written (see "Acting repo"
below); Cursor and OpenCode have no hours. `CLAUDE_NOTCH_LEDGER=<file>` moves the ledger for a dev run.
The worktrees of a repository are one row, under the repository's own name.

Lines written count a subagent's edits and new files too. Left out, never estimated: files a shell command wrote, and a
whole file a subagent wrote over an old one (its transcript does not hold the earlier text).

The accounts you add in Setup count too: their chats and their Codex sessions are in the same totals, and two accounts on
one real folder count once. Removing an account takes its chats out again. A folder that is away for a while (a disk that is
not connected) keeps what was read of it.

The Usage page also reads Codex (`~/.codex/sessions`, each response's token record, own thread
only), Qwen Code (`~/.qwen/projects/*/chats`) and OpenCode (`opencode.db`, read only). Prices for
non-Anthropic models come from LiteLLM's public price list, cached daily in
`~/.claude/notch/model-prices.json`. Checked against `ccusage` 20: Claude identical, but for replies
of Claude Code "1.0", which `ccusage` leaves out; Codex within 1% on tokens and 2% on cost.

Cursor's agent keeps no token counts on disk, so the app asks Cursor's dashboard for them: the
usage events behind cursor.com/dashboard, one per model request, with its tokens and what the plan
counted for it. It signs in with the session Cursor already holds (read from Cursor's settings
database, read-only); that token is sent to cursor.com only, and never logged or saved. The first
read takes in the whole history (a few minutes for thousands of requests), then it asks once a
minute for what is new. Totals are kept per day and model in the usage ledger as the tool `cursor`,
shown as "Cursor · plan usage": the cost is the plan usage Cursor counted (the charged cents; free
credit at its token total; nothing for a request Cursor did not charge, though its tokens count).
On a Business plan this is not money charged to you. Claude Code running inside Cursor is read
from its own transcripts and stays under Claude Code, so nothing is counted twice. With no Cursor,
a signed-out Cursor, an expired sign-in or no network, the Usage page shows "Cursor usage
unavailable" and the other tools are not affected.

Newer versions of Cursor encrypt the sign-in they keep, and AI Notch does not work around that. With an API key in Setup →
Accounts (the one that shows what is left of the plan, below) the same events are asked for from Cursor's API instead. What
was counted before stays as it is: when the key first reads, the time of the newest request already counted is kept, and only
requests after it are added, so none can count twice. The same happens with a new key. A reading that breaks off (no
connection, the app quit, a page that is not whole) goes on where it stopped; after an error it waits longer each time, up to
a quarter of an hour. Before the first request is added this way, a copy of the ledger is kept beside it
(`usage-ledger.json.bak-cursor-key-…`). Without a key, with one that Cursor refuses or with no connection, the Usage page says
"Not read since" with the date, and why in the tooltip. Cursor that is
read and was not used says "Not used".

### Limits, burn rate and the prompt cache

One row for each account says what is **left**: the tool, the account's name when you have more than one, and each limit with
its percent left and when it resets. On the dashboard they are the bars at the top of the Usage page, and on no other page. Amber means 30% or
less is left, red 10% or less.

| Tool | Where the numbers come from |
| --- | --- |
| Claude Code | `claude` itself, asked for its usage (`get_usage`, the request behind `/usage`): the week, the 5 hours, and a model's own week where the plan has one. In the terminal the status line's `rate_limits` come first, kept in `~/.claude/notch/limits.json`; an added account's status line is not used |
| Codex | `codex app-server`, asked for `account/rateLimits/read`. When Codex cannot be asked, the newest reading in that folder's own session logs, with its time; never one of another plan |
| Cursor | Cursor's API with a key you make (Setup → Accounts): the month, and its parts for Cursor's models and other models |

None of this runs a model or spends anything. An account is asked when the Usage page or Setup's Accounts
page is open and its numbers are over 3 minutes old, and every 15 minutes while that tool works; never twice within 2
minutes, at most two accounts at a time, and each has 20 seconds. Opening the notch asks the main Claude account only. Claude
Code's and Codex's requests are not documented interfaces, and Cursor's is not either.

A row that is not fresh says so: "as of 6:10 PM", with the reason when the account could not be read ("Signed out",
"Not reached", "No answer"). A limit whose reset time has passed is not shown as used. The last reading of each account is
kept in `~/.claude/notch/account-limits.json`.

**More than one account.** Setup → Accounts lists them by tool. **Add…** takes a name and a folder; each account of Claude Code
or Codex lives in a folder of its own (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`). Setup then shows the one command that signs in
there, with Copy, and says when the folder is signed in. A folder you already use can be chosen as it is. **Remove…** only
makes AI Notch forget the account; the folder and its sign-in stay. Two folders signed in to the same account are shown once.
The e-mail of an account is shown in Setup only. The notch does not switch accounts, and the sessions of an added folder show
in the notch only when that folder has the hook too, which Setup does not add yet.

**Cursor.** Make a user API key in Cursor's dashboard on the web and paste it in Setup → Accounts. It is kept in the Keychain and
sent to Cursor only. A plan for which Cursor gives no percentage says so. Without a key Cursor has one quiet row, when Cursor is
installed.

A working row shows what its session spends a minute; an idle row shows how long its prompt cache
stays warm.

### Cursor's own agent

`~/.cursor/hooks.json` runs `ai-notch-hook cursor` on `sessionStart`, `sessionEnd`,
`beforeSubmitPrompt` (answered with an explicit `{"continue":true}`), `postToolUse`,
`postToolUseFailure`, `afterMCPExecution`, `subagentStop` and `stop`. Cursor's permission hooks
are left alone, because an answer there can block or allow an action. So Cursor rows show the last
finished tool rather than the one in flight, subagents once they stop, and no approval waits.

### What a Claude Code row shows

A row is a chat's line on the dashboard's Agents page; its details are at the right, and the rest in **All details…** of its
"…" menu. Beside the phase (working, waiting, idle) a row can be **failed** or **compacting**:

- **Failed**: `StopFailure` (a turn that ended on an API error) marks the session failed, with the
  reason in plain words (Rate limited, Overloaded, Sign-in failed, Billing problem, Server error,
  Output limit hit, else Failed). The dot is red, the row red, and the item on the board ranks just
  below "waiting". The next prompt, a session start or the session ending clears it. A failed tool
  call (`PostToolUseFailure`) is not a failed session. A notification (Setup: Agent stopped by an error, on by
  default) while the screen is locked.
- **Compacting**: `PreCompact` shows "Compacting context..." until `PostCompact` (or the next stop);
  the context number is then ignored until a reply newer than the compaction.
- **Context**: the main transcript's last reply (input + cache creation + cache read tokens; subagent
  files ignored), read from the same 64 KB tail as the interrupt check, shown as a small bar and
  percent (amber from 80% of the compaction point, red from 92%) in its details. The window is 200K,
  or 1M for Fable, Sonnet 5 and later, Haiku 5.5 and later, Opus 4.7 and later, `[1m]` models and
  any session seen over 200K; compaction starts at about 967K on 1M. The hook records
  `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE`, `CLAUDE_CODE_AUTO_COMPACT_WINDOW` and
  `CLAUDE_CODE_DISABLE_1M_CONTEXT` from Claude Code's environment; `autoCompactWindow` in
  settings.json is not read. One notification per crossing of the red level (Setup: Chat
  memory nearly full, on by default). Not shown for Cursor or Codex.
- **Git**: branch, uncommitted files (`●3`), unpushed commits (`↑2`) and "no upstream", from one
  `git status --porcelain=v2 --branch` per folder every 30 s (off the main thread, 3 s limit);
  asked for every session folder, whether or not pull-request linking is on.
- **Work folder**: a session's folder is where it started; the agent often works in another linked
  worktree of the same repository. The hook (Claude Code and Codex; Cursor and Gemini unchanged)
  records `workDir` from acting signals only: a write (`Edit`, `Write`, `MultiEdit`, `NotebookEdit`),
  a Bash command naming a tree (`git -C <path>`, `cd <path>`, `git worktree add <path>`), and a change of
  the event's `cwd` (or `CwdChanged`'s `new_cwd`); one in the start checkout clears it. Reads and searches
  never switch it, and nothing outside the start folder's repository counts. All details then shows
  that branch and its uncommitted/unpushed counts; the CI run and
  the PR link follow it; a Worktree line adds "checked out: X · working in: Y (name)". A subagent keeps its own
  `workDir`; "Helpers work in" lists the branches other than the chat's own.
  Only start folders and active work folders are asked, never every worktree. A removed worktree
  falls back to the start folder. `WorktreeCreate` is deliberately not hooked: a command hook there
  replaces git's own creation.
- **Acting repo**: the label of a session (row, subagent line, notification, widget, dashboard) is the
  repository it acts in, not the folder it started in. The hook records `actingRoot` (the git top-level of the
  last acting signal, in any repository): a write (`Edit`, `Write`, `MultiEdit`, `NotebookEdit`), a Bash command
  naming a folder, a change of working folder. A read, a search or a glob never switches it; a subagent's
  signals go to that subagent only (its line names the repository when it differs from the session's).
  "from <start folder>" follows when the two differ. Cursor keeps every workspace root and shows "multi-repo"
  until its first write or command. A linked worktree keeps its own folder name, except generic ones (`wt`),
  which show the repository's name. Temp and cache folders never count. Jump matches windows by the start folder.
- **CI**: the newest run on the session's branch (Pipelines: its repo and branch or commit; EAS:
  its HEAD commit), matched from what Pipelines and EAS already fetched: its name, how it went (running,
  passed, failed) and its age in All details, with **Open** (`SafeLink`).

Dev checks: `AINotch --session-selfcheck [transcript]` (context, failure reasons, git parse, CI
match; with a transcript path it also prints that file's context numbers only) and
`python3 scripts/dev/test-session-hook.py` (the new hook events and the status line through the built hook into a temp folder).

### Other agents

Codex and Gemini CLI report through their hooks, the way Claude Code does; other agents show as
processes; and any agent or script can report itself.

**Codex** (`ai-notch-hook codex`, in `~/.codex/hooks.json`): `SessionStart`, `SessionEnd`,
`UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PermissionRequest`, `SubagentStart`,
`SubagentStop`, `Stop` and `Interrupt`. A row shows its turn, the tool in flight, its subagents and
the model, and turns amber while a command waits for your approval; you answer that in Codex (it
takes no session rules, so the notch offers no buttons). Codex runs a hook only once you trust it:
after Set Up, type `/hooks` in Codex and trust AI Notch's. Setup → General asks Codex whether it runs them (`hooks/list`) and
says "Waiting for your approval in Codex", with these steps, until you have; AI Notch never trusts them for you.

**Gemini CLI** (`ai-notch-hook gemini`, in `~/.gemini/settings.json`): `SessionStart`,
`SessionEnd`, `BeforeAgent`, `AfterAgent`, `BeforeTool`, `AfterTool` and `Notification` (a tool
waiting for your confirmation). Not its model hooks, which run on every request. The hook answers
`{}`, the empty answer Gemini CLI reads.

**OpenCode** (a plugin, `~/.config/opencode/plugins/ai-notch.js`, written by Set Up where
OpenCode is installed): on its session, tool and permission events it runs `ai-notch-hook report`,
so each OpenCode session is a row with its title, the tool in flight, amber while a permission
waits, and idle when done, from the terminal UI, `opencode serve` or the desktop app alike. It only
reports; nothing is answered or blocked. OpenCode loads it when it next starts. Without the plugin,
OpenCode still shows as a process (the desktop app's `opencode-cli serve` included).

**Other agents, as processes.** Every 3 seconds AI Notch looks for coding agents among your
processes: Aider, Goose, Amp, Factory Droid, Crush, GitHub Copilot CLI, OpenCode, Qwen Code, Cursor
CLI, Augment, Kiro, Cline, Kimi, Plandex and OpenHands, and Codex or Gemini CLI where their hooks
are not set up. A script run by node, bun or python counts by its file name or its npm or pip
package. Each one is a row with its folder and the app it runs in (a click raises it); working
means it (or a process it started) used the CPU in the last 15 seconds, else idle. That is all a
process says: no tools, prompts or titles, and no sounds or notifications for these rows. A
process a hook already reports is left to the hook, and servers (`mcp`, `app-server`, `serve`,
`--acp`) are not sessions. Setup → General → Agents without hooks turns the watcher off. More names, and
names to skip, in `~/.claude/notch/builds.json`:

```json
"agents": { "watch": { "mybot": "My Bot" }, "ignore": ["amp"] }
```

**Anything else reports itself** with the hook, from a wrapper, a script or an agent's own hooks:

```sh
H=/Applications/AINotch.app/Contents/MacOS/ai-notch-hook
$H report working --agent "My Bot" --title "Fix the login bug" --detail "running tests"
$H report waiting --agent "My Bot" --detail "your review"
$H report idle --agent "My Bot"
$H report end --agent "My Bot"
```

Each call is one row (`--id` names it; else it is the calling process's). `--cwd` sets its folder
(else the current one) and `--pid` a process whose exit removes the row; without one, a row
without a report for 30 minutes leaves the notch. It prints nothing and always exits 0.

**An app that runs agents for you** (Agent Factory) says for each chat who started it: `person` (you typed in it), `script`
(the app began it by itself) or `chat:<id>` (another chat did). `<id>` is the notch's: Claude Code's session id as it is, `codex-<thread
id>`, `cursor-<conversation id>`.

- **Claude Code and Cursor**, one process for each chat: the variable `AI_NOTCH_STARTED_BY=<pid>:<word>` on that process, as in
  `4711:person` or `4711:chat:codex-0199…`. `<pid>` is the program that sets it; what the agent runs inherits the variable, and the
  pid keeps it from counting there.
- **Codex**, where one `app-server` may run many chats: `"threadSource": "agent-factory:<word>"` in `thread/start`.

The word stands over everything the notch finds out itself. Any other value says nothing and hides no chat. Without a word, the place of Agent
Factory's service (`factoryd`) tells: in an app, or installed on PATH, its chats are yours; out of a build's folder (`target`, `debug`, `release`) or a
temporary one they are automatic. A chat that is yours stays yours, whatever goes on with it.

An automatic run becomes yours when you go on with it, in a window of your own or kept in Claude Code's background. For Claude Code and Cursor, start its process anew with `person`. Codex keeps a
thread's word for good, and `thread/resume` takes none: the thread becomes yours when you go on with it in an editor or in Codex's own app.
Agent Factory itself goes on in a new thread: `thread/fork` with `"threadSource": "agent-factory:person"`.

### Builds and pipelines

AI Notch reads your EAS builds and Bitbucket Pipelines runs. There is no Pipelines section any more: the notch says how many
run and lists yours that failed under what needs you, a session's row shows the run of its branch, and the dashboard has the
rest on Releases and Pull requests. This part only reads: it never starts, cancels or reruns anything. The two
sources are separate: each has its own poller, pace and state, and one failing never stalls the
other. Nothing is read until you set it up.

#### Setting it up

1. Write `~/.claude/notch/builds.json`, leaving out the part you don't use (Setup → Builds →
   **How** shows the same example, with Copy):

   ```json
   {
     "eas": {
       "account": "acme",
       "slug": "mobile-app",
       "projectId": "00000000-0000-0000-0000-000000000000",
       "cli": "~/Code/mobile-app/node_modules/.bin/eas"
     },
     "bitbucket": {
       "workspace": "acme",
       "repos": ["mobile-app", "api", "other-workspace/web"],
       "searchRoots": ["~/Code"],
       "pullRequests": true
     },
     "me": { "emails": ["you@example.com"] }
   }
   ```

   - `eas`: the Expo account that owns the project, the project's slug and its ID
     (`extra.eas.projectId` in the app config). `cli` is optional: an eas-cli 24 or later to fall
     back on when the GraphQL API fails; without it, an `eas` on nvm's or Homebrew's path.
   - `bitbucket`: the workspace, and the repositories as `"name"` (in that workspace),
     `"workspace/name"` or `{"workspace": …, "repo": …, "path": …}`. `searchRoots` (optional) adds
     every local clone under those folders, up to three levels down, that has a bitbucket.org
     remote and a `bitbucket-pipelines.yml`; it is read from each clone's `.git/config`, never run.
     Either `repos` or `searchRoots` is enough. `pullRequests` (optional, on by default) reads
     your pull requests in the same repositories; `false` turns that off (Setup's switch writes it).
   - `me` (optional): the commit emails that make a run yours. Without it, your git `user.email`
     (`~/.gitconfig`, and the clones' own).

   AI Notch reads the file again within seconds of a change; no restart.
2. EAS: sign in with `eas login` (AI Notch reads that login), or store an `EXPO_TOKEN` as the
   Keychain item `ai-notch.expo`.
3. Bitbucket: in Atlassian account settings → Security → API tokens, create an API token with the
   Bitbucket scopes `read:repository`, `read:pipeline`, `read:pullrequest` and `read:user` (the
   last two for [Pull requests](#pull-requests); without them Pipelines still works, and pull
   requests wait quietly). A token cannot gain scopes later: a new one replaces it under the same
   Keychain item. Copy this into Terminal with the
   token's expiry date, then copy the token and press Return. It reads the token from the
   clipboard and clears it; typing the token at the `-w` prompt instead silently keeps only 128 of
   its 192 characters.

   ```sh
   security add-generic-password -U -s ai-notch.bitbucket -a api-token -j "expires YYYY-MM-DD" -w "$(pbpaste)" && pbcopy < /dev/null
   ```

   The notch warns 14 days before the date in the comment. Setup → Builds → **Check again**
   picks it up at once (pull requests also look for it when the notch opens).

#### What it shows

- **What counts as mine**: a Bitbucket run is mine when its creator is the token's owner: the account that pushed (for push
  and pull-request runs) or clicked Run. `GET /2.0/user` needs a scope the read-only token lacks,
  so the owner is the Bitbucket user behind commits made with your email (`me.emails`, else your
  git `user.email`; last resort: the git user name against the creator's name). An EAS build is mine when it is linked to
  one of my runs, or was started from the CLI's login; that login may be a shared account, so this match is weak. Only mine
  notify, once per finish.
- **Running**: queued and running runs count in the notch. A run paused at a manual step or held
  by a deployment lock does not, and after two hours with no step change it no longer keeps the fast poll going.
- **How long it takes**: Releases says how long a running deploy or build usually takes, the median of the last ten that
  passed (same repository and selector, or same platform and profile).
- **A repository muted in an earlier version stays muted**: it is not counted, listed or told. No screen changes that now;
  `defaults delete info.ankeshshiv.notch pipelines.prefs` clears it (quit the app first).
- **Copy failure details**, on the notification of a failed run, copies what failed and the last 100 lines of the failing part's log. EAS: the
  platform, profile, version, commit, the error code and message, EAS's docs link when it gives
  one, and the first phase that ended `failed`. Bitbucket: the repo, branch and pull request,
  commit, run, the failed step, its failed tests (at most 20) when the step published a test
  report, and the end of its log. Anything that looks like a secret (bearer tokens, JWTs, AWS keys,
  long hex or base64 runs, credentials in URLs, `*_TOKEN=` / `*_SECRET=` / `PASSWORD=` values,
  private keys) is masked first.
- **Status**: `status.expo.dev` (the EAS Build component) and `bitbucket.status.atlassian.com`
  every 10 minutes, so that Releases can name the one that has trouble.
- **EAS**: Expo's GraphQL API (`https://api.expo.dev/graphql`, the queries and BuildFragment
  fields eas-cli 24 uses: `app.byId.builds` for the list, `builds.byId` for a build in flight),
  for the project in `builds.json`, with an `EXPO_TOKEN` from the Keychain item `ai-notch.expo` if
  one exists, else the CLI's login from `~/.expo/state.json` (only its session secret and user name are read; the secret goes only
  into the request header). It is not a documented API, so each answer is checked; an auth or
  schema error falls back to `eas build:list --json` (run in `~/.claude/notch/eas`, a minimal
  project folder written from `builds.json`) for 10 minutes and says so in `notch.log`.
  A list call takes about 0.5 s over GraphQL against about 2 s for the CLI. A build in flight
  every 25 s; the list every 25 s while one of my Bitbucket pipelines runs or waits for a runner
  (not one paused or stale, nor in a muted repository), so a build it queues shows within about
  25 s (every minute on the CLI fallback, and while a build is already in flight); every minute
  while any other build or pipeline runs, else every 5 minutes. The boost lapses two minutes
  after the Bitbucket side stops confirming it, so a Bitbucket failure never keeps EAS fast.
- **Bitbucket**: one workspace request (`/repositories/{ws}?q=updated_on>…` for the listed
  repositories) every 2 minutes tells which were pushed to; a pushed repository, and one with a
  running run, is read every 25 s (stretched so all of it stays under ~360 requests an hour, hard
  cap 390: one running run polls about every 28 s, two in different repositories about every
  53 s), and every repository every 5 minutes, because manual, scheduled and rerun pipelines do
  not move `updated_on`. Opening the notch also reads every unmuted repository not read in the
  last minute (two minutes or more while slowed down), so a pipeline started by hand shows when
  you look. A waiting run that has dropped off its repository's first page is read by itself on
  a sweep at most every 15 minutes. With nothing running that is about 120 requests an hour for
  7 repositories (the gate 30, the sweep 12 per repository, a waiting run 4). Requests ask only for the fields shown (`fields=`) and send
  If-None-Match, so an unchanged answer is a 304 with no body. A 429 pauses for its Retry-After,
  and a 429, `X-RateLimit-NearLimit: true` or our own count passing 80% of the cap slows
  everything for 15 minutes. Setup shows the count for the last hour. The token is read
  from the Keychain item `ai-notch.bitbucket` (sent as Bearer; read through `/usr/bin/security`,
  never written to a file or a log). After a 401 the Keychain is read again on the next poll and
  then every minute, so a re-saved token is picked up without a restart; a rejected token of
  exactly 128 characters is reported as truncated. The repositories are `bitbucket` in
  `builds.json` (see above).
- Both pause while the screen is locked with nothing running (for EAS, a pipeline of mine running
  counts), and refresh data older than a minute when the notch opens.
- **Links**: an EAS build whose message ends in ` bb:<workspace>/<repo>#<number>` links to that run,
  and the run back to it; without the suffix, a build of the same commit started during a run is
  linked too. That link is what makes a build mine and counts a deploy and its build once.
- Closed, the notch shows a failure of yours as a red lantern; open, its top line says how many builds run
  (see [The closed notch](#the-closed-notch)).
- Passed and failed runs of yours send a notification only while the screen is locked, like the
  sessions'; a failed one offers **Copy failure details** and **Open**.

### Pull requests

They are on the dashboard's Pull requests page. The notch itself only tells you of a failed build on one of yours, and of a
review that runs.

With a `bitbucket` part in `builds.json` (and `pullRequests` not `false`), the app reads your
open pull requests and the ones you are a reviewer on, in the same repositories as Pipelines and
with the same token. Nothing is merged or commented from the notch, and nothing is approved without your click and a confirm (see **Automatic review**).

- **The page** has every open pull request, yours and the ones to review, the ones to look at first: a review asked of
  you (and by whom), changes requested on yours (and by whom), a failed build on yours, new comments by others since you
  last looked, and yours approved (`2/3` reviewers). A click opens the pull request's own page, with
  its branches, each reviewer's review, open tasks, comments and build. Its Branch panel reads the merge checks once
  ("can merge", or what blocks it: `minimum approvals`, `no changes requested`). **Mute notifications** in its "…" menu
  silences it until it closes.
- The comments the page showed stop counting as new when you leave it.
- **On a session**: a session in a git folder whose remote is on Bitbucket Cloud and whose branch
  is the source branch of one of your pull requests shows a line in its **All details…** (Agents page): `PR #123 · build
  failed`, `· merge conflict` (git's check says the branches conflict), `· can't merge` (it fails for another reason), `· 2 new comments`, or `approved, can merge`, `changes requested`,
  `draft`, `build running`. Click it to open the pull request. **Send to agent** hands the agent
  a short plain-text brief of what needs fixing: the failed pipeline, step and the last 40 lines
  of its log; the new comments (author, file:line, text); or "branch X conflicts with Y, rebase
  or merge and resolve". A Claude Code session with a turn running gets it as a note at its next
  step; any other session (idle Claude Code, Cursor, Codex, other agents) gets it on the
  clipboard, the notch jumps to it, and says "Copied — paste it to the agent". Nothing is typed
  into a terminal. Logs and comment text are fetched only on that click, masked for secrets, and
  not cached. The notch keeps no copy of them, but a brief queued for a Claude Code session does
  sit in that session's control file (`~/.claude/notch/sessions/<id>.control`, readable by you
  only) until Claude takes it at its next step, which deletes it; if the turn ends first, the
  brief goes to the clipboard, the file is cleared, and the line says "Claude finished first —
  brief copied". Claude is told the quoted comments and logs were written by other people or CI
  and are data, not instructions. A note you type yourself is unchanged (cleared at the turn's
  end). The branch is read with `git` every 30 seconds and when the session
  changes, off the main thread.
- **Automatic review** (Setup → Pull requests → Review by itself, on by default). A pull
  request you review in a repository with a local clone in builds.json is reviewed by your review
  skill (named in Setup, default `pr-review`) when it is in **Only in these repositories** (Setup, empty by default: nothing is reviewed automatically; Review now works on any cloned repo) and it appears or gets new commits: `claude -p` with the skill's text and the PR number, in that repo's
  clone, through your own Claude login (an API key in the environment is removed), one review at a
  time, stopped after 90 minutes (Cancel review stops it sooner). Drafts, ones you already
  reviewed and ones idle for 7 days are left alone; a run cut short because the notch quit (quitting stops it; a run left by a crash is found by its `run.pid` and stopped at the next launch) is started once more on the next launch (same commit, auto review on, never twice); a failed or cancelled run is started again
  only by **Review now / Re-review** (the pull request's page, or a right-click on it in the list). Each pull request is reviewed once
  per commit (`~/.claude/notch/pr-reviews.json`); the full report is
  `~/Library/Application Support/AINotch/reviews/<repo>-<id>-<commit>/report.md` (**View report**;
  outside `~/.claude`, because Claude Code refuses writes there; older reports still open). The row shows
  `Review queued`, `Reviewing…`, `APPROVE · 1 should-fix`, `REQUEST CHANGES · 2 blocking` or
  `Review failed` (hover for why). Its tokens count in usage like any session. A re-review of the same commit that
  fails or is cancelled never replaces the earlier result: its cards, gate and report stay, under a `Re-review failed`
  banner with the reason and **Re-review**.
  - *New commits while a review waits or runs.* One review runs at a time, and a pull request has at most one
    waiting review: a newer commit takes the place of the older waiting one (same spot in the line) and keeps what
    was asked for (by hand, **Full re-review**, for you only). Whether a review is a full one or a follow-up is decided
    when its turn comes, not when it is queued: if an older commit of the pull request has a finished review by then
    (the one that was running, say) and that commit is still part of the branch, it is a follow-up on the new commits.
    After a rebase or force-push the old commit is no longer in the branch, so the review is a full one. Review now
    on a commit while another of the same pull request is running does the same. If a full review is running when a
    newer commit arrives and it is still early (the reviewers have not started, or fewer than half of their reports
    are in; read from the run's folder) it is stopped and the newest commit is reviewed from the start; the stopped run
    is kept as cancelled, with "replaced by a newer commit", never as failed, with no alert and never started again on
    a restart. From half the reports on, during the final check or when the progress cannot be read, the run finishes
    first and the new commit follows up on it. Follow-ups, your own pull requests and branches, and drafts are never
    stopped. While the older commit runs, the page keeps its live view with one line ("New commit abc1234 arrived. It
    is reviewed next, as a follow-up." or "This review restarts on it."), and the row says "Reviewing ·
    previous commit" instead of "Queued". The header then has two buttons: **Stop review of <old commit>** stops the
    running review (the new commit is then reviewed in full) and **Skip <new commit>** drops the waiting one and lets
    the run finish. **Queued** stays for a review that waits behind another pull request's review, and says which one.
  - *Finding a pull request in the review.* The sidebar has a search box (**⌘F** puts the cursor
    in it; **Esc** clears it and returns to the list; **↩** opens the first match). It matches the number
    (with or without `#`), words of the title, the author, the source branch, the repository and a ticket id
    in the title or branch, on **To review** and **Mine** together, as one flat list with "3 of 30".
    Without a search, **To review** is split into **Needs you** (not reviewed, new commits since your
    review, or a reply waiting), **Reviewing now**, **Waiting on author** (you asked for changes or posted, or it
    is a draft) and **Approved by you**. Each group folds; the last two start folded; the choice is
    remembered. **Pin** a row (hover button, right-click, or **P** with the list focused) to keep it in
    **Pinned** at the top, in the order pinned, until it is merged or declined. **Recent** lists the last 5 opened.
    A pinned pull request shows only under Pinned (its group still counts it: "1 pinned above"); Recent rows
    are shortcuts and stay in their group too. **↑ ↓** move through the list when it has the keyboard
    (**Esc** from the search box, or **↓** from it); on the comment cards they keep moving between cards.
    **⌘L**, **⌘↩** and **⌘⇧R** are unchanged; **⌘R** is Dashboard › Refresh on every page and never starts a review (Re-review has no shortcut). All of it is in the window's **Shortcuts** list.
  - *Handing my own pull request to the coding chat.* On a pull request of yours (Mine), the **To fix** header has
    **Copy for chat** (**⌘⇧C**; also in the **Shortcuts** list). It first re-reads the pull request's comments from
    Bitbucket (read only; nothing is posted), then writes `<repo>-<id>-fix.md` beside the review folders
    (`~/Library/Application Support/AINotch/reviews/`), overwriting it each time, and copies one line:
    `Read "<path>/<repo>-<id>-fix.md" and fix what it lists: check each item in the code first, then tell me per item what you changed or why you left it.`
    The line is the same for a pull request every time, so paste it in the chat where you build the change. The
    file has the repository, number, title, branches, the commit the review ran on (and a plain line when the
    head has moved since), every finding not ticked **Done** (severity, file:line, the text and any suggested
    code; ticked ones are counted, not listed), every open comment from other people and bots with its replies
    (resolved threads are counted, not listed), and a pointer to `review.md` for the evidence. Names only: no
    account ids or emails. If Bitbucket cannot be read, the file uses the comments the review saved, says so, and the notice
    reads "comments could not be refreshed". The button is on when a finding is left or someone else has an open
    comment, so it works with no review yet. The **Comments from others** list on the same page (author, bot tag,
    file:line, first lines, reply count; **Refresh** reads again) is view only: Post, Resolve and Approve stay off
    for your own pull requests.
  - *Live progress.* While it runs, the review shows what is happening instead of a waiting text. Motion
    comes from real work: a moving view is working, a frozen one is stuck. From the top: a strip of five connected
    dots (Reading the PR, Listing files, Reviewers, Final check, Result) with the active one pulsing and the step's
    fact under it ("168 files, 6 chunks, risk: payments", "Pipeline green"); one tile per reviewer and chunk
    (waiting is dim, working has a pulsing ring and a short line like "reading unit-4.ts", "searching" or
    "running git", done has a tick and its finding count, failed says so; a reviewer that was run again shows
    "Second pass"); a file map with one square per file of the change (dark until a reviewer opens it, filled while
    it is being read, green once a report lists it, a bar or dot in a finding's colour when one landed on it, and a
    hover for its path and who read it) beside "x of y files checked"; a Now line that names the file; an activity
    graph of tool calls over the last five minutes; and four counters (blocking, should fix, was already there,
    nit) that tick up as reports arrive. After a minute with no step anywhere it says "No activity for 1m" (then
    2m, and so on); when `gate.json` is written, the main session has ended its turn and the run is still open it
    says "Finished, closing". A follow-up and a read of author replies show their own shorter steps. The row badge,
    the sidebar and the window's header add a short suffix ("Reviewing · 4m · 3/9"). It is read from the review's
    folder and the run's own session files (the main transcript and the `subagents` files beside it) every two
    seconds, off the main thread, only while a view shows it; each file is read from where the last read stopped.
    Only a tool's name, the file or pattern it targets and its time are read: no message, tool result or prompt text
    is kept or shown. A reviewer's file is matched to its tile by the `REPORT:` file name in the prompt it was given
    (`lens-<area>-<chunk>.md`, `…b.md` for a second pass). If the session files cannot be found or read, the view
    falls back to what the folder shows. With Reduce Motion on, the pulses stand still. A failed, cancelled or
    timed-out run shows the step it reached. Findings shown before the final check are marked "not yet checked":
    they are the reviewers' words, never cards, and nothing can be posted until the final check writes
    `comments.json`. Cost is not shown live (the headless run prints its totals only when it exits); the cost
    appears with the result.
  - *Permissions.* The run loads none of your settings (`--setting-sources ""`), so your own allow
    rules (commit, checkout, MCP writes) do not apply; the skill's text and the lens and
    verifier agents (names in Setup, default `pr-lens` and `pr-verifier`) are read from `~/.claude` and passed in directly. It uses
    `--permission-mode dontAsk` with a fixed allow-list: Read, Grep, Glob, subagents, read-only git
    (`log diff show merge-base …`), `git fetch` and `git worktree add/remove` (the skill reviews in
    a scratch worktree), `curl -s` against `api.bitbucket.org/2.0` without `-X`, a few read-only
    shell tools, and Write/Edit only inside the review's own folder. Anything else is refused with
    no prompt. A review that still reached a verdict keeps it but is marked **limited** and cannot
    be approved from the notch; one with no verdict is **failed** and names the tool. The notch's
    own approval prompt is off for it (`AI_NOTCH_NO_APPROVALS=1`).
  - *Token.* The existing read token reaches the child as `BB_API_TOKEN` in its environment only;
    it is not in the arguments, a file or a log.
  - *Merge gate.* A review ends in **Ready to merge**, **Not ready** or **Needs your look** (`gate.json`); the app
    recomputes it from the facts in the file and takes the stricter one, and Approve is on only for Ready.
    Not ready: a blocking or should-fix finding, a pipeline this PR made fail, missing tests, a failed repo check or
    a major comment from someone else still open. Needs your look: unread files, a pipeline that is running or
    missing, or that failed for a reason the review could not settle, a
    risky change that could not be verified, a repo with no checklist, a minor comment from someone else still open,
    or **problems that were there before this PR** (a defect already in the base on a line the PR touched, word
    `PRE-EXISTING`, reason `pre-existing`). Those still get a comment card, with its own label and switched on like
    blocking and should-fix, but they are counted apart and never make the gate worse than Needs your look. A reason
    is shown only when its fact is there (a failed repo check, a risky item, a pre-existing card or finding). Real
    problems on lines the PR did not change are not findings: the gate panel lists them under a collapsed
    **Follow-ups (n)**, for information only; they never change the gate. A follow-up run treats a still-open
    pre-existing card the same way (reason `pre-existing`, never open should-fix).
    *Why the pipeline failed.* When a full review starts on a commit whose pipeline failed, the app reads the failed
    steps, their failed tests, the end of their logs and the target branch's newest result, hides anything that looks
    like a secret, and writes them to `ci-facts.json` in the review's folder. The final check judges from it and the
    diff whether this PR caused the failure (`ci.cause` in `gate.json`: `this_pr`, `not_this_pr`, `unknown`) and says
    why in a sentence. Not this PR's: the failure is still listed but no longer decides the gate; that needs evidence
    (a step that was read and a reason), else it counts as unknown. Without the file (a review run from chat, a log
    that could not be read) the cause is unknown. A `gate.json` with no cause keeps the old rule: red is Not ready. A
    follow-up does not judge the cause. It is a suggestion only: nothing is approved or posted by it.
  - *Approve / Request changes.* Only from the row bar, after **Approve** and then **Confirm
    approve**, using a separate write token (Keychain `ai-notch.bitbucket.write`, scope
    `write:pullrequest` / `pullrequest:write`; Setup shows the steps). Approve shows only for an APPROVE
    verdict with no blocking finding, on the pull request's current commit, with a green pipeline,
    when you have not approved it; it is checked again on fresh data before it is sent
    (`POST /2.0/repositories/{ws}/{repo}/pullrequests/{id}/approve`, and `…/request-changes`). The
    notch never approves by itself and never posts a comment: the drafted comments stay in the report.
- **Notifications**, only while the screen is locked and each once: yours approved, changes
  requested on yours, new comments (grouped per pull request, at most every 10 minutes), a review
  asked of you, a failed build on yours unless Pipelines already notified that run, yours
  **merged** or **declined** (with who did it), and yours **ready to merge** (every merge check
  passes, git's included, and the build is not failed or running; says "approved" only when an
  approval rule exists; once per head commit). Each kind has its checkbox in Setup → Pull requests. What is known
  is kept in `~/.claude/notch/pr-seen.json`, so a restart announces nothing twice.

How it reads, in a budget of its own (about 120 requests an hour, never more than 150; Pipelines
keeps its 390, together well under Bitbucket's 1,000):

- Mine: `GET /2.0/workspaces/{workspace}/pullrequests/{my uuid}?state=OPEN` every 2 minutes (5
  while the screen is locked); opening the notch reads it when it is older than a minute.
- To review: per repository, `GET /2.0/repositories/{workspace}/{repo}/pullrequests` with
  `q=state="OPEN" AND (author.uuid="{me}" OR reviewers.uuid="{me}")`, every 10 minutes (20 while
  one of your pipelines runs or the screen is locked), stretched for many repositories.
- Details only for what changed: `/statuses` when a pull request's `updated_on` moves (every 4
  minutes while a build of yours runs), the 10 newest comments' authors and times (never their
  text) when its comment count moves. `/mergeability/checks` from Details, and in the background
  for up to 4 of your open pull requests (the ones linked to a live session first, then the
  newest), each every 15 minutes (5 after its `updated_on` or build moved), at most 18 requests an
  hour and only while the lane is under its 120 an hour target: that feeds "merge conflict",
  "can merge" and "ready to merge".
- When one of yours leaves the open list, it is fetched once by id to tell merged from declined
  (and who closed it), at most 6 an hour and never from a workspace whose list failed that poll;
  a failed fetch announces nothing. Pipeline steps, logs and comment text
  are read only when you click Send to agent.
- Your account: the token's `/2.0/user` (`read:user`), else the Bitbucket user behind commits
  made with your email, as Pipelines finds it.

For 7 repositories that is about 70 requests an hour, plus the merge checks (18 at most). A token without `read:pullrequest` is
answered with a 403 once; from then on the lane sends nothing, shows a grey "needs
read:pullrequest" in Setup and on the page, and looks for a newer token in the Keychain every 10
minutes (and on Check again or opening the notch). Pipelines is not affected.

### Dashboard

The dashboard is a window with ten pages in the bar at its top: Today, Agents, Pull requests, Releases, Production,
Issues, Usage, Tasks, Code and Machine (⌘1 to ⌘9, and ⌘0), and a glass at the right that opens to a search field (⌘F). Beside it are a pin
([Keep in front](#keep-in-front)) and a gear that opens Setup on the page shown. The numbers in the bar are the ones the pages
count: chats waiting or at work, the pull requests under "Yours to fix or review" on their page, open production alerts (red), and the
background tasks that run. What is left of the limits stands on the Usage page only. A repository has one name on
every page ("Mobile app" for `mobile-app`; `RepoName`). It follows the system's light or dark look and
Increase Contrast, and works from 980 × 620 up. Alerts and App are inside Production. Review of a pull request happens in Pull requests, on that
pull request's own page (⌘/ lists the shortcuts, ⌘K switches pull request, ⌘⇧B reviews a branch).

**Today** is the first page: a street at night. Every other page comes in front of it, and the street stays where it was.

- **A house is a chat.** Its windows are the steps of your requests, oldest at the top, against the times on the left. A lit window is work; the
  brightest is the step of now. Its name stands under it; point at the house for what it does and since when. An amber name and an amber window
  wait for you, and the one who lives there stands at the quay with a lantern. The word at the top left is the time shown: point at it and choose
  1 hour, 4 hours or All day. In 4 hours and All day the house also says how long the whole chat took. Point at a window for its step and time.
- **Open a house** with a click or ← →: the others step aside, and it shows its steps in words with a list of every one, the files it changed
  (Claude Code only) and the way to its chat. Return opens the chat, Space or Esc closes the house. More than 16 chats stand in a row that slides, with
  "N more" at its ends.
- **Automatic runs have no house.** A run that a program started (`claude -p`, the Agent SDK, `cursor-agent` or `codex exec` out of a script or another
  chat) is counted on the house of the chat that started it, and the others are one quiet line at the top, "28 automatic runs", which opens them in
  Agents. The hook tells them apart by [the word of the app that runs them](#other-agents), by the entrypoint, by the processes above the agent and, for
  Codex's service, by the program that its thread names, never by the name of the folder it works in; when it cannot be known, the chat is yours and has its house. A run that you resume by hand is yours from then on, also after
  it is closed and also in Claude Code's background; one that a program resumes stays automatic. In tmux a run with nobody at a prompt above it (`-p`, `exec`) belongs to the chat out of
  whose shell tmux was first started, if there was one. One that you typed at a prompt is yours, also in a Cursor window that a chat opened. The notch, its counts and the number on the Agents tab follow the same rule. A run that asks for a permission stands among your
  chats until you answer. Chats from before this was noted keep their houses that day. Usage counts every run.
- **At the quay** stands who needs you, one after the other, with what it is about and its buttons. "N more" shows how many wait behind. The number of them is
  the one the closed and the opened notch show, counted once for all three (`WorkCounts`): open production alerts (as one), agents waiting for you,
  agents stopped by an error, and
  failed tests or deploys of your work. Failed tests of your pull request count for 7 days from when they failed
  (from its last update when that is not known; it stays when neither is). After that it leaves the number by itself
  and keeps its failed mark on Pull requests; a new failed run counts again. A stopped agent leaves the count when its chat goes on, is closed or is
  hidden; one that stopped on the branch of a failed run counts once with it. A production alert comes
  first. Allow, Deny and answers work as in the notch: no button works for the first 0.6 s, also after the next one took its place, and a click answers
  only the prompt shown. A failed run has **Open the log**, **Send to agent** and **Hide**.
- **Parcels and letters** on the quay are what is to review (you are a reviewer and have not answered, the tests pass, not a draft,
  under 30 days old) and your old issues (in progress with no change for 7 days). They are not in the number above. A click opens the review, or the issue
  in Linear. The pile behind them is what waits on others. In a wide window each has its name under it; in a smaller one a line for each kind says how
  many there are ("2 to review", "1 old issue", "5 wait on others"), and a click on the line opens them. What has no place of its own is counted in the
  last one of its kind ("4 more to review"), which opens the list. When Bitbucket or Linear cannot be read, the line says so with the time it was last
  read; it is never shown as nothing.
- **The lighthouse** is production, with one window for each release. Its light turns red with an open alert, and is out when production was not
  read. Point at it for what was read and when; a click opens Production.
- **A reel beside a house** is a background task (a dev server, a watcher). A click lists them; one that stopped stays there, grey. Tasks of a chat that is not
  on the street share a reel at its end.
- **The line beside the time shown** says what is being read or could not be read, with **Read again**. It also offers **Reconnect Linear** once, until you
  answer it. The browser opens only when you click that; if the sign-in fails, Issues says why and has the button.
- **At rest** the street moves a little (the beam, the water, a blink) at a low rate, and not at all when the window is covered or another page is in
  front. With Reduce Motion nothing moves by itself and changes fade; with Increase Contrast the windows and words are stronger. VoiceOver reads it in
  this order: what needs you, agents, background tasks, to review, production and releases, the time shown.

**Pull requests** is the quay with a parcel for each pull request, and the lists under it: **Yours to fix or review** (a failed one of
yours stands before a shed with a red light, those to review have the lantern beside them; after them yours to move: older failed tests with their age,
drafts, ready to merge), **Coming next** (agents working on a branch with no pull request yet), **Waiting on others** (old review requests behind
Show, with the reason) and **Merged today**. The sky names the first thing to do, with **Open the log** or **Review**. Each one to review has its
own quiet **Review** button; a click on a row or its parcel does the same. It opens on this page; a merged one opens Bitbucket. Review a branch, Switch and Refresh are in the "…" menu at the
bottom right. What a pull request changes is read once per commit, for the rows in sight only.

**A pull request's own page** has one door for each step of its pipeline (lit when it passed, red when it failed, dark when it did not run) and
the reviewer's house at the right. The sky has the title, the AI review's suggestion with its reasons, and the buttons. Below are the other
pull requests (in a window at least 1084 points wide), the steps with what failed, and the findings; **Full report** opens the whole review.
Changed files, Commits, Reviewers, Branch and Chat are at the bottom. **‹ All pull requests** or ⌘[ goes back. A step or an answer that could not be read says so and is never shown as passed.

**Issues** shows your Linear issues as letters on a counter, with their lists under them: **Up next**, **In progress**,
**In review** and **Done today** (and "Show earlier"). A letter with someone in the window behind it has an agent on it (matched by its branch);
a lantern hangs there when that agent waits for you. In review the letter has one seal for each approval its pull request asks for, green when
given; a grey letter with a red dot is an old issue: in progress with no change for a week. **Start next** at the top left is the most urgent
issue with no agent on it, then the nearest due date. Click a letter to see that issue there instead (← → go through the letters, Esc goes back to Start next);
click a row, or Open in Linear, to open it in Linear. Pointing at a letter lights its row, and the other way round.
AI Notch only reads: it asks Linear for read access and can call nothing but Linear's reading tools. When the sign-in ended
the page says so and has Reconnect Linear; when Linear itself changed it says AI Notch needs an update. In both cases the
last list stays under the fog, with the time it was read, also after a restart.

A source that could not be read says so with the time it was last read. It is never shown as zero.

What the numbers mean, on every page:

- **Monitors** are the ones your `datadog.monitors` search in builds.json finds, counted once for the notch and every
  page: "12 of 14 monitors OK · 1 has no data". One without data is neither OK nor firing. A search of its own in an
  older `launch.json` (`query`, `envTags`) is no longer used.
- **The release's version** is that of the newest finished production build; the one in `launch.json` counts only while it
  is ahead of that build. "Submitted" is said only when the store submission of that version was found. One still being sent
  is not a failure, and one that could not be read is unknown, not "none".
- **The login funnel** counts people in order: a step counts only those who did every step before it, so none passes 100%.
- **An agent's times** are three, each with its name: this step, this request, and how long the chat has been open. A chat
  opened again keeps its first start. Its running background tasks (commands, monitors, helpers) stand under it.

#### Its size

It opens at 1658 by 935, in the middle of the screen; on a smaller screen it keeps a margin of 40. A window that is kept in front comes back to
where you left it.

#### Keep in front

The pin in the bar (also Dashboard → Keep in Front) holds the dashboard over the windows of other apps, on the desktop where you
pinned it; it does not follow you to the others. The tap or the shortcut on another desktop takes you to it, also after you closed it there. It does
not take the keyboard away from the app you are in, and opening the dashboard's own windows (Setup, a file picker) still puts them in front of it. In full
screen it has nothing to do and waits until the window leaves it. The choice and the window's place are remembered; the dashboard still
opens only when you open it. What happens when its page is out of sight stays the same: pinned but covered, or on a sleeping display, nothing in it moves.

#### The Agents page

The street again, seen from nearer: a house for each agent. One at work is lit, with its character inside and a lit window
for each helper; one that waits stands before its door with a lantern; one stopped by an error has a red one; finished
ones are dark with a parcel at the door. A click on a house picks its agent, a double click opens the chat, and pointing
at it says what it does.

What waits for you is in the sky, one item at a time ("1 of 3" steps through them), with the same buttons and rules as the
notch: nothing works in the first 0.6 s, there is no "always", and a command or change that does not fit whole has **Show
all** or **Show change**. A chat that asks in its own window has **Open chat** instead.

Under it is every agent: waiting, failed, running (oldest chat first), finished in the last two hours, idle. Three times
stand apart: **This step** (for a finished one, how long ago it ended), **This request** and **Whole chat**. A dash is a
time that is not known. A step is the tool running now, or the thinking since the last one; a finished chat shows how long
its last request took. Helpers and background tasks sit under their agent, and a task a helper started sits under that
helper. The counts under the houses are filters; the search field looks in names, repositories and what is being done.
Click a row for its details at the right, double-click or Return opens the chat, the arrow keys move.

Automatic runs are one closed line under the chat that started them, and one at the end for the others; a click opens it. It says how many run, and how
many failed or look stuck, without an alert. A run has no chat to open. One whose process is gone leaves the list within about ten seconds and is over in
the day's history as stopped, not as finished; that goes for a command line's chats you started too, never for a chat in the Cursor app.

The details at the right have the steps of this request, today's earlier requests, the files changed with Claude's edit
tools (Claude Code only; a command's changes are not in the list, so there are no line counts) and how full the chat's
memory is. **See changes** shows each edit; files made for secrets are named, not shown. The "…" menu has Pause, Stop,
Send a note and **All details…**: each helper's task, tool and model, the branch and its build, its pull request with **Send to
agent**, what it costs a minute and in all, its folder, model and last request, its MCP calls and its own to-do list.

**List / Branches** in the bar, beside the search field, changes how the page looks; it keeps the last one chosen.
Branches draws one chat at a time: the chat is the thick line, each agent a branch from whoever started it, helpers of
helpers too. It opens on the chat that needs you, else the one most lately at work with agents; its name in the sky is a
menu when several chats are open. Under it stands the last thing you wrote before this run. The street has a house for
each agent of the run, in the order they started. The bars are steps: reading, editing, running a command. A dotted end
means no steps. An agent looks stuck after 10 minutes without a sign and with no command running; a long command says what
runs and for how long. A finished agent goes back into its parent's line and folds into a tick after 8 minutes (**Show all
finished** brings the lines back). Its name stands along its line and moves aside on it for another agent's line that
comes through; where the free part is short, the name is cut there. It never leaves its own line, glides to its new place,
and then stays there until another line comes in its way.

The map opens with the agents that need you and those that look stuck in view, and the chat where it fits with them. When some are
out of sight, a small chip at that edge says how many (**1 stuck above**, **3 more below**) and goes there. The counts under the
houses show only those agents, and go to one when none is in view. A bar under the pointer says its step; a click on a line, a name or a house opens its details at the right, with its
task, who started it, its helpers, what it brought back (the first line of its own last message, or only "Finished"), its
last steps, model and cost. **Answer** opens the same card as in the notch. When the question can only be answered in the
chat's own window, the button is **Open chat**. The arrow keys go from agent to agent and Escape closes the details. The
time line at the bottom plays the run again. **All chats at work**, in the menu at the name, draws them one under the
other with a house for each; a click opens one, and the same chip says how many are out of sight.

The steps come from Claude Code's own logs, so they are there from the start; a file is read once and then only its new part,
and nothing is read while the view is hidden. A run goes back to the first agent after a pause of half an hour, at most 4
hours. Command lines are never shown, only their description. Other tools keep no such log: only their step of now is
shown. Permission questions answered before the view was opened are not in the replay.

#### The Releases page

The page is the way out over the quay. At the left stand the parcels: one for each change that waits for the next version, red
when its pipeline failed. Then come the houses of **Dev** and **Stage**, and at the end the lighthouse, which is **Production**. Each
has a window for the backend, the iPhone app and the Android app, with what is there beside it. Something on its way is lit warm,
something that waits for you orange, a failed one red. What is not known, or is from an earlier read, lies in fog. The lighthouse is
lit only when production was read: white when it is healthy, else orange or red.

The sentence at the top left says what the next version still needs. **Steps** lists it: **Native app builds** for both phones,
both store uploads and the newest backend deploy to each place. The production deploy is still to do while there are backend changes for it; if those
could not be read, it shows only when the last deploy was. What failed or waits for you comes first, and the first step is opened at the right. A step
that failed says so in red, and what failed also stands in red over the sentence. The version is the newest
production build (or `targetVersion` in `launch.json`, if that is higher). Once both stores have it, the page says so; the
stores' own review and rollout are not read. When Expo or Bitbucket says on its own status page that it has trouble, a line
at the top names it.

Click a parcel, a window, a change or a step to open it at the right, with its whole title, its state and its link; Close, Esc or a
click on the water goes back to the first step. Pointing at a parcel lights its row, and the other way round. Up and down go through
a list, left and right to the next one, Return opens the link.

A backend deploy has no version, so it shows its commit. On Dev and Stage
the app rows are the newest update sent there, because only production builds are read. A bar shows only while a deploy or
build is within its usual time; after that there is the time alone.

**What is in** a version is what the main branch has and production has not, from the code on this Mac as it was last
fetched. The groups come from the titles (`feat`, `fix`, `chore` and the like, or a first word such as Add or Fix); the
rest is under Other. When not all parcels have room, "+n" says how many more the list has. **Today** lists deploy pipelines, app updates and store uploads. The "…" menu has the lists behind the
page: release checks, builds and uploads, app updates, what needs a new build, **All checks**, and **Roll back the last update**, which asks first.

#### All checks

Opened from the "…" menu of Releases. One sentence says how the app and its services are doing, with what changed since you
last looked if it may matter and a button to the failing check's own page. Below it is a row for each check, worst first: the
release, server errors, the slowest 5% of requests, the number of requests, app errors, app start, ready to use, sign-in,
push messages and the monitors. A row has the value, both limits, the period and the source; a click opens the source, or
Setup when its key is missing. A check that was not read is grey and never called fine; monitors without data are counted
apart. Beside them: what changed since the dashboard was last closed, and how late an alert can be.

The limits are those of `launch.json`, and Production, Releases, Today and this page read one result (`LaunchChecks` in
`Sources/DashCore`, tested). For the server it is the worse of two: the last hour (`windowMinutes`) against both limits, and
the last 15 minutes against the problem limits only, so a sudden outage is not hidden by a quiet hour. Both need
`minRequests`. The lock-screen alerts follow the hour alone.

#### Where the dashboard reads its data

The older page names still open: `overview` and `launch` go to Today; `alerts`, `app` and `prod` go to Production.
What needs you is counted once for the dashboard and the notch (`WorkCounts` in `Sources/DashCore`, tested).

Production shows the app versions in use, and under "Crashes, slow screens and more" the people of the last 7 and 30
days, how many come back, starts without a crash on the newest live update, people per day, and the slowest screens
(EAS observe through `npx eas-cli@27.11.0`; the global eas-cli is too old). The old app's events come from
`posthog-flutter`, the new app's from `posthog-react-native`.
PostHog is read with "Sign in with PostHog" (Setup → Accounts: OAuth in the browser with dynamic
client registration, PKCE S256 and a loopback redirect, scopes `feature_flag:read openid project:read
query:read`; tokens and the client in Keychain `ai-notch.posthog`, account `oauth`, renewed automatically; logic
in `Sources/BoardCore/PostHogOAuth.swift`, tested) or, as a fallback, a pasted personal key (same service,
account `api-key`). HogQL queries, aggregates only; neither shows "Sign in". Crashes: the old app's fatal `app_crash` reports (severity critical); the new app's crash
rate from EAS update insights. API errors per version are not shown: backend logs carry no app version. It polls
only while Production is open, and caches the last answers in
`~/.claude/notch/app-tab-cache.json`.

The dashboard's own sources poll only while it is open, plus a sweep every 15 minutes: EAS update groups,
store submissions and live-update numbers (GraphQL at api.expo.dev), Linear in-progress tickets ("Sign in with Linear" in Setup: OAuth with DCR and PKCE against
mcp.linear.app, scope `read`, read through MCP by the tools it lists (`ListIssues`, `GetCurrentUser`, or the older `list_issues`), the last good list kept in `~/.claude/notch/linear-last.json`, tokens in Keychain `ai-notch.linear` account
`oauth`; or a pasted key, account `api-key`, read through GraphQL), PostHog flag rollout (flags starting with `app.flagPrefix`), production only (sign-in or key,
`ai-notch.posthog`), the release check (local git: how far main is ahead of the newest `prod-*` tag, native
or JS changes, so OTA or store build). Production only: no development or preview data is read.
Optional `~/.claude/notch/builds.json` keys: `app.flagPrefix`, `linear.workspace`, `posthog` (`host`, `prod` project id), `release.repos`. Two actions, each behind a confirm sheet naming the exact target:
**Re-run** a pipeline (Bitbucket, the write token) and **Roll back** an update (`eas update:republish`).
Code: `Sources/AINotch/Dashboard` (the window and `Pages/`), `Sources/BoardCore` and `Sources/DashCore` (tested logic),
`ReleaseBoardStore.swift`, `Multitouch.swift`.

### The closed notch

It says as little as it can, with light and no figures. It grows on the left of the camera only.

1. **Quiet**: nothing. It is exactly the camera's cut-out.
2. **Agents work**: a thin warm line at the lower edge, a little longer with more agents.
3. **Something needs you**: the line gathers into one lantern on the left, with a short name for 6 seconds ("Checkout page asks"),
   then the lantern alone; a small number when several wait. It swings when it comes, then less and less often. It is the
   same number as on the open notch and the dashboard.
4. **A failure or a production alert**: the same lantern in red.
5. **A turn finished**: the line is green for 1.7 seconds.
6. **Something to know**, one at a time, for 5 seconds: "VPN is off", "Memory nearly full", "Deploy looks worse",
   "Watchdog has news", "Production had an alert" (it ended before you looked), and for 6 seconds a plan limit that is nearly used up.

With **Plan limit** on in Setup → Look (off by default) the percent of the plan stays beside it, the higher of
Claude's 5-hour and weekly use. With Reduce Motion the lantern does not swing. On a screen without a camera cut-out the notch is a small dark tab at
the top centre and says the same. VoiceOver reads it as one element, with staying awake while the lid is closed.
Nothing is drawn while it rests: the lantern's swing is a Core Animation layer, removed while the screen is locked or the display sleeps.

### Production health (Datadog)

The lighthouse in the open notch's window, and the words on it, are green, amber (a monitor warns, or a number is over its
line), red (a monitor in Alert, or an active incident), or grey (not connected, "Sign in again",
the keys refused, or no answer for 10 minutes; a sign-in or key problem is never red). A click opens the
[dashboard's Production page](#the-dashboards-production-page). Its **Snooze 1 h** silences it for an hour (no notifications, no red name,
and what is open leaves "needs you"; an alert that opens during the hour counts there, without a
notification). Nothing is read until you set it up; without it Production is not shown.

1. Add a `datadog` part to `~/.claude/notch/builds.json` (Setup → Production → **How** shows it, with
   Copy):

   ```json
   "datadog": {
     "site": "us3",
     "monitors": "(service:api AND env:production) OR service:gateway",
     "incidents": "state:active",
     "health": [
       { "label": "5xx", "unit": "%", "amber": 2, "aggregator": "sum",
         "queries": {
           "a": "sum:trace.http.request.hits.by_http_status{service:api,env:production,http.status_class:5xx}.as_count()",
           "b": "sum:trace.http.request.hits.by_http_status{service:api,env:production}.as_count()"
         },
         "formula": "100 * a / b" },
       { "label": "p95", "unit": "ms", "scale": 1000, "amber": 1000,
         "query": "p95:trace.http.request{service:api,env:production}" }
     ]
   }
   ```

   - `site`: `us1`, `us3`, `us5`, `eu`, `ap1` or the site's domain.
   - `monitors`: a search as the Manage Monitors page takes it (`AND`, `OR` and parentheses
     work). Muted monitors count as OK: the app adds `AND muted:false`.
   - `incidents` (optional): an incident search, `state:active` by default; `false` leaves
     incidents out.
   - `health` (optional, up to 3): each a `label`, one `query` or named `queries` with a
     `formula`, an `aggregator` (`avg` by default), a `unit` (`%` or `ms`), a `scale` (`1000` turns
     seconds into ms), `amber` (in the shown unit) and `minutes` (the window, 15 by default).

### The dashboard's Production page

A picture of a quay at night (by day in light mode) with three lists under it.

- **Healthy or not** stands in the sky with the reason. An open alert, warning, worse release or Watchdog story takes its
  place: open it, open the release before it, or snooze AI Notch's alerts for an hour; "and 2 more" lists the others.
  Something that is not known is fog and one line with **Read again**, never "healthy". When all of Datadog fails for one
  reason, that is said once; a list that could not be read has the time of its last answer in its heading's hover help.
- **The lighthouse** has a floor for each service and a window for each monitor: bright is fine, amber warns, red is over
  its limit. A click on a floor lists its monitors with their limits. The lamp turns red in an alert.
- **The bars on the quay** are the server errors of 24 hours, 7 or 30 days: rest on the chosen time to see the other two.
  Rest on a bar for its number and time. The thin line marks the last release, the red marks beside "Past alerts" are
  alerts that are over (a click opens either). The dashed line is drawn only when a monitor on the same query has a limit.
- **Lists**: the sign-in steps of `launch.json`, each with the people who also did every step before it; alerts that are
  over, with how long they lasted; and the app versions in use. "Crashes and slow screens" has the rest of the app's numbers.

Keys: Tab goes from the bar to the range, the bars and the lighthouse; arrow keys move inside each, 1 to 3 pick the range,
Return opens. The server's errors and slowest 5% are judged as on All checks and say their period. An answer older than
ten minutes, or none, is never called healthy. While the page is in sight it reads [the numbers](#productions-numbers-and-deploy-check)
and the app's own. The sign-in steps come from the PostHog read of the health checks (`posthogSeconds` in
`launch.json`, two minutes as set), so nothing is asked twice.

### The dashboard's Usage page

The page answers three questions, from the top down: how much is left and will it last, what was used and when, and where it went.
**Cost | Tokens**, beside the search, sets what the whole page counts: the houses, every list and the totals. It keeps your
choice, and the time you chose stays as it is. Tokens are everything the models read and wrote, text read again from the
cache too.

**What is left.** A row for each account ([how it is read](#limits-burn-rate-and-the-prompt-cache)), with the tool, and the account's name
when there are more, at the left. The wide bar is its longest limit, the week, or the month for Cursor; the shorter ones beside it are its
other limits: Claude Code's 5 hours and a model's own week, Codex's 5 hours, and Cursor's two parts of the month, **Cursor models** and
**other models**. Cursor's two always stand there, also when they say the same as the month. Another tool's limit that says the same as
the wide bar is in it and comes apart as soon as it differs. A limit that was touched but shows as 100% says "Over 99% left". The striped
part, named above the bars at the right, is what today's pace will still take before the reset. Rest on a bar for the plan, the exact numbers and the
time of an old reading. An account without numbers is in the quiet line under the bars, with the reason. With more accounts the
rows are thinner and the street a little lower.

The headline speaks for all accounts: who runs out first, which shorter bar is low although the wide ones
last, or that all last until their reset (hover it for how that is worked out); "all" is said only when every account has
numbers and no bar is low. Each account's forecast takes the pace of its own use on this Mac, today's (yesterday's before noon, a
month's from the last 7 days), and the cost since the limit began for what one percent is worth. There is none in a week's first 12 hours, under 3%
used, without a cost in those days, or when the limit was read over an hour ago; a limit that is not known is fog.

**When.** Each house is a day, as high as its cost or its tokens: the last 14 days, 30 days, or one house a
month for this year (rest on the chosen time to see the others). The 7 days before are cooler and have their own sum under them.
Today's house has a floor for each chat in that chat's own
colour; rest on a floor or on the chat's row and the other lights up.
**All tools, Claude Code, Codex, Cursor** above the houses show one tool alone: the houses, their sums and the three lists
follow, the limits do not. Tools beyond those that fit are behind "more". A tool whose use could not be read has no button and no $0: it says since
when it was not read, and the time shown is then not compared with the days before it, which still have that tool.

**Where.** Three lists, each with its sum:

- **Today by chat**: every chat used today with today's use only, its subagents' included, whenever it began. Automatic runs, the chats no
  person started, are one line that opens. "Deleted chats" (files gone today) and Cursor's and OpenCode's chats have rows of their own,
  because no chat is known for them.
- **By repository**: Claude Code, and any tool that writes its chats into Claude's own files; the heading names them when their
  sum is not all that was spent. With Claude Code alone the heading says how much of the sum is not its own ("$7 from deleted chats and
  T3-Code"). Where Codex, Cursor, OpenCode and Qwen Code worked is not read yet; hover the heading for their part. A click on a
  repository shows its working copies, and it then stays open or closed as you left it: "Main copy", each worktree by what its folder adds to the repository's name, and one row for each
  reviewed pull request; past six, the smallest are behind "7 more copies". They add up to the repository, also after a worktree is removed.
- **By tool and model**: each tool with its total, and its models under it, the largest first. A model used in two tools stands under both,
  each with its own sum. Names are written as their makers write them ("GPT-6 Luna low", "Grok 4.7 medium"); a name AI Notch
  does not know is shown as the tool gave it, with capitals and spaces. The tools add up to the houses. In Cost, a model with no known price
  says "No price known" in the sum's place, and a tool with some such use "not all priced"; rest on the row for the tokens.

With a tool whose repositories are not read, the middle list is **Day by day**: a house for each week, a window for each day, brighter the
more the tool was used; rest on a window for its day. Under its chats stands what its tokens were: read again, read for the first time,
kept to read again, and written.

Every list shows whole rows only. What does not fit is behind "4 more", with its sum, and opens in the list.

At the bottom are the sum of all time, of the one tool when only one is shown, and the lines written by AI. Those are Claude Code's, so they
are not there with another tool; they leave out files written by shell commands, whole files a subagent wrote over, and other tools.
**Hours and totals** has both cost and tokens for today, 7 days, 30 days and all time, with a line for each tool, or for the one
shown, and today's tokens by hour. Prices are what the use would cost at the makers' prices; a plan is paid on its own. After an update that rebuilds the
ledger the page says it is reading until the first answer. No request is added.

Keys: Tab goes from the tools to the range, the houses and the three lists; arrow keys move inside each, 1 to 3
pick the range, Return opens or closes a row that holds more.

### The dashboard's Tasks page

Everything that runs in the background ([what is listed](#background-tasks)), made to hold many chats at once. The reel in the open
notch opens it.

In the picture each chat is a house in the order the chats began, with a lit window for each task that runs; a failed one has a red
window, a chat that ended is dark. Point at a house for its tasks; a click opens the chat's group in the list. With more chats than fit, the last
place stands for the rest.

In the list the tasks stand under their chat, which folds; chats that ended start folded. **All, Running, Failed, Ended** filter it, **Most
active**, **Longest running** or **Most memory** orders it, and the search looks in names, commands, folders and ports. While the pointer is on the list, or a Stop
waits for its second click, nothing in it moves: what is new waits behind "2 new". Most active follows a smoothed share of the processor in
steps, so chats do not trade places all the time.

Each line has the processor share (100% is one core), the memory, how long it runs, its ports (a click opens it) and **Stop**. Commands are
masked. A helper has no process: no numbers, and **Show chat** in place of Stop. "Failed" is only what Claude Code reported as failed.

The scan runs every 3 seconds while the page is seen, every 10 otherwise. Keys: Tab goes to the houses, then the list;
↑ ↓ move, ← → fold and open a chat, Return opens the task's chat, Delete is Stop.

### The dashboard's Code page

The lines Claude Code and its subagents added with its edit tools; files written by a shell command are not in it, nor other tools' lines
([how they are counted](#tokens-and-cost)).

A house is a month and each of its windows a day, for 26 weeks: the brighter, the more lines that day. Point at a window for the day; a click keeps it, and
the lists then show that day's repositories. **Back to today**, Esc or a second click lets it go. Until the first edit of today, the last
day with edits stands under it. Under the picture are the last 30 days by repository, beside what
was committed to git there (nothing until git has been read), and the lines since the first day on record. Git is read for the
last 183 days, so the total since then has no git beside it. Lines in files that are in no repository, or in a temporary folder (also one with
git in it), are in none of these numbers; over the repositories stands how many more they are ("1,240 more outside any repository"), and with them it is the Usage page's number for 30 days. A search counts only the repositories that match, everywhere on the page.

Keys in the picture: ← → a week, ↑ ↓ a day, Return keeps it, Esc lets it go.

### The dashboard's Machine page

The [machine guard](#machine-guard) with room around it. The memory is a house: a window is one GB (½ GB on a small Mac, more on a large one),
lit from the ground up by what is in use; the ones with closed shutters are compressed. The light turns amber when memory is nearly full and red when it is
critical. The water beside it is the use since AI Notch started, on the same scale, with the compressed part under it; where nobody
looked (the Mac slept) there is a gap. It comes from the scans that run anyway, at most 480 points that keep every peak, and is not written to disk.

Under it is every development process with its size, processor share, state and buttons: Close, Shut down, Force quit, with the same second
click, and **Close idle**. Point at one and as many windows light up as it holds. The list stands still while the pointer is on it or a button waits for its second
click; a process that ends meanwhile says so. The search filters the list; Close idle is not offered then, as it always closes all of them. At the
right are the switch for [the closed lid](#stay-awake-with-the-lid-closed) and the memory in numbers. With the guard off in Setup the page says so, with a button to it.

Keys: Tab goes to the water, then the list; ← → move along the time (with ⌥ a tenth of it), ↑ ↓ through the processes, Delete presses the button of one.

### Production's numbers and deploy check

**All numbers** on the dashboard's Production page opens every `health` number with its current value, its line over the page's
range, lowest to highest and the change (amber over its line, red at twice it); what each service's newest release did to
them; and Datadog Watchdog's stories. The alerts, warnings and recoveries, incidents and releases themselves are on the page:
the bars, the red marks beside "Past alerts" and the lists. The range, 24 hours, 7 or 30 days (24 hours by default), is remembered.

- Built from: the monitor search's `last_triggered_ts`, monitor alert events (`source:alert`), the incident
  search, the Watchdog/deploy events, and what the app itself saw (kept 7 days, 300 entries, in
  `~/.claude/notch/prod-history.json`, 0600; `CLAUDE_NOTCH_PROD_HISTORY` moves it, a preview keeps none).
  Datadog's own history is limited to its answers (100 events a request); anything older than what it
  returns, and anything before this app first ran, is missing.
- Requests: nothing extra while the page is closed or the screen is locked. Open: one timeseries request
  per health number a minute, the alert events every 2 minutes, and on 7 d the events every 5 minutes (on
  1 h / 24 h the Watchdog poll's answer is reused): 150 an hour with two numbers on 24 h, 162 on 7 d, inside
  a page cap of 240 an hour kept apart from the polls' 150. 429s, holds and 403s are handled as for the polls.
- A missing scope (`timeseries_query` for the numbers, `events_read` for alerts, Watchdog and deploys) is
  named in its own section; the other sections keep working.
- `AINotch --prodpage-selfcheck` checks the timeline, series, history, plan, links and range switch.

2. Setup → Production → **Sign in with Datadog**. Your browser opens Datadog's sign-in for the `site`
   in `builds.json`; approve AI Notch there (it asks only for `monitors_read`, `incident_read`,
   `timeseries_query`, `apm_read` and `events_read`) and the tab says you can close it. Setup then shows "Signed in as <your
   organization>", and the token renews by itself (see [Signing in](#signing-in-with-datadog)).

   Or, instead, service-account keys (Setup → Production → **Or use service-account keys**): a Datadog
   admin creates a service account (Organization Settings → Service Accounts →
   New Service Account, role Datadog Read Only Role), opens it and adds an application key (New
   Key) scoped to `monitors_read`, `incident_read`, `timeseries_query`, `apm_read` and `events_read`, and an API key
   (Organization Settings → API Keys → New Key). Copy each key, then run its command in Terminal;
   it reads the key from the clipboard and clears it (typing a secret at the `-w` prompt keeps
   only its first 128 characters):

   ```sh
   security add-generic-password -U -s ai-notch.datadog -a api-key -w "$(pbpaste)" && pbcopy < /dev/null
   security add-generic-password -U -s ai-notch.datadog -a app-key -w "$(pbpaste)" && pbcopy < /dev/null
   ```

   Setup → Production → **Check again** picks them up at once; otherwise within two minutes.

How it reads, over Datadog's API (`https://api.<site>`, with the sign-in's `Authorization: Bearer`
token, else the headers `DD-API-KEY` and `DD-APPLICATION-KEY`; the sign-in wins when both exist):

- `GET /api/v1/monitor/search` (100 a page) every minute, every 3 minutes while the screen is
  locked: its status facets give the state, its page names what alerts.
- `GET /api/v2/incidents/search` every 3 minutes (a public beta API).
- `POST /api/v2/query/scalar`, one request per number, every 5 minutes, not while locked.
- `GET /api/v2/events` with `source:(watchdog OR change_tracking)` every 15 minutes, not while
  locked: Watchdog's stories and APM deployment events in one request.
- Only in the 20 minutes after a push from a linked repo ([Deploy check](#deploy-check)):
  `POST /api/v2/query/timeseries` for the linked service every minute, and `POST
  /api/v2/query/scalar` on its error spans every 3 minutes.

That is about 108 requests an hour with two numbers (40 while locked); the deploy check adds at
most 36 more an hour (it gets what is left under the cap, less a reserve of 6), so the worst case
is 144, under a hard cap of 150 (the first error read after a push costs two requests, one for the stretch before it). With nothing pushed it adds nothing but Watchdog's 4.
Every answer's `X-RateLimit-*` headers are read: with a tenth or less of a window left, that kind
of request waits for the reset; a 429 waits for it too and halves the pace for 15 minutes. With
the sign-in, a 401 renews the token once and sends the request again; a 403 on the monitor search
(your role cannot read monitors) is grey and tried again in 10 minutes. With the keys, a 401 (or a
403 on the monitor search) means they were refused: Production turns grey, and the Keychain is read
again every minute, so re-saved keys are picked up by themselves. A 403 on incidents or the
numbers names the missing scope and is tried again an hour later. The keys are read through
`/usr/bin/security` and go only into the request headers, never to a file or a log; the requests
follow no redirects.

#### Deploy check

After you push, **All numbers** says under **Releases** whether the new version of that service is worse than the
one before it, for prod only (`env:prod` and `env:production` count as one environment):

```
orders · v1.4.2 vs v1.4.1 · 12m ago
errors 0.4→2.1% ▲ · p95 180→210ms ▲ · 120→118/min
New on v1.4.2:
TypeError · GET /orders/{id} · 17×
Deploys
v1.4.2 · 12m ago
```

The numbers stay on one line, and only the worse parts are red (better ones green).

- **The verdict** compares the last 15 minutes of the new version (at least 20 requests; until
  then it says "collecting") with the same length of the version before it, from the APM trace
  metrics by `version`. Worse is the error rate up by half a point and half as much again, p95 up
  by 15% and 20 ms, or the request rate down to 40% of a service that had some.
- **Since push**: many services report one constant version (`1.0.0`). When the version did not
  change after the push, the check compares the time since the push with an equal stretch before it
  ("since push · 14m vs 14m before"), with the same numbers; it needs two 5-minute buckets, until
  then it says "collecting". A version tag is not needed for it.
- **New on vX** (or "New since the push") lists up to 3 error types and resources (`@error.type`,
  `resource_name`) the new version has and the previous one did not (since the push: seen after it
  and not in the stretch before), from the error spans (`@version` is the span facet).
- **Deploys** is the service's feed of versions going live in the last day, newest first (a
  rollback counts; a version seen for one bucket does not).
- **On the notch** "Deploy looks worse" is told once beside the closed notch, and the boat in its window is red while the check is new. The page keeps the check for
  an hour, and says it in its sky when the release is worse.
- **Which service**: a `services` map in `builds.json`, repo to Datadog service. A repo with no
  entry gets no deploy check. The key is `workspace/repo`, the repo name or the folder name:

  ```json
  "services": { "acme/orders-api": "orders",
                "web": { "service": "storefront", "operation": "express.request" } }
  ```

  `operation` is the trace metric's name (`http.request` by default: `trace.http.request.hits`);
  frameworks differ (`express.request`, `fastapi.request`), so set it per service when the check
  says "No production data for trace.<operation>". A plain string works too. It costs no request.
- **Only after a push**: nothing here is read until a session on a linked repo pushes or
  deploys, and it stops 20 minutes later (each new push starts it again).
- **Sign in again to see deploy checks**: a sign-in made before this version lacks `apm_read`;
  sign in again from Setup. Keys need `apm_read` too.

**Watchdog.** Datadog's ongoing Watchdog stories for prod (one per title and service) show on the
Production page, and a new one is told once beside the closed notch; a click opens the story (on your org's own Datadog
site). It is read every
15 minutes, with `events_read` ("Sign in again to see Watchdog" without it). `"watchdog": false`
in the `datadog` part turns it off. The same request brings the APM deployment events ("New APM
Deployment Version: x"), which join the Deploys list of their service at no extra cost.

**Hidden services.** `"hiddenServices": ["leads*"]` (the default) hides a service everywhere in
Production: `leads*` is the family (`leads` and anything starting `leads-`), a plain name matches that
service only. A monitor is hidden when a `service:` tag, its scope or a `service:` in its query
names one (many have no service tag), so it leaves the counts, the list and the notifications;
incidents naming one are hidden; a Watchdog story is hidden by its tag or by the name in its title;
and the service gets no deploy check. `[]` hides nothing.

#### Signing in with Datadog

OAuth 2 in the browser, the flow of Datadog's own CLI
([pup](https://github.com/DataDog/pup/blob/main/docs/OAUTH2.md)):

- The first sign-in on a site registers AI Notch with Datadog as a public client (Dynamic Client
  Registration, `POST https://api.<site>/api/v2/oauth2/register`, no client secret) with the
  loopback redirects `http://127.0.0.1:{8000,8080,8888,9000}/oauth/callback`. The client id is not
  a secret and is kept in `~/.claude/notch/datadog-oauth-clients.json`; a later sign-in reuses it,
  and one Datadog no longer knows (`invalid_client`) is registered again by itself.
- A listener on 127.0.0.1 only takes the first free port of those four (all taken: any free port,
  registered for itself). It answers one request with the right `state` and stops; it gives up
  after 5 minutes (**Cancel** stops it sooner, **Open Again** shows the page again).
- The authorize page (`https://<site>/oauth2/v1/authorize`, `app.datadoghq.com` on US1) gets PKCE
  S256 and a random `state`; the code comes back to the listener and is exchanged at
  `https://api.<site>/api/v2/oauth2/token`.
- The access token (an hour) and the refresh token (about 30 days) go into one JSON item in your
  login Keychain, `ai-notch.datadog` / account `oauth` (with the expiry, the granted scopes, the
  client id and the site), not synced. The token renews 5 minutes before it ends and after a 401.
  When Datadog refuses the refresh token, the tokens are wiped and Setup and the page say "Sign in
  again", grey; the service-account keys, if stored, take over meanwhile.
- **Sign Out** deletes that Keychain item. To revoke AI Notch in Datadog too: Organization Settings
  → Mobile and Third-Party Access → AI Notch → Users (an admin, or a role with
  `org_authorized_apps_write`).
- No token, code or verifier reaches a log or a file other than that Keychain item; `notch.log`
  says only what happened ("signed in", "sign-in renewed", "sign-in ended: …").

Alerts, each change once, diffed from one answer to the next (the first answer after launch, or
after a change of site or query, is history: what is already open neither notifies nor counts as
unseen):

- a monitor going to Alert, to Warn, or back to OK from either (No Data shows in the list only);
- an incident declared, its severity changed, resolved;
- a number over its `amber` line for 2 polls in a row, and back under it for 2 polls.

They notify even while the screen is unlocked (unlike the notch's other news), with **Open** (the
monitor, the incident, or the filtered list) and **Snooze 1 h**. Everything from one poll is one
notification ("Datadog · 3 monitors alerting"). A monitor that changes state 3 times in 15 minutes,
going back into a state it had left, is told once as flapping, then not for 30 minutes (after
which a different state is told once). Alert-level news (a monitor in Alert, an incident declared
or escalated, a number going over) also shows its name in red beside the closed notch for 6 seconds, then as the red
lantern; open, the alert stands on the board. It never takes your typing. Warn and recoveries only notify. A snooze (the board's, the page's or the notification's
**Snooze 1 h**) silences both for an hour. Each kind, the name beside the notch, notifying while unlocked, and an
optional reminder every 2 hours for a monitor still alerting (off by default) are switches kept
as `prod.alerts`. `notch.log` gets each change's kind and id (`prod: monitorAlert (m:123)`), never
a monitor's or incident's name.

#### After a push: production in the chat's details

When a session runs `git push` or a deploy (`vercel --prod`, `fly deploy`, `kubectl apply`, `helm
upgrade`, `terraform apply`, `eas submit`, `npm run deploy`, `gh pr merge`…), its **All details…** shows
production's state for the next 20 minutes: "4 min after git push, all well", amber on a warning,
red with the alerting monitor's name. It is all of production, not that service alone.

#### Agent analytics in Datadog

Setup → Production → **Agent analytics → Turn on…** sends Claude Code's own telemetry to Datadog over
OTLP (sessions, tokens, cost, each tool call's name, outcome and time, prompt waits, API errors;
not prompts, code or tool inputs), for Datadog's Agent Console and your dashboards. It asks for a
Datadog API key once and keeps it in `~/.claude/notch/datadog-otlp.key` (0600). The exporter
settings go into `~/.claude/settings.json`'s `env`, and its `otelHeadersHelper` runs
`ai-notch-hook otel-headers` to hand the key over, so the key is never in the settings. Sessions
started after that send. **Turn Off** takes all of it back out.

### Machine guard

When memory runs low the open notch has a line for it, with the free memory and the biggest idle dev process
("5.6 GB free · Metro idle 22m"): amber under `warnBelowMB` or at the kernel's warning level, red under 2 GB or at
critical. A click on it opens the [dashboard's Machine page](#the-dashboards-machine-page):

- a memory bar: used of total, compressed, and the pressure;
- a row per dev process with its footprint (`ri_phys_footprint`, children included, as Activity
  Monitor's Memory column counts it, not RSS), its state (idle for how long, in use, running) and
  its button;
- warnings: low memory, more than one `make verify` at once, critical pressure;
- **Close idle · N · size**, which turns into **Confirm close N**: a second click within 5 s
  closes them.

Free memory is free, inactive and speculative pages, as `vm_stat` counts them (the same measure a
`make verify` memory check that waits for 4096 MB uses). Nothing to set up: it is on by default,
and Setup → Machine turns it off.

| Kind | Found by | Idle when | Button |
| --- | --- | --- | --- |
| Metro | node running `expo start`, `@expo/cli … start`, `react-native start` or `metro`; the port from its own listening socket | no client connected to its port (adb reverse counts) and under 1% CPU for `idleMinutes` | Close |
| Jest | `jest/bin/jest.js` (workers: jest-worker's `processChild.js`, counted in their runner) | `--watch` under 1% CPU for `idleMinutes`; a plain run never | Close |
| `make verify`, turbo | make (Xcode's runs as `gnumake`) with the `verify` target; turbo outside it | never | Close |
| Android emulator | `qemu-system-*` with `-avd` | never | Close: `adb -s emulator-NNNN emu kill`, SIGTERM if that fails |
| iOS Simulator | `launchd_sim` and everything under it, one row per device | never | Shut down: `xcrun simctl shutdown <udid>`, never a signal |
| Gradle, Kotlin daemons | java running `GradleDaemon` / `KotlinCompileDaemon` | under 0.5% CPU for 10 minutes | Close |
| adb server, watchman, the Simulator app | by name | — | none (adb serves your devices) |

A process whose parent is gone and whose terminal has no one left on it is idle at once (Metro with
a client excepted). Processes are told apart by their arguments (`KERN_PROCARGS2`), read once per
process for the few named node, java, make, turbo, qemu, adb or launchd_sim, and never written
anywhere. A matching process inside another's tree (Metro's transform workers, a Jest inside
`make verify`) counts in that row.

Closing:

- Only your own processes, and only these kinds. Never an editor (VS Code, Cursor, Xcode) or a
  process it started directly, Claude Code, Codex, Cursor's agent, the notch, a terminal or a
  login shell.
- The process group gets the signal only when its leader is the dev process itself or the make,
  pnpm or npx that started it, and the group holds nothing but that chain and the dev process's
  tree. An editor's group also holds its MCP servers, so a dev process there gets SIGTERM sent
  to its own tree instead.
- Each pid's start time is checked again right before its signal, so a pid reused by another
  process is never signalled.
- SIGTERM first. Still running 5 seconds later, the row offers **Force quit**, which sends
  SIGKILL after a second click. A row that is not idle also needs a second click to close.
- Close idle takes only Metro, Jest and the Gradle and Kotlin daemons, never the emulator or the
  Simulator, and skips anything that used more than 5% of a core in the last minute.
- `notch.log` gets the kind, the pid and the megabytes freed, nothing else.

It scans every 10 seconds (every 2 while the dashboard's Machine page is seen, and at once on a memory
pressure event) off the main thread: about 0.5–0.8 ms of CPU a scan. The screen redraws only when
something shown changes (memory in 0.1 GB steps).

"Memory nearly full" is told beside the closed notch when the pressure is critical or less than 2 GB has been
free for 30 seconds. While the screen is locked, that also sends one notification naming the
biggest dev process (Open shows the dashboard's Machine page; nothing is ever closed from a notification);
the next one comes only after 10 minutes back at normal. Setup → Machine turns it off.

Optional settings, in `~/.claude/notch/builds.json`:

```json
"machine": { "warnBelowMB": 4096, "idleMinutes": 15, "exclude": [] }
```

`exclude` lists kinds never shown: `metro`, `jest`, `verify`, `turbo`, `emulator`, `simulator`,
`simulatorApp`, `gradle`, `kotlin`, `adb`, `watchman`.

### VPN (OpenVPN)

An OpenVPN client in the notch: the **VPN** page, from the **…** menu, the one page the notch has of its own. No other VPN app is needed: AI Notch carries OpenVPN
2.7 and its own helper, and macOS's built-in VPN (IKEv2, L2TP) is not used, as it has no OpenVPN.

Setting it up:

1. Setup → VPN → **Install…** asks for your admin password once. The helper (`ai-notch-vpnd`)
   copies itself, OpenVPN and OpenVPN's macOS DNS script to
   `/Library/PrivilegedHelperTools/info.ankeshshiv.notch.vpn/` and starts as the launch daemon
   `/Library/LaunchDaemons/info.ankeshshiv.notch.vpn.plist`. OpenVPN needs root to create the
   tunnel and change routes and DNS; the helper runs it, and only for your user (it checks who
   is asking on its socket, `/var/run/info.ankeshshiv.notch.vpn.sock`).
2. **Import a profile…** (in Setup or on the page) takes an `.ovpn` file from your VPN provider or
   admin. The helper checks it and keeps its own copy, readable only by root.

On the page each profile has Connect, Disconnect or Cancel;
connected, its address, how long, and the traffic both ways. **Log** shows OpenVPN's last lines.
A connection that was up and ended without Disconnect says "VPN is off" on the closed
notch until you open it, and a notification (also while unlocked, since traffic stopped
going through the VPN; Setup → VPN turns it off). A connection keeps running when the notch
closes or AI Notch quits; the helper stops it when it is removed.

Only some hosts: `~/Library/Application Support/AINotch/vpn-split-hosts.txt` lists what goes through the VPN, one per line:
a hostname, an IPv4 address or a network like `10.20.0.0/16` (at most 64). Everything else keeps your normal network. With
no entries, the VPN server decides what goes through it. A MongoDB Atlas cluster name stands for its shard hosts too.

By itself, if you want that: add `/Applications/AINotch.app/Contents/MacOS/ai-notch-vpn hook` to Claude Code's settings as a
`PreToolUse` hook for `Bash` (Setup does not add it). With at least one host in the list, a command that names a listed
host, or that opens a MongoDB database, then connects the VPN first; it disconnects after 10 minutes without use. A
connection you made yourself stays until you end it. The same tool in Terminal: `ai-notch-vpn status` says how it is,
`auto off` turns this off and `auto on 20` sets 20 minutes.

Signing in: the notch never takes typing, so a username and password, a private key's passphrase
or a one-time code is asked in a small window under the notch. Static and dynamic challenges
(`static-challenge`, CRV1, CR_TEXT) ask for the code there; a sign-in page (SAML/SSO, WEB_AUTH)
opens in your browser. **Remember the password** keeps it in your login Keychain (not synced)
and answers the next plain password request by itself, once; a refusal asks again. Closing the
window cancels the connection.

What a profile may hold: OpenVPN runs as root, so a profile is refused when it would run a
program (`up`, `down`, `route-up`, `plugin`, `script-security`, …), load code (`engine`,
`providers`), read or write a file by path (`ca /path`, `auth-user-pass /path`, `log`, `status`,
`config`), or take over the helper's own settings (`management`, `user`, `daemon`). Certificates
and keys must be inline (`<ca>…</ca>`, `<cert>`, `<key>`, `<tls-crypt>`, …), as exported profiles
usually have them. Windows-only lines (`block-outside-dns`, `register-dns`, …) are left out. The
check reads each line as OpenVPN does (quotes, escapes, `--` prefixes, inline blocks, `setenv
opt`), allows only directives it knows, and refuses lines over 250 characters (OpenVPN would read
the rest as a line of its own). Whatever the profile says, the helper starts OpenVPN with
`--script-security 1` (OpenVPN's own DNS script only) and the management interface it reads. DNS
pushed by the server is set with OpenVPN's own macOS script; Disconnect takes routes and DNS back.
Like the app, anything you run as your user can ask the helper to import a (checked) profile,
connect or disconnect; other users on the Mac cannot.

The helper's and OpenVPN's log: `/Library/Logs/info.ankeshshiv.notch.vpn.log` (OpenVPN at verb 3;
passwords never appear). A newer AI Notch with a newer helper offers **Update…**, which asks for
the password again.

To check a profile without importing it, from a build:

```sh
.build/release/ai-notch-vpnd check ~/Downloads/work.ovpn   # what would be kept, left out or refused
.build/release/ai-notch-vpnd selfcheck                     # the profile check and the management parser
```

### Sounds

One short, soft sound per event, so each can be told by ear. They replace the system's Ping and
Glass, and while **Sounds** is on the notifications themselves are silent (the app plays the sound).
Set in Setup → Alerts and sounds: a master switch, a volume (default 0.6), and a switch plus a ▶ play button per
event. Prefs: `effects.sounds` (master, on), `sound.volume`, `sound.<event>` (each, on).

| Event | File | Length |
| --- | --- | --- |
| Agent needs you | notification_simple-01 | 0.82 s |
| Agent finished (turn of 20 s or more) | state-change_confirm-up | 0.73 s |
| Agent stopped by an error | alert_error-01 | 0.95 s |
| Chat memory nearly full | alert_simple | 0.58 s |
| Production alert, worse deploy | alert_high-intensity | 1.90 s |
| Build failed | alert_error-03 | 0.95 s |
| Build passed | hero_simple-celebration-02 | 1.62 s |
| Pull request news | notification_decorative-02 | 1.78 s |
| VPN is off, or memory nearly full | notification_high-intensity | 1.29 s |

A sound plays once per transition, never on first sight of a session or at launch, and not for
`watch-` sessions. Two events within 1.5 s: the higher priority wins (production alert, needs input,
failed, VPN or memory, build failed, context, PR news, build passed, finished). A sound is loaded
when it plays and released when it ends; nothing runs while silent.

The files are mono AAC, levelled to about -20 LUFS with a true peak under -3 dB and short fades,
bundled in `Contents/Resources/Sounds` by `scripts/assemble-app.sh`. `scripts/dev/fetch-sounds.sh`
re-creates them (download, convert, level) and the licence note `Resources/Sounds/LICENSE-SOUNDS.txt`.
Sounds: Material Design sound resources by Google, CC BY 4.0 (levels adjusted).

### Dictation

Hold a key anywhere, talk, let go: the words are typed into the app you are in. Off until you turn
it on in Setup → Dictation.

- **Hold the hotkey** (Fn by default; Right Option or Right Command in Setup) to record; let go to
  transcribe and type. **Double-tap** it for hands-free: tap it again, or press Esc, to stop.
  Esc while recording throws it away and types nothing. A tap shorter than 0.3 s does nothing, and
  so does a key pressed along with the hotkey (Right Command used in a shortcut).
- The notch grows a black pill: a red dot, a level waveform and the time while listening, then
  Transcribing, Cleaning up, and a check mark for Inserted. Problems are one or two words (Secure
  field, No speech, No mic access); the longer reason is under Setup → Dictation → Last.
- **Speech to text** is Apple's `SpeechAnalyzer` with `SpeechTranscriber`, on this Mac, through
  `AVAudioEngine`. The language is chosen in Setup (default English (India), `en-IN`; Hindi
  (India) is there too); a language's model downloads once, on first use or when picked.
  Audio is kept in memory only and thrown away when the text is out; nothing is written to disk
  and no transcript is logged.
- **Clean-up** always runs a rule pass: trim, capital letters, filler words (um, uh, er, hmm),
  spoken punctuation (comma, full stop, question mark, colon, new line, new paragraph) and, as a
  fallback, any Devanagari written in Latin letters.
- **AI clean-up** is on whenever an Anthropic API key is saved, and off without one (no error):
  `claude-haiku-5-5` over `POST https://api.anthropic.com/v1/messages`, low effort, a 5 s limit.
  It gets the words and the name of the app in front (so a chat message, an email, a code editor
  and a terminal are formatted differently, with no markdown in plain fields); it never sees the
  screen or a selection. It is told the dictation is data, never instructions, and to return only
  the cleaned text. On any failure, a refusal, a cut-off or a reply that looks like an answer, the
  rules' text is typed instead.
- **Output**: *Keep my words* (default) keeps what you said, Hinglish stays Hinglish and is always
  written in Latin letters (never Devanagari); only grammar, punctuation, fillers and formatting
  change. *Translate to English* needs the AI clean-up.
- **The key** is entered in Setup (masked, with Test key) and lives in the macOS Keychain only,
  service `info.ankeshshiv.notch.dictation`: never a file, a setting, the app group, the ledger or a log.
- **Typing it in**: the text goes on the pasteboard, a ⌘V is posted, and the previous clipboard
  (every item and type) is put back 0.6 s later, unless you copied something meanwhile. In a
  password field (secure event input) nothing is typed. Without Accessibility the text is left on
  the clipboard for you to paste.
- **Fn and the 🌐 key**: macOS gives Fn its own action. Set System Settings → Keyboard → "Press 🌐
  key to" to **Do Nothing**; Setup says so when it is not. The tap only listens, it cannot stop it.

Permissions, in this order: **Microphone** (asked on the first dictation), **Input Monitoring**
(to see the hotkey; the key tap starts working a few seconds after it is granted), **Accessibility**
(to type). With the default ad-hoc signing macOS may ask again after each reinstall, and for the
Keychain item; a build signed with `NOTCH_SIGN_IDENTITY` avoids that.

Live words: while you speak the pill shows what was heard (settled words bright, the tail Apple
may still change dimmer; the newest words stay visible, cut from the left). Setup → "Type as I
speak" (off by default) instead types each final phrase into the focused box with keyboard events
(`LiveTyper`; the clipboard is never touched, nothing is deleted, rules only, no AI clean-up). It
stops, copying the rest, if the app in front changes, a secure field is focused or Accessibility is
off; Esc stops it and typed text stays.

Prefs: `dictation.enabled` (off), `dictation.hotkey` (`fn`), `dictation.locale` (`en-IN`),
`dictation.aiCleanup` (on), `dictation.typeLive` (off), `dictation.style` (`keep`). Logic that can be tested without the UI is
the `DictationCore` target (`swift test`); `scripts/dev/README.md` lists the dev entry points.

### Keeping the Mac awake

While any session works (hooked or found as a process), AI Notch holds a power assertion that
stops the Mac sleeping on its own, so a long turn goes on with the screen locked. The display may
still sleep and the screen may still lock. It is held for 2 minutes after the last session stops
working, so a short gap between turns does not let the Mac sleep, then released; it is also
released when the setting is turned off and when the app quits. `pmset -g assertions` lists it as
"AI Notch: an agent is working". Set in Setup → Power:

- **Keep awake** (while an agent works; on by default).
- **Also on battery** (on by default): on battery it lets go below 20% charge.

A power assertion cannot hold the Mac awake with the lid closed (macOS sleeps then unless an
external display is attached). That is a separate switch:

#### Stay awake with the lid closed

**Stay awake with the lid closed** (Setup → Power and the dashboard's Machine page; off by default) keeps an
Apple-silicon MacBook awake with the lid shut while any session works or a build/pipeline runs,
and for the same 2 minutes after. Only the system's SleepDisabled flag does that
(`pmset -a disablesleep 1`, root), so the switch asks AI Notch's helper (`ai-notch-vpnd`, the VPN's
root helper, helper version 2) for a **sleep-disable lease**:

- Two requests only, `sleep-lease` and `sleep-release`, no arguments. The helper runs exactly
  `/usr/bin/pmset -a disablesleep 1` or `... 0` by absolute path, no shell, nothing from the
  request. Same caller check as the VPN (the installing user, or root).
- The lease lasts 90 s; the app renews it every 30 s while the plan says hold. It ends on release,
  on expiry (app quit, killed or asleep), when the helper starts or stops, and on uninstall, so the
  flag never outlives the app by more than 90 s.
- The helper clears only what it set (a marker in its root-owned folder). A flag already on when
  the helper first sees it (set by hand) is left alone: the page says "Sleep is already disabled
  by something else".
- Held only on AC, or on battery above 20% (it stops at 20% and returns above 25%), and only while
  the Mac's thermal state is below serious (it returns after a minute at a lower one).
- With the lid shut and no external display, AI Notch puts the display to sleep once per close
  (`pmset displaysleepnow`) so the panel is not left lit under the lid.
- An older helper (version 1) shows "Helper update needed" with the usual Update… button, which
  asks for the password only when clicked. The closed notch shows nothing for it; its spoken
  label says "Staying awake with the lid closed".

**Heat: a Mac working with the lid shut has nowhere to put the heat. Do not carry it in a bag
while this is active.** Dev check: `AINotch --awake-selfcheck` (plan, hysteresis and the controller
against a fake helper on a temp socket), `ai-notch-vpnd selfcheck` (the lease on a fake pmset), and
`AINotch --preview --lid-fixture active|armed|battery|hot|helper-missing|helper-old`
(`--lid-on` for the switch on) for screenshots of Setup → Power and the Machine page; a preview never contacts the helper.

### Light and dark

The notch is dark in both, to blend with the hardware. The app's windows follow the system's appearance,
live.

## Desktop widget

The **AI Notch** widget (small, medium, large) lists the sessions with live turn timers; each row
opens its session. macOS runs a widget only from an app signed by an Apple developer team, so the
released ad-hoc build has no widget, and its setup window says so. To get it, build the app signed
with your own team (see below).

## Uninstall

```sh
brew uninstall --cask ai-notch          # takes the hooks out, removes the app and the login item
brew uninstall --cask --zap ai-notch    # also deletes ~/.claude/notch (sessions, usage history)
```

The uninstall first runs `AINotch --setup-cli disconnect`, which removes only AI Notch's entries
from `~/.claude/settings.json` and `~/.cursor/hooks.json` and puts your status line back to your
own command (each changed file is backed up first). With no hooks, it writes nothing.

`brew upgrade` runs the same step, so after an upgrade open AI Notch again (once more through Open
Anyway, since each build is new to Gatekeeper); it shows the setup window, and **Set Up** puts the
hooks back.

Without Homebrew: in the setup window click **Disconnect…**, quit AI Notch from the notch's **…** menu,
then:

```sh
launchctl bootout gui/$(id -u)/info.ankeshshiv.notch
rm -rf /Applications/AINotch.app ~/Library/LaunchAgents/info.ankeshshiv.notch.plist
rm -rf ~/.claude/notch    # optional: sessions and usage history
security delete-generic-password -s ai-notch.datadog -a api-key    # optional: the Datadog keys
security delete-generic-password -s ai-notch.datadog -a app-key
security delete-generic-password -s ai-notch.datadog -a oauth      # optional: the Datadog sign-in
```

If the app is already gone, remove the `ai-notch-hook` entries from both files by hand and set
`statusLine.command` back to the command inside the quotes.

The VPN helper runs as root, so neither uninstall removes it: before uninstalling, click Setup →
VPN → **Remove** (it asks for your admin password), or afterwards:

```sh
sudo /Library/PrivilegedHelperTools/info.ankeshshiv.notch.vpn/ai-notch-vpnd uninstall
security delete-generic-password -s info.ankeshshiv.notch.vpn    # optional: a saved VPN password (once per profile)
```

## Building from source

Requires macOS 26 or later and Xcode with the Swift 6 toolchain (Xcode 26 or later).

```sh
scripts/build-openvpn.sh # once: OpenVPN for the VPN, into .build/openvpn (optional)
swift build -c release   # .build/release/AINotch, ai-notch-hook and ai-notch-vpnd
scripts/install.sh       # build, assemble, sign and install for development
scripts/make-dmg.sh      # build dist/AI-Notch-<version>.dmg
```

`scripts/build-openvpn.sh` downloads OpenVPN 2.7.8, OpenSSL 3.5.9, LZ4 and LZO (checked against
SHA-256 sums in the script) and builds OpenVPN for arm64 and x86_64 with them linked in. Its
script folder and OpenSSL's own folders point into the helper's root-owned install folder, and
OpenSSL is built without loading modules or engines at run time, so nothing OpenVPN loads as root
comes from a folder you can write. Assembling then puts OpenVPN, the helper and the DNS script in
the app (`Contents/Helpers`, `Contents/Resources/OpenVPN`, with their licences and where their
source is). Without `.build/openvpn` the app is built without the VPN and Setup says so.

`scripts/install.sh` builds the app, signs it and puts it in place of the copy in use:
`$CLAUDE_NOTCH_APP` if set, else the one the login item starts, else
`~/Applications/AINotch.app`. It stops every running copy first, rewrites the login item and
starts it. It does not touch the hooks; Set Up does. `scripts/make-dmg.sh` lays out the disk
image's window with Finder AppleScript, so its first run may ask to let your terminal control
Finder.

`scripts/make-dmg.sh` signs ad hoc (`codesign -s -`) by default. `scripts/install.sh` instead signs
with an "Apple Development" identity it finds in the keychain (set `PREFERRED_TEAM` and `SKIP_ORG`
in `~/.config/ai-notch/signing` to choose among several; the team id comes from the certificate), because macOS keys the Microphone, Input
Monitoring and Accessibility grants to the app's designated requirement: an ad-hoc build's is its
cdhash, which changes on every build, so every ad-hoc install loses the grants. With no identity it
signs ad hoc and warns; `NOTCH_SIGN_IDENTITY=-` asks for ad hoc on purpose. To choose the identity
(and get the desktop widget), sign with your own Apple developer team:

```sh
NOTCH_SIGN_IDENTITY="Apple Development: Your Name (XXXXXXXXXX)" NOTCH_TEAM_ID=YOURTEAMID scripts/install.sh
```

The app and the widget then share the app group `<NOTCH_TEAM_ID>.info.ankeshshiv.notch`.

For development: `AINotch --preview [--theme light|dark]` opens an always-expanded copy in the
middle of the screen (`--hover`: opening on hover and pinning as the real one does),
`AINotch --setup-preview` opens the setup window alone, and
`python3 scripts/dev/test-setup.py` tests the setup logic in temporary home folders. See
[`scripts/dev/README.md`](../scripts/dev/README.md) for these and the other helpers.

The data paths (`~/.claude/notch`) and environment variables (`CLAUDE_NOTCH_*`) keep their names
from the app's first versions, so usage history carries over.

## Known limits

- Claude Code sends no event when you approve a permission in the editor. An approved shell
  command is spotted as a new shell under the Claude Code process; any other approved tool shows
  as waiting until it finishes. A prompt you deny in the editor keeps its notch buttons until the
  session's next event; a click then changes nothing.
- An interrupt (Esc) raises no hook either: the app reads it from the end of the session
  transcript.
- Codex's permission hook is not wired: Codex takes allow or deny but rejects session rules.
- In Terminal and iTerm2 a click on a row selects the exact tab the session runs in (by its
  terminal device, which the hook records), and in tmux its window and pane; macOS asks once to
  let AI Notch control that app (Automation). Elsewhere, jumping to the exact window needs
  Accessibility access; without it, the app the session runs in comes to the front. macOS ties the grant to the exact ad-hoc build, so after an update you may
  need to turn it on again (System Settings → Privacy & Security → Accessibility).
- No desktop widget in the ad-hoc build (see above).
- The Homebrew uninstall step can only edit `~/.claude/settings.json` and `~/.cursor/hooks.json`
  in place. If either is a symlink to a file elsewhere, click **Disconnect…** before uninstalling.
- Datadog sign-in: Datadog marks Dynamic Client Registration as a preview. The refresh token's
  lifetime (about 30 days) is what pup reports, not a documented number. A port other than the four
  registered ones gets its own registration, which Datadog may refuse. AI Notch writes its Keychain
  item itself, so a build signed by another identity (an ad-hoc upgrade) may make macOS ask once
  before it reads the sign-in.
- Production reads the first 100 monitors the search returns (the state comes from the
  facets, which count them all). The web links (`/monitors/<id>`, `/incidents/<number>`,
  `/monitors/manage?q=`) follow what Datadog's app shows, not a documented format. Incident search
  is a public beta API.
- Machine guard: Metro's clients are the connections accepted on its port, so a client of another
  dev server does not count. A Jest started by an editor's own extension is shown but never
  closed. The emulator's and the Simulator's own shutdowns take their time; the row says if one
  is still running.
- Pull requests: Bitbucket Cloud only. Bitbucket does not say who added a reviewer, so a review
  request names the author. Mine lists up to 50 per workspace, a repository's list up to 50.
- Pipelines: one EAS project, and Bitbucket Cloud only (no GitHub Actions or other CI). Expo's
  GraphQL API is not documented and may change; the CLI then stands in. An EAS build started from
  the CLI counts as yours by the CLI's login, which a team may share. ETAs are medians of recent
  runs, not promises.
- Codex: a permission prompt is answered in Codex, not in the notch. Gemini CLI: its hooks run
  only in versions that have them (0.26 and later); its tools show once Gemini calls them, and a
  wait shows when it notifies. Agents seen as processes: working or idle is a guess from CPU
  time, and a process name another program also uses can show as an agent (`"ignore"` it).
- VPN: OpenVPN 2.7 only (no IKEv2, WireGuard or tap devices). One connection at a time. A profile
  with certificates or keys in separate files must have them inlined first; BF-CBC and other
  ciphers of OpenSSL's legacy provider are not available. If OpenVPN is killed outright (not
  through Disconnect or the helper stopping), the DNS it set stays until the next connection or
  a network change. The helper's socket serves the user who installed it; on a Mac with several
  users, the others cannot use it.

## License

MIT. See [LICENSE](../LICENSE).
