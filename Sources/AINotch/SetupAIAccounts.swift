import DashCore
import NotchCore
import SwiftUI

/// The sign-ins whose limits the app shows: each tool's own, and the folders the user added.
struct SetupAIAccounts: View {
    @ObservedObject private var store = AccountStore.shared
    /// One thing is open at a time, over all the tools.
    @State private var open: Open?

    enum Open: Equatable { case add(AccountTool), rename(String), remove(String) }

    var body: some View {
        ForEach([AccountTool.claude, .codex].filter { tool in store.accounts.contains { $0.tool == tool } }, id: \.self) { tool in
            SetupBox(tool.title) {
                ForEach(store.accounts.filter { $0.tool == tool }) { account in SetupAccountRow(account: account, store: store, open: $open) }
                if open == .add(tool) {
                    SetupAccountForm(tool: tool, store: store) { open = nil }
                } else {
                    SetupRow("Another account", info: Self.about(tool)) { Button("Add…") { open = .add(tool) }.accessibilityLabel("Add a \(tool.title) account") }
                }
            }
        }
        if store.accounts.contains(where: { $0.tool == .cursor }) { SetupBox("Cursor") { SetupCursorKey(store: store) } }
    }

    private static func about(_ tool: AccountTool) -> String {
        let variable = tool.folderVariable ?? "", command = tool == .claude ? "claude" : "codex"
        return """
        For a second \(tool.title) plan. It signs in to a folder of its own, so your first sign-in stays. Start \(tool.title) with that folder to use it: \(variable)=~/.\(command)-work \(command).

        AI Notch shows what is left of each account, and counts the chats of every folder in the totals. Chats of an added folder do not show live in the notch.
        """
    }
}

// MARK: One account

private struct SetupAccountRow: View {
    let account: AIAccount
    @ObservedObject var store: AccountStore
    @Binding var open: SetupAIAccounts.Open?
    @State private var name = ""
    @FocusState private var isNaming: Bool

    var body: some View {
        let sign = store.sign(account), title = account.name ?? "Main"
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                if open == .rename(account.id) {
                    TextField("Name", text: $name).setupField(180).focused($isNaming).onSubmit(rename).onExitCommand { open = nil }
                        .onAppear { name = account.name ?? "" }.task { isNaming = true }
                } else {
                    Text(title).font(.dk(.body)).foregroundStyle(DK.ink1).lineLimit(1)
                }
                Text(about(sign)).font(.dk(.rowSub)).foregroundStyle(DK.ink3).lineLimit(1).truncationMode(.middle).help(about(sign))
            }
            Spacer(minLength: 8)
            badge(sign)
            if open == .rename(account.id) {
                Button("Save", action: rename)
                Button("Cancel") { open = nil }
            } else if open != .remove(account.id) {
                Button("Rename") { open = .rename(account.id) }.accessibilityLabel("Rename \(title), \(account.tool.title)")
                if !account.isStandard { Button("Remove…") { open = .remove(account.id) }.accessibilityLabel("Remove \(title), \(account.tool.title)") }
            }
        }
        .padding(.horizontal, SetupRowSize.side).padding(.vertical, 7).frame(minHeight: 50)
        if open == .remove(account.id) {
            SetupSteps {
                Text("AI Notch forgets this account, and its chats leave the totals. The folder and its sign-in stay as they are.")
                HStack(spacing: 8) {
                    Button("Remove") { open = nil; store.remove(account) }
                    Button("Keep") { open = nil }
                }
            }
        } else if sign == .signedOut, let command = account.signInCommand(home: LimitProbe.home) {
            SetupSteps {
                Text("Run this in Terminal, then sign in\(account.isStandard ? "" : " with the other account"). AI Notch sees it within two minutes.")
                SetupCode(command)
            }
        }
    }

    private func rename() {
        store.rename(account, to: name)
        open = nil
    }

    /// The folder, who is signed in there, and the plan.
    private func about(_ sign: AccountSign) -> String {
        let reading = store.reading(account), folder = account.path(home: LimitProbe.home).map { ($0 as NSString).abbreviatingWithTildeInPath }
        let who = sign == .signedOut || sign == .apiKey ? [] : [reading?.email, AccountRows.plan(reading?.plan)]
        return ([folder] + who).compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    private func badge(_ sign: AccountSign) -> SetupBadge {
        switch sign {
        case .checking: SetupBadge("Checking\u{2026}", .off)
        case .signedIn: SetupBadge("Signed in", .good)
        case .signedOut: SetupBadge("Not signed in", .warn)
        case .same(let first): SetupBadge("Same account as \(first.isStandard && first.name == account.name ? "Main" : first.name ?? "Main")", .warn, help: "Both folders are signed in to one account, so its limits show once.")
        case .apiKey: SetupBadge("API key", .off, help: LimitFailure.apiKey.words(account.tool) + ".")
        case .unknown(let why): SetupBadge("Could not check", .warn, help: why.words(account.tool) + ".")
        }
    }
}

// MARK: Adding one

private struct SetupAccountForm: View {
    let tool: AccountTool
    let store: AccountStore
    let close: () -> Void
    @State private var name = ""
    /// What was typed or chosen; nil: the folder suggested for the name.
    @State private var chosen: String?
    @State private var problem: AccountList.Problem?
    @FocusState private var isNaming: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Another \(tool.title) account").font(.dk(.body)).foregroundStyle(DK.ink1)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("Name")
                    TextField("Work", text: $name).setupField(300).focused($isNaming).onSubmit(add)
                }
                GridRow {
                    Text("Folder")
                    HStack(spacing: 8) {
                        TextField("", text: Binding(get: { folder }, set: { if $0 != folder { chosen = $0 } })).setupField(300).onSubmit(add).accessibilityLabel("Folder")
                        Button("Choose…", action: choose)
                        InfoMark(text: "The folder this account signs in to. It need not be there yet: signing in makes it. Choose a folder you already use to take it over as it is.")
                    }
                }
            }
            if let problem { Text(problem.words).foregroundStyle(DK.red) }
            HStack(spacing: 8) {
                Button("Add", action: add)
                Button("Cancel", action: close)
            }
        }
        .font(.dk(.rowSub)).foregroundStyle(DK.ink2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SetupRowSize.side).padding(.vertical, 12)
        .task { isNaming = true }.onExitCommand(perform: close)
        .onChange(of: name) { problem = nil }.onChange(of: chosen) { problem = nil }
    }

    private var folder: String { chosen ?? Self.suggested(tool, name) }

    /// `~/.claude-work` for a Claude Code account named Work.
    static func suggested(_ tool: AccountTool, _ name: String) -> String {
        let words = name.lowercased().folding(options: .diacriticInsensitive, locale: nil).split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        return "~/" + (tool.defaultFolder ?? "") + "-" + (words.isEmpty ? "work" : words.joined(separator: "-"))
    }

    private func add() {
        switch store.add(tool, name: name, folder: folder) {
        case .success: close()
        case .failure(let why): problem = why
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.showsHiddenFiles = true
        panel.directoryURL = URL(fileURLWithPath: LimitProbe.home)
        panel.prompt = "Choose"
        panel.begin { answer in
            MainActor.assumeIsolated { if answer == .OK, let url = panel.url { chosen = (url.path as NSString).abbreviatingWithTildeInPath } }
        }
    }
}

// MARK: Cursor

/// Cursor gives no other app its sign-in, so its limits need a key the user makes.
private struct SetupCursorKey: View {
    @ObservedObject var store: AccountStore

    var body: some View {
        let reading = store.asked[AccountTool.cursor.rawValue]
        SetupRow("API key", info: "Shows what is left of your Cursor plan. Make a user API key in Cursor's dashboard on the web and paste it here. It is stored in the Keychain and sent to Cursor only. Cursor no longer lets other apps read its own sign-in.") {
            if let state = state(reading) { SetupBadge(state) }
            BoardKeyField(service: CursorLimitSource.keyService, label: "Cursor", account: CursorLimitSource.keyAccount,
                          isThere: reading.map { $0.failure != .noKey } ?? false, saysSaved: false) { store.cursorKeyChanged() }
        }
    }

    private func state(_ reading: AccountReading?) -> SetupState? {
        guard let reading else { return SetupState(text: "Checking\u{2026}", tone: .off) }
        return switch reading.failure {
        case nil: SetupState(text: "Connected", tone: .good)
        case .noKey: nil
        case .badKey: SetupState(text: "Key not accepted", tone: .bad, help: "Cursor did not accept it. Remove it and paste a new one.")
        case .noPercent, .noLimits: SetupState(text: "No percentage", tone: .off, help: "The key works, but Cursor gives no percentage for this plan.")
        case .some(let why): SetupState(text: "Could not check", tone: .warn, help: why.words(.cursor) + ".")
        }
    }
}
