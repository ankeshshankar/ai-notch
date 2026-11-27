# AI Notch guide

The full detail for AI Notch. The [README](../README.md) is the short version.

## Contents

- [Overview](#overview)
  - [Layout](#layout)
  - [Pinned open](#pinned-open)
- [Install](#install)
  - [The first open (macOS 15 and later)](#the-first-open-macos-15-and-later)
- [Set Up](#set-up)
- [How it works](#how-it-works)
  - [Chat titles](#chat-titles)
  - [Permission prompts and questions](#permission-prompts-and-questions)
  - [Keyboard shortcuts](#keyboard-shortcuts)
  - [Stop, pause and notes](#stop-pause-and-notes)
  - [Background commands](#background-commands)
  - [Notifications](#notifications)
  - [Limit alerts](#limit-alerts)
  - [Tokens and cost](#tokens-and-cost)
  - [Limits, burn rate and the prompt cache](#limits-burn-rate-and-the-prompt-cache)
  - [Cursor's own agent](#cursors-own-agent)
  - [What a Claude Code row shows](#what-a-claude-code-row-shows)
  - [Other agents](#other-agents)
  - [Builds and pipelines](#builds-and-pipelines)
  - [Pull requests](#pull-requests)
  - [Board](#board)
  - [The collapsed notch](#the-collapsed-notch)
  - [Prod health (Datadog)](#prod-health-datadog)
  - [Prod page](#prod-page)
  - [Machine guard](#machine-guard)
  - [VPN (OpenVPN)](#vpn-openvpn)
  - [Effects](#effects)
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

Hover the notch to see every open session in VS Code, Cursor and the terminal: the chat's title,
the project, the model, whether it is working, waiting for you or idle, the tool or MCP server it
is using now, and its subagents with their own clocks. Click a session to jump to its window;
**Details** shows everything else it recorded. You can answer Claude Code's permission prompts and
single-choice questions from the notch.

- The notch glows amber and plays a sound when a session needs your answer or permission.
- A check mark flashes when a turn finishes; turns longer than 20 seconds also play a sound.
- The Usage panel shows tokens and cost per day and model for Claude Code, Codex, Qwen Code,
  OpenCode and Cursor, and your Claude Code and Codex plan limits.
- The Code panel shows the lines Claude Code wrote: a grid of lines added per day, and each
  repository's lines beside what was committed to git there.
- Optionally, a Pipelines section shows your EAS builds and Bitbucket Pipelines runs as they
  queue, run, wait and finish (see [Builds and pipelines](#builds-and-pipelines)).
- With Bitbucket set up, your open pull requests and the ones waiting for your review: the ones
  that need you, all in one **Pull requests** section (see [Pull requests](#pull-requests)). A
  session row links to its PR in that section.
- The footer shows **at most two chips**: alerts first (prod alert or incident, VPN dropped, memory
  critical, limit at 90% or more), then warnings, then news (PR updates); a calm panel shows Prod
  and the weekly limit. More than two non-OK adds "+n" and a "..." menu naming and opening the
  hidden ones; every chip's detail also lives in its own section (Prod, Usage, Machine, VPN,
  Commands, Pull requests). The rule is `ChipPicker`, checked by `--chips-selfcheck`.
- The pin in the header keeps the notch open (see [Pinned open](#pinned-open)).
- Optionally, a **Prod** chip in the footer shows your Datadog monitors and incidents (see
  [Prod health](#prod-health-datadog)).
- A **VPN** chip in the footer connects your OpenVPN profiles from the notch, with nothing else
  to install (see [VPN](#vpn-openvpn)).
- A **RAM** chip in the footer shows free memory and the dev processes holding it (Metro, Jest,
  `make verify`, the emulator, the Simulator, Gradle), and closes idle ones on request (see
  [Machine guard](#machine-guard)).

### Layout

With agents and pipeline runs (or pull requests that need you) to show, the notch opens wide:
agents on the left, pipelines and pull requests on the right, each with up to six rows. With only one of them, or on a screen narrower than about
900 points, it is one column 470 points wide, the pipelines under the agents. It grows to at most
520 points below the notch (half the screen on a shorter one); past that, a column scrolls by
itself. An open Usage, Code, Machine or PRs panel spans the full width, with the rows under it.

### Pinned open

Click the pin at the right of the header (next to Usage and Code) to keep the notch open: the
pointer leaving and a click on a row (jumping to a session, opening a run) no longer close it,
and the filled pin shows it is pinned. Click it again to unpin. The choice is remembered across
restarts. Pinned, it still lets every click outside its shape through to the app below and never
takes your typing, and it stays on the screen with the notch. While a full-screen app fills that
screen, it opens only on hover, as unpinned; it opens again when you leave full screen. With the
pointer away, a pipeline failure that arrives counts as unseen (its ✕ shows in the wing) until you
move over the notch, as when it is closed.

Requires macOS 15 (Sequoia) or later and is made for MacBooks with a notch.

## Install

With Homebrew:

```sh
brew install --cask ankeshshankar/tap/ai-notch
```

Or download `AI-Notch-<version>.dmg` from the
[Releases page](https://github.com/ankeshshankar/ai-notch/releases), open it, and drag AI Notch to
Applications.

### The first open (macOS 15 and later)

The app is signed ad hoc and not notarized, so macOS blocks it the first time:

1. Open AI Notch from Applications. macOS says it cannot verify it; click **Done**.
2. Open System Settings → Privacy & Security, scroll to Security, and click **Open Anyway** next to
   the message about AI Notch. The button is there for about an hour after the attempt.
3. Confirm with your login password, then **Open**.
4. If the setup window then says **macOS is blocking AI Notch's helper**, copy the command it
   shows, run it in Terminal, and click **Check Again**. For the usual place that is:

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

Reopen the window from the panel's footer (**Setup**) or by opening the app again. Only one copy
runs: a second launch hands over to the running one and quits. It opens centred on the screen
with the notch, as tall as its sections up to that screen's height; past that they scroll, with
the buttons kept in view. It can be resized, zoomed and made full screen (Control-Command-F).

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

The spinners, the waiting dot and the waiting glow are Core Animation layers that loop in the
render server at no more than 30 fps, so the app does no work per frame.

### Chat titles

Each row, card, notification and widget row names its chat the way the editor's chat list does.
Claude Code: your rename, else Claude Code's AI title, else your first prompt, else the project,
read from the session transcript (only what was added since the last read). Cursor's agent: the
chat's name in Cursor's state database (`state.vscdb`, one row, read only), else the first prompt.

### Permission prompts and questions

When a Claude Code session asks for permission, its row shows the tool and what it acts on, with
**Allow once**, **Allow for session** and **Deny**. The editor's or terminal's own prompt stays up
at the same time; whichever you answer first counts, and the other closes.

The `PermissionRequest` hook records the prompt, releases the session's lock and asks the app over
`~/.claude/notch/approvals.sock` (mode 0600; both ends check the other runs as you), then waits.
Only a click prints an answer. No app, no socket, the app quitting, the editor answering first, or
the timeout: it exits with no output and Claude Code asks as usual.

A headless run can opt out: with `AI_NOTCH_NO_APPROVALS=1` in its environment the `PermissionRequest` hook
records nothing, never touches the socket and exits at once, so Claude Code's own handling (for example
`--permission-prompts none`) decides. Other events of that session are tracked as usual.

- There is no "always allow". **Allow for session** appears only when Claude Code itself suggests
  rules for the prompt and none of your `permissions.ask` rules covers it; the rules are rewritten
  to last for the session, never saved.
- The hook reads your ask rules (managed, user, project and local settings) and matches them the
  way Claude Code does, including each part of a compound command (`a && b | c`, `$(…)`,
  `sh -c '…'`), after `VAR=value`s and wrappers such as `timeout`, `env`, `sudo` and `xargs`. It
  errs towards a match, so commands you ask about get only Allow once and Deny.
- Buttons take a click only 0.6 s after they appear. Each answer is a line in
  `~/.claude/notch/notch.log` (the tool's name only, never its input).

A question (AskUserQuestion) shows in the notch with its options. One single-choice question: a
click on an option answers. Two to four questions, or any multiple-choice question: each question
lists its options as toggles (pick one, or any number for multiple choice), and **Submit** takes a
click only once every question has an answer. A multiple-choice answer is its picked labels joined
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
- While a prompt waits: **⌃⌥Y** answers the oldest with Allow once (Approve plan for a plan),
  **⌃⌥N** with Deny (Keep planning). Questions are skipped: they take a pick, not a yes or no. These two
  are taken only while a prompt waits.

They are global hot keys (no Accessibility permission). One another app already holds stays
with it. Setup → Effects → Keyboard shortcuts turns them off.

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

### Background commands

A **terminal** chip in the footer counts the commands running in the background, and opens the
**Commands** panel:

- what agents run: Claude Code's background and long Bash commands and its monitors (shown once
  they have run 5 seconds, without Claude Code's wrapper), a watched agent's shells, each under its
  chat's name;
- what an agent's command left running after the agent (or its shell) ended, such as a dev server
  started with `&`, listed as "<chat> (ended)" for as long as it runs;
- what has run a minute in your terminals (Terminal, iTerm, an editor's terminal): dev servers,
  watch builds. Editors, pagers, shells, REPLs and agents are left out.

Each line: the command, who runs it, how long, CPU and memory (everything under it counted), the
folder, its ports (a click opens `http://localhost:<port>`), and **Stop**, which takes a second
click within 5 s: SIGTERM to it and everything under it, SIGKILL 4 s later to what is left.
Claude Code sees its command end and carries on. Setup → Machine → Background commands turns it off.

### Notifications

Only while the screen is locked: a session that needs you, or a turn longer than a minute
finishing, sends a macOS notification with the chat's title, the project and what happened. So do
your pipelines' finishes, news on your pull requests (comments, approvals, merged, ready to merge;
see [Pull requests](#pull-requests)) and
memory critical for 30 seconds (see [Machine guard](#machine-guard)). Prod's Datadog news is the
exception: it notifies while the screen is unlocked too (see [Prod health](#prod-health-datadog)).
**Open** unlocks to the session. What the lock screen shows follows System Settings →
Notifications → Show previews. Clicking a notification does what it says (jumps to the session,
opens the run, pull request or Datadog page, shows the Machine or VPN panel) and never opens Setup.
Each click, and each time the app is opened again, is written to `~/.claude/notch/notch.log`
(Setup opens only when you open the app yourself).

### Limit alerts

When Claude's 5-hour or weekly limit passes 80%, and again at 95%, a notification says so (while
you are at the Mac too), with when the window resets and, from the last two readings, when this
pace would run out. Once per window and mark. Setup → Optional → Limit alerts turns it off.

### Tokens and cost

The app reads Claude Code's transcripts (`~/.claude/projects/**/*.jsonl`, subagents included) in
the background, counting each API reply once by its message id, and prices it at Anthropic's API
rates for its model (input, output, cache reads, and cache writes at 1.25× input for the 5-minute
cache or 2× for the 1-hour cache, doubled for fast mode). Only lines added since the last read are
parsed. Running totals live in `~/.claude/notch/usage-ledger.json`, which also keeps the daily
totals of transcripts Claude Code has since deleted, so the history grows past Claude Code's 30
days. On a subscription the cost is what the usage would cost at API prices, not what you pay.

The Usage panel also reads Codex (`~/.codex/sessions`, each response's token record, own thread
only), Qwen Code (`~/.qwen/projects/*/chats`) and OpenCode (`opencode.db`, read only). Prices for
non-Anthropic models come from LiteLLM's public price list, cached daily in
`~/.claude/notch/model-prices.json`. Checked against `ccusage` 20: Claude identical, Codex within
1% on tokens and 2% on cost.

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
a signed-out Cursor, an expired sign-in or no network, the Usage panel shows "Cursor usage
unavailable" and the other tools are not affected. Cursor's plan limits are not shown.

### Limits, burn rate and the prompt cache

The header shows Claude Code's five-hour and weekly plan use. They come from the status line's
`rate_limits`, which the wrapped status line notes in `~/.claude/notch/limits.json`. Only the
terminal runs a status line, so when it has said nothing lately the app asks Claude Code itself: a
short-lived `claude` in SDK mode sends one `get_usage` request (no prompt, no model call), at most
every few minutes while the panel is open or a session is busy. That request is not a documented
interface. Codex's limits come from its newest `token_count` event.

A working row shows what its session spends a minute; an idle row shows how long its prompt cache
stays warm.

### Cursor's own agent

`~/.cursor/hooks.json` runs `ai-notch-hook cursor` on `sessionStart`, `sessionEnd`,
`beforeSubmitPrompt` (answered with an explicit `{"continue":true}`), `postToolUse`,
`postToolUseFailure`, `afterMCPExecution`, `subagentStop` and `stop`. Cursor's permission hooks
are left alone, because an answer there can block or allow an action. So Cursor rows show the last
finished tool rather than the one in flight, subagents once they stop, and no approval waits.

### What a Claude Code row shows

Beside the phase (working, waiting, idle) a row can be **failed** or **compacting**:

- **Failed**: `StopFailure` (a turn that ended on an API error) marks the session failed, with the
  reason in plain words (Rate limited, Overloaded, Sign-in failed, Billing problem, Server error,
  Output limit hit, else Failed). The dot is red, the row red, and the strip's word ranks just
  below "waiting". The next prompt, a session start or the session ending clears it. A failed tool
  call (`PostToolUseFailure`) is not a failed session. A notification (Setup: Failed turns, on by
  default) while the screen is locked.
- **Compacting**: `PreCompact` shows "Compacting context..." until `PostCompact` (or the next stop);
  the context number is then ignored until a reply newer than the compaction.
- **Context**: the main transcript's last reply (input + cache creation + cache read tokens; subagent
  files ignored), read from the same 64 KB tail as the interrupt check, shown as a small bar and
  percent (amber from 80% of the compaction point, red from 92%) and in Details. The window is 200K,
  or 1M for Fable, Sonnet 5 and later, Haiku 5.5 and later, Opus 4.7 and later, `[1m]` models and
  any session seen over 200K; compaction starts at about 967K on 1M. The hook records
  `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE`, `CLAUDE_CODE_AUTO_COMPACT_WINDOW` and
  `CLAUDE_CODE_DISABLE_1M_CONTEXT` from Claude Code's environment; `autoCompactWindow` in
  settings.json is not read. One notification per crossing of the red level (Setup: Context
  alerts, on by default). Not shown for Cursor or Codex, nor in compact-rows mode.
- **Git**: branch, uncommitted files (`●3`), unpushed commits (`↑2`) and "no upstream", from one
  `git status --porcelain=v2 --branch` per folder every 30 s (off the main thread, 3 s limit);
  asked for every session folder, whether or not pull-request linking is on.
- **Work folder**: a session's folder is where it started; the agent often works in another linked
  worktree of the same repository. The hook (Claude Code and Codex; Cursor and Gemini unchanged)
  records `workDir` from acting signals only: a write (`Edit`, `Write`, `MultiEdit`, `NotebookEdit`),
  a Bash command naming a tree (`git -C <path>`, `cd <path>`, `git worktree add <path>`), and a change of
  the event's `cwd` (or `CwdChanged`'s `new_cwd`); one in the start checkout clears it. Reads and searches
  never switch it, and nothing outside the start folder's repository counts. The row then shows
  that branch with a worktree mark and the folder's name; uncommitted/unpushed counts, the CI mark and
  the PR link follow it; Details adds "checked out: X · working in: Y (name)". A subagent keeps its own
  `workDir` and shows its branch on its card; the row adds "+2 worktrees" for those other than its own.
  Only start folders and active work folders are asked, never every worktree. A removed worktree
  falls back to the start folder. `WorktreeCreate` is deliberately not hooked: a command hook there
  replaces git's own creation. Compact rows show no branch line (as before).
- **CI**: the newest run on the session's branch (Pipelines: its repo and branch or commit; EAS:
  its HEAD commit), matched from what Pipelines and EAS already fetched, as one mark (running,
  passed, failed). A click opens it (`SafeLink`); Details names it and its age.

Dev checks: `AINotch --session-selfcheck [transcript]` (context, failure reasons, git parse, CI
match; with a transcript path it also prints that file's context numbers only) and
`python3 scripts/dev/test-session-hook.py` (the new hook events through the built hook into a temp folder).

### Other agents

Codex and Gemini CLI report through their hooks, the way Claude Code does; other agents show as
processes; and any agent or script can report itself.

**Codex** (`ai-notch-hook codex`, in `~/.codex/hooks.json`): `SessionStart`, `SessionEnd`,
`UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PermissionRequest`, `SubagentStart`,
`SubagentStop`, `Stop` and `Interrupt`. A row shows its turn, the tool in flight, its subagents and
the model, and turns amber while a command waits for your approval; you answer that in Codex (it
takes no session rules, so the notch offers no buttons). Codex runs a hook only once you trust it:
after Set Up, type `/hooks` in Codex and trust AI Notch's.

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
`--acp`) are not sessions. Setup → Optional → Other agents turns the watcher off. More names, and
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

### Builds and pipelines

Beside the agents (under them in one column), a **Pipelines** section shows EAS builds and Bitbucket Pipelines runs that are
queued or running, waiting (at a manual step or for a deployment lock), finished in the last 3
minutes, or failed since you last opened the notch. Each row (and the running summary in its
header) opens the run on the web. The notch never starts, cancels or reruns anything. The two
sources are separate: each has its own poller, pace and state, and one failing never stalls the
other. Nothing is read until you set it up; until then the section stays hidden.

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

   The notch warns 14 days before the date in the comment. Setup → Builds → **Check Again**
   picks it up at once (pull requests also look for it when the notch opens).

#### What it shows

- **Mine / All**: the switch in the header, remembered across restarts (Mine by default). A
  Bitbucket run is mine when its creator is the token's owner: the account that pushed (for push
  and pull-request runs) or clicked Run. `GET /2.0/user` needs a scope the read-only token lacks,
  so the owner is the Bitbucket user behind commits made with your email (`me.emails`, else your
  git `user.email`; last resort: the git user name against the creator's name). An EAS build is mine when it is linked to
  one of my runs, or was started from the CLI's login; that login may be a shared account, so the
  ⓘ calls this match weak. Only mine notify, once per finish; All is for looking.
- **Pin, mute, branch**: right-click a row to pin it (shown until you unpin it), mute its
  repository or show only its branch; the filter menu in the header undoes them.
- **Each row** shows where it is: the running step and an ETA (the median of the last ten
  successful runs of the same repository and selector, from their timestamps), a queued EAS
  build's place and expected wait, a building one's phase (from its log while the notch is open)
  and ETA (the last ten finished builds of the same platform and profile), and while the notch is
  open, a running step's last log line. A paused run says what it waits for and, after two hours
  with no step change, stops keeping the fast poll going and shows its age instead of a clock; it
  shows for a week while it is the newest run on its branch. Only running and queued runs count
  in the live line and the spinner.
- **Install**: a finished internal EAS build has **Install**, a QR code for its page on expo.dev
  (not the raw artifact), until its artifacts expire.
- **Copy failure** copies what failed and the last 100 lines of the failing part's log. EAS: the
  platform, profile, version, commit, the error code and message, EAS's docs link when it gives
  one, and the first phase that ended `failed`. Bitbucket: the repo, branch and pull request,
  commit, run, the failed step, its failed tests (at most 20) when the step published a test
  report, and the end of its log. Anything that looks like a secret (bearer tokens, JWTs, AWS keys,
  long hex or base64 runs, credentials in URLs, `*_TOKEN=` / `*_SECRET=` / `PASSWORD=` values,
  private keys) is masked first.
- **Status**: `status.expo.dev` (the EAS Build component) and `bitbucket.status.atlassian.com`
  every 10 minutes; a small "EAS degraded" or "Bitbucket degraded" badge shows only while one is
  not operational.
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
  everything for 15 minutes. The header's ⓘ shows the count for the last hour. The token is read
  from the Keychain item `ai-notch.bitbucket` (sent as Bearer; read through `/usr/bin/security`,
  never written to a file or a log). After a 401 the Keychain is read again on the next poll and
  then every minute, so a re-saved token is picked up without a restart; a rejected token of
  exactly 128 characters is reported as truncated. The repositories are `bitbucket` in
  `builds.json` (see above).
- Both pause while the screen is locked with nothing running (for EAS, a pipeline of mine running
  counts), and refresh data older than a minute when the notch opens.
- **Links**: an EAS build whose message ends in ` bb:<workspace>/<repo>#<number>` links to that run,
  and the run back to it; without the suffix, a build of the same commit started during a run is
  linked as *inferred* (dashed). A badge on each row opens the other.
- Collapsed, the left spinner counts running runs with working sessions, and the right side shows
  a red ✕ for a failure of yours you have not seen, or a hammer with the number of running runs
  (see [The collapsed notch](#the-collapsed-notch) for the order).
- Passed and failed runs of yours send a notification only while the screen is locked, like the
  sessions'; a failed one offers **Copy failure details** and **Open**.

### Pull requests

One list: the Pull requests section (opened from the PRs chip or the header menu) and the Board. The
former header summary, collapsed block and per-header views are gone.

With a `bitbucket` part in `builds.json` (and `pullRequests` not `false`), the notch reads your
open pull requests and the ones you are a reviewer on, in the same repositories as Pipelines and
with the same token. Nothing is merged or commented from the notch, and nothing is approved without your click and a confirm (see **Automatic review**).

- **What needs you** shows as rows under Pipelines in the right column (one column: a line under
  Pipelines that opens the panel): a review asked of you (⧗ and who asked), changes requested on
  yours (✕ and by whom), a failed build on yours, new comments by others since you last looked,
  and yours approved (✓ approvals of reviewers, `2/3`). The block's header counts mine, to review
  and the quiet ones. A row opens the pull request on bitbucket.org; right-click mutes it (until it
  closes) or marks it seen.
- **PRs**, the chip in the right column's header, opens a panel across the full width with every
  open pull request, **Mine** and **To review**. **Details** on a row shows its branches, each
  reviewer's review, open tasks, comments and build, and reads its merge checks once ("can merge",
  or what blocks it: `minimum approvals`, `no changes requested`). Hover the chip for the counts
  and the requests of the last hour.
- **Collapsed**, the right wing shows the pull-request mark and how many rows have news you have
  not looked at. Moving over the open notch counts it as seen; the comments the rows showed stop
  counting as new when the notch closes.
- **On a session**: a session in a git folder whose remote is on Bitbucket Cloud and whose branch
  is the source branch of one of your pull requests shows a line on its row: `PR #123 · build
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
  brief goes to the clipboard, the file is cleared, and the row says "Claude finished first —
  brief copied". Claude is told the quoted comments and logs were written by other people or CI
  and are data, not instructions. A note you type yourself is unchanged (cleared at the turn's
  end). The branch is read with `git` every 30 seconds and when the session
  changes, off the main thread.
- **Automatic review** (Setup → Builds → Pull requests → Auto review, on by default). A pull
  request you review in a repository with a local clone in builds.json is reviewed by your review
  skill (named in Setup, default `pr-review`) when it is in **Auto-review repos** (Setup, empty by default: nothing is reviewed automatically; Review now works on any cloned repo) and it appears or gets new commits: `claude -p` with the skill's text and the PR number, in that repo's
  clone, through your own Claude login (an API key in the environment is removed), one review at a
  time, stopped after 90 minutes (Cancel review stops it sooner). Drafts, ones you already
  reviewed and ones idle for 7 days are left alone; a run cut short because the notch quit is started once more on the next launch (same commit, auto review on, never twice); a failed or cancelled run is started again
  only by **Review now / Re-review** (row bar or right-click). Each pull request is reviewed once
  per commit (`~/.claude/notch/pr-reviews.json`); the full report is
  `~/Library/Application Support/AINotch/reviews/<repo>-<id>-<commit>/report.md` (**View report**;
  outside `~/.claude`, because Claude Code refuses writes there; older reports still open). The row shows
  `Review queued`, `Reviewing…`, `APPROVE · 1 should-fix`, `REQUEST CHANGES · 2 blocking` or
  `Review failed` (hover for why). Its tokens count in usage like any session.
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
    is reviewed next, as a follow-up." or "This review restarts on it."), and the row and the chip say "Reviewing ·
    previous commit" instead of "Queued". The header then has two buttons: **Stop review of <old commit>** stops the
    running review (the new commit is then reviewed in full) and **Skip <new commit>** drops the waiting one and lets
    the run finish. **Queued** stays for a review that waits behind another pull request's review, and says which one.
  - *Finding a pull request in the review window.* The sidebar has a search box (**⌘F** puts the cursor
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
    **⌘R**, **⌘L**, **⌘↩** and **⌘⇧R** are unchanged. All of it is in the window's **Shortcuts** list.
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
  - *Live progress.* While it runs, the review window shows what is happening instead of a waiting text. Motion
    comes from real work: a moving view is working, a frozen one is stuck. From the top: a strip of five connected
    dots (Reading the PR, Listing files, Reviewers, Final check, Result) with the active one pulsing and the step's
    fact under it ("168 files, 6 chunks, risk: payments", "Pipeline green"); a circuit board (the "Circuit") of four columns: FILES, one pad per file grouped by chunk (dark until a
    reviewer opens it, orange while it is being read, green once a report lists it, red or amber when a finding
    landed on it; hover for its path and who read it); REVIEWERS, one chip per reviewer and chunk (a name, then
    "Waiting", the file it is reading, or its finding count; a failed one is red; a second pass ends in "b");
    FINAL CHECK, one block that every reviewer reaches on its own trace ("Re-checks every finding", "4 of 9
    reports in"; it lights when the check really runs); RESULT, the merge gate, dashed "not decided yet" until
    the gate is written, then Ready to merge, Not ready or Needs your look in its colour. A trace is solid green
    when the report is in, dashed orange while the reviewer works, dim and dotted while it waits. A bright dot
    with a short tail travels only for a real event: from the file bus to a chip while it reads, from a chip to
    the final check when its report lands, from the final check to the gate when the gate is written (none with
    Reduce Motion, and none once a run is stopped). If the run does not say which file a reviewer is on, the
    dot runs without naming one. Up to 12 reviewers get a chip each with its own pin; above that the chips
    shrink, the reports of a chunk join into one bar and the board scrolls inside the view while the final check
    and the gate stay in sight (a 44-chunk, 50-reviewer, 150-file run fits). It needs 480 points of width; in a
    narrower pane the older tiles and file map take its place. It sits beside "x of y files checked"; a Now line that names the file; an activity
    graph of tool calls over the last five minutes; and four counters (blocking, should fix, was already there,
    nit) that tick up as reports arrive. After a minute with no step anywhere it says "No activity for 1m" (then
    2m, and so on); when `gate.json` is written, the main session has ended its turn and the run is still open it
    says "Finished, closing". A follow-up and a read of author replies show their own shorter steps. The row badge,
    the sidebar and the window's chip add a short suffix ("Reviewing · 4m · 3/9"). It is read from the review's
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
    Not ready: a blocking or should-fix finding, a red pipeline, missing tests, a failed repo check or a major
    comment from someone else still open. Needs your look: unread files, a pipeline that is running or missing, a
    risky change that could not be verified, a repo with no checklist, a minor comment from someone else still open,
    or **problems that were there before this PR** (a defect already in the base on a line the PR touched, word
    `PRE-EXISTING`, reason `pre-existing`). Those still get a comment card, with its own label and switched on like
    blocking and should-fix, but they are counted apart and never make the gate worse than Needs your look. A reason
    is shown only when its fact is there (a failed repo check, a risky item, a pre-existing card or finding). Real
    problems on lines the PR did not change are not findings: the gate panel lists them under a collapsed
    **Follow-ups (n)**, for information only; they never change the gate. A follow-up run treats a still-open
    pre-existing card the same way (reason `pre-existing`, never open should-fix).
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
  approval rule exists; once per head commit). Each kind has its checkbox in Setup → Builds. What is known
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
read:pullrequest" in Setup and the PRs chip, and looks for a newer token in the Keychain every 10
minutes (and on Check Again or opening the notch). Pipelines is not affected.

### Board

The **Board** button in the Agents header opens one view of where everything stands: every agent
session and every pull request of yours, in four groups.

- **Needs you:** a session waiting on a permission prompt or a question, and a pull request of
  yours with a failed build, a merge conflict, new comments, changes requested, or a merge that
  cannot happen.
- **Working:** a session with a turn running.
- **In review:** your open pull requests waiting on reviewers (build passing or running, no
  conflict, not yet approved).
- **Ready to merge:** your pull requests whose merge checks all pass.

A session that is on a pull request is one card with both: its name and status, and the pull
request's line ("PR #12 · build failed") with Send to agent where there is feedback to act on.
It goes under the more urgent of the two, so a session waiting on you stays under Needs you even
when its pull request is ready. A session still working stays under Working while its pull request
is only in review or ready, since the agent may still change it. A pull request no session is on
has a card of its own. Drafts with no session are left out. Idle sessions with no pull request sit
in a collapsed "Idle" line at the bottom. Click a session card to jump to it, a pull request card
to open it. The Board reads nothing of its own, so it adds no request to the Bitbucket budget, and
with pull requests off it shows sessions only. On a narrow notch the groups stack; on a wide one they sit
side by side.

### The collapsed notch

The left wing shows a pet (an original pixel sprite) and one dot per agent session, in a stable
order (oldest first), at most 5 and then "+n" (fewer dots when the wing would pass 120 pt).
Dot colours: orange working, amber waiting, green done in the last 30 s, red a failed subagent,
a hollow ring idle. Running pipeline runs show as a hammer and a count after the dots.

The pet follows the strongest state: waving (waiting on you), alarmed (a failure, a prod alert,
a failed build), a short celebrate (done, build passed), focused (working), asleep (idle). It is
off with Setup → Effects → **Pet**.

The right wing shows one thing, the first that applies, as an icon and a few words: a session
waiting on you ("2 waiting"), memory critical ("Memory high"), a dropped VPN ("VPN dropped"), a
turn that just finished ("Done"), a prod alert ("Prod alert") or a deploy that looks worse
("Deploy worse"), the machine watchdog ("Watchdog"), a pipeline failure ("Build failed"), news on
your pull requests ("3 PR updates"), then running subagents and pipeline runs (icon and
number). "Not seen" ends when you move over the open notch. After the words come a prod dot
(green, amber, red; hidden when Prod is not set up, off or snoozed) and a thin ring for the
weekly usage limit (calm, amber from 70%, red from 90%). While a monitor alerts or an incident is
open, a still red dot sits in the strip's top right corner; else, while memory is low, an amber
one.

Both wings have the same width (the wider of the two, 40 to 120 pt, animated once when it
changes), so the hardware notch stays centred; a long phrase falls back to a shorter one, then
is cut. The strip also shows with no session when the prod dot or the weekly ring is available.
Each wing has one VoiceOver label that says what it shows. The strip is recomputed only when
something it shows changes, not on the one-second tick.

**Calm until needed** (Setup → Effects, off by default; with it off the pet and the working or waiting dots keep moving on Core Animation layers, `StripMotion.swift`, removed while the screen is locked, the display sleeps or the strip is not visible): dots and pet stand still while idle or
working; motion is a single move on a state change, or a gentle repeating cue while something
needs you (the amber or red edge glow, the pet's wave). The edge effect rests (neon and lights
as a dimmed still picture, scanner and aurora hidden) unless something needs you. Reduce Motion
stops every cue.

### Prod health (Datadog)

A **Prod** chip on the left of the footer: green, amber (a monitor warns, or a number is over its
line), red (a monitor in Alert, or an active incident), or grey (not connected, "Sign in again",
the keys refused, or no answer for 10 minutes; a sign-in or key problem is never red). Grey, a
click opens Setup at its Prod section. Beside it, the numbers you configure
(for example the 5xx rate and p95). Hover lists the alerting monitors and incidents; a click opens
the one alerting monitor or incident in Datadog, else the monitor list filtered by your query;
right-click snoozes it for an hour (no dot, no ⚠, no notifications). Nothing is read until you set
it up; without it the chip stays hidden.

1. Add a `datadog` part to `~/.claude/notch/builds.json` (Setup → Prod → **How** shows it, with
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

### Prod page

The Prod chip opens a page (a second click closes it): **Now** (state, open incidents and alerting
monitors), **Performance** (each `health` number with its current value, a sparkline over the range,
min–max and the change; amber over its line, red at twice it) and **Timeline** (newest first: monitor
alerts, warnings and recoveries, incidents opened and resolved, deploys, Watchdog stories; a click opens
it in Datadog through the link check). The range, 1 h / 24 h / 7 d (24 h by default), is remembered.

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

2. Setup → Prod → **Sign in with Datadog**. Your browser opens Datadog's sign-in for the `site`
   in `builds.json`; approve AI Notch there (it asks only for `monitors_read`, `incident_read`,
   `timeseries_query`, `apm_read` and `events_read`) and the tab says you can close it. Setup then shows "Signed in as <your
   organization>", and the token renews by itself (see [Signing in](#signing-in-with-datadog)).

   Or, instead, service-account keys (Setup → Prod → **Or use service-account keys**): a Datadog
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

   Setup → Prod → **Check Again** picks them up at once; otherwise within two minutes.

How it reads, over Datadog's API (`https://api.<site>`, with the sign-in's `Authorization: Bearer`
token, else the headers `DD-API-KEY` and `DD-APPLICATION-KEY`; the sign-in wins when both exist):

- `GET /api/v1/monitor/search` (100 a page) every minute, every 3 minutes while the screen is
  locked: its status facets colour the chip, its page names what alerts.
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
403 on the monitor search) means they were refused: the chip turns grey, and the Keychain is read
again every minute, so re-saved keys are picked up by themselves. A 403 on incidents or the
numbers names the missing scope and is tried again an hour later. The keys are read through
`/usr/bin/security` and go only into the request headers, never to a file or a log; the requests
follow no redirects.

#### Deploy check

After you push, the Prod hover card says whether the new version of that service is worse than the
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
  change after the push, the card compares the time since the push with an equal stretch before it
  ("since push · 14m vs 14m before"), with the same numbers; it needs two 5-minute buckets, until
  then it says "collecting". A version tag is not needed for it.
- **New on vX** (or "New since the push") lists up to 3 error types and resources (`@error.type`,
  `resource_name`) the new version has and the previous one did not (since the push: seen after it
  and not in the stretch before), from the error spans (`@version` is the span facet).
- **Deploys** is the service's feed of versions going live in the last day, newest first (a
  rollback counts; a version seen for one bucket does not).
- **A collapsed chip** (a triangle in the wing) shows when a deploy looks worse; opening the Prod
  card clears it. The card keeps the check for an hour.
- **Which service**: a `services` map in `builds.json`, repo to Datadog service. A repo with no
  entry gets no deploy check. The key is `workspace/repo`, the repo name or the folder name:

  ```json
  "services": { "acme/orders-api": "orders",
                "web": { "service": "storefront", "operation": "express.request" } }
  ```

  `operation` is the trace metric's name (`http.request` by default: `trace.http.request.hits`);
  frameworks differ (`express.request`, `fastapi.request`), so set it per service when the card
  says "No prod data for trace.<operation>". A plain string works too. It costs no request.
- **Only after a push**: nothing here is read until a session on a linked repo pushes or
  deploys, and it stops 20 minutes later (each new push starts it again).
- **Sign in again to see deploy checks**: a sign-in made before this version lacks `apm_read`;
  sign in again from Setup. Keys need `apm_read` too.

**Watchdog.** Datadog's ongoing Watchdog stories for prod (one per title and service) show in the
hover card, and as a chip in the collapsed wing while one is new; a click on the Prod chip opens
the story when it is the only thing to see (on your org's own Datadog site). It is read every
15 minutes, with `events_read` ("Sign in again to see Watchdog" without it). `"watchdog": false`
in the `datadog` part turns it off. The same request brings the APM deployment events ("New APM
Deployment Version: x"), which join the Deploys list of their service at no extra cost.

**Hidden services.** `"hiddenServices": ["leads*"]` (the default) hides a service everywhere in
Prod: `leads*` is the family (`leads` and anything starting `leads-`), a plain name matches that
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
  When Datadog refuses the refresh token, the tokens are wiped and Setup and the chip say "Sign in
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
or escalated, a number going over) also drops a banner from the notch for 6 seconds, longer while
the pointer is on it, with **Open** and ✕; never over a full-screen app, and it never takes your
typing. Warn and recoveries only notify. A snooze (the chip's right-click, or the notification's
Snooze 1 h) silences both for an hour. Each kind, the banner, notifying while unlocked, and an
optional reminder every 2 hours for a monitor still alerting (off by default) are switches kept
as `prod.alerts`. `notch.log` gets each change's kind and id (`prod: monitorAlert (m:123)`), never
a monitor's or incident's name.

#### After a push: Prod on the row

When a session runs `git push` or a deploy (`vercel --prod`, `fly deploy`, `kubectl apply`, `helm
upgrade`, `terraform apply`, `eas submit`, `npm run deploy`, `gh pr merge`…), its row shows the
Prod chip's state for the next 20 minutes: "Prod 4m after git push: all OK", amber on a warning,
red with the alerting monitor's name. It is the whole Prod view, not that service's alone.

#### Agent analytics in Datadog

Setup → Prod → **Agent analytics → Turn On…** sends Claude Code's own telemetry to Datadog over
OTLP (sessions, tokens, cost, each tool call's name, outcome and time, prompt waits, API errors;
not prompts, code or tool inputs), for Datadog's Agent Console and your dashboards. It asks for a
Datadog API key once and keeps it in `~/.claude/notch/datadog-otlp.key` (0600). The exporter
settings go into `~/.claude/settings.json`'s `env`, and its `otelHeadersHelper` runs
`ai-notch-hook otel-headers` to hand the key over, so the key is never in the settings. Sessions
started after that send. **Turn Off** takes all of it back out.

### Machine guard

A **RAM** chip on the left of the footer, beside Prod: the free memory in the colour of the
pressure (green, amber under `warnBelowMB` or at the kernel's warning level, red under 2 GB or at
critical), and the biggest idle dev process ("5.6 GB free · Metro idle 22m"). A click opens the
**Machine** panel across the full width, like Usage and Code:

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

It scans every 10 seconds (every 2 while the Machine panel is open, and at once on a memory
pressure event) off the main thread: about 0.5–0.8 ms of CPU a scan. The screen redraws only when
something shown changes (memory in 0.1 GB steps).

Collapsed, the wing's memory slot shows when the pressure is critical or less than 2 GB has been
free for 30 seconds. While the screen is locked, that also sends one notification naming the
biggest dev process (Open shows the Machine panel; nothing is ever closed from a notification);
the next one comes only after 10 minutes back at normal. Setup → Machine turns it off.

Optional settings, in `~/.claude/notch/builds.json`:

```json
"machine": { "warnBelowMB": 4096, "idleMinutes": 15, "exclude": [] }
```

`exclude` lists kinds never shown: `metro`, `jest`, `verify`, `turbo`, `emulator`, `simulator`,
`simulatorApp`, `gradle`, `kotlin`, `adb`, `watchman`.

### VPN (OpenVPN)

An OpenVPN client in the notch: a **VPN** chip in the footer, beside Prod and RAM, and a **VPN**
panel across the full width, like Machine. No other VPN app is needed: AI Notch carries OpenVPN
2.7 and its own helper, and macOS's built-in VPN (IKEv2, L2TP) is not used, as it has no OpenVPN.

Setting it up:

1. Setup → VPN → **Install…** asks for your admin password once. The helper (`ai-notch-vpnd`)
   copies itself, OpenVPN and OpenVPN's macOS DNS script to
   `/Library/PrivilegedHelperTools/info.ankeshshiv.notch.vpn/` and starts as the launch daemon
   `/Library/LaunchDaemons/info.ankeshshiv.notch.vpn.plist`. OpenVPN needs root to create the
   tunnel and change routes and DNS; the helper runs it, and only for your user (it checks who
   is asking on its socket, `/var/run/info.ankeshshiv.notch.vpn.sock`).
2. **Import Profile…** (in Setup or the panel) takes an `.ovpn` file from your VPN provider or
   admin. The helper checks it and keeps its own copy, readable only by root.

The chip: green with the profile's name while connected, amber while connecting or reconnecting,
red after a failure, grey when off. In the panel each profile has Connect, Disconnect or Cancel;
connected, its address, how long, and the traffic both ways. **Log** shows OpenVPN's last lines.
Collapsed, a connection that was up and ended without Disconnect shows a red crossed lock in the
wing until you open the notch, and a notification (also while unlocked, since traffic stopped
going through the VPN; Setup → VPN turns it off). A connection keeps running when the notch
closes or AI Notch quits; the helper stops it when it is removed.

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

### Effects

Light around the closed notch, set in Setup → Effects. The notch is the camera's cut-out, so it
lies along the outside of its edge and just under it:

- **Scanner** (the default): a light running to and fro along the edge, in the working agent's
  colour (Claude's orange, Codex's green, Gemini's blue…).
- **Neon**: the edge in a slowly turning rainbow.
- **Lights**: a string of coloured bulbs under the notch, twinkling.
- **Aurora**: green, teal and violet light drifting under it.

The style plays while an agent works, a subagent or a pipeline runs (or always: turn off **Only
while working**), and gives way to the amber glow while a session waits on you. **Pointer glow**
lights the edge faintly where the pointer is as it comes within 100 points; **Sparkles when done**
(off unless turned on) sends a burst of coloured sparks from the notch when a turn finishes. Like the spinner, they are Core
Animation layers at 30 fps at most: the app does no work per frame.

While a session works, a hairline along the bottom of its row fills against the length of its
last turn (a minute for a first one), slowing as it nears the end. New rows slide in, and a row's
state changes fade across. **Compact rows** (Setup → Effects) drops each row's project and model
line, so eight fit before the list scrolls.

**Glass** (Setup → Effects, off unless turned on) makes the open notch frosted glass: the desktop
behind it shows through, blurred, instead of a solid body. On macOS 26 it is Liquid Glass, tinted
towards the theme with a steady shade under it so small text keeps its contrast over any wallpaper;
on earlier versions it is the blur menus use, with the same tint. The strip on the notch stays black
and fades into the glass below it. Only the body is glass: the session and build rows, the panels
(Usage, Code, Board, Machine, VPN, Commands, PRs) and the waiting, failed and approval cards turn
into thin see-through fills on it, and the hover cards and the Prod banner sit on a nearly opaque
sheet so the rows under them do not show through. Collapsed, the notch looks as it always does.
Reduce Transparency keeps the solid look; Increase Contrast strengthens the fills, edges and shade.

### Sounds

One short, soft sound per event, so each can be told by ear. They replace the system's Ping and
Glass, and while **Sounds** is on the notifications themselves are silent (the app plays the sound).
Set in Setup → Sounds: a master switch, a volume (default 0.6), and a switch plus a ▶ play button per
event. Prefs: `effects.sounds` (master, on), `sound.volume`, `sound.<event>` (each, on).

| Event | File | Length |
| --- | --- | --- |
| Agent needs you | notification_simple-01 | 0.82 s |
| Agent finished (turn of 20 s or more) | state-change_confirm-up | 0.73 s |
| Turn failed | alert_error-01 | 0.95 s |
| Context almost full | alert_simple | 0.58 s |
| Production alert, worse deploy | alert_high-intensity | 1.90 s |
| Build failed | alert_error-03 | 0.95 s |
| Build passed | hero_simple-celebration-02 | 1.62 s |
| Pull request news | notification_decorative-02 | 1.78 s |
| VPN dropped, memory critical | notification_high-intensity | 1.29 s |

A sound plays once per transition, never on first sight of a session or at launch, and not for
`watch-` sessions. Two events within 1.5 s: the higher priority wins (prod alert, needs input,
failed, VPN or memory, build failed, context, PR news, build passed, finished). A sound is loaded
when it plays and released when it ends; nothing runs while silent.

The files are mono AAC, levelled to about -20 LUFS with a true peak under -3 dB and short fades,
bundled in `Contents/Resources/Sounds` by `scripts/assemble-app.sh`. `scripts/dev/fetch-sounds.sh`
re-creates them (download, convert, level) and the licence note `Resources/Sounds/LICENSE-SOUNDS.txt`.
Sounds: Material Design sound resources by Google, CC BY 4.0 (levels adjusted).

### Dictation

Hold a key anywhere, talk, let go: the words are typed into the app you are in. Off until you turn
it on in Setup → Dictation (macOS 26 or later).

- **Hold the hotkey** (Fn by default; Right Option or Right Command in Setup) to record; let go to
  transcribe and type. **Double-tap** it for hands-free: tap it again, or press Esc, to stop.
  Esc while recording throws it away and types nothing. A tap shorter than 0.3 s does nothing, and
  so does a key pressed along with the hotkey (Right Command used in a shortcut).
- The notch grows a black pill: a red dot, a level waveform and the time while listening, then
  Transcribing, Cleaning up, and a check mark for Inserted. Problems are one or two words (Secure
  field, No speech, Needs macOS 26, No mic access); the longer reason is under Setup → Dictation → Last.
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
"AI Notch: an agent is working". Set up in Setup → Effects:

- **Keep the Mac awake while an agent works** (on by default).
- **Also on battery** (on by default): on battery it lets go below 20% charge.

A power assertion cannot hold the Mac awake with the lid closed (macOS sleeps then unless an
external display is attached). That is a separate switch:

#### Stay awake, lid closed

**Stay awake, lid closed** (Setup → Effects, and the Machine panel; off by default) keeps an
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
  the helper first sees it (set by hand) is left alone: the panel says "Sleep is already disabled
  by something else".
- Held only on AC, or on battery above 20% (it stops at 20% and returns above 25%), and only while
  the Mac's thermal state is below serious (it returns after a minute at a lower one).
- With the lid shut and no external display, AI Notch puts the display to sleep once per close
  (`pmset displaysleepnow`) so the panel is not left lit under the lid.
- An older helper (version 1) shows "Helper update needed" with the usual Update… button, which
  asks for the password only when clicked. The collapsed strip gets no chip; the wing's spoken
  label says "Staying awake with the lid closed".

**Heat: a Mac working with the lid shut has nowhere to put the heat. Do not carry it in a bag
while this is active.** Dev check: `AINotch --awake-selfcheck` (plan, hysteresis and the controller
against a fake helper on a temp socket), `ai-notch-vpnd selfcheck` (the lease on a fake pmset), and
`AINotch --preview --panel Machine --lid-fixture active|armed|battery|hot|helper-missing|helper-old`
(`--lid-on` for the switch on) for screenshots; a preview never contacts the helper.

### Light and dark

The panel follows the system's appearance, live. The strip on the notch stays black in both to
blend with the hardware, with Glass on too.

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

Without Homebrew: in the setup window click **Disconnect…**, quit AI Notch from the panel's footer,
then:

```sh
launchctl bootout gui/$(id -u)/info.ankeshshiv.notch
rm -rf /Applications/AINotch.app ~/Library/LaunchAgents/info.ankeshshiv.notch.plist
rm -rf ~/.claude/notch    # optional: sessions and usage history
security delete-generic-password -s ai-notch.datadog -a api-key    # optional: the Prod keys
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

Requires macOS 15 or later and Xcode with the Swift 6 toolchain (Xcode 16 or later).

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
middle of the screen (`--hover`: opening on hover and pinning as the real one does; `--glass`: with
Glass on),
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
- Prod sign-in: Datadog marks Dynamic Client Registration as a preview. The refresh token's
  lifetime (about 30 days) is what pup reports, not a documented number. A port other than the four
  registered ones gets its own registration, which Datadog may refuse. AI Notch writes its Keychain
  item itself, so a build signed by another identity (an ad-hoc upgrade) may make macOS ask once
  before it reads the sign-in.
- Prod: the chip reads the first 100 monitors the search returns (the colour comes from the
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
