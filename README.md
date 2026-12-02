# AI Notch

A macOS app that shows your coding agents' sessions in the MacBook notch, and lets you answer their
permission prompts from there.

[![AI Notch promo video](docs/media/ai-notch-promo.gif)](docs/media/ai-notch-promo.mp4)

Click the preview to play the full video.

## What it does

- **Sessions and approvals.** Hover the notch to see every open session in VS Code, Cursor and the
  terminal: title, model, state, current tool and subagents. Click a row to jump to its window.
  Answer Claude Code's permission prompts and questions from the notch.
  [Details](docs/GUIDE.md#permission-prompts-and-questions)
- **Tokens, cost and limits.** Tokens and cost per day and model, your plan limits and burn rate,
  and the lines of code Claude Code wrote. [Details](docs/GUIDE.md#tokens-and-cost)
  ([limits](docs/GUIDE.md#limits-burn-rate-and-the-prompt-cache))
- **Builds and pipelines.** EAS builds and Bitbucket Pipelines runs as they queue, run and finish.
  [Details](docs/GUIDE.md#builds-and-pipelines)
- **Pull requests.** Your open pull requests and the ones waiting for your review.
  - *Merge gate.* A review ends in Ready, Not ready or Needs your look (`gate.json`, from the review skill). The app recomputes it from the facts and takes the stricter one; Approve stays off unless it is Ready. A defect already in the base (`PRE-EXISTING`) gets a card but caps the gate at Needs your look; `followUps` (real defects on unchanged lines) are listed in the gate panel and never change the gate.
  - *Follow-up.* Reads the author's new commits (merges of the target are skipped, big diffs are split), other people's open threads and the earlier gate; a fix counts only when confirmed.
  - *Runs.* Each run of a head is kept in `runs/<n>/`; cards are rebuilt from the latest full run and keep your on/off choices.
  - *Lessons.* A card you switch off, a reply you agree with, or a comment from someone else we missed becomes a proposal; only one you approve is added to the skill's `lessons.md`.
  [Details](docs/GUIDE.md#pull-requests)
- **Dashboard.** A full-screen window with a sidebar: Prod (overview, alerts, ship, app, release) and Work
  (overview, pull requests, agents, usage). Pull request review is inside Work › Pull requests; there is no
  separate review window. A running review shows its live progress there (steps, reviewer tiles, file map,
  one lane per agent), and the notch lists it under "Reviewing" with a "Review 6/18" chip on the closed strip.
  Shortcuts: ⌘/ lists them, ⌘K switches pull request, ⌘⇧B reviews a branch.
  [Details](docs/GUIDE.md#dashboard)
- **Prod health and the Prod page.** Datadog monitors and incidents in a footer chip, with a Prod
  page and a deploy check. [Health](docs/GUIDE.md#prod-health-datadog),
  [Prod page](docs/GUIDE.md#prod-page)
- **Machine guard.** Free memory and the dev processes holding it, with a button to close idle
  ones. [Details](docs/GUIDE.md#machine-guard)
- **VPN.** Connect your OpenVPN profiles from the notch, with nothing else to install.
  [Details](docs/GUIDE.md#vpn-openvpn)
- **Dictation (new in 0.9.0).** Hold a key, talk, let go: the words are typed into the app you are
  in. Off until you turn it on. [Details](docs/GUIDE.md#dictation)
- **Keep awake.** The Mac stays awake while a session works.
  [Details](docs/GUIDE.md#keeping-the-mac-awake)
- **Desktop widget.** Sessions with live timers on the desktop.
  [Details](docs/GUIDE.md#desktop-widget)
- **Other agents.** Claude Code, Cursor, Codex and Gemini CLI through their hooks; Aider, Goose,
  Amp, Copilot CLI, OpenCode and more as processes. [Details](docs/GUIDE.md#other-agents)

The full guide, with every setting and limit, is [docs/GUIDE.md](docs/GUIDE.md).

### Dashboard

The **App** pane (Prod) shows how your app is doing, the old app (events from `posthog-flutter`) and the new app
(events from `posthog-react-native`) side by side: daily,
weekly and monthly active users, DAU/MAU, crash-free users, share on the latest version, active users per day
with the lifecycle split, users by build (long tail lumped), new build pickup by day, health by version, speed
of the new app (EAS observe through `npx eas-cli@27.11.0`, the global eas-cli is too old) and key flows.
PostHog is read with "Sign in with PostHog" (Setup, Effects, PostHog row: OAuth in the browser with dynamic
client registration, PKCE S256 and a loopback redirect, scopes `feature_flag:read openid project:read
query:read`; tokens and the client in Keychain `ai-notch.posthog`, account `oauth`, renewed automatically; logic
in `Sources/BoardCore/PostHogOAuth.swift`, tested) or, as a fallback, a pasted personal key (same service,
account `api-key`). HogQL and lifecycle queries, aggregates only; neither shows "Sign in". Crashes: the old app's fatal `app_crash` reports (severity critical); the new app's crash
rate from EAS update insights. API errors per version are not shown: backend logs carry no app version. It polls
only while the tab is open plus one refresh every 30 minutes, and caches the last answers in
`~/.claude/notch/app-tab-cache.json`.

A full-screen dashboard over the active screen (dark glass over a dimmed, blurred desktop), opened with
**⌃⌥B** or a quick **four-finger tap** on the trackpad (Setup → Effects switches the tap off; it uses
the private MultitouchSupport framework through `dlopen` and falls back to the shortcut alone if it
cannot load; a four-finger swipe or pinch never counts). Esc, the same trigger or a click outside closes it.

It shows, from the notch's own stores: coding agents (click to jump), AI usage today with the weekly
limit (amber from 90%), prod health, EAS builds, pull requests, pipelines with step bars and deploys.
Its own sources poll only while it is open, plus a sweep every 15 minutes: EAS update groups,
store submissions and live-update numbers (GraphQL at api.expo.dev), Linear in-progress tickets ("Sign in with Linear" in Setup: OAuth with DCR and PKCE against
mcp.linear.app, scope `read`, read through MCP `list_issues`, tokens in Keychain `ai-notch.linear` account
`oauth`; or a pasted key, account `api-key`, read through GraphQL), PostHog flag rollout (flags starting with `app.flagPrefix`), dev and prod (sign-in or key,
`ai-notch.posthog`), the release check (local git: how far main is ahead of the newest `prod-*` tag, native
or JS changes, so OTA or store build) and the dev cluster (its night schedule, when `devCluster` is set).
Optional `~/.claude/notch/builds.json` keys: `app` (`name`, `flagPrefix`, `flows`: a list of `{label, events}` counted in
PostHog), `devCluster` (`name`, `offFrom`, `offTo`, `timeZone`, `url`), `linear.workspace`, `posthog` (`host`, `dev` and
`prod` project ids), `eas.channel`, `release.repos`. Two actions, each behind a confirm sheet naming the exact target:
**Re-run** a pipeline (Bitbucket, the write token) and **Roll back** an update (`eas update:republish`).
Code: `Sources/BoardCore` (tested logic), `ReleaseBoard*.swift`, `Multitouch.swift`.

## Install

Requires macOS 26. Made for MacBooks with a notch.

```sh
brew install --cask ankeshshankar/tap/ai-notch
```

Or download `AI-Notch-<version>.dmg` from the
[Releases page](https://github.com/ankeshshankar/ai-notch/releases) and drag AI Notch to
Applications.

The app is signed ad hoc and not notarized, so macOS blocks it the first time:

1. Open AI Notch from Applications. macOS says it cannot verify it; click **Done**.
2. Open System Settings, Privacy & Security, and click **Open Anyway** next to the message about
   AI Notch. Confirm with your login password.
3. If the setup window says **macOS is blocking AI Notch's helper**, run this in Terminal and
   click **Check Again**:

   ```sh
   xattr -dr com.apple.quarantine "/Applications/AINotch.app"
   ```

More in [the first open](docs/GUIDE.md#the-first-open).

## Set Up

The first launch shows a setup window. Nothing is written until you click **Set Up**.

- It adds the AI Notch hook to Claude Code, and to Cursor, Codex and Gemini CLI when they are
  installed. Every file it changes is backed up first.
- It adds a login item so the app starts at login.
- It may ask for notifications and Accessibility.

Reopen it from the panel's footer (**Setup**). See [Set Up](docs/GUIDE.md#set-up).

## Uninstall

```sh
brew uninstall --cask ai-notch
```

This takes the hooks out, and removes the app and the login item. Without Homebrew, see
[Uninstall](docs/GUIDE.md#uninstall).

## Building from source

Requires macOS 26 and Xcode 26 or later (Swift 6).

```sh
swift build -c release
scripts/install.sh
```

See [Building from source](docs/GUIDE.md#building-from-source) for the signed widget build and the
disk image.

## License

MIT. See [LICENSE](LICENSE).
