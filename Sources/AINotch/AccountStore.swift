import Foundation
import NotchCore

/// Every account whose limits the app shows, and when each is asked. The tools' own folders are always here; the user
/// adds others in Setup. What it asked last is kept in `account-limits.json`, so an account that can't be read now still
/// says what it was. The dashboard, the notch and Setup share the one copy.
@MainActor
final class AccountStore: ObservableObject {
    static let shared = AccountStore()

    /// What can have the numbers on screen: while one has, they are kept under three minutes old.
    enum Screen: Hashable { case page, setup }

    @Published private(set) var list = AccountList.load()
    /// Each account's last answer, by account id.
    @Published private(set) var asked = AccountReadings.load()
    /// The newest limits in each Codex folder's own chat logs, from the usage scan.
    @Published private(set) var logged: [String: AccountReading] = [:]
    /// The tools on this Mac.
    @Published private(set) var tools: Set<AccountTool> = []
    /// Being asked now.
    @Published private(set) var asking: Set<String> = []
    /// Claude Code's own limits as the status line and the last answer left them (`limits.json`).
    private var feed: ToolLimits?

    /// Claude Code's own folder answered: its two main limits, for everything that showed them before there were accounts.
    var onClaude: ((ToolLimits) -> Void)?
    /// Any account's numbers changed: what passed a mark is told.
    var onReadings: (([AccountMatch.Group]) -> Void)?
    /// The added folders changed: the usage scan reads others.
    var onFolders: (([LogFolder]) -> Void)?
    /// Cursor's key was saved, replaced or removed: the next one counts from the newest request held then.
    var onCursorKey: (() -> Void)?

    /// What a check says is on this Mac; nil: it is looked for.
    private let given: Set<AccountTool>?
    init(tools: Set<AccountTool>? = nil) { given = tools }

    private var screens: [Screen: Int] = [:]
    private var toolsReadAt = 0.0
    private let saving = DispatchQueue(label: "ai-notch.accounts", qos: .utility)
    /// `CLAUDE_NOTCH_NO_PROBE=1`: nothing is asked; a preview shows the readings it was given.
    private let isSilent = ProcessInfo.processInfo.environment["CLAUDE_NOTCH_NO_PROBE"] != nil
    private static var home: String { LimitProbe.home }

    var accounts: [AIAccount] { list.all(has: tools) }
    var folders: [LogFolder] { LogFolder.added(list.accounts, home: Self.home) }

    /// What to show for one account.
    func reading(_ account: AIAccount) -> AccountReading? {
        switch account.tool {
        case .claude: account.isStandard ? .claude(asked: asked[account.id], feed: feed) : asked[account.id]
        case .codex: .codex(asked: asked[account.id], log: logged[account.id])
        case .cursor: asked[account.id]
        }
    }

    /// The accounts with their readings, one sign-in in two folders shown once.
    var groups: [AccountMatch.Group] {
        let accounts = accounts
        return AccountMatch.groups(accounts, Dictionary(uniqueKeysWithValues: accounts.compactMap { a in reading(a).map { (a.id, $0) } }))
    }

    // MARK: Asking

    func appeared(_ screen: Screen) { screens[screen, default: 0] += 1 }
    func disappeared(_ screen: Screen) { screens[screen] = max(0, (screens[screen] ?? 0) - 1) }
    /// Setup's Accounts page, told each second by its window: it is in no `SessionStore`'s app when Setup runs alone.
    func setupShows(_ isOn: Bool) {
        screens[.setup] = isOn ? 1 : 0
        if isOn { tick(now: Date().timeIntervalSince1970, busy: [], feed: feed) }
    }
    private var isOnScreen: Bool { screens.values.contains { $0 > 0 } }

    /// Once every couple of seconds. `feed`: what `limits.json` holds now. It has no per-model limit, so what was asked last sets the pace.
    func tick(now: Double, busy: Set<AccountTool>, feed: ToolLimits?) {
        var isNew = false
        if self.feed != feed {
            objectWillChange.send()
            self.feed = feed
            isNew = true
        }
        if now - toolsReadAt > 30 {
            toolsReadAt = now
            let found = given ?? toolsHere()
            if found != tools { tools = found; isNew = true }
        }
        if isNew { onReadings?(groups) }
        ask(ReadPlan.due(items(accounts), now: now, open: isOnScreen, busy: busy, running: asking.count))
    }

    /// The notch opened: its rail shows Claude Code's own limits, so those are refreshed if they are over three minutes old.
    func notchOpened(now: Double) {
        // The status line's numbers are as good: no need to ask on top of them.
        let items = items([.standard(.claude)]).map { item in ReadPlan.Item(id: item.id, tool: item.tool, at: max(item.at, feed?.at ?? 0), tried: item.tried) }
        ask(ReadPlan.due(items, now: now, open: true, busy: [], running: asking.count))
    }

    private func items(_ accounts: [AIAccount]) -> [ReadPlan.Item] {
        let now = Date().timeIntervalSince1970
        // A time after now is from a clock that was wrong then.
        func past(_ at: Double?) -> Double { at.flatMap { $0 <= now + 60 ? $0 : nil } ?? 0 }
        return accounts.filter { !asking.contains($0.id) }.compactMap { account in
            ReadPlan.tried(asked[account.id]) { account.folder.map { FolderState.of($0, tool: account.tool) } }.map {
                ReadPlan.Item(id: account.id, tool: account.tool, at: past(asked[account.id]?.at), tried: past($0))
            }
        }
    }

    private func ask(_ ids: [String]) {
        guard !isSilent, !ids.isEmpty else { return }
        let accounts = accounts
        for id in ids {
            guard let account = accounts.first(where: { $0.id == id }) ?? (id == AccountTool.claude.rawValue ? .standard(.claude) : nil) else { continue }
            asking.insert(id)
            let key = CursorLimitSource.turn
            DispatchQueue.global(qos: .utility).async {
                let answer = LimitProbe.read(account)
                Task { @MainActor in
                    // Cursor's answer to a key that was changed since.
                    if account.tool == .cursor, CursorLimitSource.turn != key { self.asking.remove(account.id) } else { self.took(answer, for: account) }
                }
            }
        }
    }

    func took(_ answer: Result<AccountReading, LimitFailure>, for account: AIAccount) {
        asking.remove(account.id)
        // Removed, or given another folder, while it was asked.
        guard account.isStandard || list.accounts.contains(account) else { return }
        switch answer {
        case .success(let reading):
            asked[account.id] = reading
            if account.tool == .claude, account.isStandard, let limits = reading.toolLimits { onClaude?(limits) }
        case .failure(let failure):
            asked[account.id] = .failed(failure, at: Date().timeIntervalSince1970, before: asked[account.id])
        }
        save()
        onReadings?(groups)
    }

    private func save() {
        let asked = asked
        saving.async { AccountReadings.save(asked) }
    }

    private func toolsHere() -> Set<AccountTool> {
        let files = FileManager.default
        var found: Set<AccountTool> = []
        if UsageProbe.executable != nil || files.fileExists(atPath: Self.home + "/.claude/projects") { found.insert(.claude) }
        if Setup.hasCodex { found.insert(.codex) }
        // With a key, Cursor's plan can be read on a Mac that has no Cursor.
        if CursorUsageSource.isInstalled || asked[AccountTool.cursor.rawValue].map({ $0.failure != .noKey }) == true { found.insert(.cursor) }
        return found
    }

    /// What the usage scan found in the Codex folders' logs.
    func took(logged found: [String: AccountReading]) {
        guard found != logged else { return }
        logged = found
        onReadings?(groups)
    }

    // MARK: Setup

    func add(_ tool: AccountTool, name: String, folder: String) -> Result<AIAccount, AccountList.Problem> {
        var next = list
        let result = next.add(tool, name: name, folder: folder, home: Self.home)
        if case .success = result { change(next) }
        return result
    }

    func rename(_ account: AIAccount, to name: String) {
        var next = list
        next.rename(account, to: name)
        change(next)
    }

    /// Forgets the folder and its last reading. The folder, its chats and its sign-in stay as they are.
    func remove(_ account: AIAccount) {
        var next = list
        next.remove(account.id)
        asked[account.id] = nil
        logged[account.id] = nil
        save()
        change(next)
    }

    /// How an account's sign-in stands.
    func sign(_ account: AIAccount) -> AccountSign { .of(account, asked: asked[account.id], groups: groups) }

    private func change(_ next: AccountList) {
        guard next != list else { return }
        let before = folders
        list = next
        list.save()
        if folders != before { onFolders?(folders) }
    }

    /// Cursor's key was saved or removed: that is another sign-in, asked at once.
    func cursorKeyChanged() {
        CursorLimitSource.forget()
        onCursorKey?()
        asked[AccountTool.cursor.rawValue] = nil
        save()
        toolsReadAt = 0
    }
}
