import NotchCore
import ReviewCore
import SwiftUI

// The pages about the services AI Notch reads.

// MARK: Accounts

struct SetupAccounts: View {
    var body: some View {
        SetupAIAccounts()
        SetupBox("Linear") {
            SetupRow("Sign in", info: "Sign in with Linear in the browser (read only, through Linear's MCP server). The dashboard lists your in-progress tickets and links each to its pull request. Tokens stay in the Keychain and renew themselves. Without a sign-in, a pasted key (below) is used.") { LinearSignInRow() }
            SetupRow("Key", info: "A personal API key (read only) from Linear's settings, for when you are not signed in. Stored in the Keychain.") {
                BoardKeyField(service: ReleaseBoardStore.linearService, label: "Linear", account: LinearStore.keyAccount)
            }
        }
        SetupBox("PostHog") {
            SetupRow("Sign in", info: "Sign in with PostHog in the browser (read only: flags, queries, project). The dashboard shows each flag's rollout (those starting with app.flagPrefix in builds.json), and the app's usage numbers. Tokens stay in the Keychain and renew themselves. Without a sign-in, a pasted key (below) is used.") { PostHogSignInRow() }
            SetupRow("Key", info: "A personal API key (read only), for when you are not signed in. Stored in the Keychain.") {
                BoardKeyField(service: ReleaseBoardStore.posthogService, label: "PostHog", account: PostHogStore.keyAccount)
            }
        }
    }
}

// MARK: Builds

/// EAS builds and Bitbucket Pipelines: builds.json, how each source stands, and the token's steps.
struct SetupBuilds: View {
    @ObservedObject var model: SetupModel
    @State private var showsExample = false

    var body: some View {
        let config = model.buildsConfig
        SetupBox("Where they come from") {
            SetupRow("Builds file", info: Self.help) {
                SetupBadge(config.text, config.ok ? .good : config.problems.isEmpty ? .off : .warn,
                           help: config.problems.isEmpty ? "" : "In \(BuildsConfig.displayPath): " + config.problems.joined(separator: "; "))
                Button(showsExample ? "Hide" : config.isSetUp ? "Example" : "How") { showsExample.toggle() }
            }
            if showsExample {
                SetupSteps {
                    Text("Save as \(BuildsConfig.displayPath) with your own values. Leave out a part you don't use. searchRoots finds your Bitbucket clones.")
                    SetupCode(BuildsConfig.example)
                }
            }
            if let eas = model.eas {
                SetupRow("EAS", info: eas.help) { SetupBadge(eas.text, eas.ok ? .good : .off) }
            }
            if let bitbucket = model.bitbucket {
                SetupRow("Bitbucket Pipelines", info: bitbucket.help) {
                    SetupBadge(bitbucket.text, bitbucket.ok ? .good : .off)
                    if bitbucket.needsSetup { Button("Check again", action: model.recheckBitbucket) }
                }
                if bitbucket.needsSetup { SetupBitbucketSteps() }
            }
        }
    }

    private static let help = """
    The Releases page shows EAS builds and Bitbucket Pipelines runs. It reads \(BuildsConfig.displayPath); with no file it stays hidden. Leave out a part you don't use.

    eas: account (the Expo account that owns the project), slug, projectId (extra.eas.projectId in the app config), and optionally cli, the path of an eas-cli 24 or later to fall back on. Sign in with `eas login`, or store an EXPO_TOKEN in the Keychain as \(EASConfig.tokenService).

    bitbucket: workspace, and repos as "name", "workspace/name" or {"workspace", "repo", "path"}. searchRoots adds every local clone under those folders (three levels deep) that has a bitbucket.org remote and a bitbucket-pipelines.yml.

    me (optional): {"emails": ["you@example.com"]}, the commit emails that make a run yours. Without it, your git user.email.

    AI Notch reads the file again within seconds of a change.
    """
}

/// How to connect Bitbucket: a read-only token, stored in the Keychain.
private struct SetupBitbucketSteps: View {
    var body: some View {
        SetupSteps {
            Text("1. In Atlassian account settings → Security → API tokens, create an API token with scopes for Bitbucket: read:repository, read:pipeline, read:pullrequest and read:user (up to 365 days). A token cannot gain scopes later; a new one replaces the old.")
            Text("2. Paste this command into Terminal and put in the token's expiry date. Then copy the token and press Return: the command reads it from the clipboard and clears the clipboard. (Typing it at the `-w` prompt cuts it to 128 characters; these tokens are 192.)")
            SetupCode(BitbucketConfig.saveCommand)
            HStack(spacing: 8) {
                Text("3. Check again (or open the notch). Nothing else to set.")
                InfoMark(text: "The token stays in your login Keychain (not synced) and is read with /usr/bin/security; it is never written to a file or a log. AI Notch warns 14 days before the date you give. To disconnect: security delete-generic-password -s \(BitbucketConfig.tokenService)")
            }
        }
    }
}

// MARK: Pull requests

struct SetupPullRequests: View {
    @ObservedObject var model: SetupModel
    @State private var showsTokenSteps = false
    @State private var showsWriteSteps = false

    var body: some View {
        if let prs = model.pullRequests { boxes(prs) } else {
            SetupBox {
                SetupRow("Needs Bitbucket", info: "Pull requests are read from the repositories of bitbucket in \(BuildsConfig.displayPath). Set that up first, under Builds.") {
                    Button("Open Builds") { model.page = .builds }
                }
            }
        }
    }

    @ViewBuilder private func boxes(_ prs: PRSetupInfo) -> some View {
        SetupBox {
            SetupSwitch("Read pull requests", info: prs.help,
                        state: model.errors["prs"].map { SetupState(text: "Not saved", tone: .warn, help: $0) } ?? SetupState(text: prs.text, tone: prs.ok ? .good : .off),
                        isOn: Binding(get: { prs.on }, set: { model.setPullRequests($0) }))
            // Pipelines works; pull requests wait for a token with the scope. Builds shows the same steps while it has none.
            if prs.needsToken {
                SetupRow("They need a new token") {
                    Button(showsTokenSteps ? "Hide" : "How") { showsTokenSteps.toggle() }
                    Button("Check again", action: model.recheckBitbucket)
                }
                if showsTokenSteps { SetupBitbucketSteps() }
            }
        }
        if prs.on {
            SetupBox("Notify me about") {
                SetupChoices(items: [("Approved", \.approved), ("Changes requested", \.changes), ("Comments", \.comments), ("Review requests", \.reviews),
                                     ("Failed builds", \.builds), ("Merged or declined", \.closed), ("Ready to merge", \.ready), ("Review done", \.reviewDone)],
                             prefs: model.prNotify, set: model.setPRNotify)
                SetupRow("When", info: "Once each: one of your pull requests approved, changes requested on it, new comments (grouped per pull request, at most every 10 minutes), a review asked of you, a failed build on yours (not when its pipeline already notified that run), one of yours merged or declined, one of yours ready to merge (every merge check passes; once per commit), and a review of AI Notch's that finished. A pull request's \"\u{2026}\" menu on the dashboard mutes it.") {
                    SetupBadge("While the screen is locked; a finished review always", .off)
                }
            }
            reviews
        }
    }

    private var reviews: some View {
        SetupBox("Reviews") {
            SetupSwitch("Review by itself", info: "Pull requests where you are a reviewer are reviewed by Claude (your own login, your review skill, read only, one at a time, 90 minutes at most) when they appear or get new commits, in the repositories listed below (none by default). A review cut short because the notch quit is started once more on the next launch. The verdict shows on the row, with the full report to open. Nothing is posted, commented or committed on its own. Approve appears only for an APPROVE verdict on the current commit with a green pipeline, and asks twice. A run needing anything beyond reading (git push, editing the repo, curl -X) is refused and the review is marked failed.",
                        isOn: Binding(get: { model.autoReviewOn }, set: { model.setAutoReview($0) }))
            SetupRow("Only in these repositories", info: "Separated by commas (a repo name or workspace/repo). Empty: no automatic review. Review now works on any repository that has a local clone in builds.json. Stored on this Mac only.") {
                TextField("None", text: Binding(get: { model.autoRepos }, set: { model.autoRepos = $0; ReviewRepos(text: $0).save() })).setupField(230)
            }
            ReviewModelSetting()
            SetupRow("Skill", info: "The names, in your own Claude setup, of the review skill (~/.claude/skills/<name>/SKILL.md) and its two agents (~/.claude/agents/<name>.md): the one that reviews through a lens and the one that checks the findings. Stored on this Mac only. Letters, digits, - _ . only.") {
                name("Skill", \.skill, 130)
                name("Lens", \.lens, 105)
                name("Verifier", \.verifier, 120)
            }
            SetupRow("Approve token", info: "Approve and Request changes use a second, separate token (Keychain \(PRReviewAPI.writeService)) with the scope write:pullrequest (pullrequest:write), so the token that reads stays read only. Without it the verdicts still show and the buttons say what is missing.") {
                SetupBadge(model.writeTokenSet ? "Stored" : "Not set", model.writeTokenSet ? .good : .off)
                Button(showsWriteSteps ? "Hide" : "How") { showsWriteSteps.toggle() }
                Button("Check again") { SetupWindowController.shared.reviews?.autoReview.refreshWriteToken(force: true); model.refresh() }
            }
            if showsWriteSteps {
                SetupSteps {
                    Text("1. In Atlassian account settings → Security → API tokens, create a second API token for Bitbucket with the scopes write:pullrequest and read:pullrequest. It lets AI Notch approve or request changes, only after you click twice.")
                    Text("2. Paste this in Terminal with its expiry date, copy the token, press Return (it reads the clipboard and clears it).")
                    SetupCode(PRReviewAPI.saveCommand)
                    Text("3. Check again.")
                }
            }
        }
    }

    private func name(_ prompt: String, _ key: WritableKeyPath<ReviewNames, String>, _ width: CGFloat) -> some View {
        TextField(prompt, text: Binding(get: { model.reviewNames[keyPath: key] }, set: { model.reviewNames[keyPath: key] = $0; model.reviewNames.save() })).setupField(width).help(prompt)
    }
}

// MARK: Production

/// Production's health from Datadog: how it stands, the steps to connect, and which news notifies.
struct SetupProduction: View {
    @ObservedObject var model: SetupModel
    @ObservedObject private var auth = DatadogAuthModel.shared
    @State private var showsExample = false
    @State private var showsKeySteps = false

    var body: some View {
        let prod = model.prod
        SetupBox("Datadog") {
            SetupRow("Connection", info: prod.help) {
                SetupBadge(prod.text, prod.ok ? .good : prod.text == "Key rejected" ? .warn : .off)
                if prod.needsConfig { Button(showsExample ? "Hide" : "How") { showsExample.toggle() } }
            }
            if prod.needsConfig {
                if showsExample { example }
            } else {
                signIn
                if !isSignedIn {
                    SetupRow("Or service-account keys") { Button(showsKeySteps ? "Hide" : "How") { showsKeySteps.toggle() } }
                    if showsKeySteps { keySteps }
                }
            }
            SetupRow("Agent analytics", info: "Sends Claude Code's own telemetry (chats, tokens, cost, each tool call's name, outcome and time, how long prompts wait, API errors) to Datadog over OTLP, for Datadog's Agent Console and your own dashboards. Not your prompts, code or tool inputs. It needs a Datadog API key, kept in ~/.claude/notch/datadog-otlp.key (only you can read it) and handed over by AI Notch's hook; ~/.claude/settings.json gets the exporter settings, never the key. Chats started after turning it on send it. Turn off takes it all back out.") {
                if let problem = model.telemetryProblem {
                    Text(problem).font(.dk(.rowSub)).foregroundStyle(DK.amber).lineLimit(2).frame(maxWidth: 260, alignment: .trailing)
                }
                Button(model.telemetryOn ? "Turn off" : "Turn on…") { model.setTelemetry(!model.telemetryOn) }.disabled(!model.telemetryOn && prod.needsConfig)
            }
        }
        SetupBox("Notify me about") {
            choices([("Monitor alert", \.monitorAlert), ("Warn", \.monitorWarn), ("Recovered", \.recovered), ("Incident declared", \.incidentDeclared),
                     ("Incident changed", \.incidentChanged), ("Incident resolved", \.incidentResolved), ("Error rate / latency", \.metrics), ("Watchdog story", \.watchdogStory)])
        }
        SetupBox("How") {
            SetupSwitch("Pop open the notch", info: "Serious news (a monitor alerting, an incident declared) pops the notch open for about 6 s; Warn and recoveries only notify. Each news is told once. \"Snooze 1 h\" on the alert in the notch, or on the dashboard's Production page, quiets everything for an hour.", isOn: alerts(\.popOpen))
            SetupSwitch("Notify while unlocked", info: "Datadog alerts notify even while you are at your Mac.", isOn: alerts(\.notifyUnlocked))
            SetupSwitch("Remind every 2 h", info: "While it is still alerting.", isOn: alerts(\.reminder))
        }
    }

    private func alerts(_ key: WritableKeyPath<ProdAlertPrefs, Bool>) -> Binding<Bool> {
        Binding(get: { model.prodAlerts[keyPath: key] }, set: { var next = model.prodAlerts; next[keyPath: key] = $0; model.setProdAlerts(next) })
    }

    private func choices(_ items: [(title: String, key: WritableKeyPath<ProdAlertPrefs, Bool>)]) -> some View {
        SetupChoices(items: items, prefs: model.prodAlerts, set: model.setProdAlerts)
    }

    /// builds.json's datadog part: an example to copy.
    private var example: some View {
        SetupSteps {
            HStack(spacing: 8) {
                Text("Add this to \(BuildsConfig.displayPath) (inside its outer braces) with your own site, query and numbers.")
                InfoMark(text: Self.exampleHelp)
            }
            SetupCode(DatadogConfig.example)
        }
    }

    private static let exampleHelp = """
    site: your Datadog site (us1, us3, us5, eu, ap1, or its domain).

    monitors: a search as the Manage Monitors page takes it; AND, OR and parentheses work. Muted monitors count as OK.

    incidents: an incident search (default state:active); false leaves incidents out.

    health (optional, up to 3): numbers beside the state. Each has a label, one query or named queries with a formula, an aggregator (avg by default), a unit (% or ms), a scale (1000 turns seconds into ms), amber (it turns amber above it, in the shown unit) and minutes (15 by default).

    Red comes only from a monitor in Alert or an active incident.
    """

    /// Sign in with Datadog: the button, the browser wait, who is signed in.
    @ViewBuilder private var signIn: some View {
        switch auth.status {
        case .signedOut:
            SetupRow("Sign in", info: "Opens Datadog's sign-in in your browser. Approve AI Notch there; it asks only to read monitors, incidents, metrics, traces and Watchdog events (monitors_read, incident_read, timeseries_query, apm_read, events_read). The tokens stay in your login Keychain (\(DatadogConfig.keyService), not synced) and renew by themselves for about 30 days.") {
                Text(BuildsConfig.current?.datadog?.site ?? "").font(.dk(.rowSub)).foregroundStyle(DK.ink3).lineLimit(1)
                Button("Sign in with Datadog") { auth.signIn() }
            }
        case .working(let text):
            SetupRow(text) { Button("Cancel") { auth.cancel() } }
        case .waiting:
            SetupRow("Waiting for the browser…", info: "Approve AI Notch in the Datadog tab that opened. AI Notch waits 5 minutes for the answer on 127.0.0.1. Open again shows the same page if you closed it.") {
                Button("Open again") { auth.reopen() }
                Button("Cancel") { auth.cancel() }
            }
        case .signedIn(let org, let site, let scopes, let expiry):
            SetupRow("Signed in\(org.map { " as \($0)" } ?? "")", info: "\(site), scopes \(scopes.joined(separator: ", ")). The access token lasts an hour (this one until \(ClockTime.at(expiry))) and renews itself; the sign-in lasts about 30 days, then asks again. Sign out deletes the tokens from this Mac. \(DatadogOAuth.revokeHint)") {
                SetupBadge("Renews by itself", .good)
                Button("Sign out") { auth.signOut() }
            }
        case .signInAgain(let why):
            SetupRow("The sign-in ended", info: why) { Button("Sign in again") { auth.signIn() } }
        }
        if let note = auth.note { SetupNote(note).containerValue(\.setupJoins, true) }
    }

    /// Signed in: no keys needed.
    private var isSignedIn: Bool {
        if case .signedIn = auth.status { return true }
        return false
    }

    /// How to connect Datadog with keys: an admin makes a service account and its keys; you store them.
    private var keySteps: some View {
        SetupSteps {
            Text("A Datadog admin:")
            ForEach(Array(DatadogConfig.adminSteps.enumerated()), id: \.offset) { index, step in Text("\(index + 1). \(step)") }
            Text("Then copy each key and run its command; it reads the key from the clipboard and clears it.")
            ForEach([DatadogConfig.apiKeyAccount, DatadogConfig.appKeyAccount], id: \.self) { SetupCode(DatadogConfig.saveCommand($0)) }
            HStack(spacing: 8) {
                Button("Check again") { SetupWindowController.shared.prod?.recheck() }
                InfoMark(text: "Both keys stay in your login Keychain (not synced) and are read with /usr/bin/security; they go only into the request headers, never to a file or a log. The application key needs only monitors_read, incident_read, timeseries_query, apm_read and events_read. Typing a key at the interactive -w prompt keeps only its first 128 characters, so the commands read the clipboard. To disconnect: security delete-generic-password -s \(DatadogConfig.keyService) -a \(DatadogConfig.apiKeyAccount), and again with -a \(DatadogConfig.appKeyAccount).")
            }
        }
    }
}
