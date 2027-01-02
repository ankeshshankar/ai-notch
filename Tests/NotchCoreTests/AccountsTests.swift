import XCTest
@testable import NotchCore

final class AccountsTests: XCTestCase {
    private let now = 1_798_800_000.0
    private var home = ""

    override func setUpWithError() throws {
        home = RealPath.of(NSTemporaryDirectory()) + "/accounts-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: home + "/.claude/projects", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: home + "/.codex/sessions", withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: home) }

    private func folder(_ name: String) -> String { let p = home + "/" + name; try? FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true); return p }
    private func link(_ name: String, to target: String) -> String { let p = home + "/" + name; try! FileManager.default.createSymbolicLink(atPath: p, withDestinationPath: target); return p }
    private func read(_ email: String?, _ workspace: String? = nil, at: Double = 100, failure: LimitFailure? = nil, used: Double = 10) -> AccountReading {
        AccountReading(windows: [ClaudeLimits.week(used, nil)], at: at, email: email, workspace: workspace, failure: failure)
    }

    // MARK: the list

    func testListKeepsItsNamesAndOrder() {
        var list = AccountList()
        let url = URL(fileURLWithPath: home + "/accounts.json")
        XCTAssertEqual(list.all(has: [.claude, .codex]).map(\.id), ["claude", "codex"])
        guard case .success(let work) = list.add(.claude, name: " Work ", folder: "~/claude-work", home: home, id: "a1") else { return XCTFail() }
        XCTAssertEqual(work, AIAccount(id: "claude-a1", tool: .claude, name: "Work", folder: home + "/claude-work"))
        list.rename(.standard(.claude), to: "Mine")
        list.rename(work, to: "Office")
        XCTAssertTrue(list.save(url))
        XCTAssertEqual((try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int), 0o600)
        list = AccountList.load(url)
        XCTAssertEqual(list.all(has: [.claude, .codex]).map(\.name), ["Mine", "Office", nil])
        list.rename(.standard(.claude), to: "")
        list.rename(work, to: " ")
        XCTAssertEqual(list.all(has: [.claude]).map(\.name), [nil, "Office"])
        list.remove("claude"); list.remove("claude-a1")
        XCTAssertEqual(list.all(has: [.claude]).map(\.id), ["claude"])
        XCTAssertEqual(AccountList.load(URL(fileURLWithPath: home + "/none.json")), AccountList())
    }

    func testAddRefusesAFolderTwice() {
        var list = AccountList()
        func problem(_ tool: AccountTool, _ name: String, _ folder: String) -> AccountList.Problem? { if case .failure(let p) = list.add(tool, name: name, folder: folder, home: home) { p } else { nil } }
        XCTAssertEqual(problem(.claude, "", "~/x"), .noName); XCTAssertEqual(problem(.claude, "a", "x"), .notAPath); XCTAssertEqual(problem(.cursor, "a", "~/x"), .notAPath)
        XCTAssertEqual(problem(.claude, "a", "~/.claude/"), .own); XCTAssertEqual(problem(.claude, "a", link("same", to: home + "/.claude")), .own)
        FileManager.default.createFile(atPath: home + "/file", contents: Data())
        XCTAssertEqual(problem(.claude, "a", "~/file"), .isAFile)
        XCTAssertNil(problem(.claude, "Work", folder("work")))
        XCTAssertEqual(problem(.claude, "b", link("work-link", to: home + "/work")), .usedAlready("Work"))
        XCTAssertNil(problem(.codex, "Work", home + "/work"), "another tool may use the same folder")
    }

    func testSignInCommand() {
        func command(_ tool: AccountTool, _ folder: String?) -> String? { AIAccount(id: "x", tool: tool, folder: folder).signInCommand(home: "/Users/sam") }
        XCTAssertEqual(command(.claude, "/Users/sam/.claude-work"), "CLAUDE_CONFIG_DIR=~/.claude-work claude auth login")
        XCTAssertEqual(command(.codex, "/Users/sam/.codex-work"), "mkdir -p ~/.codex-work && CODEX_HOME=~/.codex-work codex login")
        XCTAssertEqual(command(.claude, "/Users/sam/my work's"), #"CLAUDE_CONFIG_DIR='/Users/sam/my work'\''s' claude auth login"#)
        XCTAssertEqual(command(.claude, "/Volumes/x$(y)"), "CLAUDE_CONFIG_DIR='/Volumes/x$(y)' claude auth login")
        XCTAssertEqual(command(.claude, nil), "claude auth login"); XCTAssertNil(command(.cursor, nil))
    }

    // MARK: one sign-in in two folders

    func testSameAccountShowsOnce() {
        let accounts = [AIAccount.standard(.claude), AIAccount(id: "claude-a", tool: .claude, name: "Copy", folder: "/a"), AIAccount(id: "claude-b", tool: .claude, name: "Work", folder: "/b"), .standard(.codex)]
        let groups = AccountMatch.groups(accounts, ["claude": read("Sam@example.com", at: 100), "claude-a": read("sam@example.com", at: 200), "claude-b": read("work@example.com"), "codex": read("sam@example.com")])
        XCTAssertEqual(groups.map(\.ids), [["claude", "claude-a"], ["claude-b"], ["codex"]], "another tool is another account")
        XCTAssertEqual(groups[0].account.name, "Copy"); XCTAssertEqual(groups[0].reading?.at, 200, "the newer reading")
    }

    func testAnotherWorkspaceIsAnotherAccount() {
        let accounts = [AIAccount.standard(.codex), AIAccount(id: "codex-a", tool: .codex, name: "Team", folder: "/a")]
        XCTAssertEqual(AccountMatch.groups(accounts, ["codex": read("s@example.com", "w1"), "codex-a": read("s@example.com", "w2")]).count, 2)
        XCTAssertEqual(AccountMatch.groups(accounts, ["codex": read("s@example.com", "w1"), "codex-a": read("s@example.com")]).count, 1)
        XCTAssertEqual(AccountMatch.groups(accounts, ["codex": read(nil), "codex-a": read(nil)]).count, 2, "no e-mail is no match")
        func on(_ plan: String?, _ workspace: String?) -> AccountReading { var r = read("s@example.com", workspace); r.plan = plan; return r }
        XCTAssertEqual(AccountMatch.groups(accounts, ["codex": on("plus", nil), "codex-a": on("team", "w1")]).count, 2, "one workspace unknown: two plans are two accounts")
        XCTAssertEqual(AccountMatch.groups(accounts, ["codex": on("plus", nil), "codex-a": on("team", nil)]).count, 2)
        XCTAssertEqual(AccountMatch.groups(accounts, ["codex": on(nil, nil), "codex-a": on("team", "w1")]).count, 2, "a plan nobody said is not the same one")
        XCTAssertEqual(AccountMatch.groups(accounts, ["codex": on("Plus", nil), "codex-a": on("plus", "w1")]).count, 1)
        XCTAssertEqual(AccountMatch.groups(accounts, ["codex": on("plus", "w1"), "codex-a": on("team", "w1")]).count, 1, "one workspace, read before and after its plan changed")
        XCTAssertEqual(AccountMatch.groups(accounts, [:]).count, 2)
        let signedOut = AccountMatch.groups(accounts, ["codex": read("s@example.com", at: 900, failure: .signedOut), "codex-a": read("s@example.com", at: 100)])
        XCTAssertEqual(signedOut.first?.reading?.failure, nil, "the folder that could be read speaks for both")
    }

    // MARK: readings

    func testAWindowPastItsResetIsNotUsed() {
        let r = AccountReading(windows: [ClaudeLimits.session(90, now - 1), ClaudeLimits.week(40, now + 9), AccountWindow(id: "m", label: "Month", kind: .monthly, used: 5)], at: now - 7200)
        XCTAssertEqual(r.current(now: now).map(\.id), ["week", "m"])
        XCTAssertTrue(ClaudeLimits.session(90, nil).isOver(at: now - 5 * 3600, now: now), "no reset time: over after its length")
        XCTAssertFalse(ClaudeLimits.session(90, nil).isOver(at: now - 3600, now: now))
    }

    func testAFailedTryKeepsTheNumbers() {
        let before = read("s@example.com", at: 500)
        let out = AccountReading.failed(.signedOut, at: 900, before: before)
        XCTAssertEqual(out.windows, before.windows); XCTAssertEqual(out.at, 500); XCTAssertEqual(out.triedAt, 900); XCTAssertEqual(out.email, "s@example.com")
        XCTAssertEqual(AccountReading.failed(.noPercent, at: 900, before: before).windows, [], "Cursor said there are none")
        XCTAssertEqual(AccountReading.failed(.noAnswer, at: 900, before: nil).at, 0)
    }

    func testCodexLogIsOnlyAFallback() {
        func log(_ at: Double, _ plan: String?) -> AccountReading { AccountReading(windows: [AccountWindow(id: "week", label: "Week", kind: .weekly, used: 100, resetsAt: now + 99)], at: at, source: .log, plan: plan) }
        let live = AccountReading(windows: [AccountWindow(id: "week", label: "Week", kind: .weekly, used: 2)], at: 1000, plan: "plus")
        XCTAssertEqual(AccountReading.codex(asked: live, log: log(900, "plus")), live, "a live reading wins over an older one")
        XCTAssertEqual(AccountReading.codex(asked: live, log: log(2000, "plus")), live, "and while Codex answers, over a newer one")
        let failed = AccountReading.failed(.noAnswer, at: 3000, before: live)
        XCTAssertEqual(AccountReading.codex(asked: failed, log: log(900, "plus")), failed)
        let fallback = AccountReading.codex(asked: failed, log: log(2000, "plus"))!
        XCTAssertEqual(fallback.at, 2000); XCTAssertEqual(fallback.source, .log); XCTAssertEqual(fallback.failure, .noAnswer)
        XCTAssertEqual(AccountReading.codex(asked: failed, log: log(2000, "prolite")), failed, "a plan the user no longer has")
        XCTAssertEqual(AccountReading.codex(asked: nil, log: log(5, nil))?.at, 5); XCTAssertNil(AccountReading.codex(asked: nil, log: nil))
    }

    func testClaudeStatusLineFeed() {
        let asked = AccountReading(windows: [ClaudeLimits.week(10, 9e9), AccountWindow(id: "model-fable", label: "Fable week", kind: .model, used: 1)], at: 1000, plan: "max", email: "s@example.com", failure: nil, triedAt: 1000)
        let feed = ToolLimits(fiveHour: LimitWindow(usedPercent: 30, resetsAt: 9e9, minutes: 300), weekly: LimitWindow(usedPercent: 12, resetsAt: 9e9, minutes: 10080), plan: nil, at: 1600, source: "statusline")
        let r = AccountReading.claude(asked: asked, feed: feed)!
        XCTAssertEqual(r.windows.map(\.id), ["session", "week", "model-fable"]); XCTAssertEqual(r.windows.map(\.used), [30, 12, 1])
        XCTAssertEqual(r.at, 1600); XCTAssertEqual(r.source, .statusLine); XCTAssertEqual(r.plan, "max"); XCTAssertEqual(r.email, "s@example.com")
        var late = feed; late.at = 1000 + 3601
        XCTAssertEqual(AccountReading.claude(asked: asked, feed: late)?.windows.map(\.id), ["session", "week"], "an old per-model limit is not put beside new numbers")
        var old = feed; old.at = 900
        XCTAssertEqual(AccountReading.claude(asked: asked, feed: old), asked)
        XCTAssertNil(AccountReading.claude(asked: AccountReading.failed(.noAnswer, at: 1500, before: asked), feed: feed)?.failure)
        XCTAssertEqual(AccountReading.claude(asked: nil, feed: feed)?.windows.count, 2)
    }

    func testOldLimitsFileStillLoads() throws {
        let old = #"{"at":1759500000.5,"fiveHour":{"minutes":300,"resetsAt":1759503600,"usedPercent":41},"plan":"max","source":"usage","weekly":{"usedPercent":12}}"#
        let limits = try JSONDecoder().decode(ToolLimits.self, from: Data(old.utf8))
        let r = AccountReading.claude(asked: nil, feed: limits)!
        XCTAssertEqual(r.windows.map(\.used), [41, 12]); XCTAssertEqual(r.source, .asked)
        XCTAssertTrue(r.current(now: now).isEmpty, "both windows are long over")
        XCTAssertEqual(r.toolLimits?.fiveHour, limits.fiveHour)
    }

    func testReadingsFileSkipsWhatItCannotRead() throws {
        let url = URL(fileURLWithPath: home + "/account-limits.json")
        XCTAssertTrue(AccountReadings.save(["claude": read("s@example.com")], to: url))
        XCTAssertEqual(AccountReadings.load(url), ["claude": read("s@example.com")])
        try Data(#"{"claude":{"windows":[],"at":5,"source":"asked"},"codex":{"windows":[],"at":5,"source":"from the future"}}"#.utf8).write(to: url)
        XCTAssertEqual(AccountReadings.load(url).keys.sorted(), ["claude"])
    }

    // MARK: when to ask

    func testWhenToAsk() {
        func due(_ at: Double, _ tried: Double, open: Bool = false, busy: Set<AccountTool> = [], running: Int = 0) -> [String] {
            ReadPlan.due([.init(id: "a", tool: .codex, at: at, tried: tried)], now: 10_000, open: open, busy: busy, running: running)
        }
        XCTAssertEqual(due(9_900, 9_900, open: true), [], "under two minutes"); XCTAssertEqual(due(9_830, 9_830, open: true), [], "under three")
        XCTAssertEqual(due(9_800, 9_800, open: true), ["a"]); XCTAssertEqual(due(0, 9_900, open: true), [], "a failed try counts for the gap")
        XCTAssertEqual(due(0, 9_800, open: true), ["a"]); XCTAssertEqual(due(0, 0), [], "nothing open, nothing working")
        XCTAssertEqual(due(9_200, 9_200, busy: [.codex]), []); XCTAssertEqual(due(9_000, 9_000, busy: [.codex]), ["a"]); XCTAssertEqual(due(9_000, 9_000, busy: [.claude]), [])
        XCTAssertEqual(due(0, 9_500, busy: [.codex]), [], "a failing one is not asked every two minutes unseen")
        XCTAssertEqual(due(0, 0, open: true, running: 2), [])
        let many = (1...5).map { ReadPlan.Item(id: "\($0)", tool: .claude, at: Double($0), tried: 0) }
        XCTAssertEqual(ReadPlan.due(many.reversed(), now: 10_000, open: true, busy: [], running: 0), ["1", "2"])
        XCTAssertEqual(ReadPlan.due(many, now: 10_000, open: true, busy: [], running: 1), ["1"])
    }

    func testAFolderIsAskedAsSoonAsItIsSignedIn() throws {
        func state(_ tool: AccountTool, _ path: String) -> FolderState { FolderState.of(home + "/" + path, tool: tool) }
        XCTAssertEqual(state(.claude, "not-there"), .missing)
        let work = folder("work")
        guard case .there(let since) = state(.claude, "work") else { return XCTFail() }
        XCTAssertEqual(since, Date().timeIntervalSince1970, accuracy: 60)
        try Data(#"{"firstStartTime":"x","userID":"y"}"#.utf8).write(to: URL(fileURLWithPath: work + "/.claude.json"))
        XCTAssertNotEqual(state(.claude, "work"), .signedIn, "Claude Code writes the file before anyone signs in")
        try Data(#"{"oauthAccount":{}}"#.utf8).write(to: URL(fileURLWithPath: work + "/.claude.json"))
        XCTAssertEqual(state(.claude, "work"), .signedIn); XCTAssertNotEqual(state(.codex, "work"), .signedIn)
        try Data("{}".utf8).write(to: URL(fileURLWithPath: work + "/auth.json"))
        XCTAssertEqual(state(.codex, "work"), .signedIn)

        let gone = AccountReading.failed(.noFolder, at: 500, before: nil), out = AccountReading.failed(.signedOut, at: 500, before: nil)
        XCTAssertEqual(ReadPlan.tried(nil) { .missing }, 0); XCTAssertNil(ReadPlan.tried(gone) { .missing }, "nothing to ask")
        XCTAssertEqual(ReadPlan.tried(gone) { .signedIn }, 0); XCTAssertEqual(ReadPlan.tried(gone) { .there(since: 900) }, 900)
        XCTAssertEqual(ReadPlan.tried(out) { .signedIn }, 500, "one that was asked waits its two minutes")
    }

    func testHowASignInStands() {
        let own = AIAccount.standard(.claude), work = AIAccount(id: "claude-w", tool: .claude, name: "Work", folder: "/w")
        func sign(_ a: AccountReading?, _ b: AccountReading?) -> AccountSign {
            AccountSign.of(work, asked: b, groups: AccountMatch.groups([own, work], ["claude": a, "claude-w": b].compactMapValues { $0 }))
        }
        XCTAssertEqual(sign(read("s@example.com"), nil), .checking); XCTAssertEqual(sign(read("s@example.com"), read("w@example.com")), .signedIn)
        XCTAssertEqual(sign(read("s@example.com"), read("S@example.com")), .same(AIAccount(id: "claude", tool: .claude, name: "Work")))
        XCTAssertEqual(sign(nil, .failed(.signedOut, at: 1, before: nil)), .signedOut); XCTAssertEqual(sign(nil, .failed(.noFolder, at: 1, before: nil)), .signedOut)
        XCTAssertEqual(sign(nil, .failed(.apiKey, at: 1, before: nil)), .apiKey); XCTAssertEqual(sign(nil, .failed(.noAnswer, at: 1, before: nil)), .unknown(.noAnswer))
        XCTAssertEqual(sign(nil, .failed(.noLimits, at: 1, before: nil)), .signedIn)
    }

    // MARK: folders counted once

    func testLogFoldersOnce() {
        let work = folder("work/projects")
        func claude(_ id: String, _ path: String) -> AIAccount { AIAccount(id: id, tool: .claude, name: id, folder: path) }
        _ = folder("linked"); _ = link("linked/projects", to: home + "/.claude/projects")
        _ = link("work-too", to: home + "/work")
        let found = LogFolder.added([.standard(.claude), claude("work", home + "/work"), claude("again", home + "/work-too"), claude("linked", home + "/linked"),
                                     claude("self", home + "/.claude"), claude("later", home + "/not-there"), AIAccount(id: "cx", tool: .codex, folder: home + "/codex-2")], home: home)
        XCTAssertEqual(found.map(\.account), ["work", "later", "cx"])
        XCTAssertEqual(found[0].path, work); XCTAssertEqual(found[2].path, home + "/codex-2/sessions")
        XCTAssertEqual(LogFolder.added([.standard(.claude), .standard(.codex)], home: home), [], "no added account, no more folders")
    }
}
