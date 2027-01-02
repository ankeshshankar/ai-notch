# Dev helpers

- `swiftc -O click.swift -o /tmp/click && /tmp/click <x> <y> [right]` — a real (or right) click at
  global top-left points (pointer put back after); `/tmp/click info` prints the notched screen's size and notch height.
- `swiftc -O move.swift -o /tmp/move && /tmp/move <x> <y>` — moves the pointer (e.g. onto the notch).
- `AINotch --preview` (from `.build/release`) — an always-expanded copy mid-screen for screenshots
  (`screencapture -x -R x,y,w,h out.png`); kill it afterwards. With the panel 470 wide, its window
  top is at `screen.midY + 300` (AppKit), i.e. y ≈ 284 on a 1169-tall screen.
- `AINotch --preview --collapsed` — the closed notch in the same place.
- `AINotch --preview --sky 14:00` — the open notch with the window as at that time.
- `AINotch --preview --studio-scene <agents>[,<name>…]` — the notch's room on made-up data, with 0 to 11 agents and these
  things that need you, in order: `approval`, `question`, `several`, `many`, `form`, `edit`, `plan`, `long`, `long-edit`,
  `long-plan`, `chat`, `failure`, `handed`, `copied`, `stopped`, `deploy`, `production`, `stuck`, `stucks`, `reminder`, `merge`. For example
  `--studio-scene 8,question,failure`. Buttons only pretend. With `--strong`, Increase Contrast; with `--no-metal`, as on a Mac whose graphics
  chip cannot be used; with `--hover`, it opens under the pointer and closes behind it.
- `AINotch --studio-render <folder> [--only <name>]` — every state of the closed and the open notch as 2x pictures, with no window on screen.
- `AINotch --studio-film <folder> [--fine 3] [--from <s>] [--to <s>]` — the promo video's notch: it opens, answers three things and closes, as 30 pictures a
  second of a 960x540 desktop with nothing behind it, and `marks.json` with the time and place of every click. Made-up data, no window on screen.
- `AINotch --studio-bench` — opens, closes, turns back half way, answers and lets the next one come, with 8 made-up agents (about a minute, on
  screen, silent): the frames that came late, the graphics chip's and the main thread's time per frame. `--closed` counts frames and CPU
  while it is closed and quiet, then closed and working. `--answers [folder]` clicks and types through every kind of answer; `--ways [folder]` walks every other way in
  and out: the menu, the VPN page, the keys, and each thing in the room with the dashboard page it opens (the folder gets a picture of the menu and of
  the VPN page). The last two exit 1 when something is wrong.
- `AINotch --notch-selfcheck` — the notch's rules: what counts as "needs you", paging, Hide, a tap acting on the item on screen, the allow and deny shortcuts, what an agent is said to do; and one made-up day on which the closed notch, the opened notch and Today must say the same number.
- `AINotch --studio-selfcheck` — the notch's room, by hand-stepped clock and off screen: each kind of thing with its buttons, the same character for the same chat, the closed notch in every state and that it asks for no frames while it rests, the plan limit, opening turned back half way without a jump, no text cut and no button moved at texts from 1 to 3000 letters.
- `cat ~/.claude/notch/opens.json` — how often the notch's VPN page and each dashboard page was opened, per day (180 days kept, numbers and fixed names only, never sent anywhere). Totals: `jq '[.[] | to_entries[]] | group_by(.key) | map({(.[0].key): (map(.value) | add)}) | add' ~/.claude/notch/opens.json`. A dev run counts only in its own `CLAUDE_NOTCH_SESSIONS` folder.
- `AINotch --reminders-check` — Remind me, on a made-up store: set, change, remove, due, after sleep, a restart, a pull request merged first, no answer from Bitbucket, and a click on Done that must not open the row. It never writes the app's own reminders.
- `AINotch --stop-watch-check` — the alerts for agents that stand still, on made-up logs: told once per stop, together within a minute, Not now, a restart, a question's time, the Mac asleep, off in Setup. `--stop-watch-bench` prints what watching costs with this Mac's chats (times and counts only).
- A live prompt test must run in one shell: a fake session gets this chat's process id, and a new shell of the same chat reads as "the approved command started", which withdraws the prompt.
- `AINotch --preview --hover` — the closed notch in the same place that opens on hover and closes when the
  pointer leaves, like the real notch: for testing hover and click-through without touching the real one.
  With `--debug`, each pointer tick prints `expanded`, `looking` and `key`.
- `<sessions>/preview-builds.json` (with `--preview`) — fixture EAS builds and Bitbucket runs in
  the sources' own JSON shapes (see `BuildFixtures.swift`); a key ending in `Ago` is seconds before
  now. Each source the file leaves out runs for real (when `builds.json` sets it up).
  [`preview-builds.json`](preview-builds.json) here is a sample with neutral names: copy it into a
  `CLAUDE_NOTCH_SESSIONS` folder for a preview of every row state. Reread on change, so editing it plays a state
  change; `--notify-unlocked` lets a preview run from the app bundle notify without locking
  (session banners too; clicks and reopens are logged to `notch.log`)
  (pull-request notifications included: run `AINotch.app/Contents/MacOS/AINotch --preview
  --notify-unlocked` with the stub's variables).
- `AINotch --eas-failure <build id>` / `--bitbucket-failure <ws/repo#n>` — the text Copy failure
  copies, printed; `AINotch --redact <file>` — the masking alone.
- `AINotch --bitbucket-runs <ws/repo>` — one poll of a repository as the app does it: each run,
  whether it is mine, waiting or stale, its selector and usual time, and the requests it took.
  `AINotch --bitbucket-watch <seconds>` — the whole Bitbucket poller headless for that long,
  printing each snapshot and the rolling request count (`CLAUDE_NOTCH_BITBUCKET_SWEEP=<s>` changes
  the 5-minute sweep for a test; `CLAUDE_NOTCH_TEST_OPENS=70,90,140` opens the notch at those
  seconds and closes it 3 s later; with `CLAUDE_NOTCH_BUILD_TIMING=1` each sweep and each opening
  prints what it listed and skipped).
- With `CLAUDE_NOTCH_BUILD_TIMING=1`, EAS prints `eas boost <reason|off>` and `eas next in <s>` on
  each poll: a fixture with only a running Bitbucket run of the fixture owner (EAS left real)
  shows the 25 s boost and its end.
- `AINotch --eas-compare -` — three GraphQL list calls and two CLI ones, timed.
  `CLAUDE_NOTCH_EAS_TEST_SESSION=bogus` (auth), `CLAUDE_NOTCH_EAS_TEST_SCHEMA=1` (a field EAS does
  not have) or `CLAUDE_NOTCH_EAS_GRAPHQL=http://127.0.0.1:9/graphql` force a GraphQL failure, for the app's CLI fallback.
- Fixture keys beyond the sources' own: `eas.cliUser`, a build's `usualDuration`;
  `bitbucket.owner`, a run's `usualDuration`, `logLine` and `testCases` (a test_cases page);
  top-level `health` (`eas`, `easDetail`, `bitbucket`, `bitbucketDetail`) for the status badges.
- Every test server's address (`CLAUDE_NOTCH_BITBUCKET_API`, `CLAUDE_NOTCH_DATADOG_API`, `CLAUDE_NOTCH_EAS_GRAPHQL`,
  `CLAUDE_NOTCH_LINEAR_STUB`, `CLAUDE_NOTCH_POSTHOG_STUB`) must be `http://127.0.0.1:<port>…`; anything else is ignored and
  logged. With one set, the app never touches the real Keychain.
- `CLAUDE_NOTCH_BITBUCKET_API=<base> CLAUDE_NOTCH_BITBUCKET_TEST_TOKEN=<t>` (or
  `CLAUDE_NOTCH_BITBUCKET_TEST_TOKEN_FILE=<file>`, reread like a re-saved Keychain item) — the
  Bitbucket source against a stub server instead of api.bitbucket.org (`CLAUDE_NOTCH_BUILDS_CONFIG=<file>`
  for a `builds.json` of its own, the repo list included); `CLAUDE_NOTCH_BUILD_TIMING=1` prints each fetch's time and thread, and the main
  thread's cost per minute.
- `python3 bitbucket-stub.py <state.json> [port] [requests.log]` — a stand-in for Bitbucket Cloud
  for both lanes, Pipelines and pull requests, in Bitbucket's own JSON shapes: `fields=`, ETags,
  `q=` (a small BBQL), scopes per token (a 403 naming the missing one), `/user`, commits, merge
  checks, and a `timeline` of changes (approve, changes, comment, addReviewer, status, push,
  merge or decline (with who closed it), a new head commit, a merge conflict, a 429, scopes taken away); pull requests carry comment text and inline file:line, a pipeline has a named failed step and a log of any length. The docstring has the state file's keys; each request is a
  line in the log with its lane (`pl`, `pr`, `owner`). Run the app (or a dev flag) with
  `CLAUDE_NOTCH_BITBUCKET_API=http://127.0.0.1:<port>/2.0`,
  `CLAUDE_NOTCH_BITBUCKET_TEST_TOKEN=<state.token>` and `CLAUDE_NOTCH_BUILDS_CONFIG=<a builds.json
  listing the stub's repositories>`. Against a stub the muted and seen lists use keys of their
  own (`prs.muted.stub`, `prs.seenNews.stub`).
- `AINotch --release-board-selfcheck` — the release board: key save and read back through a throwaway Keychain item (a key with a space or quote is refused), re-run and roll back as dry runs (what would be sent, and the confirm text), the config defaults.
- `AINotch --release-board-preview` — the release board alone on the mockup's sample data, opened at once (`--theme light|dark`, `--ask rollback|rerun` opens a confirm sheet, `--query text` searches); the window number and frame go to stderr as `board-window`. `--behind` keeps it under every window and never takes the focus; `screencapture -x -o -l<number>` takes its picture there. Actions are dry runs and the Keychain is refused.
- `AINotch --keychain-selfcheck` — the keychain gate: every accessor refuses and none reaches the Keychain when blocked. Dev copies never touch the Keychain: only the signed, installed app (identifier + Apple team signature, run from a `.app`) is allowed (`KeychainGate`); `CLAUDE_NOTCH_NO_KEYCHAIN=1` forces it off. Self-checks with a throwaway Keychain item print "skipped: dev build".
- `AINotch --preview --panel VPN` opens the notch on its VPN page for a look.
- `AINotch --perf-selfcheck` — the speed work: the shared process table, the usage ledger's write gap, `notch.log` rotation (1 MB, one previous file `notch.log.1`).
- `CLAUDE_NOTCH_LATENCY_LOG=1` (stderr line per change of the session list, in ms) and `CLAUDE_NOTCH_POLL_ONLY=1` (no folder watch, 0.5 s tick: the old behaviour) time a hook event against the list; see `--preview` with `CLAUDE_NOTCH_SESSIONS`.
- `AINotch --day-history-selfcheck` — each chat's day on made-up logs and transcripts: requests, steps, waits, refused
  calls, interrupts, subagents, many writers, a crash in mid-write, midnight, a resumed chat, sleep, and no secret in a
  title. `AINotch --day-history-bench [days back]` reads this Mac's own transcripts and prints counts and times only.
- `AINotch --commands-bench <chat.jsonl> | --recent [hours]` — reads whole chat logs for their background tasks, as the app
  does once after a start, and prints sizes, times, memory and counts only.
- `AINotch --commands-tasks --times 20` — what one scan for background tasks costs with this Mac's chats: counts and times only.
- `python3 scripts/dev/test-question.py [hook] [older hook]` — a question answered by a stand-in app on its own socket: what the hook tells the app about each option, and that Claude Code gets its own input back plus the label picked; with an older hook too, both must print the same bytes.
- `python3 scripts/dev/test-day-history.py` — the same log written by the built hook for Claude Code, Cursor and Codex
  events, 24 at once included, in a temp folder.
- `python3 scripts/dev/test-own-chats.py [debug|release]` — who started a chat, and runs whose process is gone: stand-ins at
  the paths the real agents have (VS Code, a terminal, the Cursor app, `claude -p`, the Agent SDK, Cursor's and Codex's
  command lines) run the built hook in a temp home; `AINotch --own-chats-selfcheck` then says what the store, Today and
  Agents make of them. A permission asked by a run, a killed process, a reused pid and an old file are in it; so are Codex's
  long-lived service, also when it has a chat again that you went on with elsewhere, a run that is resumed by hand, a closed chat in the day's log and a Cursor that quits in mid-turn. Agent
  Factory's service runs Claude Code, Codex and Cursor in an app, out of a build and installed, with its word, without and with an unknown one.
  Also runs in tmux, in a group of their own and out of the Cursor app's chats, each beside one that was typed (in a zsh and a fish there, also in a window that a chat opened), and runs gone on with in
  Claude Code's background.
  An absolute folder instead of `release` tests the build in there.

- `AINotch --awake-selfcheck` — when the Mac is kept awake (grace, battery, setting) on made-up
  inputs, then a real power assertion made, found in the system's list by name and released
  (also with the setting turned off mid-grace), and the zombie check the session grace uses;
  exits 1 on any failure.
- `AINotch --cursor-usage-selfcheck` — Cursor's usage parsing and totals on canned dashboard
  events (full and compact rows, not-charged and free-credit kinds, a repeated request, a page
  that is not the documented shape), then the ledger: totals per day and model, no double count
  on a re-read or a catch-up, a request that grew replacing its earlier reading, and the sign-in
  cookie's shape; then reading by API key, with 400 made-up histories that break off at random places in every known way: each
  must end complete with nothing counted twice; no network, exits 1 on any failure. The app polls the real dashboard only from
  the running app (`UsageScanner`); `--scan-usage` reads the ledger's saved Cursor totals only.
- `python3 test-cursor-usage.py [<AINotch>] [<copy of a ledger>]` — Cursor's usage by API key against `cursor-stub.py`, in a made-up home whose saved sign-in cannot be read: only requests after the newest one in the ledger are added and nothing before it changes, also with another account's key; a reading that breaks off at any page in any way (no connection, an error, a limit, a page that is empty, short or repeated, the app killed, the key changed) goes on later and ends complete; a bad key adds nothing; the wait after errors grows; one copy of the ledger is kept. About two minutes; exits 1 on any failure. It works on copies only.
- `AINotch --cursor-usage-run <copy of a ledger> [--polls <n>] [--minute <seconds>] [--key-changed] [--key-changes-in <seconds>]` — reads Cursor's usage into that copy as the app does, and prints what changed in it; it refuses the app's own ledger. `--minute` makes the waits shorter, `--key-changed` starts as after a new key in Setup, `--key-changes-in` changes it while a page is read. `AINotch --cursor-events-check <copy of a ledger> <yyyy-MM-dd> <yyyy-MM-dd>` — reads those days again with the API key and prints, by day and model, whether tokens, cost and requests are those of the ledger; numbers only, and it writes nothing. The app itself does not make this comparison. With the real key both work only from the installed app, which alone may read the Keychain.
- `AINotch --limits-check [claude|codex|cursor][=<folder>] …` — asks each account once, exactly as the app does, and prints its plan and limits; no e-mail and no id. `wait` between two of them holds until a line comes in. It writes nothing. `CLAUDE_NOTCH_NO_PROBE=1` keeps an app, a preview or a check from asking anyone.
- `AINotch --limit-alerts-check` — the limit alerts through the real account store, on made-up accounts in a folder and settings of its own: the first start after an update, the status line, each tool's answer, a chat's log, the next start, the switch and a try that failed; then the app's own store, connected as the app connects it. What would be sent is collected, never sent, and nobody is asked; exits 1 on any failure. What is told when is unit-tested (`LimitMarksTests`).
- `AINotch --codex-hooks-check` — what Codex says about AI Notch's hooks: connected, waiting for approval, not connected, could not ask.
- `python3 test-codex-limits.py [<AINotch>]` — Codex's limits and sign-in against a made-up `codex` in a made-up home: its two answers in both orders, signed in, signed out, refused, with an API key, never answering, and too slow to say its version; and that no process is left. About a minute and a half; exits 1 on any failure.
- `python3 test-cursor-limits.py [<AINotch>]` — Cursor's limits by API key against `cursor-stub.py` (a made-up key, a bad key, a redirect, an error, a slow answer, a token that ran out, a plan without a percentage), and that no key or token is in any output; exits 1 on any failure. `CLAUDE_NOTCH_CURSOR_API=http://127.0.0.1:<port>` is the stub's address, `CLAUDE_NOTCH_CURSOR_KEY=<made-up>` (or the path of a file with one) its key, read only with the stub's address set.
- Accounts beside `limits.json`: `accounts.json` (the folders added in Setup) and `account-limits.json` (the last reading of each). Both follow `CLAUDE_NOTCH_SESSIONS` (they are in its parent folder), so a preview with made-up accounts needs only that variable.
- `AINotch --board-selfcheck` — the counts every list of pull requests shares, on made-up sessions and pull requests; exits 1 on
  any failure. `AINotch --preview --board-fixtures` shows its sample pull requests, linked to sessions named `alpha` to `epsilon`
  (make them with the hook as `scripts/dev/ci-screenshots.sh` does), instead of the real ones. Set
  `CLAUDE_NOTCH_BUILDS_CONFIG` to a file holding `{}` to keep the preview off Datadog's Keychain item.
- `AINotch --dashboard-kit-check` — the dashboard kit's rules: words drawn whole or not at all, source states, text contrast in every appearance.
- `AINotch --dashboard-render kit <out.png> [--light] [--contrast] [--size 1320x860]` — every part of the kit in one picture, drawn in a window that never comes on the screen. `--contrast` draws the Increase Contrast colours. Pages add their own names (`DashRender.pages`).
  `production [--state healthy|alert|sudden|look|quiet|missing|reading|failed|empty|many] [--range 7d|30d] [--query words] [--aimed m118] [--over 47|release|Servers]` is the Production page on made-up answers (`--over`: the hover card of a bar, the release or a floor).
  `usage [--state normal|now|close|near|gone|early|old|missing|reading|counting|empty|many|live|key|two|five|six|stale|failed|model|real|out|side|signedout|aged|first] [--range 30d|year] [--query words] [--over week|five|spending|3|chat:c1|bar:<row>.<bar>] [--measure tokens] [--tool Codex] [--open chats,runs,repositories,models:Codex] [--more]` is the Usage page on made-up usage (`key` to `first`: made-up accounts — Cursor without a key, Codex too, five, six, old readings, failures, a model's own limit that is low, three accounts of which Cursor's use is not read, one running out, one limit beside the longest that is low, one signed out, one old reading, one read for the first time; `--over`: the hover card of a bar (`bar:1.0` is the second row's wide one), a house or a chat; `--measure tokens`: the switch on Tokens; `--tool`: one tool alone; `--open`: lists and rows that were opened; `--more`: its card with hours and totals).
  `--real` draws it on this Mac's own transcripts instead and prints the totals: give it `CLAUDE_NOTCH_LEDGER=<file>` and a
  `CFFIXED_USER_HOME=<folder>` that holds links to `.claude/projects` and `.codex`, and copies of `.claude/notch/limits.json` and of the last days of
  `.claude/notch/history` (which chats no person started), so Cursor is not asked. In a copied ledger the files must be named under that folder, as macOS spells it (`/tmp/…`, not `/private/tmp/…`), or all of them count as deleted chats.
  `prs [--state normal|empty|many|twelve|sixty|calm|long|one|reading|failed|unread|old|off|files] [--query words] [--over id]` is the Pull requests page on made-up data; `--over` is the pull request under the pointer.
  `pull-request [--state failed|passed|running|reviewing|long|not-reviewed|new-commits|out-of-date|elsewhere|stopped|no-pipeline|unread|files|commits|reviewers|branch|report|menu|confirm|mine-…]` is a pull request's own page.
  `issues [--state normal|empty|many|long|one|reading|failed|unread|old|ended|endedempty|refused|off|changed|waiting|notes|crowd|taken|clear] [--query words] [--picked id] [--over id]` is the Issues page: `--picked` is the letter that was clicked, `--over` the one under the pointer.
  `tasks [--state normal|one|many|long|first|empty|ended|off] [--filter all|running|failed|ended] [--sort active|longest|memory] [--query words] [--over chat|row:id] [--ask id]` is the Tasks page (`many`: forty chats with ten tasks each; `--ask`: a Stop that waits for its second click).
  `code [--state normal|reading|empty|first|nogit|quiet] [--query words] [--over days back]` is the Code page.
  `machine [--state normal|warning|full|idle|empty|first|small|long|reading|failed|off] [--query words] [--over time:0.4|part:used|row:id] [--armed id]` is the Machine page (`--over`: a time on the water, a part of the house or a process; `--armed`: a button that waits for its second click).
- `AINotch --tasks-page-check`, `--code-page-check`, `--machine-page-check` — those three pages: groups, filters, orders, search and sums on made-up data, each number the same as its store's, every state laid out at several sizes, and a window used with clicks, the pointer, the keys and VoiceOver's names. Nothing real is stopped or closed. Under a minute each; exits 1 on any failure.
- `AINotch --agents-page-check` — the Agents page: its three times, helpers, counts, whole words, changed files from a made-up transcript, and a click that reaches a hook through the approval centre (own socket, no window).
- `AINotch --dashboard-render agents <out.png>` — that page with made-up agents: `[--count 0|8|15] [--ask bash|long|edit|question|form|plan|window|three|none] [--long] [--open] [--picked a7] [--hover a3] [--filter finished] [--query text] [--source reading|failed|off]`; `agents-changes` draws its two popovers.
- `AINotch --pages-bench production|usage [--shots <folder> | --film <file.mov>] [--state <name>] [--drawn] [--size 980x620] [--light]` — one of the two picture pages with made-up data in a real window for about 25 seconds, over what is on the screen: it changes range, state and search, points, presses and uses the keys, and prints the main thread's time in each frame (own processor time and by the clock). `--shots` takes pictures of its own window half way instead. `--film` records Usage opening from Production three times, and nothing else. `--state` picks the Usage page's made-up state (`real`, `six`, …). `--drawn` names the layers that are drawn again and again. The real pointer and the front app are left alone. Measure with a release build.
- `AINotch --pages-live-check [--size 980x620] [--tree]` — Agents, Branches, Pull requests and a pull request's own page in the whole window frame on made-up data, used as a person does: clicks on houses, parcels, rows, counts and buttons, double clicks, arrows, Return, Escape and ⌘[, and what VoiceOver is told (`--tree` prints it all). About two minutes. The window is on the screen but not to be seen, lets every click through and never takes the focus.
- `AINotch --pages-live-bench [agents|branches|chats|pull-requests|own-page|tasks] [--size 980x620] [--light] [--drawn]` — the same pages in such a window, for each thing pointed at, opened, scrolled, searched and played: how long the main thread worked in each turn and on what (`Kit/DashTurns.swift`), and the processor at rest. Measure with a release build.
- `AINotch --band-live` — the street picture of those pages (`Dashboard/Band/`): the time for one picture while everything moves, and how many are drawn at rest, after a change, with two agents at work and with the window away. Shows a small window for half a minute.
- `AINotch --branches-page-check` — the Agents page's Branches view: 0, 1, 17 and 40 agents at every width with no overlap, the names along the lines at 1658x935 and 980x620 with many agents and long names, the replay, the reader on logs written for it (only new parts are read), questions rebuilt from the hook's day log, costs that agree with the Usage page, 2, 4 and 6 chats in lanes, and the live view (a step within a second, nothing read while hidden, only the chat that changed is read, an answer through the approval centre). The names move only when a line comes in their way, and glide there. Own socket; its windows are on the screen but not to be seen. About a minute.
- `AINotch --dashboard-render branches <out.png>` — that view with a made-up run: `[--count 0|1|17|40] [--at <minutes from its start>] [--selected screen] [--filter you|stuck|working|done] [--all] [--near] [--play <seconds of a replay>] [--tip pay] [--marks] [--no-cost|--part-cost] [--long] [--no-prompt] [--none]`, `[--chats 2...6 [--open s-two]]` for several chats together, or `[--real <chat id>]` for a chat of this Mac; `branches-answer` draws its Answer card.
- `AINotch --branches-live <chat id>[,<chat id>...] [--seconds 60] [--size WxH] [--light] [--frames <folder>] [--screen] [--time]` — that view on one of this Mac's chats, or several together, while they work, read only, with its share of a core, then hidden. `--frames` saves a picture 12 times a second for a video; `--screen` shows the window without taking the keyboard; `--time` tells how long each step took from its line in the log to the screen.
- `branches-replay.py <empty folder> <chat log>.jsonl@<UTC time> [more ...]` — plays recorded chats again as if they were at work now, for `CLAUDE_NOTCH_SESSIONS=<folder>/sessions AINotch --branches-live t-replay-1,t-replay-2`. The folder then holds chat text: delete it.
- `branches-clicks.swift` — clicks through that view in a dev copy of the whole dashboard (`--release-board-preview --pane agents --branches 17`) on made-up data, with a home and settings of its own, and checks each result in its accessibility tree: `swiftc -O branches-clicks.swift -o <tmp>/branches-clicks && <tmp>/branches-clicks .build/release/AINotch <tmp folder>`. Its buttons only write `action …` to stderr. It stands behind every window; for a few seconds it must be in front, and waits until the Mac was not touched for 10 seconds.
- `AINotch --releases-page-check` — the Releases page: its sentence and steps, the three places, what a pipeline's name and a change's title say, missing and old data, the history reader on a repository made for the check, then the picture: the lamp and the windows never say more than is known, what a click opens in all 13 states, one parcel for each change (a failed one always), and the layout at six sizes.
- `AINotch --dashboard-render releases <out.png>` — that page with a made-up release: `[--state next|sending|arriving|sent|old|waiting|failed|outage|long|none|reading|broken|off] [--query text]`; `outage` has the line with Expo's and Bitbucket's trouble. `--pick` is what is opened and `--over` what is under the pointer: `change:3`, `step:builds|uploads|deploy-dev|deploy-stage|deploy-production`, or `dev:0`, `stage:1`, `production:2` (backend, iPhone app, Android app).
- `AINotch --releases-bench [--small] [--each] [--drawn]` — the Releases page on made-up data in a window in front for about fifteen seconds (no click, no focus): prints how long the main thread took for each thing pointed at, opened and read anew, and the processor at rest; `--each` names every opening, `--drawn` the layers that were drawn most (both benches; how to read them: `Kit/DashTurns.swift`).
- `AINotch --production-check` — the Production page: healthy only when the monitors were read, one monitor number, the alert line only from a monitor's own limit, releases and past alerts of the range, sign-in steps that never grow, and each state laid out at three sizes; exits 1 on any failure.
- `AINotch --usage-check` — the Usage page: each account's forecast and when it makes none, the rows and bars of 14 kinds of accounts, their words and places for one to six at five window sizes, Cursor's three limits, tools with their models (every one reachable, none merged between tools), automatic runs in one line, one tool alone, repositories, working copies and chats that add up to their totals in money and in tokens, the real scanner on made-up transcripts (a chat over midnight, subagents of older chats, a removed worktree, deleted transcripts, a rebuild; a reply copied into other transcripts, counted once; added accounts: the same folder twice, a copied folder, a folder that is away, one removed and added again, the cost of each), nothing unknown shown as $0, and each state laid out at three sizes in both; exits 1 on any failure.
- `AINotch --dashboard-today-check` — Today's words, counts, time ranges and source states, and the street (`StreetCheck`): every agent, need, release and task has its place, no words cut or covered in any case at six widths and with a house open, real clicks and keys in a window far off the screen, the Linear offer, and what VoiceOver is told; exits 1 on any failure.
- `AINotch --dashboard-render agents-details <out.png> --size 1080x680` and `production-numbers <out.png> --size 620x560` — the cards behind "All details" on the Agents page and "All numbers" on the Production page, on made-up data (a card that opens over a page is not in the page's own picture).
- `AINotch --dashboard-render reminders <out.png> --size 1240x480` — the reminder button and menu in every state. `--remind "<reminder id>"` on `prs` and `agents` draws those pages with made-up reminders and keeps that row's button showing.
- `AINotch --dashboard-render today <out.png>` — Today from a fixture, the picture and its words together. `--case today|failure|quiet|question|longQuestion|questions|plan|long|sources|reading|crowded|two|manyTasks|stuck|stuckMany|reminder|one|many|row|names`, `--span four|day`, `--open <lane>`, `--hover "<lane>" | "<lane>:<request or step>" | light | pile | parcel:<id> | release:<id>`, `--query <text>`, `--offer` (the one-time Linear offer), `--issues kept|none` (Linear not readable, with or without a kept list), `--again reading|done` (Read again was pressed), `--light`, `--contrast`, `--size WxH`.
  `--real` draws your own day instead (state files, history log and transcripts, read only; no network, Keychain
  or socket) and prints numbers only; `--at <unix>` an earlier moment, `--measure` the cost of making the houses,
  `--list <file>` the titles. Pictures and lists have your chats' titles: keep them out of the repo.
- `AINotch --street-bench [--case …] [--size WxH] [--light] [--shots <folder>]` — the street in a real window on made-up data: main-thread and graphics time of each movement (a house opens, the next one, the time range, another page, an answer), missed frames, and its share of a core at rest and covered. `--shots` saves pictures half way through each movement. `--rest N` measures only the resting page, N times 4 s in each place: open, a house open, behind another page, covered, closed. `--loop open|hour|search` repeats one movement for 20 s, for `sample`. Beside each time stand the instructions and the core's speed: on a busy Mac the core is slower and the same work takes longer.
- `AINotch --dashboard-render window <out.png> [--pane <name>] [--query <text>]` — the window: its sidebar, page head and the page.
- `AINotch --pull-requests-check` — the Pull requests page: each pull request in one group only, the shared counts, its words, and its reads (once per commit, only for cards in sight, merged today) against canned answers; exits 1 on any failure.
- `AINotch --issues-check` — the Issues page: each issue in one group only, the shared counts, agents and pull requests matched by branch, what to start next, the two ways Linear can be out of reach, and the layout at four sizes (nothing wider than its column, only long lists scroll, a letter for each issue or the number of the rest); exits 1 on any failure.
- `AINotch --issues-bench [--small] [--short] [--drawn]` — the Issues page on made-up data in a window in front for about twelve seconds (no click, no focus): prints how long the main thread took for each pointer move and pick, what a frame of the characters takes, and the processor at rest and hidden.
- `AINotch --pull-request-page-check` — the single pull request page: its suggestion, pipeline words, reasons and buttons in every state, the red card of my own failed one, on made-up data; exits 1 on a failure. It also starts "agents" the way the page does: a stub stands in for Claude Code and the terminal, on a repository in a temporary folder, and writes down its folder, options and text. No run of the app with an option can start a real one.
- `AINotch --pull-request-page-cpu` — that page's CPU in a window off the screen (about 75 s), still and with every store changing each second. Set `CLAUDE_NOTCH_REVIEWS`,
  `CLAUDE_NOTCH_REVIEW_LEDGER` and `CLAUDE_NOTCH_SESSIONS` to a scratch folder and `AI_NOTCH_REVIEW_DRYRUN=1`; exits 1 at 5% of a core or when no steps were read.
- `AINotch --dashboard-window-check` — the dashboard window keeps `.fullScreenPrimary` (a real full-screen window); the ten tabs with their keys; the bar without overlap on every page at five widths, search open and closed; the pin: its level, its desktops, in full screen, the place it keeps; and every page drawn at two sizes with no thin line right under the tabs. Never shown.
- `AINotch --review-selfcheck` — the review window's posting and cards on a dry run (nothing is
  sent): inline and general comment requests, the card defaults, a duplicate on the same line,
  blocked wording, one post per card, the approve request; exits 1 on any failure.
  `AINotch --review-window-preview --long-list [--search text] [--fold all|none] [--hover number] [--select number] [--dark|--light]` (28 + 2 pull requests in every state, 2 pinned, 3 recent; settings are the preview's own) ; `AINotch --review-window-preview [--select N] [--overlay post|approve|changes|thread|resolveall|lessons|hard] [--hard] [--width N] [--replies] [--gates] [--progress gather|reviewers|final|followup|failed|small|large|stalled|closing|second|tilefail] [--lessons] [--resolve-all (with --followup) [--nothing-to-resolve]] [--rereview-failed] [--refused] [--snapshot out.png] [--size WxH]`
  opens the review window on made-up pull requests; it refuses to run unless
  `CLAUDE_NOTCH_REVIEWS` and `CLAUDE_NOTCH_REVIEW_LEDGER` point at a scratch folder and
  `AI_NOTCH_REVIEW_DRYRUN=1`. `--gates` also gives PR 214 a pre-existing card and a Follow-ups list; `--rereview-failed` gives it a re-review of the same commit that failed (the first result stays, with the reason and Re-review); `--refused` gives PRs 207 (every file read) and 199 (files unread) one refused Bash call; `--nothing-to-resolve` (with `--resolve-all`) leaves a fix not confirmed and no reply read fixed, so the Resolve pill is greyed with its reason. The last six `--progress` names write a made-up run (a folder, a main transcript and one session file per reviewer, in a temp folder): 6 files, 168 files with 16 reviewers, no activity for 2m, finished and closing, second passes, a failed reviewer. `AINotch --progress-replay <review folder> <session transcript>` opens only the progress view of an existing run as it stood when its files were last written (read only, nothing started or sent; the preview guard applies). `AINotch --review-full-live <workspace> <repo> <pr> <head> <folder> [--replay-blind]` runs one real full review
  on that commit into `<folder>` only (not the reviews folder, ledger or notifications; costs real money) and prints a one-line summary.
  `AINotch --review-chat-live <ws/repo#id> <folder> <message> [--draft]`
  runs one real chat turn (or the comment draft) on an existing review folder; posts are dry runs.
- `AINotch --pr-selfcheck` — the pull-request data layer's pure parts (parsing, what needs you,
  events and the seen-state, merged, declined and ready-to-merge news and their dedup, the budget
  split, a session's pull request: Bitbucket remotes, the link by branch (including `git` in a
  temporary folder), the row's line per state, the brief per kind of feedback, how it is
  delivered; Setup's switch writing `builds.json`, the wing's order); exits 1 on any failure. `AINotch --pr-watch <seconds> [--prs-only]` — both Bitbucket
  lanes headless, printing each snapshot, each event and the request counts every minute
  (`CLAUDE_NOTCH_TEST_OPENS=70,200` opens the notch at those seconds); against the real API it
  prints counts, states and keys, never a title, branch or name.
- `CLAUDE_NOTCH_PR_SEEN=<file>` — the pull-request seen-state there instead of
  `~/.claude/notch/pr-seen.json` (against a stub it is a file in the temporary folder unless this
  is set). No file at the start makes the first full look silent; a file with an entry whose
  `seenAt` is older than a stub comment makes that comment new, for a preview of `2 new`.
- `python3 compare-ccusage.py` — the notch ledger against `ccusage` per month and per tool.
- `CLAUDE_NOTCH_LEDGER=<file>` — the usage scanner keeps its ledger there instead of `~/.claude/notch/usage-ledger.json` (copy a ledger first to preview real totals without touching the real one). `python3 scripts/dev/compare-ccusage.py [ledger]` reads that file too.
- `CLAUDE_NOTCH_SESSIONS=<dir>` — the app (and the hook) read and write session files there instead
  of `~/.claude/notch/sessions`: fake sessions for a preview or a measurement without the real ones.
- `AINotch --chat-title <transcript.jsonl>` — the custom and AI titles a Claude Code transcript
  holds and the one the notch shows (the editor's chat list shows the same).
- `AINotch --scan-usage <ledger.json>` — one usage scan into that ledger file, a summary per
  tool, the last 7 days of AI-written lines, how many checkouts fold into how many repositories
  (with both totals), the time, and a second scan's time (the 15-second cost). Give it a copy holding only
  `archive` to time a full rebuild (`/usr/bin/time -l` for its peak memory).
- `python3 test-setup.py [--app <AINotch>] [--real]` — the setup window's logic in temporary
  home folders, from a built-in sample settings file (`--real`: from copies of your
  `~/.claude/settings.json` and `~/.cursor/hooks.json`, only read): Set Up, Set Up again (no
  change), Disconnect (the original, byte for byte), moving `claude-notch-hook` entries (the old
  name) and other copies' entries in place, user hooks kept, no duplicates, Disconnect with no
  hooks writing nothing, broken JSON, symlinks, and a hook that does not run (stand-ins that
  hang or exit 1: status says `hook blocked`, apply exits 4 and writes nothing; the real hook back:
  apply connects; Disconnect never runs the hook). Prints diffs.
- `CLAUDE_NOTCH_SETUP_HOME=<dir>` — tests only: setup reads and writes `<dir>/.claude`,
  `<dir>/.cursor` and `<dir>/Library/LaunchAgents` instead of your home.
  `AINotch --setup-cli status|apply|disconnect` runs it without the window (status and apply
  probe the hook first; exit codes: 1 a file failed, 2 usage, 3 disk image or translocated copy,
  4 hook blocked);
  `AINotch --setup-preview [--theme light|dark] [--focus <page>]` opens the window alone (no notch,
  no socket)
  and prints `setup-window <number> <x> <y> <w> <h>` (AppKit points) for `screencapture -l` and
  clicks. Run it from an assembled `.app` for the real icon and the notification status.
- `scripts/make-dmg.sh` lays out the disk image with Finder AppleScript; `scripts/dmg/background.swift`
  draws its 1x/2x background (the icon positions are shared with `make-dmg.sh`).
- `python3 datadog-stub.py <state.json> [port] [requests.log]` — a stand-in for Datadog's monitor
  search, incident search, scalar and timeseries queries (the deploy check's `apm` per service, span
  errors with an optional `at` (which time range of the spans query a row falls in), `watchdog`
  stories with a `status`, `deploys` as `change_tracking` events, monitors with `tags` and a
  `query` (a monitor can name its service only there), incidents with `services`, a `deny` list of
  paths answered 403), in the shapes seen on a real org (env tags `prod`/`production`, span facets
  `@version` and `@error.type`); editing the state file plays
  a state change (alert, warn, incident, recovery, `"auth": "401"`, `"rateLimit": true`, a low
  `"remaining"`). Run the app with `CLAUDE_NOTCH_DATADOG_API=http://127.0.0.1:<port>`,
  `CLAUDE_NOTCH_DATADOG_TEST_KEYS_FILE=<file>` (two lines: API key, application key; reread like
  re-saved Keychain items) and `CLAUDE_NOTCH_BUILDS_CONFIG=<a builds.json with a datadog part>`.
  `CLAUDE_NOTCH_DATADOG_EVERY=<s>` runs every kind of request at that pace (halved after a 429);
  `CLAUDE_NOTCH_BUILD_TIMING=1` prints each request. The docstring has the state file's keys.
  A `timeline` in the state file plays scripted steps by the clock (`--steps <file>` lists them);
  [`datadog-timeline.json`](datadog-timeline.json) goes green → Warn → Alert → incident SEV-2 →
  SEV-1 → 5xx over its line → 3 monitors at once → recovery → incident resolved → a flapping
  monitor, in about 4½ minutes with `CLAUDE_NOTCH_DATADOG_EVERY=6` and one `5xx` number (`"scale":
  100`, `"amber": 2`). Notifications need an app bundle outside a temporary folder (macOS refuses
  one under `/tmp` without asking): `.build/<dir>/<Name>.app` with a bundle id of its own, started
  with `open -n --env …`.
- `AINotch --deploy-check-selfcheck` — the deploy check on made-up Datadog answers: the verdict
  (worse, better, same, no earlier version, still collecting), new errors against the previous
  version, the since-push comparison for a constant version (worse, same, collecting, nothing before
  the push) and its new errors, `prod` and `production` as one env, the deploys feed (a stray
  bucket, a rollback, deploy events), the `services` map and `hiddenServices` (`leads*` leaves
  monitors with no tag, incidents, Watchdog stories and pushes), notes kept per kind, polling only
  inside the 20 minutes after a push, the hourly budget (a three-service simulation stays under the
  allowance, 144 of 150 worst case with two numbers), the request bodies and the "Sign in again"
  notes; exits 1 on any failure. The verdicts stand under **All numbers** on the
  dashboard's Production page: with datadog-stub.py's `apm` and `watchdog` keys, a `services` entry for a session's
  folder name and a `git push` fed through the hook (so `shippedAt` is set), `AINotch --preview` shows them there (a click on the room's window).
- `AINotch --prod-alerts-selfcheck` — Production's alerts on made-up snapshots: the first answer as
  history, each transition, No Data silent, partial pages, grouping per poll, flapping and its
  quiet, incidents, the numbers' 2-poll hysteresis, the reminder, snooze, full screen, the
  switches (stored and the older ones) and the full-screen test; exits 1 on any failure.
- `python3 datadog-oauth-stub.py <state.json> [port] [requests.log]` — datadog-stub.py plus
  Datadog's sign-in as pup uses it: registration (DCR), the authorize redirect, the token endpoint
  (code with PKCE, refresh), and bearer tokens on the API. The state file's `oauth` part plays
  `invalid_grant`, `invalid_client` (at the exchange, the authorize step or a renewal), consent
  denied, a revoked access token, another site and no refresh token (see its docstring). Codes,
  tokens and verifiers go to `<requests.log>.secrets`, never the log. With a stub, the app keeps
  the sign-in in files under `CLAUDE_NOTCH_DATADOG_OAUTH_DIR` (never the Keychain) and appends the
  authorize URL to `CLAUDE_NOTCH_DATADOG_TEST_BROWSER` instead of opening a browser;
  `CLAUDE_NOTCH_DATADOG_AUTH_TIMEOUT=<s>` shortens the 5-minute wait.
- `AINotch --datadog-auth status|sign-in|token|unauthorized|watch <s>|sign-out` — the sign-in
  headless against that stub (only with the variables above): the browser round trip, a token as
  a request gets it (as an 8-character fingerprint), the renewal after a 401, the Datadog source
  polling. `--datadog-auth probe` goes to the real site: it registers once if no client is known
  and loads the authorize page without following it (no Keychain, no browser, no login);
  `--datadog-auth keychain-selftest` round-trips a throwaway Keychain item.
- `python3 linear-stub.py <state.json> <port> <requests.log>`: Linear's MCP server and sign-in on
  127.0.0.1. `python3 test-linear.py` runs `AINotch --linear-auth status|sign-in|read|sign-out`
  against it: read-only scope and tools, paging, the old tool names, and each failure keeping the last list.
  The Issues tab's states: `AINotch --release-board-preview --pane issues --linear ended|signedout|changed|failed|waiting|broader --render out.png`
  (`--pane today --linear offer` for the one-time offer).
- **Shared counts** (Needs you, To review, Old issues, Waiting on others): `WorkCounts` in `Sources/DashCore`, read
  through `WorkCounts.live(model)`. No view counts for itself. Needs you is the open production alerts (as one), the agents
  waiting, the agents stopped by an error (until the chat goes on, is closed or hidden) and your failed tests and deploys;
  a failed run and the agent that stopped on the same branch are one. Checks: `swift test --filter WorkCountsTests` and
  `--board-selfcheck`. Picture: `AINotch --release-board-preview --prs-list --pane prs --render out.png`.
- `AINotch --checks-page-check` — the All checks page: all fine, one failing, a look, not read, a sudden outage, few requests; that Production and Today say the same; each state laid out at three sizes; exits 1 on any failure.
- `AINotch --dashboard-render checks <out.png>` — that page on made-up readings put through the real rules: `[--state fine|failing|look|notread|sudden|quiet|reading|nolimits] [--query words]`.
- `python3 test-datadog-oauth.py` — 31 checks of the sign-in against the stub with a fake browser:
  the full flow, wrong state, renewal before expiry, 401 then renew and retry, "Sign in again",
  re-registration, consent denied, timeout, busy ports, the keys as fallback, sign-out, and no
  secret in `notch.log` or the output.
- `python3 test-renewal-race.py [app]`: a renewal of the Datadog, PostHog or Linear sign-in that ends after a sign-out or
  a new sign-in must change nothing (18 cases, a stub of its own, `AINotch --renewal-race`). PostHog's test switches are
  `CLAUDE_NOTCH_POSTHOG_STUB`, `CLAUDE_NOTCH_POSTHOG_DIR` and `CLAUDE_NOTCH_POSTHOG_TEST_BROWSER`, as Linear's.
- `AINotch --machine-selfcheck machine-fixtures.json` — the machine guard's classifier and safety
  rules on saved process tables (an editor's group with Claude Code and MCP servers, a terminal
  job led by pnpm, `make verify` with turbo and Jest inside, orphans, daemons, the emulator and the
  Simulator, look-alikes, other users' processes, Xcode's `gnumake`), plus its idle, bulk and
  config rules; exits 1 on any failure. The fixtures use neutral paths.
- `AINotch --machine-scan [seconds] [n]` — two scans of this Mac that far apart (CPU needs two):
  each row's kind, pid, footprint, state and close plan (never the arguments); with `n`, the CPU
  time of `n` scans in a row.
- `CLAUDE_NOTCH_MACHINE_TEST_FREE_MB=<n>` — the machine guard takes `n` MB as the free memory:
  the chip's colours, the wing's memory slot and the notification (with `--notify-unlocked`, from
  the app bundle) without filling the memory. `CLAUDE_NOTCH_BUILDS_CONFIG` with a `machine` part
  (`"idleMinutes": 1`) makes idle show within a minute.
- `ai-notch-vpnd check <file.ovpn>` (from `.build/release`) — what the VPN helper would keep, leave
  out or refuse in a profile, without importing it; `ai-notch-vpnd selfcheck` — the profile check
  (above all the profiles it must refuse) and the management-interface parser on fixed cases.
- [`vpnctl.py`](vpnctl.py) — talks to the installed VPN helper as the app does (`status`, `import`,
  `connect`, `answer`, `disconnect`, `log`), for driving a connection without the notch.

## Sounds and memory

- `AINotch --sound-selfcheck` — the event sounds with a fake player: files decode, distinct events, priorities and the 1.5 s collision rule, switches, volume, no sound on first sight.
- `AINotch --setup-preview --focus <page>` — Setup at a page: `general`, `alerts`, `look`, `power`, `accounts`, `builds`, `pullRequests`, `production`, `machine`, `vpn`, `dictation` (previews never play audio).
- `AINotch --setup-preview --cycle` — closes Setup after 15 s and reopens it after 30 s, to check that closing releases its memory.
- `scripts/dev/fetch-sounds.sh` — downloads, converts and levels the nine sounds into `Resources/Sounds`.

- `datadog-stub.py` also answers the Production page: `alerts` (monitor alert events, `source:alert`), `series`
  (a health number's timeseries, by a word in its query), and `triggeredMinutesAgo` / `createdMinutesAgo` /
  `resolvedMinutesAgo` on monitors and incidents. `AINotch --preview` with it shows the page (a click on the room's window).

## Dictation

- `swift test` — the `DictationCore` unit tests (rules, prompt, reply parsing, stub-server round trip,
  hotkey gestures, pasteboard).
- `AINotch --dictation-transcribe <audio> [--locale en-IN] [--engine dictation|speech] [--vocab builtin]` — a file (`say -v Rishi -o x.aiff "…"`)
  through the same pump and SpeechAnalyzer the microphone uses; prints the raw and rule-cleaned text.
- `python3 anthropic-stub.py 8787 [ok|refusal|401|slow|answer|maxtokens]` and
  `AINotch --dictation-clean "um hello" --endpoint http://127.0.0.1:8787/v1/messages [--style english] [--app Slack]`
  — the Claude request against a stub (made-up key); the stub checks headers and body.
- `AINotch --dictation-inject "raw words" [--after 3] [--endpoint <url>]` — everything after the
  speech step (rules, Claude if a key is saved, paste, pill) into the app in front after a delay.
- `open -W -n AINotch.app --stdout out.txt --args --dictation-live-test 6` — what a Fn press does, in the app's own
  process: real mic, real controller, phases and raw transcript printed, nothing inserted (play `say` meanwhile).
  `--dictation-assets [--release]` prints/clears this app's reserved languages. Diagnostics:
  `/usr/bin/log show --last 5m --info --predicate 'subsystem == "info.ankeshshiv.notch"'`.
- `AINotch --dictation-pill` — the pill in each state (with made-up live words), for screenshots.
- `AINotch --dictation-type-live-test <audio> [--after 3] [--no-type]` — type-as-I-speak end to end: the file is
  played in real time, the pill shows the words, each final phrase is typed into the app in front (TextEdit).
  `--dictation-trace` on `--dictation-transcribe` prints each partial/final result's size and time.

- `AINotch --review-run <repo> <number> <head12>` — one real headless review (read only, nothing is
  approved or posted) through the app's runner; prints phase, verdict, findings, cost, seconds and
  the report folder. `CLAUDE_NOTCH_REVIEWS` (reports) and `CLAUDE_NOTCH_REVIEW_LEDGER` move the
  files; `CLAUDE_NOTCH_REVIEW_TIMEOUT=<s>` shortens the 30 minute limit. For a preview of the
  actions: `--preview --board-fixtures` and the dashboard's Pull requests page, with a ledger for the fixture heads
  (`aaaaaaaaaaaa`, `bbbbbbbbbbbb`, `cccccccccccc`). Unit tests: `swift test --filter ReviewCoreTests`.

- `python3 scripts/dev/dictation-accuracy.py` — before/after jargon recall and word error rate of the speech
  engines on `say` audio (needs a release build).
- `icon/make.sh` — draws the app icon again (`icon/scene.metal`: the host from the notch's room) and writes `Resources/AppIcon.iconset` and `AppIcon.icns`.
