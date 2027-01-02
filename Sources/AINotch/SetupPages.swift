import NotchCore
import SwiftUI
import UserNotifications
import VPNCore

// The pages about AI Notch itself and this Mac. Those of the services it reads: SetupSources.

// MARK: General

/// Which agents report to the notch, and how AI Notch starts and is reached.
struct SetupGeneral: View {
    @ObservedObject var model: SetupModel
    /// A team-signed build carries the widget and the app group it reads; an ad-hoc one neither.
    private let hasWidget: Bool = WidgetSnapshot.appGroup != nil
        && FileManager.default.fileExists(atPath: Bundle.main.bundleURL.appendingPathComponent("Contents/PlugIns/AINotchWidget.appex").path)

    var body: some View {
        if let problem = model.location.problem { misplaced(problem) } else if model.hookBlocked { blocked }
        if model.didSetUp, model.requiredDone {
            HStack(spacing: 8) {
                if waiting != nil {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(DK.amber).decorative()
                    Text("One step left: approve the hooks in Codex.").font(.dk(.row)).foregroundStyle(DK.ink1)
                } else {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(DK.green).decorative()
                    Text("You're all set. Hover the notch to see your chats.").font(.dk(.row)).foregroundStyle(DK.ink1)
                }
            }
            .padding(.leading, 2)
        } else if !model.requiredDone {
            Text("Your agents, live under the notch. Set Up connects them; the rest is optional.").font(.dk(.body)).foregroundStyle(DK.ink2).padding(.leading, 2)
        }
        SetupBox("Agents") {
            SetupRow("Claude Code", info: "Adds AI Notch's hook to \(HookPlan.claude.count) Claude Code events and wraps your status line, in ~/.claude/settings.json. Your own hooks and settings stay as they are. A backup is saved first.") {
                status(model.claude, done: "Connected", error: model.errors["claude"])
            }
            if let cursor = model.cursor {
                SetupRow("Cursor", info: "Adds the hook to \(HookPlan.cursor.count) events of Cursor's own agent, in ~/.cursor/hooks.json. Cursor's permission hooks are left alone. A backup is saved first.") {
                    status(cursor, done: "Connected", error: model.errors["cursor"])
                }
            }
            if let codex = model.codex {
                SetupRow("Codex", info: "Adds the hook to \(HookPlan.codex.count) Codex events, in ~/.codex/hooks.json: its turns, tools, helpers and permission prompts (answered in Codex, not the notch). Codex runs a new hook only once you approve it there, and asks again after an update changes it. A backup is saved first.") {
                    if codex.isDone, model.errors["codex"] == nil { trust } else { status(codex, done: "Connected", error: model.errors["codex"]) }
                }
                if codex.isDone, let waiting {
                    SetupSteps {
                        Text(waiting.count == waiting.all ? "Codex runs AI Notch's hooks once you approve them:" : "\(waiting.count) of AI Notch's \(waiting.all) hooks \(waiting.count == 1 ? "waits" : "wait"). Codex runs them once you approve them:")
                        Text("1. Run this in Terminal.")
                        SetupCode("codex")
                        Text("2. Type /hooks and trust the ones that run ai-notch-hook codex.")
                        Text("3. Start a new Codex chat. This row turns to Connected by itself.")
                    }
                }
            }
            if let gemini = model.gemini {
                SetupRow("Gemini CLI", info: "Adds the hook to \(HookPlan.gemini.count) Gemini CLI events, in ~/.gemini/settings.json: its turns, tools and the notification it raises when a tool waits for you. Not its model hooks, which run on every request. Your other settings stay as they are. A backup is saved first.") {
                    status(gemini, done: "Connected", error: model.errors["gemini"])
                }
            }
            if let opencode = model.opencode {
                SetupRow("OpenCode", info: "Adds a small plugin, ~/.config/opencode/plugins/ai-notch.js, that reports each OpenCode chat (terminal, opencode serve or the desktop app) to the notch: working with its tool, waiting on a permission, idle. It only reports; nothing is answered or blocked. OpenCode loads it when it next starts. Disconnect removes it.") {
                    status(opencode, done: "Connected", error: model.errors["opencode"])
                }
            }
            SetupSwitch("Agents without hooks", info: "Found as processes: Aider, Goose, Amp, Factory Droid, Crush, GitHub Copilot CLI, OpenCode, Qwen Code, Kimi and others, and Codex or Gemini CLI where their hooks are not set up. Each shows as a row with its folder and the app it runs in; working or idle is read from its CPU. Add names in \(BuildsConfig.displayPath): \"agents\": {\"watch\": {\"mybot\": \"My Bot\"}, \"ignore\": [\"amp\"]}. Any agent or script can also report itself: ai-notch-hook report working --agent \"My Bot\" (see the README).",
                        isOn: Binding(get: { model.watchAgents }, set: { model.setWatchAgents($0) }))
        }
        SetupBox("This Mac") {
            SetupRow("Open at login", info: "A login item (~/Library/LaunchAgents/info.ankeshshiv.notch.plist) starts AI Notch when you log in and restarts it if it crashes. Quit in the notch keeps it quit until your next login.") {
                status(model.login, done: "On", error: model.errors["login"])
            }
            SetupRow("Jump to window", info: "Accessibility access lets a click on a chat raise its exact window. Without it, the app it runs in comes to the front.") {
                SetupPermission(name: "Jump to window", isGranted: model.accessibility, isSetUp: model.requiredDone,
                                wants: $model.wantsAccessibility, ask: model.askForAccessibility)
            }
            SetupSwitch("Keyboard shortcuts", info: "⌃⌥Space opens or closes the notch. ⌃⌥B opens the dashboard. ⌃⌥J jumps to the chat that needs you (one waiting first, else the one that finished last). While a prompt waits, ⌃⌥Y answers the oldest with Allow once (Approve plan for a plan) and ⌃⌥N with Deny (Keep planning); those two are taken only then. A shortcut another app already holds is left to it.",
                        isOn: Binding(get: { model.hotkeysOn }, set: { model.setHotkeys($0) }))
            SetupRow("Four-finger tap opens the dashboard", info: "A quick tap with four fingers on the trackpad (⌃⌥B does the same); a four-finger swipe or pinch never counts. Uses a private macOS framework: if it is missing, only the shortcut works.") {
                BoardTapToggle()
            }
            SetupRow("Desktop widget", info: hasWidget ? "Right-click the desktop, choose Edit Widgets, and search for AI Notch."
                     : "macOS only runs a widget from an app signed with an Apple team. This build is signed ad hoc, so it has none; the notch works the same. A build you sign with your own team includes it (see the README).") {
                SetupBadge(hasWidget ? "In Edit Widgets" : "Needs a signed build", .off)
            }
        }
    }

    /// How many of the hooks wait for the user's yes in Codex; nil: none that is known.
    private var waiting: (count: Int, all: Int)? { if case .waiting(let n, let all) = model.codexTrust { (n, all) } else { nil } }

    /// The hooks are in Codex's file; whether it runs them is Codex's to say.
    private var trust: SetupBadge {
        switch model.codexTrust {
        case nil: SetupBadge("Checking\u{2026}", .off)
        case .connected: SetupBadge("Connected", .good)
        case .waiting: SetupBadge("Waiting for your approval in Codex", .warn)
        case .notConnected: SetupBadge("Not connected", .warn, help: "The hooks are in ~/.codex/hooks.json, but Codex does not list them. Update Codex, and check that hooks are not turned off in ~/.codex/config.toml.")
        case .couldNotAsk: SetupBadge("Could not ask Codex", .off, help: "The hooks are in ~/.codex/hooks.json. Codex did not say whether it runs them: in Codex, type /hooks to see.")
        }
    }

    private func status(_ status: ItemStatus, done: String, error: String?) -> SetupBadge {
        if let error { return SetupBadge("Failed", .bad, help: error) }
        return switch status {
        case .done: SetupBadge(done, .good)
        case .notSetUp: SetupBadge("Not set up", .off)
        case .otherCopy(let path): SetupBadge("Other copy", .warn, help: "Points at \(path). Set Up moves it to this copy.")
        case .incomplete: SetupBadge("Incomplete", .warn, help: "Some entries are missing or differ. Set Up completes them.")
        case .failed(let why): SetupBadge("Error", .bad, help: why)
        }
    }

    private func misplaced(_ problem: AppLocation.Problem) -> some View {
        let (text, info) = switch problem {
        case .diskImage: ("Move AI Notch to Applications first.", "It is running from the disk image. Drag it to Applications, eject the disk image, and open it from Applications. The hooks point at the app where it lives, so it has to stay there.")
        case .translocated: ("Move AI Notch to Applications first.", "macOS is running a quarantined copy from a temporary folder (App Translocation). Move the app to Applications in Finder and open it from there.")
        case .missingHook: ("This copy has no hook.", "Contents/MacOS/ai-notch-hook is missing from the app. Install it again.")
        }
        return SetupNotice(text: text, info: info) { EmptyView() }
    }

    /// The helper does not run: the one command that frees it, to copy, and Check again below.
    private var blocked: some View {
        var info = "Claude Code and Cursor run AI Notch's helper (Contents/MacOS/ai-notch-hook) directly, and macOS does not let it run"
            + (model.quarantine != nil ? ": it still carries the download's quarantine" : "")
            + ", so every hook event would stall until macOS stops it. The command removes the quarantine from this copy of AI Notch only. Set Up connects nothing until the helper runs. Right after the command, macOS can take a little while to let it run; click Check again once more."
        if case .blocked(let why) = model.probe { info += "\n\nCheck: \(HookProbe.describe(why))." }
        if let mark = model.quarantine { info += " Quarantine flag: \(mark)" }
        return SetupNotice(text: "macOS is blocking AI Notch's helper.", info: info) {
            SetupCode(model.unquarantineCommand)
            Text("Run it in Terminal, then Check again.").font(.dk(.rowSub)).foregroundStyle(DK.ink2)
        }
    }
}

/// Something only you can allow: on once it is; before Set Up, whether to ask for it; after, a button that asks.
private struct SetupPermission: View {
    let name: String
    let isGranted: Bool
    var isDenied = false
    let isSetUp: Bool
    @Binding var wants: Bool
    let ask: () -> Void

    var body: some View {
        if isGranted {
            SetupBadge("On", .good)
        } else if isDenied {
            Button("Open Settings", action: ask)
        } else if isSetUp {
            Button("Turn on", action: ask)
        } else {
            Toggle(name, isOn: $wants).toggleStyle(.checkbox).labelsHidden().help(wants ? "Set Up asks for this." : "Set Up skips this.")
        }
    }
}

// MARK: Alerts and sounds

struct SetupAlerts: View {
    @ObservedObject var model: SetupModel
    @ObservedObject private var sounds = SoundPrefs.shared
    @AppStorage(StopAlerts.onKey) private var tellsStuck = true
    @AppStorage(StopAlerts.minutesKey) private var stuckMinutes = 10

    var body: some View {
        SetupBox("Notifications") {
            SetupRow("Notifications", info: "While the screen is locked: a chat that needs you, a long turn that finished, and the news ticked here and on the other pages. While you are at the Mac, the notch tells you instead. Four still notify then: a production alert, a VPN that turned off, a plan limit, and a review that finished.") {
                if model.notifications == nil {
                    SetupBadge("Needs the app", .off)
                } else {
                    SetupPermission(name: "Notifications", isGranted: model.notifications == .authorized || model.notifications == .provisional,
                                    isDenied: model.notifications == .denied, isSetUp: model.requiredDone,
                                    wants: $model.wantsNotifications, ask: model.askForNotifications)
                }
            }
            SetupSwitch("Agent looks stuck", info: "Tells you once when an agent has waited for your answer, or has been quiet with nothing running. In the notch; as a notification only while the screen is locked.", isOn: $tellsStuck)
            if tellsStuck {
                SetupRow("Stuck after", info: "How long an agent waits or is quiet before you are told. Several within a minute are told together.") {
                    Picker("Stuck after", selection: $stuckMinutes) { ForEach(StopAlerts.choices, id: \.self) { Text("\($0) min").tag($0) } }.setupMenu()
                }
            }
            SetupSwitch("Agent stopped by an error", info: "A notification, only while the screen is locked, when a Claude Code turn ends on an API error (rate limited, overloaded, sign-in or billing problem, server error, output limit). The chat's row and the closed notch turn red until your next message. A failed tool call is not one: Claude recovers from those.",
                        isOn: Binding(get: { model.failureAlertsOn }, set: { model.setFailureAlerts($0) }))
            SetupSwitch("Chat memory nearly full", info: "A notification, only while the screen is locked, when a Claude Code chat's memory (its context window) is nearly full: about 92% of where Claude compacts it on its own. Once each time it gets there, and again after a compaction. The percent comes from the chat's transcript; the notch shows it on the row either way.",
                        isOn: Binding(get: { model.contextAlertsOn }, set: { model.setContextAlerts($0) }))
            SetupSwitch("Plan limit at 80% and 95%", info: "A notification, while unlocked too, when a limit of Claude Code, Codex or Cursor passes 80%, and again at 95%: how much is left, when it resets and, from the last readings, when this pace runs out. For every account on the Accounts page. Once for each mark until the limit resets; limits of one account that pass together are one notification.",
                        isOn: Binding(get: { model.limitAlertsOn }, set: { model.setLimitAlerts($0) }))
        }
        SetupBox("Sounds") {
            SetupSwitch("Sounds", info: "A short, soft sound for each kind of event, a different one each, so you learn what means what. They replace the notification's own sound (a notification for an event switched off below is silent too). Two events within 1.5 s play only the more important one, in this order: production alert, agent needs you, agent stopped by an error, VPN or memory, build failed, chat memory, pull request news, build passed, agent finished. Nothing plays when the app starts for what was already there. ▶ plays one. Nothing is kept loaded while silent.", isOn: $sounds.master)
            SetupRow("Volume", info: "How loud the sounds play, on top of the Mac's volume. All nine are levelled to the same loudness.") {
                Slider(value: $sounds.volume, in: 0...1).controlSize(.small).tint(DK.blue).frame(width: 140)
                    .ax("Sound volume", value: "\(Int((sounds.volume * 100).rounded())) percent")
                    .disabled(!sounds.master)
            }
            ForEach(EventSound.allCases, id: \.self) { event in
                SetupRow(event.title, info: Self.help(event)) {
                    Button { SoundPlayer.shared.preview(event) } label: { Image(systemName: "play.fill").font(.system(size: 10)).foregroundStyle(DK.ink2).frame(width: 22, height: 22).contentShape(Rectangle()) }
                        .buttonStyle(.plain).ax("Play the \(event.title) sound")
                    Toggle(event.title, isOn: Binding(get: { sounds.isOn(event) }, set: { sounds.set(event, on: $0) })).disabled(!sounds.master)
                }
            }
            SetupNote("Sounds: Material Design sound resources by Google, CC BY 4.0 (levels adjusted)")
        }
    }

    private static func help(_ event: EventSound) -> String {
        switch event {
        case .needsInput: "A chat starts waiting on you: a permission or a question."
        case .finished: "An agent finishes a turn that took 20 s or more."
        case .failed: "A Claude Code turn ends on an API error."
        case .contextFull: "A chat's memory is nearly full (the level of the alert above)."
        case .prodAlert: "Datadog news that notifies: a monitor alerting or warning, an incident, a number over its limit, a Watchdog story; and a deploy that looks worse. Recoveries stay silent."
        case .buildFailed: "One of your Bitbucket pipelines or EAS builds fails, seen live."
        case .buildPassed: "One of your Bitbucket pipelines or EAS builds passes, seen live."
        case .prNews: "The news ticked under Pull requests: approved, changes, comments, review requested, merged and so on."
        case .trouble: "The VPN turns off by itself, or the Mac's memory stays nearly full for 30 s."
        }
    }
}

// MARK: Look

struct SetupLook: View {
    @ObservedObject private var effects = EffectsPrefs.shared

    var body: some View {
        SetupBox("On the closed notch") {
            SetupSwitch("Plan limit", info: "The percent used stays beside the closed notch: the higher of Claude's 5-hour and weekly use. Red from 90%. It gives way to whoever needs you.", isOn: $effects.limitOnNotch)
        }
    }
}

// MARK: Power

struct SetupPower: View {
    @ObservedObject private var effects = EffectsPrefs.shared
    @ObservedObject private var vpn = SetupWindowController.shared.vpn ?? VPNStore()

    var body: some View {
        SetupBox("While an agent works") {
            SetupSwitch("Keep awake", info: "Stops the Mac sleeping on its own while an agent works and for 2 minutes after the last one stops, so a turn goes on with the screen locked. The display may still sleep. Shown as \"AI Notch: an agent is working\" in pmset -g assertions. Closing the lid still sleeps the Mac unless a display is attached.", isOn: $effects.keepAwake)
            SetupSwitch("Also on battery", info: "Keeps the Mac awake on battery too, but lets go below 20% charge.", isOn: $effects.keepAwakeOnBattery)
                .disabled(!effects.keepAwake)
            SetupRow("Stay awake with the lid closed", info: "Keeps the Mac awake with the lid closed, only while an agent or a build works and for 2 minutes after. It asks AI Notch's helper to hold the system's sleep-disable flag for 90 seconds at a time and renews it every 30; if the app quits or dies, the helper clears the flag itself. On battery it stops at 20% (back above 25%) and when the Mac runs hot. The Mac gets warm shut in a bag: do not carry it like that.") {
                lid
            }
            SetupNote("Lid closed: works on battery down to 20%, stops if the Mac runs hot, needs the helper.").containerValue(\.setupJoins, true)
        }
    }

    /// The lid switch; or, while the helper is missing or old, what to do about it.
    @ViewBuilder private var lid: some View {
        let stand = LidAwake.shared.helperOverride
        if let working = vpn.working {
            SetupWorking(text: working)
        } else {
            switch stand ?? vpn.leaseHelper {
            case .ok: Toggle("Stay awake with the lid closed", isOn: $effects.lidAwake)
            case .old: Button("Update the helper…") { vpn.install() }.help("Installs the newer helper: asks for your password.")
            case .missing:
                if VPNStore.hasBundledEngine || stand != nil {
                    Button("Install the helper…") { vpn.install() }.help("Installs AI Notch's helper: asks for your password.")
                } else {
                    SetupBadge("Not in this build", .off)
                }
            }
        }
    }
}

private struct SetupWorking: View {
    let text: String
    var body: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(text).font(.dk(.rowSub)).foregroundStyle(DK.ink2)
        }
    }
}

// MARK: Machine

struct SetupMachine: View {
    @ObservedObject var model: SetupModel

    var body: some View {
        SetupBox("Memory") {
            SetupSwitch("Watch this Mac", info: Self.help, isOn: Binding(get: { model.machineOn }, set: { model.setMachineOn($0) }))
            SetupSwitch("Memory nearly full", info: "A notification, only while the screen is locked: under 2 GB available, or the kernel's critical pressure, for 30 seconds, naming the biggest dev process. Its one action opens the dashboard's Machine page; nothing is closed from a notification. It comes again only after 10 minutes back at normal.",
                        isOn: Binding(get: { model.machineNotify }, set: { model.setMachineNotify($0) }))
                .disabled(!model.machineOn)
        }
        SetupBox("Background tasks") {
            SetupSwitch("List background tasks", info: CommandWords.about, isOn: Binding(get: { model.commandsOn }, set: { model.setCommandsOn($0) }))
        }
    }

    private static let help = """
    The dashboard's Machine page: free memory, and the dev processes holding it (Metro, Jest, make verify, turbo, the Android emulator, the iOS Simulator, Gradle and Kotlin daemons, adb, watchman), each with its footprint and whether it is idle. Close sends SIGTERM, and Force quit (a second click) SIGKILL only if it is still running 5 s later. Close idle never includes the emulator or the Simulator. Editors, terminals, shells, Claude Code, Codex and Cursor's agent are never touched.

    Optional, in \(BuildsConfig.displayPath):
    \(MachineConfig.example)
    warnBelowMB: amber under this much free memory. idleMinutes: quiet this long counts as idle. exclude: kinds never shown (metro, jest, verify, turbo, emulator, simulator, simulatorApp, gradle, kotlin, adb, watchman).
    """
}

// MARK: VPN

/// The VPN: its helper (install, update, remove), where it shows, the alert, the profiles.
struct SetupVPN: View {
    /// The running notch's (a placeholder that asks nothing in a setup preview).
    @ObservedObject private var vpn = SetupWindowController.shared.vpn ?? VPNStore()

    var body: some View {
        SetupBox {
            SetupRow("OpenVPN helper", info: Self.help) { helper }
            SetupSwitch("Show in the notch", info: "VPN in the notch's \"\u{2026}\" menu. Off, it is hidden; a connection keeps running.", isOn: Binding(get: { vpn.isOn }, set: { vpn.setEnabled($0) }))
            SetupSwitch("Tell me when it turns off", info: "A notification when a connection that was up ends without Disconnect (the network went away, the server ended it). Also while the screen is unlocked: traffic has stopped going through the VPN. Its one action opens VPN in the notch.",
                        isOn: Binding(get: { vpn.notifyDrop }, set: { vpn.setNotify($0) }))
            if let note = vpn.note { SetupNote(note) }
        }
        if vpn.helper == .running {
            SetupBox("Profiles") {
                ForEach(vpn.profiles) { profile in
                    let isUsed = vpn.session?.profileId == profile.id
                    SetupRow(profile.name, info: profile.servers.joined(separator: ", ") + (profile.asksPassword ? ". Asks for a username and password." : "")) {
                        Button("Delete") { vpn.delete(profile.id) }.disabled(isUsed)
                            .help(isUsed ? "Disconnect it first." : "Deletes the helper's copy and a saved password.")
                    }
                }
                SetupRow(vpn.profiles.isEmpty ? "No profiles yet" : "Add another") { Button("Import a profile…") { vpn.importProfile() } }
            }
        }
    }

    @ViewBuilder private var helper: some View {
        if let working = vpn.working {
            SetupWorking(text: working)
        } else {
            switch vpn.helper {
            case .unknown: SetupBadge("—", .off)
            case .notInstalled:
                if VPNStore.hasBundledEngine {
                    Button("Install…") { vpn.install() }
                } else {
                    SetupBadge("Not in this build", .off, help: "This copy of AI Notch was built without OpenVPN. Run scripts/build-openvpn.sh, then assemble the app again (see the README).")
                }
            case .notRunning:
                SetupBadge("Not running", .warn)
                if VPNStore.hasBundledEngine { Button("Reinstall…") { vpn.install() } }
                remove
            case .running:
                if vpn.needsUpdate { Button("Update…") { vpn.install() } } else { SetupBadge("Installed", .good) }
                remove
            }
        }
    }

    private var remove: some View {
        Menu("Remove") {
            Button("Remove, keep the profiles") { vpn.uninstall(keepProfiles: true) }
            Button("Remove with the profiles") { vpn.uninstall(keepProfiles: false) }
        }
        .menuStyle(.borderlessButton).controlSize(.small).fixedSize()
    }

    private static let help = """
    An OpenVPN client in the notch, with nothing else to install. Install asks for your admin password once: it copies AI Notch's helper and OpenVPN \(VPNBuild.openvpnVersion) to \(VPNPaths.installDir) (only root can change them there) and starts the helper as a launch daemon, which runs OpenVPN for you and answers only your user.

    Profiles are .ovpn files. Each is checked when imported and refused if it would run a program, load code, or read or write a file by path (OpenVPN runs as root); certificates and keys must be inline. Windows-only lines are left out. DNS is set by OpenVPN's own macOS script. Passwords are asked in a small window and, if you choose, kept in your login Keychain.

    The helper's log: \(VPNPaths.log). Remove takes the helper, OpenVPN and (unless kept) the profiles away.
    """
}
