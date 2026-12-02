# Dev helpers

- `swiftc -O click.swift -o /tmp/click && /tmp/click <x> <y> [right]` — a real (or right) click at
  global top-left points (pointer put back after); `/tmp/click info` prints the notched screen's size and notch height.
- `swiftc -O move.swift -o /tmp/move && /tmp/move <x> <y>` — moves the pointer (e.g. onto the notch).
- `AINotch --preview` (from `.build/release`) — an always-expanded copy mid-screen for screenshots
  (`screencapture -x -R x,y,w,h out.png`); kill it afterwards. With the panel 470 wide, its window
  top is at `screen.midY + 300` (AppKit), i.e. y ≈ 284 on a 1169-tall screen.
- `AINotch --preview --collapsed` — the collapsed strip in the same place, for wing screenshots.
- `AINotch --preview --notch-state <name>` with `open-agents`, `open-agents-heavy-reviewing`, `open-agents-heavy-reviewing-folded`, `open-agents-heavy-expanded`, `open-agents-idle`, `open-agents-idle-open` (running sessions with live subagent lines, the "Idle · N" line) or, with `--collapsed`, `closed-agents` ("N running · M agents").
- `AINotch --preview --glass` — the body as glass (Setup → Effects → Glass) whatever is saved.
- `AINotch --preview --hover` — the strip in the same place that opens on hover, closes when the
  pointer leaves and stays open when pinned, like the real notch: for testing the pin and
  click-through without touching the real one. Its pin is the bare binary's own default
  (`defaults read AINotch notch.pinned`), not the installed app's. With `--debug`, each pointer
  tick prints `expanded`, `pinned`, `looking`, `fullScreen` and `key`.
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
  not have) or `CLAUDE_NOTCH_EAS_GRAPHQL=<url>` force a GraphQL failure, for the app's CLI fallback.
- Fixture keys beyond the sources' own: `eas.cliUser`, a build's `phase` and `usualDuration`;
  `bitbucket.owner`, a run's `usualDuration`, `logLine` and `testCases` (a test_cases page);
  top-level `health` (`eas`, `easDetail`, `bitbucket`, `bitbucketDetail`) for the status badges.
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
- `AINotch --chips-selfcheck` — the footer's chip choice (at most two, by severity; calm = Prod + limit; snoozed Prod; unconfigured sources; the "+n" text).
- `AINotch --app-tab-render fixture|real out.png [--days N]` — the release board's App tab drawn offscreen to a PNG (1800x1130): `fixture` on the mockup's numbers, `real` on live reads (the Keychain is refused, so PostHog cards show "Add key" and EAS observe shows real data). Never needs the hotkey or the screen.
- `AINotch --release-board-selfcheck` — the release board: key save and read back through a throwaway Keychain item (a key with a space or quote is refused), re-run and roll back as dry runs (what would be sent, and the confirm text), the config defaults.
- `AINotch --release-board-preview` — the release board alone on the mockup's sample data, opened at once (`--theme light|dark`, `--ask rollback|rerun` opens a confirm sheet, `--query text` searches); the window number and frame go to stderr as `board-window`. Actions are dry runs and the Keychain is refused.
- `AINotch --keychain-selfcheck` — the preview keychain guard: a `--preview` run never reads or writes the keychain unless `CLAUDE_NOTCH_ALLOW_KEYCHAIN=1`.
- `AINotch --preview --panel <Usage|Code|Board|PRs|Prod|Commands|Machine|VPN>` opens a panel for a look.
- `AINotch --perf-selfcheck` — the speed work: the shared process table, the usage ledger's write gap, `notch.log` rotation (1 MB, one previous file `notch.log.1`).
- `CLAUDE_NOTCH_LATENCY_LOG=1` (stderr line per change of the session list, in ms) and `CLAUDE_NOTCH_POLL_ONLY=1` (no folder watch, 0.5 s tick: the old behaviour) time a hook event against the list; see `--preview` with `CLAUDE_NOTCH_SESSIONS`.
- `AINotch --strip-selfcheck` — the collapsed strip's pure parts: dots (order, cap, states), wing
  words and widths, the pet pose, effect gating with Reduce Motion, and that a clock tick changes
  nothing.
- `AINotch --awake-selfcheck` — when the Mac is kept awake (grace, battery, setting) on made-up
  inputs, then a real power assertion made, found in the system's list by name and released
  (also with the setting turned off mid-grace), and the zombie check the session grace uses;
  exits 1 on any failure.
- `AINotch --cursor-usage-selfcheck` — Cursor's usage parsing and totals on canned dashboard
  events (full and compact rows, not-charged and free-credit kinds, a repeated request, a page
  that is not the documented shape), then the ledger: totals per day and model, no double count
  on a re-read or a catch-up, a request that grew replacing its earlier reading, and the sign-in
  cookie's shape; no network, exits 1 on any failure. The app polls the real dashboard only from
  the running app (`UsageScanner`); `--scan-usage` reads the ledger's saved Cursor totals only.
- `AINotch --board-selfcheck` — the Board's sorting on made-up sessions and pull requests: which
  group each lands in (a waiting session whose PR is ready, a PR with no session, a session with
  no PR, a draft, two sessions on one PR), and the status line; exits 1 on any failure.
  `AINotch --preview --board` opens the preview with the Board open; add `--board-fixtures` to
  show sample pull requests linked to sessions named `alpha` to `epsilon` (make them with the hook
  as `scripts/dev/ci-screenshots.sh` does) instead of the real ones. Set
  `CLAUDE_NOTCH_BUILDS_CONFIG` to a file holding `{}` to keep the preview off Datadog's Keychain item.
- `AINotch --dashboard-window-check` — the dashboard window keeps `.fullScreenPrimary` (a real full-screen window), never shown.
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
- `CLAUDE_NOTCH_SESSIONS=<dir>` — the app (and the hook) read and write session files there instead
  of `~/.claude/notch/sessions`: fake sessions for a preview or a measurement without the real ones.
- `AINotch --chat-title <transcript.jsonl>` — the custom and AI titles a Claude Code transcript
  holds and the one the notch shows (the editor's chat list shows the same).
- `AINotch --scan-usage <ledger.json>` — one usage scan into that ledger file, a summary per
  tool, the time, and a second scan's time (the 15-second cost). Give it a copy holding only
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
  `AINotch --setup-preview [--theme light|dark] [--focus prod]` opens the window alone (no notch,
  no socket; `--focus prod` opens it scrolled to Prod, as the grey Prod chip does)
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
- `AINotch --deploy-check-selfcheck` — the Prod deploy check on made-up Datadog answers: the verdict
  (worse, better, same, no earlier version, still collecting), new errors against the previous
  version, the since-push comparison for a constant version (worse, same, collecting, nothing before
  the push) and its new errors, `prod` and `production` as one env, the deploys feed (a stray
  bucket, a rollback, deploy events), the `services` map and `hiddenServices` (`leads*` leaves
  monitors with no tag, incidents, Watchdog stories and pushes), notes kept per kind, polling only
  inside the 20 minutes after a push, the hourly budget (a three-service simulation stays under the
  allowance, 144 of 150 worst case with two numbers), the request bodies and the "Sign in again"
  notes; exits 1 on any failure. `AINotch --preview --prod-hover` keeps the Prod card open for a
  screenshot; with datadog-stub.py's `apm` and `watchdog` keys, a `services` entry for a session's
  folder name and a `git push` fed through the hook (so `shippedAt` is set) it shows the card.
  `--preview --prs-hover` keeps the PRs chip's card open the same way (with bitbucket-stub.py).
- `AINotch --prod-alerts-selfcheck` — Prod's alerts on made-up snapshots: the first answer as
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
  a request gets it (as an 8-character fingerprint), the renewal after a 401, the Prod source
  polling. `--datadog-auth probe` goes to the real site: it registers once if no client is known
  and loads the authorize page without following it (no Keychain, no browser, no login);
  `--datadog-auth keychain-selftest` round-trips a throwaway Keychain item.
- `python3 test-datadog-oauth.py` — 31 checks of the sign-in against the stub with a fake browser:
  the full flow, wrong state, renewal before expiry, 401 then renew and retry, "Sign in again",
  re-registration, consent denied, timeout, busy ports, the keys as fallback, sign-out, and no
  secret in `notch.log` or the output.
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
- `AINotch --setup-preview --focus sounds` — opens Setup at the Sounds block (previews never play audio).
- `AINotch --setup-preview --cycle` — closes Setup after 15 s and reopens it after 30 s, to check that closing releases its memory.
- `scripts/dev/fetch-sounds.sh` — downloads, converts and levels the nine sounds into `Resources/Sounds`.

- `datadog-stub.py` also answers the Prod page: `alerts` (monitor alert events, `source:alert`), `series`
  (a health number's timeseries, by a word in its query), and `triggeredMinutesAgo` / `createdMinutesAgo` /
  `resolvedMinutesAgo` on monitors and incidents. `AINotch --preview --panel Prod` with it shows the page.
- `AINotch --preview --chips-fixture calm|one|three|six` draws the footer from made-up chips.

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
- `AINotch --setup-preview --focus dictation` — Setup at the Dictation section.
- `AINotch --setup-preview --focus effects` — Setup at Effects (the Linear and PostHog sign-in rows).

- `AINotch --review-run <repo> <number> <head12>` — one real headless review (read only, nothing is
  approved or posted) through the app's runner; prints phase, verdict, findings, cost, seconds and
  the report folder. `CLAUDE_NOTCH_REVIEWS` (reports) and `CLAUDE_NOTCH_REVIEW_LEDGER` move the
  files; `CLAUDE_NOTCH_REVIEW_TIMEOUT=<s>` shortens the 30 minute limit. For a preview of the row
  actions: `--preview --board-fixtures --panel PRs` with a ledger for the fixture heads
  (`aaaaaaaaaaaa`, `bbbbbbbbbbbb`, `cccccccccccc`). Unit tests: `swift test --filter ReviewCoreTests`.

- `python3 scripts/dev/dictation-accuracy.py` — before/after jargon recall and word error rate of the speech
  engines on `say` audio (needs a release build).
