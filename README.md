<img src="Resources/AppIcon.iconset/icon_256x256.png" width="128" alt="The AI Notch icon: a small red bear looking up at the notch">

# AI Notch

A macOS app that shows your coding agents at work in the MacBook notch. When one needs you, you answer
from there.

[![AI Notch promo video](docs/media/ai-notch-promo.gif)](docs/media/ai-notch-promo.mp4)

Click the preview to play the full video (35 seconds, no sound). Everything on this page is shown with made-up data.

| The notch, when an agent asks | Today |
| --- | --- |
| ![The open notch with a question from an agent](docs/media/notch.jpg) | ![Today: a street with a house for each agent](docs/media/today.jpg) |
| **Branches** | **Usage** |
| ![Branches: how a chat split its work](docs/media/branches.jpg) | ![Usage: tokens by day, chat, repository and model](docs/media/usage.jpg) |

## What it does

- **Sessions and approvals.** Hover the notch and it opens into a small room: each agent is a character at its own lamp,
  and the one that needs you comes to the front with its question. Answer Claude Code's permission prompts and
  questions there. What you go and read is on the dashboard: its Agents page has every open session in VS Code, Cursor and
  the terminal, with its title, model, state, current tool and subagents, and jumps to its window.
  [Details](docs/GUIDE.md#permission-prompts-and-questions)
- **Stuck-agent alerts.** An agent that has waited for your answer, or has been quiet with nothing running, for 10
  minutes is told once: the notch opens with one sentence, or a notification comes while the screen is locked. Setup →
  Alerts and sounds turns it off and sets the minutes. [Details](docs/GUIDE.md#stuck-agent-alerts)
- **Remind me.** Point at a pull request or an agent and pick 30 minutes, 2 hours or tomorrow morning. At that time it
  is in the notch and on Today with **Done**. It tells only you. [Details](docs/GUIDE.md#remind-me)
- **Tokens, cost and limits.** Tokens or cost, with one switch, by day, chat, repository, model and tool; your plan
  limits and burn rate; and the lines of code Claude Code wrote. [Details](docs/GUIDE.md#tokens-and-cost)
  ([limits](docs/GUIDE.md#limits-burn-rate-and-the-prompt-cache))
- **Builds and pipelines.** EAS builds and Bitbucket Pipelines runs as they queue, run and finish.
  [Details](docs/GUIDE.md#builds-and-pipelines)
- **Pull requests.** Your open pull requests and the ones waiting for your review.
  - *Merge gate.* A review ends in Ready, Not ready or Needs your look (`gate.json`, from the review skill). The app recomputes it from the facts and takes the stricter one; Approve stays off unless it is Ready. A defect already in the base (`PRE-EXISTING`) gets a card but caps the gate at Needs your look; `followUps` (real defects on unchanged lines) are listed in the gate panel and never change the gate.
  - *Follow-up.* Reads the author's new commits (merges of the target are skipped, big diffs are split), other people's open threads and the earlier gate; a fix counts only when confirmed.
  - *Runs.* Each run of a head is kept in `runs/<n>/`; cards are rebuilt from the latest full run and keep your on/off choices.
  - *Lessons.* A card you switch off, a reply you agree with, or a comment from someone else we missed becomes a proposal; only one you approve is added to the skill's `lessons.md`.
  [Details](docs/GUIDE.md#pull-requests)
- **Dashboard.** A window with ten pages: Today, Agents, Pull requests, Releases, Production (with alerts and
  app), Issues, Usage, Tasks, Code and Machine. A pin keeps it in front of other windows. Pull request review is
  inside Pull requests; there is no
  separate review window. A running review shows its live progress there (steps, reviewer tiles, file map,
  one lane per agent), and the open notch says "Review 6/18" at its top.
  Shortcuts: ⌘/ lists them, ⌘K switches pull request, ⌘⇧B reviews a branch.
  [Details](docs/GUIDE.md#dashboard)
- **Production.** Datadog monitors and incidents in the open notch's window and on a page of the dashboard, a red name beside the
  notch for new alerts, and a deploy check. [Health](docs/GUIDE.md#production-health-datadog),
  [Numbers and deploy check](docs/GUIDE.md#productions-numbers-and-deploy-check)
- **Machine guard.** Free memory and the dev processes holding it, with a button to close idle
  ones. [Details](docs/GUIDE.md#machine-guard)
- **VPN.** Connect your OpenVPN profiles from the notch, with nothing else to install. It can send only the hosts you
  list through the VPN and leave the rest on your normal network.
  [Details](docs/GUIDE.md#vpn-openvpn)
- **Dictation.** Hold a key, talk, let go: the words are typed into the app you are
  in. Off until you turn it on. [Details](docs/GUIDE.md#dictation)
- **Keep awake.** The Mac stays awake while a session works.
  [Details](docs/GUIDE.md#keeping-the-mac-awake)
- **Desktop widget.** Sessions with live timers on the desktop.
  [Details](docs/GUIDE.md#desktop-widget)
- **Other agents.** Claude Code, Cursor, Codex and Gemini CLI through their hooks; Aider, Goose,
  Amp, Copilot CLI, OpenCode and more as processes. [Details](docs/GUIDE.md#other-agents)

The full guide, with every setting and limit, is [docs/GUIDE.md](docs/GUIDE.md).

### Dashboard

A normal window with its pages in a bar at the top (⌘1 to ⌘9, and ⌘0), opened with **⌃⌥B** or a quick **four-finger tap** on
the trackpad (Setup → General switches the tap off; it uses the private MultitouchSupport framework through
`dlopen` and falls back to the shortcut alone if it cannot load; a four-finger swipe or pinch never counts).
The same trigger or ⌘W closes it. It opens on Today:

- **Today**: a street with a house for each agent, what needs you, what is to review, and your old issues.
- **Agents**: every chat, its helpers and background tasks, what it asks, and the files it changed. **Branches** draws
  how a chat split its work and plays it again.
- **Pull requests**: what needs you and what waits on others; a click opens the full review.
- **Releases**: what the next version still needs, what is on Dev, Stage and Production, and what is in it. Its "…"
  menu has the lists behind the page and All checks: the app and its services, worst first, with their limits.
- **Production**: healthy or not, open and past alerts, server errors, sign-in steps, monitors and app versions.
- **Issues**: your Linear issues with the agent and the pull request of each.
- **Usage**: the plan limits, and tokens or cost by day, chat, repository, model and tool.
- **Tasks**: everything that runs in the background, by chat, with Stop.
- **Code**: the lines Claude Code wrote, by day and repository, beside what was committed to git.
- **Machine**: the memory, what development tools hold of it with Close, and staying awake with the lid closed.

Where each page reads its data, and what it keeps: [the guide](docs/GUIDE.md#where-the-dashboard-reads-its-data).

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
   click **Check again**:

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

Reopen it from the notch's menu (**Setup**). See [Set Up](docs/GUIDE.md#set-up).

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
