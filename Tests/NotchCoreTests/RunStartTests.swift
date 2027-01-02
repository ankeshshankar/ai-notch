import XCTest
@testable import NotchCore

/// Who started a chat, from the processes above it and what its environment holds.
final class RunStartTests: XCTestCase {
    private let cursor = "/Users/me/.local/share/cursor-agent/versions/2026.12.10/node"
    private let claude = "/Users/me/.local/share/claude/versions/3.1.0"
    private let npm = "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/bin/claude.exe"
    private let codex = "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/codex/codex"
    private let node = "/opt/homebrew/bin/node"
    private let code = "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)"
    private let terminal = "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"

    /// The hook's own chain, nearest first: each process is the child of the next. `group`: the pid that leads it.
    private func chain(_ list: [(path: String, group: Int32?, prompt: Bool)], tty: Bool = true) -> [RunProcess] {
        list.enumerated().map { i, p in
            let pid = Int32(100 - i)
            return RunProcess(pid: pid, parent: i + 1 < list.count ? pid - 1 : 1, group: p.group, start: 1000 - Double(i), hasTerminal: tty, path: p.path, isPrompt: p.prompt)
        }
    }
    private func p(_ path: String, _ group: Int32? = nil, prompt: Bool = false) -> (String, Int32?, Bool) { (path, group, prompt) }

    private func origin(_ program: RunStart.Program, _ chain: [RunProcess], env: [String: String] = [:], print: Bool, id: String = "own") -> RunStart.Origin? {
        RunStart.own(program, in: chain).map { RunStart.origin(chain: chain, own: $0, chat: id, environment: env, isPrint: print) }
    }

    // MARK: Yours

    func testClaudeInVSCodeAndInATerminal() {
        XCTAssertEqual(origin(.claude, chain([p("/bin/zsh"), p(claude), p(code)]), print: false)?.starter, .person)
        XCTAssertEqual(origin(.claude, chain([p("/bin/zsh"), p(claude), p("/bin/zsh", prompt: true), p("/usr/bin/login"), p(terminal)]), print: false)?.starter, .person)
    }

    func testAChatInTheCursorAppHasNoProcessOfItsOwn() {
        let helper = "/Applications/Cursor.app/Contents/Frameworks/Cursor Helper (Plugin).app/Contents/MacOS/Cursor Helper (Plugin)"
        XCTAssertNil(RunStart.own(.cursor, in: chain([p("/bin/zsh"), p(helper), p("/Applications/Cursor.app/Contents/MacOS/Cursor")])))
        XCTAssertNil(RunStart.own(.cursor, in: chain([p("/bin/zsh"), p(cursor), p("/Applications/Cursor.app/Contents/MacOS/Cursor")])), "a worker of the app")
        XCTAssertEqual(RunStart.own(.cursor, in: chain([p("/bin/zsh"), p(cursor), p("/bin/zsh", prompt: true), p(helper)])), 1, "typed in its terminal")
    }

    func testCursorTypedInATerminalIsYoursEvenForOneAnswer() {
        let typed = chain([p("/bin/sh"), p(cursor), p("/bin/zsh", prompt: true), p("/usr/bin/login"), p(terminal)])
        XCTAssertEqual(origin(.cursor, typed, print: false)?.starter, .person)
        XCTAssertEqual(origin(.cursor, typed, print: true)?.starter, .person)
        let kept = chain([p("/bin/sh"), p(cursor), p("/bin/zsh", prompt: true), p("/opt/homebrew/bin/tmux")])
        XCTAssertEqual(origin(.cursor, kept, env: ["CLAUDE_CODE_SESSION_ID": "old"], print: true)?.starter, .person, "tmux began in a chat's shell; who types in it is you")
    }

    func testWhatCannotBeKnownIsYours() {
        // An unknown program of somebody's ran it.
        XCTAssertNil(origin(.cursor, chain([p("/bin/sh"), p(cursor, 98), p("/Users/me/bin/agent-studio"), p("/bin/zsh", prompt: true), p(terminal)]), print: true)?.starter)
        // $( … ) and a pipe at the prompt.
        XCTAssertNil(origin(.cursor, chain([p("/bin/sh"), p(cursor, 98), p("/bin/zsh", prompt: true), p(terminal)]), print: true)?.starter)
        XCTAssertNil(origin(.cursor, chain([p("/bin/sh"), p(cursor, 77), p("/bin/zsh", prompt: true), p(terminal)]), print: true)?.starter)
        // A conversation nobody's shell can be named for.
        XCTAssertNil(origin(.cursor, chain([p("/bin/sh"), p(cursor)]), print: false)?.starter)
        XCTAssertNil(RunStart.own(.cursor, in: []))
        var s = SessionState(id: "x", cwd: "/w", now: 0)
        s.entrypoint = "cursor-agent"
        XCTAssertFalse(s.isAutomatic)
        s.startedBy = "a word of a later version"
        XCTAssertFalse(s.isAutomatic)
        s.startedBy = Starter.person.rawValue
        XCTAssertFalse(s.isAutomatic)
    }

    // MARK: Automatic

    func testARunFromAnotherChatsShellNamesThatChat() {
        let run = chain([p("/bin/sh"), p(cursor, 97), p("/bin/bash", 97), p("/bin/zsh", 97), p(claude), p(code)], tty: false)
        let found = origin(.cursor, run, env: ["CLAUDE_CODE_SESSION_ID": "c-1"], print: true)
        XCTAssertEqual(found, RunStart.Origin(starter: .chat, parent: "c-1", caller: 96))
        XCTAssertEqual(origin(.cursor, run, print: true), RunStart.Origin(starter: .chat, parent: nil, caller: 96), "the chat on that process is looked up")
        // The id that Claude Code gives its own hooks is the child's.
        let child = chain([p("/bin/zsh"), p(claude), p("/bin/zsh"), p(claude), p(code)])
        XCTAssertEqual(origin(.claude, child, env: ["CLAUDE_CODE_SESSION_ID": "own"], print: true), RunStart.Origin(starter: .chat, parent: nil, caller: 97))
        XCTAssertEqual(origin(.codex, chain([p("/bin/sh"), p(codex), p("/bin/zsh"), p(cursor), p("/bin/zsh", prompt: true), p(terminal)]), env: ["CURSOR_CONVERSATION_ID": "q"], print: true),
                       RunStart.Origin(starter: .chat, parent: "cursor-q", caller: 97))
    }

    func testARunWhoseStarterIsGoneIsKnownByItsEnvironment() {
        let left = chain([p("/bin/sh"), p(cursor)], tty: false)
        XCTAssertEqual(origin(.cursor, left, env: ["CLAUDE_CODE_SESSION_ID": "c-1"], print: false), RunStart.Origin(starter: .chat, parent: "c-1"))
        XCTAssertEqual(origin(.cursor, left, env: ["CURSOR_CONVERSATION_ID": "q"], print: true, id: "cursor-q")?.starter, .script, "its own id is no other chat's")
    }

    func testAScript() {
        let script = chain([p("/bin/sh"), p(cursor, 98), p("/bin/bash", 98), p("/bin/zsh", prompt: true), p("/usr/bin/login"), p(terminal)])
        XCTAssertEqual(origin(.cursor, script, print: true)?.starter, .script)
        XCTAssertEqual(origin(.cursor, script, print: false)?.starter, .person, "a script that opens a conversation for you")
        XCTAssertEqual(origin(.cursor, chain([p("/bin/sh"), p(cursor, 97), p("/bin/sh", 97), p("/usr/bin/python3.12", 97), p("/bin/zsh", prompt: true), p(terminal)]), print: true)?.starter, .script)
        XCTAssertEqual(origin(.cursor, chain([p("/bin/sh"), p(cursor)], tty: false), print: true)?.starter, .script, "launchd or cron")
    }

    /// Python's start_new_session, Node's detached and "set -m" give a run a group of its own, as a prompt does.
    func testARunThatItsScriptPutInAGroupOfItsOwn() {
        let python = "/usr/bin/python3.12"
        let above = [p(python, 98), p("/bin/zsh", prompt: true), p("/usr/bin/login"), p(terminal)]
        for (program, path) in [(RunStart.Program.cursor, cursor), (.codex, codex)] {
            for tty in [true, false] { XCTAssertEqual(origin(program, chain([p("/bin/sh"), p(path)] + above, tty: tty), print: true)?.starter, .script, path) }
        }
        XCTAssertEqual(origin(.cursor, chain([p("/bin/sh"), p(cursor), p("/bin/bash", 97), p(python, 97), p("/bin/zsh", prompt: true), p(terminal)]), print: true)?.starter, .script)
        XCTAssertEqual(origin(.cursor, chain([p("/bin/sh"), p(cursor)] + above), print: false)?.starter, .person, "a script that opens a conversation for you")
        XCTAssertNil(origin(.cursor, chain([p("/bin/sh"), p(cursor), p("/bin/sh", 97), p("/Users/me/bin/agent-studio", 97), p("/bin/zsh", prompt: true), p(terminal)]), print: true)?.starter, "a program nobody knows is behind the script")
        XCTAssertEqual(origin(.cursor, chain([p("/bin/sh"), p(cursor), p("/Users/me/bin/agent-studio"), p(terminal)]), print: true)?.starter, .person)
        XCTAssertEqual(origin(.codex, chain([p("/bin/sh"), p(codex), p(code)], tty: false), print: true)?.starter, .person, "an editor for you")
    }

    func testARunWhoseScriptIsGone() {
        XCTAssertEqual(origin(.cursor, chain([p("/bin/sh"), p(cursor, 77)], tty: false), print: true)?.starter, .script, "nobody types without a terminal")
        XCTAssertNil(origin(.cursor, chain([p("/bin/sh"), p(cursor, 77)]), print: true)?.starter, "you may have put it in the background")
        XCTAssertNil(origin(.cursor, chain([p("/bin/sh"), p(cursor, 77)], tty: false), print: false)?.starter)
    }

    /// tmux holds the mark of the chat out of whose shell it was first started.
    func testRunsInTmux() {
        let tmux = "/opt/homebrew/bin/tmux", mark = ["CLAUDE_CODE_SESSION_ID": "c-1"], chat = RunStart.Origin(starter: .chat, parent: "c-1")
        for (program, path) in [(RunStart.Program.cursor, cursor), (.codex, codex)] {
            XCTAssertEqual(origin(program, chain([p("/bin/sh"), p(path), p(tmux)]), env: mark, print: true), chat, "tmux new -d 'cursor-agent -p …'")
            XCTAssertEqual(origin(program, chain([p("/bin/sh"), p(path), p("/bin/sh", 98), p(tmux)]), env: mark, print: true), chat)
            XCTAssertEqual(origin(program, chain([p("/bin/sh"), p(path, 98), p("/bin/sh", 98), p(tmux)]), print: true)?.starter, .script)
            XCTAssertEqual(origin(program, chain([p("/bin/sh"), p(path), p(tmux)]), print: true)?.starter, .person, "no mark and no script: it may be you")
            XCTAssertEqual(origin(program, chain([p("/bin/sh"), p(path), p(tmux)]), env: mark, print: false)?.starter, .person, "a conversation there is yours")
            for shell in [p("/bin/zsh", prompt: true), p("/opt/homebrew/bin/nu")] {
                XCTAssertEqual(origin(program, chain([p("/bin/sh"), p(path), shell, p(tmux)]), env: mark, print: true), RunStart.Origin(starter: .person), "typed there, in \(shell.0)")
            }
            XCTAssertEqual(origin(program, chain([p("/bin/sh"), p(path, 98), p("/bin/bash", 98), p("/bin/zsh", prompt: true), p(tmux)]), env: mark, print: true), RunStart.Origin(starter: .script), "your own script, not the old chat's")
        }
    }

    /// The Cursor app marks the commands of its chats. Its terminals hold a chat's mark too, when that chat's shell opened the
    /// window ("cursor ."): what you type there is yours.
    func testRunsOfAChatInTheCursorApp() {
        let helper = "/Applications/Cursor.app/Contents/Frameworks/Cursor Helper (Plugin).app/Contents/MacOS/Cursor Helper (Plugin)", mark = ["CURSOR_CONVERSATION_ID": "q"]
        for (program, path) in [(RunStart.Program.cursor, cursor), (.codex, codex)] {
            for group in [nil, 97] as [Int32?] {
                let run = chain([p("/bin/sh"), p(path, group), p("/bin/zsh", 97), p(helper, 97)], tty: false)
                XCTAssertEqual(origin(program, run, env: mark, print: true), RunStart.Origin(starter: .chat, parent: "cursor-q"))
                XCTAssertNotEqual(origin(program, run, env: ["CLAUDE_CODE_SESSION_ID": "c-1"], print: true)?.starter, .chat, "Cursor was opened from that chat's shell")
            }
            for env in [mark, [:]] {
                for shell in [p("/bin/zsh", prompt: true), p("/opt/homebrew/bin/nu"), p("/usr/bin/python3.13", prompt: true)] {
                    XCTAssertEqual(origin(program, chain([p("/bin/sh"), p(path), shell, p(helper)]), env: env, print: true), RunStart.Origin(starter: .person), "typed in its terminal, in \(shell.0)")
                }
                XCTAssertEqual(origin(program, chain([p("/bin/sh"), p(path, 90), p("/bin/zsh", prompt: true), p(helper)]), env: env, print: true), RunStart.Origin(), "typed behind a pipe: not known, so yours")
                XCTAssertEqual(origin(program, chain([p("/bin/sh"), p(path, 98), p("/bin/bash", 98), p("/bin/zsh", prompt: true), p(helper)]), env: env, print: true), RunStart.Origin(starter: .script), "your own script, not the chat's")
            }
        }
        XCTAssertEqual(origin(.cursor, chain([p("/bin/sh"), p(cursor), p("/bin/zsh", prompt: true), p(code)]), env: mark, print: true)?.starter, .person, "another editor says nothing of Cursor's chats")
    }

    func testCodexFromNpmIsOneWithItsNodeScript() {
        let typed = chain([p("/bin/sh"), p(codex, 98), p(node), p("/bin/zsh", prompt: true), p(terminal)])
        XCTAssertEqual(origin(.codex, typed, print: true)?.starter, .person)
        let script = chain([p("/bin/sh"), p(codex, 97), p(node, 97), p("/bin/bash", 97), p("/bin/zsh", prompt: true), p(terminal)])
        XCTAssertEqual(origin(.codex, script, print: true)?.starter, .script)
        XCTAssertEqual(origin(.codex, chain([p("/bin/sh"), p(codex), p(code)]), print: false)?.starter, .person, "in VS Code")
    }

    func testCodexHelpersNameTheirThread() {
        let helper = Data(#"{"type":"session_meta","payload":{"id":"b","originator":"codex_vscode","thread_source":"subagent","parent_thread_id":"a"}}"#.utf8)
        XCTAssertEqual(CodexThread.origin(helper), RunStart.Origin(starter: .chat, parent: "codex-a"))
        XCTAssertNil(CodexThread.origin(Data(#"{"type":"session_meta","payload":{"id":"b","originator":"codex_vscode","thread_source":"user"}}"#.utf8)))
        XCTAssertNil(CodexThread.origin(Data("no json".utf8)))
        for kind in ["guardian_review", "memory_consolidation", "subagent"] {
            XCTAssertEqual(CodexThread.origin(Data(#"{"type":"session_meta","payload":{"id":"b","thread_source":"\#(kind)"}}"#.utf8))?.starter, .chat, kind)
        }
        XCTAssertEqual(CodexThread.origin(Data(#"{"type":"session_meta","payload":{"id":"b","source":{"subagent":"review"},"thread_source":"agent-factory:person","parent_thread_id":"a"}}"#.utf8)),
                       RunStart.Origin(starter: .chat, parent: "codex-a"), "a helper below a thread of yours is a helper")
        XCTAssertNil(CodexThread.origin(Data(#"{"type":"session_meta","payload":{"id":"b","thread_source":"a word of a later version"}}"#.utf8)))
    }

    /// As the hook and the app ask it: with the agent's own arguments, Claude Code's entrypoint and a Codex thread's first line.
    private func asked(_ program: RunStart.Program, _ chain: [RunProcess], _ arguments: [String] = [], env: [String: String] = [:], entrypoint: String? = nil, originator: String? = nil) -> RunStart.Origin? {
        let thread = originator.map { Data(#"{"type":"session_meta","payload":{"id":"b","originator":"\#($0)","thread_source":"user"}}"#.utf8) }
        return RunStart.own(program, in: chain).map {
            RunStart.origin(of: program, chain: chain, own: $0, chat: "own", environment: env, arguments: [program.rawValue] + arguments, entrypoint: entrypoint, thread: thread)
        }
    }

    func testCodexsServiceSaysNothingOfTheShellThatFirstNeededIt() {
        let left = chain([p("/bin/sh"), p(codex)], tty: false), mark = ["CLAUDE_CODE_SESSION_ID": "c-1"]
        XCTAssertEqual(asked(.codex, left, ["app-server"], env: mark, originator: "codex-tui"), RunStart.Origin(starter: .person))
        XCTAssertEqual(asked(.codex, left, ["app-server"], env: mark), RunStart.Origin(), "no file yet: not known, so yours")
        XCTAssertEqual(asked(.codex, left, ["-c", "a=b", "app-server", "--listen", "x"], env: mark, originator: "a tool nobody knows"), RunStart.Origin())
        // Still below the chat whose shell began it.
        XCTAssertEqual(asked(.codex, chain([p("/bin/sh"), p(codex, 97), p("/bin/zsh", 97), p(claude), p(code)]), ["app-server"], env: mark, originator: "codex-tui")?.starter, .person)
        XCTAssertEqual(asked(.codex, left, ["exec", "x"], env: mark), RunStart.Origin(starter: .chat, parent: "c-1"), "a run of its own is still told by it")
    }

    func testWhoAskedCodexsServiceForTheChat() {
        let editor = chain([p("/bin/sh"), p(codex), p(code)], tty: false)
        for name in ["codex-tui", "codex_vscode", "Codex Desktop", "JetBrains.IntelliJ"] {
            XCTAssertEqual(asked(.codex, editor, ["app-server"], originator: name), RunStart.Origin(starter: .person), name)
        }
        let factory = "/Users/me/Code/agent-factory/target/debug/agent-factory"
        XCTAssertEqual(asked(.codex, chain([p("/bin/sh"), p(codex), p(factory)], tty: false), ["app-server"], originator: "agent-factory"), RunStart.Origin(starter: .script))
        XCTAssertEqual(asked(.codex, chain([p("/bin/sh"), p(codex), p(node), p(factory), p("/bin/zsh"), p(claude), p(code)], tty: false), ["app-server"], env: ["CLAUDE_CODE_SESSION_ID": "c-1"], originator: "agent-factory"),
                       RunStart.Origin(starter: .chat, parent: "c-1", caller: 95), "a program that a chat's shell runs, with a service for itself")
    }

    // MARK: Agent Factory

    private let installed = "/Applications/Agent Factory.app/Contents/MacOS/factoryd"
    private let built = "/Users/me/Code/agent-factory/target/debug/factoryd"

    /// The agents as Agent Factory runs them: each straight below its service, which has nothing above it.
    private func run(_ program: RunStart.Program, by service: String, word: String? = nil, env: [String: String] = [:], thread: String? = "null") -> RunStart.Origin? {
        let env = env.merging(word.map { ["AI_NOTCH_STARTED_BY": $0] } ?? [:]) { $1 }
        switch program {
        case .claude: return asked(.claude, chain([p("/bin/zsh"), p(claude), p(service)], tty: false), ["-p", "--input-format", "stream-json"], env: env, entrypoint: "sdk-cli")
        case .cursor: return asked(.cursor, chain([p("/bin/sh"), p(cursor), p(service)], tty: false), ["acp"], env: env)
        default:
            let line = thread.map { Data(#"{"type":"session_meta","payload":{"id":"b","originator":"agent-factory","source":"vscode","thread_source":\#($0)}}"#.utf8) }
            return RunStart.origin(of: .codex, chain: chain([p("/bin/sh"), p(codex), p(node), p(service)], tty: false), own: 1, chat: "own", environment: env, arguments: ["codex", "app-server"], thread: line)
        }
    }

    func testAgentFactorysOwnWordStandsOverItsPlace() {
        // Its service is the process with the number 98.
        for program in [RunStart.Program.claude, .cursor] {
            for place in [installed, built] {
                XCTAssertEqual(run(program, by: place, word: "98:person"), RunStart.Origin(starter: .person), program.rawValue)
                XCTAssertEqual(run(program, by: place, word: "98:script"), RunStart.Origin(starter: .script), program.rawValue)
                XCTAssertEqual(run(program, by: place, word: "98:chat:cursor-q"), RunStart.Origin(starter: .chat, parent: "cursor-q"), program.rawValue)
            }
        }
        for place in [installed, built] {
            XCTAssertEqual(run(.codex, by: place, thread: #""agent-factory:person""#), RunStart.Origin(starter: .person))
            XCTAssertEqual(run(.codex, by: place, thread: #""agent-factory:script""#), RunStart.Origin(starter: .script))
            XCTAssertEqual(run(.codex, by: place, thread: #""agent-factory:chat:c-1""#), RunStart.Origin(starter: .chat, parent: "c-1"))
        }
        XCTAssertEqual(run(.codex, by: installed, word: "97:script"), RunStart.Origin(starter: .person), "what one service holds says nothing of each of its threads")
    }

    /// A thread's first line never changes, also when another program goes on with it.
    func testACodexThreadYouGoOnWithInAnotherAppIsYours() {
        func resumed(_ above: [(String, Int32?, Bool)], _ word: String, more: String = "", thread: Bool = true) -> RunStart.Origin {
            let line = Data(#"{"type":"session_meta","payload":{"id":"b","originator":"agent-factory","source":"vscode","thread_source":"\#(word)"\#(more)}}"#.utf8)
            return RunStart.origin(of: .codex, chain: chain([p("/bin/sh"), p(codex)] + above, tty: false), own: 1, chat: "own", environment: [:], arguments: ["codex", "app-server"], thread: thread ? line : nil)
        }
        let script = "agent-factory:script", app = "/Applications/Codex.app/Contents/MacOS/Codex"
        for word in [script, "agent-factory:chat:c-1", "agent-factory:person", "user"] {
            for above in [[p(code)], [p(app)], [p(node), p(code)]] { XCTAssertEqual(resumed(above, word), RunStart.Origin(starter: .person), word) }
        }
        XCTAssertEqual(resumed([p(installed)], script), RunStart.Origin(starter: .script), "Agent Factory goes on with it itself")
        XCTAssertEqual(resumed([p(node), p(installed)], script), RunStart.Origin(starter: .script))
        XCTAssertEqual(resumed([p(installed)], "agent-factory:person", more: #","forked_from_id":"a""#), RunStart.Origin(starter: .person), "a thread started anew out of it, as yours")
        XCTAssertEqual(resumed([], script), RunStart.Origin(starter: .script), "a service with nobody above it")
        XCTAssertEqual(resumed([p(code)], "subagent"), RunStart.Origin(starter: .chat), "a helper stays one in every app")
        XCTAssertEqual(resumed([p(app), p("/bin/zsh"), p(claude), p(code)], "user").starter, .chat, "an app that a chat's shell runs")
        XCTAssertEqual(resumed([p(code)], script, thread: false), RunStart.Origin(), "a thread without a file, as the editor's own helpers have: not known")
    }

    func testAWordNobodyKnowsSaysNothing() {
        for word in ["98:moon", "98:", "98", "person", ":person", "98:Person", "98:person ", "98:script:c-1", "98:chat", "98:chat:", "98:chat:own", "98:chat:a b", "x:script", "", "1:script"] {
            XCTAssertEqual(run(.claude, by: installed, word: word), RunStart.Origin(starter: .person), word)
            XCTAssertEqual(run(.cursor, by: built, word: word), RunStart.Origin(starter: .script), word)
            XCTAssertNil(asked(.cursor, chain([p("/bin/sh"), p(cursor), p("/Users/me/bin/agent-studio")], tty: false), ["acp"], env: ["AI_NOTCH_STARTED_BY": word])?.starter, word)
        }
        for word in ["agent-factory:moon", "agent-factory:", "agent-factory", "person", "script", "agent-factory:chat:own", "other-app:script"] {
            XCTAssertEqual(run(.codex, by: installed, thread: "\"\(word)\""), RunStart.Origin(starter: .person), word)
        }
    }

    func testTheWordIsForTheAgentAloneAndNotForWhatItRuns() {
        let word = ["AI_NOTCH_STARTED_BY": "96:person", "CLAUDE_CODE_SESSION_ID": "c-1"]
        XCTAssertEqual(asked(.cursor, chain([p("/bin/sh"), p(cursor, 98), p("/bin/zsh", 98), p(claude), p(installed)], tty: false), ["-p", "x"], env: word),
                       RunStart.Origin(starter: .chat, parent: "c-1", caller: 97), "a run out of the chat's shell")
        XCTAssertEqual(asked(.cursor, chain([p("/bin/sh"), p(cursor)], tty: false), ["-p", "x"], env: word), RunStart.Origin(starter: .chat, parent: "c-1"), "one it left behind")
        XCTAssertEqual(asked(.claude, chain([p("/bin/sh"), p(claude), p("/bin/zsh"), p(installed)], tty: false), ["-p", "x"], env: ["AI_NOTCH_STARTED_BY": "97:script"], entrypoint: "sdk-cli")?.starter, .script, "with a wrapper between")
        XCTAssertEqual(asked(.cursor, chain([p("/bin/sh"), p(cursor), p("/bin/zsh"), p(npm), p(installed)], tty: false), ["-p", "x"], env: word),
                       RunStart.Origin(starter: .chat, parent: "c-1", caller: 97), "the same out of Claude Code from npm")
    }

    func testAWordOfAProgramThatIsGoneSaysNothing() {
        // The number is now the shell's that the user types in.
        let typed = { self.chain([self.p("/bin/sh"), self.p(self.claude, 99), self.p("/bin/zsh", prompt: $0), self.p("/usr/bin/login"), self.p(self.terminal)]) }
        for word in ["98:script", "98:chat:c-1"] {
            XCTAssertEqual(asked(.claude, typed(true), env: ["AI_NOTCH_STARTED_BY": word], entrypoint: "cli"), RunStart.Origin(starter: .person), word)
            XCTAssertNotEqual(asked(.claude, typed(false), env: ["AI_NOTCH_STARTED_BY": word], entrypoint: "cli")?.starter, .person, "a script that says it")
        }
    }

    func testWithoutAWordThePlaceOfItsServiceTells() {
        for program in [RunStart.Program.claude, .codex, .cursor] {
            for place in [installed, "/Users/me/Code/agent-factory/target/release/bundle/Agent Factory.app/Contents/MacOS/factoryd", "/Users/me/.cargo/bin/factoryd", "/opt/homebrew/Cellar/agent-factory/1.0/bin/factoryd", "/usr/local/bin/factoryd"] {
                XCTAssertEqual(run(program, by: place), RunStart.Origin(starter: .person), "\(program) \(place)")
            }
            for place in [built, "/Users/me/Code/agent-factory/target/aarch64-apple-darwin/release/factoryd", "/Users/me/builds/release/factoryd", "/private/tmp/try/factoryd", "/private/var/folders/x/T/factoryd"] {
                XCTAssertEqual(run(program, by: place)?.starter, .script, "\(program) \(place)")
            }
        }
        XCTAssertEqual(run(.codex, by: installed, thread: nil), RunStart.Origin(), "its thread is not written down yet: it may bring a word")
        XCTAssertEqual(run(.codex, by: built, thread: nil), RunStart.Origin())
        // Whatever shell first needed it: one that is in use serves you long after.
        XCTAssertEqual(run(.cursor, by: installed, env: ["CODEX_THREAD_ID": "t"])?.starter, .person)
        XCTAssertEqual(run(.cursor, by: built, env: ["CODEX_THREAD_ID": "t"]), RunStart.Origin(starter: .chat, parent: "codex-t"), "a chat tries out what it built")
        XCTAssertEqual(asked(.claude, chain([p("/bin/zsh"), p(claude), p(built), p("/bin/zsh"), p(codex), p(code)], tty: false), ["-p"], env: ["CODEX_THREAD_ID": "t"], entrypoint: "sdk-cli"),
                       RunStart.Origin(starter: .chat, parent: "codex-t", caller: 96))
    }

    func testAnotherAppsRunIsNoChatOfYours() {
        XCTAssertNil(run(.claude, by: "/Users/me/Applications/AINotch.app/Contents/MacOS/AINotch")?.starter, "the notch's own review: Claude Code's word stands")
        XCTAssertNil(run(.claude, by: "/Users/me/Code/agent-factory/target/debug/factory")?.starter)
    }

    func testAHelperOfCodexIsNoAgent() {
        let host = (codex as NSString).deletingLastPathComponent + "/codex-code-mode-host"
        XCTAssertNil(RunStart.program(host))
        for name in ["codex", "codex-aarch64-apple-darwin", "codex-x86_64-apple-darwin", "codex-exec", "codex-tui"] { XCTAssertEqual(RunStart.program("/x/" + name), .codex, name) }
        let chat = chain([p("/bin/sh"), p(host), p(codex), p(code)], tty: false)
        XCTAssertEqual(RunStart.own(.codex, in: chat), 2, "the Codex above it")
        XCTAssertEqual(asked(.codex, chat, ["app-server"], originator: "codex_vscode"), RunStart.Origin(starter: .person))
    }

    func testClaudeBelowClaudesOwnService() {
        let service = chain([p("/bin/zsh"), p(claude), p(claude)], tty: false), mark = ["CLAUDE_CODE_SESSION_ID": "c-1"]
        XCTAssertNil(asked(.claude, service, env: mark, entrypoint: "cli")?.starter, "a chat to type in")
        XCTAssertEqual(asked(.claude, service, ["-p", "x"], env: mark, entrypoint: "cli")?.starter, .chat)
        XCTAssertEqual(asked(.claude, service, ["--output-format", "stream-json"], env: mark, entrypoint: "sdk-ts")?.starter, .chat)
        XCTAssertEqual(asked(.claude, service, ["--input-format", "stream-json"], env: mark, entrypoint: "claude-vscode")?.starter, .chat, "an SDK's run with the entrypoint of the chat it is from")
    }

    func testClaudeThatIsYours() {
        let inTerminal = chain([p("/bin/zsh"), p(claude), p("/bin/zsh", prompt: true), p("/usr/bin/login"), p(terminal)])
        XCTAssertEqual(asked(.claude, inTerminal, ["--resume", "x"], entrypoint: "cli")?.starter, .person)
        XCTAssertEqual(asked(.claude, chain([p("/bin/zsh"), p(claude), p(code)], tty: false), ["--input-format", "stream-json"], entrypoint: "claude-vscode")?.starter, .person)
        XCTAssertEqual(asked(.claude, chain([p("/bin/zsh"), p(claude), p("/bin/sh"), p(code)], tty: false), ["--input-format", "stream-json"], entrypoint: "claude-vscode")?.starter, .person, "with a wrapper between")
        XCTAssertNil(asked(.claude, inTerminal, ["-p", "x"], entrypoint: "sdk-cli")?.starter, "its entrypoint says it: no word of a person over that")
        // A script's in tmux, with the entrypoint of the chat whose shell tmux was started from: its transcript may tell.
        let fed = chain([p("/bin/zsh"), p(claude), p("/usr/bin/python3.12"), p("/opt/homebrew/bin/tmux")])
        XCTAssertEqual(asked(.claude, fed, ["--input-format", "stream-json"], entrypoint: "claude-vscode"), RunStart.Origin())
        XCTAssertEqual(asked(.claude, chain([p("/bin/zsh"), p(claude), p("/bin/sh", 98), p("/opt/homebrew/bin/tmux")]), ["-p", "x"], entrypoint: "claude-vscode")?.starter, .script)
    }

    // MARK: A chat that goes on in another process

    func testWhoseAChatIsInItsNextProcess() {
        func settled(_ start: Starter?, _ isConversation: Bool?, was: Bool?) -> Starter? { RunStart.settled(start, isConversation: isConversation, wasAutomatic: was) }
        for start in [Starter.chat, .script] {
            XCTAssertEqual(settled(start, false, was: nil), start)
            XCTAssertEqual(settled(start, false, was: true), start)
            XCTAssertEqual(settled(start, false, was: false), .person, "a script goes on with a chat of yours")
        }
        for was in [nil, true, false] as [Bool?] { XCTAssertEqual(settled(.person, true, was: was), .person) }
        XCTAssertEqual(settled(nil, true, was: true), .person, "you go on with a run in Claude Code's background")
        XCTAssertNil(settled(nil, false, was: true), "a run goes on as a run: what it was stays")
        XCTAssertEqual(settled(nil, false, was: false), .person)
        XCTAssertNil(settled(nil, true, was: false))
        XCTAssertNil(settled(nil, true, was: nil), "new, and nobody can be named")
        for was in [nil, true, false] as [Bool?] { XCTAssertNil(settled(nil, nil, was: was), "a thread that is not written down may still bring a word") }
    }

    func testAChatToTypeIn() {
        func ask(_ program: RunStart.Program, _ arguments: [String], entrypoint: String? = nil, thread: Bool = false) -> Bool? {
            RunStart.isConversation(program, arguments: [program.rawValue] + arguments, entrypoint: entrypoint, thread: thread ? Data("{}".utf8) : nil)
        }
        XCTAssertEqual(ask(.claude, ["--resume", "x"], entrypoint: "cli"), true)
        XCTAssertEqual(ask(.claude, ["-p", "x"], entrypoint: "cli"), false)
        XCTAssertEqual(ask(.claude, ["--resume", "x"], entrypoint: "sdk-ts"), false)
        XCTAssertEqual(ask(.claude, ["--input-format", "stream-json"], entrypoint: "claude-vscode"), false)
        XCTAssertEqual(ask(.cursor, ["--resume", "x"]), true)
        XCTAssertEqual(ask(.cursor, ["-p", "x"]), false)
        XCTAssertEqual(ask(.codex, ["resume"]), true)
        XCTAssertEqual(ask(.codex, ["exec", "x"]), false)
        XCTAssertEqual(ask(.codex, ["app-server"], thread: true), true)
        XCTAssertNil(ask(.codex, ["app-server"]))
        XCTAssertNil(RunStart.isConversation(.claude, arguments: [], entrypoint: "cli", thread: nil), "its arguments cannot be read")
    }

    func testClaudesOwnWordForIt() {
        for (entrypoint, isAutomatic) in [("cli", false), ("claude-vscode", false), ("sdk-cli", true), ("sdk-ts", true), ("sdk-py", true)] {
            var s = SessionState(id: "x", cwd: "/w", now: 0)
            s.entrypoint = entrypoint
            XCTAssertEqual(s.isAutomatic, isAutomatic, entrypoint)
            s.startedBy = Starter.person.rawValue
            XCTAssertFalse(s.isAutomatic, "you went on with it: \(entrypoint)")
        }
    }

    // MARK: What is read

    func testPrograms() {
        XCTAssertEqual(RunStart.program(cursor), .cursor)
        XCTAssertEqual(RunStart.program(claude), .claude)
        XCTAssertEqual(RunStart.program(npm), .claude)
        XCTAssertEqual(RunStart.program("/opt/homebrew/lib/node_modules/@openai/codex/node_modules/@openai/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin/codex"), .codex)
        XCTAssertEqual(RunStart.program("/Users/me/Library/Application Support/Claude/claude-code/3.1/claude.app/Contents/MacOS/claude"), .claude)
        XCTAssertNil(RunStart.program("/Applications/Claude.app/Contents/MacOS/Claude"), "the app is no agent's command line")
        XCTAssertEqual(RunStart.program(codex), .codex)
        XCTAssertNil(RunStart.program("/Applications/Codex.app/Contents/MacOS/Codex"))
        XCTAssertNil(RunStart.program(node))
    }

    func testOneAnswerOrAConversation() {
        XCTAssertTrue(RunStart.isPrint(.cursor, arguments: ["cursor-agent", "-p", "--force", "say hi"]))
        XCTAssertFalse(RunStart.isPrint(.cursor, arguments: ["cursor-agent", "say hi"]))
        XCTAssertTrue(RunStart.isPrint(.codex, arguments: ["codex", "exec", "x"]))
        XCTAssertFalse(RunStart.isPrint(.codex, arguments: ["codex", "app-server"]))
        for words in [["-pf", "x"], ["-fp", "x"], ["--print"]] { XCTAssertTrue(RunStart.isPrint(.cursor, arguments: ["cursor-agent"] + words), "\(words)") }
        for words in [["-f"], ["--plan"], ["--approve-mcps"], ["-"], ["say", "p"], ["--model", "gpt"]] { XCTAssertFalse(RunStart.isPrint(.cursor, arguments: ["cursor-agent"] + words), "\(words)") }
        for words in [["e", "x"], ["-m", "gpt-6", "e", "x"], ["review"]] { XCTAssertTrue(RunStart.isPrint(.codex, arguments: ["codex"] + words), "\(words)") }
        for words in [[], ["resume", "x"], ["-p", "e"], ["Explain it"]] { XCTAssertFalse(RunStart.isPrint(.codex, arguments: ["codex"] + words), "\(words)") }
        XCTAssertTrue(RunStart.isPrint(.codex, arguments: ["/x/codex-exec", "say hi"]))
    }

    func testAShellSomeoneTypesInto() {
        XCTAssertTrue(RunProcess.isPrompt(["-zsh"]))
        XCTAssertTrue(RunProcess.isPrompt(["/bin/zsh", "-il"]))
        XCTAssertTrue(RunProcess.isPrompt(["bash", "--rcfile", "/x/y", "-o", "vi"]))
        XCTAssertFalse(RunProcess.isPrompt(["bash", "run.sh"]))
        XCTAssertFalse(RunProcess.isPrompt(["/bin/zsh", "-lc", "cursor-agent -p hi"]))
    }

    /// An option's value is no script's name. VS Code and Cursor start fish with "--init-command 'source …'".
    func testAShellWhoseOptionsHaveValues() {
        let load = #"source "/Applications/Cursor.app/Contents/Resources/app/out/vs/workbench/contrib/terminal/common/scripts/shellIntegration.fish""#
        let typed: [String: [[String]]] = [
            "/opt/homebrew/bin/fish": [[], ["-l"], ["--init-command", load], ["-l", "--init-command", load], ["--init-command=" + load], ["-C", load], ["-C" + load], ["-iC", load],
                                       ["-d", "config"], ["-o", "/tmp/log"], ["-f", "no-query-term"], ["-p", "/tmp/cost"], ["-D", "4"], ["--debug", "config", "--debug-output", "/tmp/log"],
                                       ["--features", "x", "--profile", "/tmp/a", "--profile-startup", "/tmp/b", "--debug-stack-frames", "4"], ["--no-config", "-i"]],
            "/opt/homebrew/bin/bash": [["-O", "extglob"], ["+O", "extglob"], ["-iO", "extglob"], ["-oO", "vi", "extglob"], ["-l", "-o", "vi", "+o", "history"], ["--init-file", "/x/y", "-i"],
                                       ["-rcfile", "/x/y"], ["-norc", "-noprofile"], ["--noediting"], ["-login"], ["--"], ["-i", "--"]],
            "/bin/zsh": [["-o", "vi"], ["-ovi"], ["-oautocd", "-i"], ["-il", "+o", "nomatch"], ["--emulate", "sh"], ["-f", "-d"], ["--no-rcs"]],
            "/bin/sh": [["-i"], ["-o", "vi"], ["-s"], ["-l"]],
            "/usr/local/bin/xonsh": [["-i"], ["--rc", "/a", "/b", "-i"], ["-st", "ptk"], ["--shell-type", "readline"], ["-D", "A=1"], ["-DA=1"], ["--no-rc"]],
            "/usr/bin/python3.13": [["/usr/local/bin/xonsh"], ["/usr/local/bin/xonsh", "-i"], ["-m", "xonsh", "--rc", "/a"], ["-I", "/usr/local/bin/xonsh", "-D", "A=1"]],
        ]
        let scripted: [String: [[String]]] = [
            "/opt/homebrew/bin/fish": [["run.fish"], ["-c", "x"], ["--command", "x"], ["--command=x"], ["-ic", "x"], ["-cx"], ["-C", load, "run.fish"], ["--init-command", load, "-c", "x"], ["--init-command=" + load, "run.fish"]],
            "/opt/homebrew/bin/bash": [["-O", "extglob", "run.sh"], ["-O", "extglob", "-c", "x"], ["-eo", "pipefail", "run.sh"], ["-euxo", "pipefail", "-c", "x"], ["-oc", "vi", "x"], ["--norc", "run.sh"], ["--", "run.sh"], ["-rcfile", "/x/y", "run.sh"]],
            "/bin/zsh": [["-o", "vi", "run.sh"], ["-ovi", "run.sh"], ["-fc", "x"], ["--emulate", "sh", "run.sh"], ["-", "run.sh"]],
            "/bin/sh": [["/x/deploy"], ["-ec", "x"], ["-o", "pipefail", "/x/deploy"]],
            "/usr/local/bin/xonsh": [["run.xsh"], ["-c", "x"], ["--rc", "/a", "--no-rc", "run.xsh"], ["-D", "A=1", "run.xsh"]],
            "/usr/bin/python3.13": [[], ["-i"], ["run.py"], ["-m", "http.server"], ["-c", "x"], ["/usr/local/bin/xonsh", "run.xsh"], ["-m", "xonsh", "-c", "x"]],
        ]
        for (shell, all) in typed { for words in all { XCTAssertTrue(RunProcess.isPrompt([shell] + words), "typed into: \(shell) \(words)") } }
        for (shell, all) in scripted { for words in all { XCTAssertFalse(RunProcess.isPrompt([shell] + words), "a script: \(shell) \(words)") } }
    }

    func testTheChatOnAProcess() {
        func chat(_ id: String, _ pid: Int32, _ entrypoint: String?, at: Double) -> SessionState {
            var s = SessionState(id: id, cwd: "/w", now: at)
            s.pid = pid; s.entrypoint = entrypoint
            return s
        }
        let all = [chat("twin", 7, nil, at: 9), chat("a", 7, "cli", at: 1), chat("b", 8, "cli", at: 2)]
        XCTAssertEqual(RunStart.chat(running: 7, in: all, own: "x"), "a", "a file with its caller's process is not the caller")
        XCTAssertNil(RunStart.chat(running: 7, in: all, own: "a"))
        XCTAssertNil(RunStart.chat(running: 9, in: all, own: "x"))
    }

    // MARK: Gone

    func testAProcessThatIsGone() {
        XCTAssertTrue(RunLife.isGone(found: nil, began: 100, lastReport: 200))
        XCTAssertFalse(RunLife.isGone(found: 100.0004, began: 100, lastReport: 200))
        XCTAssertTrue(RunLife.isGone(found: 150, began: 100, lastReport: 200), "its number went to another one, before its last word")
        XCTAssertFalse(RunLife.isGone(found: 150, began: nil, lastReport: 200), "an older file holds no start")
        XCTAssertTrue(RunLife.isGone(found: 300, began: nil, lastReport: 200))
    }

    func testAnOldRunWithoutAProcess() {
        XCTAssertTrue(RunLife.isOver(lastReport: 100, running: []))
        XCTAssertTrue(RunLife.isOver(lastReport: 100, running: [140, 500]), "those began later: other runs")
        XCTAssertFalse(RunLife.isOver(lastReport: 100, running: [60, 500]), "one of them may be it")
    }

    // MARK: Names

    func testCursorsNameForAFolder() {
        let disk: [String: [String]] = [
            "/": ["Users", "private", "tmp"], "/Users": ["me"], "/Users/me": ["Code", "Code-old"], "/Users/me/Code": ["claude", "claude-notch-chats"],
            "/private": ["tmp"], "/private/tmp": ["claude-501"], "/private/tmp/claude-501": ["s"], "/private/tmp/claude-501/s": [],
        ]
        let list = { disk[$0] ?? [] }
        let notes = "/Users/me/.cursor/projects/"
        XCTAssertEqual(CursorFolder.real(notes + "Users-me-Code-claude-notch-chats", list: list), "/Users/me/Code/claude-notch-chats")
        XCTAssertEqual(CursorFolder.real(notes + "private-tmp-claude-501-s-5730-rec", list: list), "/private/tmp/claude-501/s/5730-rec", "a folder that is gone keeps its last words")
        XCTAssertNil(CursorFolder.real("/Users/me/Code/app", list: list))
        XCTAssertNil(CursorFolder.folder(named: "my-own-project", list: list), "a real folder with dashes")
        XCTAssertTrue(CursorFolder.isSame("/private/tmp/claude-501/s/a_b", "private-tmp-claude-501-s-a-b"))
    }

    // MARK: The real process table

    func testThisProcess() throws {
        let me = try XCTUnwrap(ProcessTree.process(getpid()))
        XCTAssertEqual(me.parent, getppid())
        XCTAssertTrue(me.path.hasPrefix("/"))
        XCTAssertLessThan(abs(me.start - Date().timeIntervalSince1970), 3600)
        XCTAssertNotNil(ProcessTree.arguments(getpid())?.first)
        XCTAssertNotNil(ProcessTree.folder(getpid()))
        XCTAssertEqual(RunStart.chain(from: getpid(), read: ProcessTree.process).first?.pid, getpid())
        XCTAssertNil(ProcessTree.process(Int32.max))
    }
}

/// What the day's log keeps of it.
final class AutomaticDayTests: XCTestCase {
    private func temporary() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("day-\(UUID().uuidString)", isDirectory: true) }

    func testTheLogNamesTheStarterInEachDaysFile() throws {
        let root = temporary(), now = DayLog.startOfDay(Date().timeIntervalSince1970) + 40_000
        defer { try? FileManager.default.removeItem(at: root) }
        let before = SessionState(id: "cursor-x", cwd: "/w/app", now: now)
        var after = before
        after.entrypoint = "cursor-agent"; after.startedBy = "chat"; after.parentId = "c-1"
        DayRecorder.record(event: "sessionStart", input: [:], before: before, after: after, now: now, root: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path), "opening a chat is no history")
        DayRecorder.record(event: "beforeSubmitPrompt", input: ["prompt": "Check the list"], before: after, after: after, now: now + 1, root: root)
        let events = DayLog.parse(try Data(contentsOf: DayLog.file("cursor-x", day: DayLog.day(of: now), root: root)))
        XCTAssertEqual(events.map(\.k), [.header, .started, .request])
        let lane = DayFold(events).lane(id: "cursor-x", title: nil, repository: nil, isLive: false, now: now + 9)
        XCTAssertTrue(lane.isAutomatic)
        XCTAssertEqual(lane.parent, "c-1")
        XCTAssertEqual(lane.requests.first?.outcome, .stopped, "killed without a word: stopped, not a success")
    }

    func testAChatOfYoursThatAScriptGoesOnWithStaysYours() {
        let root = temporary(), now = DayLog.startOfDay(Date().timeIntervalSince1970) + 40_000
        defer { try? FileManager.default.removeItem(at: root) }
        func was(_ chat: String, before start: Double) -> Bool? { DayLog.wasAutomatic(chat, before: start, now: now + 60, root: root) }
        XCTAssertNil(was("a", before: now + 9))
        DayLog.append([DayEvent(.request, now, id: "r", text: "Hello")], chat: "a", source: "cli", root: root)
        XCTAssertEqual(was("a", before: now + 9), false)
        DayLog.append([DayEvent(.request, now, id: "r", text: "Hello")], chat: "b", source: "sdk-cli", root: root)
        XCTAssertEqual(was("b", before: now + 9), true)
        DayLog.append([DayEvent(.request, now, id: "r", text: "Hello")], chat: "c", source: "cursor-agent", lead: DayEvent(.started, now, tool: "script"), root: root)
        XCTAssertEqual(was("c", before: now + 9), true)
        // Yours yesterday, a script's turn today.
        DayLog.append([DayEvent(.request, now - 86_400, id: "q", text: "Hello")], chat: "b", source: "cli", root: root)
        XCTAssertEqual(was("b", before: now + 9), false)
    }

    /// Codex may write down who asked for a thread after its first prompt: that prompt, in the same process, makes it no chat
    /// of yours.
    func testWhatAChatDidInItsOwnProcessSaysNothingOfWhoseItWas() {
        let root = temporary(), now = DayLog.startOfDay(Date().timeIntervalSince1970) + 40_000
        defer { try? FileManager.default.removeItem(at: root) }
        DayLog.append([DayEvent(.request, now, id: "r", text: "Hello")], chat: "codex-a", source: "codex-agent", root: root)
        XCTAssertNil(DayLog.wasAutomatic("codex-a", before: now - 2, now: now + 60, root: root))
        XCTAssertEqual(DayLog.wasAutomatic("codex-a", before: now + 2, now: now + 60, root: root), false)
    }

    /// Codex's service runs on after a chat of it was closed: you went on with that chat elsewhere, then the service reports it.
    func testAChatYouTookOverStaysYoursWhateverTheServicesAge() {
        let root = temporary(), now = DayLog.startOfDay(Date().timeIntervalSince1970) + 40_000
        defer { try? FileManager.default.removeItem(at: root) }
        func was(_ start: Double, days: Double = 0) -> Bool? { DayLog.wasAutomatic("codex-a", before: start, now: now + 60 + days * 86_400, root: root) }
        func log(_ t: Double, _ starter: String, _ prompt: String) {
            DayLog.append([DayEvent(.started, t, tool: starter), DayEvent(.request, t, id: prompt, text: prompt)], chat: "codex-a", source: "codex-agent", root: root)
        }
        log(now, "script", "one")
        XCTAssertNil(was(now - 100), "what the service did itself says nothing")
        XCTAssertEqual(was(now + 5), true)
        log(now + 10, "person", "two")
        for start in [now - 100, now + 5, now + 50] { XCTAssertEqual(was(start), false) }
        XCTAssertEqual(was(now - 100, days: 1), false, "also by yesterday's file")
        log(now + 20, "script", "three")
        XCTAssertEqual(was(now - 100), false, "once yours, always yours")
    }

    func testALaterWordCountsAndAnUnknownOneDoesNot() {
        let log = [DayEvent(.header, 1, id: "a", tool: "claude-vscode"), DayEvent(.started, 2, tool: "person"), DayEvent(.request, 2, text: "x")]
        XCTAssertEqual(DayFold(log).starter, .person)
        XCTAssertFalse(DayFold(log).isAutomatic)
        XCTAssertEqual(DayFold(log + [DayEvent(.started, 3, tool: "moon")]).starter, .person)
        let run = [DayEvent(.started, 1, id: "c-1", tool: "chat"), DayEvent(.started, 2, tool: "chat")]
        XCTAssertEqual(DayFold(run).parent, "c-1")
        XCTAssertNil(DayFold(run + [DayEvent(.started, 3, tool: "script")]).parent, "a script went on with it")
        XCTAssertEqual(DayFold(run + [DayEvent(.started, 3, tool: "script"), DayEvent(.started, 4, id: "c-2", tool: "chat")]).parent, "c-2")
    }

    /// A transcript as Claude Code writes it, `names` being who each prompt says it is from.
    private func transcript(_ names: [String?], entrypoint: String = "claude-vscode") throws -> DayTranscript {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        let lines = names.enumerated().map { i, name in
            #"{"type":"user","timestamp":"2027-01-01T06:0\#(i):00.000Z","sessionId":"s","entrypoint":"\#(entrypoint)","promptSource":"sdk","# + (name.map { #""origin":{"kind":"\#($0)"},"# } ?? "") + #""message":{"role":"user","content":"Hi"}}"#
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: file)
        let out = DayTranscript(path: file.path, since: 0)
        XCTAssertTrue(out.refresh())
        return out
    }

    func testAPromptThatNamesNobody() throws {
        XCTAssertTrue(try transcript([nil]).isHeadless, "claude -p from a chat's shell, which hands its entrypoint down")
        XCTAssertFalse(try transcript([nil, nil, nil]).isHeadless, "VS Code has left a person's name out")
        XCTAssertFalse(try transcript([nil, "human"]).isHeadless)
        XCTAssertFalse(try transcript(["human"]).isHeadless)
        XCTAssertTrue(try transcript([nil, nil], entrypoint: "sdk-cli").isHeadless)
    }

    func testThatYouStartedItStandsOverTheSource() {
        let run = [DayEvent(.header, 1, id: "a", tool: "sdk-cli"), DayEvent(.request, 2, text: "x")]
        XCTAssertFalse(DayFold(run + [DayEvent(.started, 3, tool: "person")]).isAutomatic)
        XCTAssertTrue(DayFold(run + [DayEvent(.started, 3, tool: "person"), DayEvent(.started, 4, tool: "script")]).isAutomatic, "the last word")
    }

    func testARunYouOpenAgainIsYoursInItsLogAtOnce() throws {
        let root = temporary(), now = DayLog.startOfDay(Date().timeIntervalSince1970) + 40_000
        defer { try? FileManager.default.removeItem(at: root) }
        var run = SessionState(id: "a", cwd: "/w/app", now: now)
        run.entrypoint = "sdk-cli"; run.startedBy = "script"
        DayRecorder.record(event: "UserPromptSubmit", input: ["prompt": "Check the list"], before: run, after: run, now: now, root: root)
        var mine = run
        mine.entrypoint = "cli"; mine.startedBy = "person"
        DayRecorder.record(event: "SessionStart", input: ["source": "resume"], before: run, after: mine, now: now + 5, root: root)
        let events = DayLog.parse(try Data(contentsOf: DayLog.file("a", day: DayLog.day(of: now), root: root)))
        XCTAssertEqual(DayFold(events).starter, .person)
        XCTAssertFalse(DayFold(events).isAutomatic)
        XCTAssertEqual(DayLog.wasAutomatic("a", before: now + 6, now: now + 6, root: root), false)
    }

    func testAnOldLogSaysItByItsSource() {
        XCTAssertTrue(DayFold([DayEvent(.header, 1, id: "a", tool: "sdk-cli"), DayEvent(.request, 2, text: "x")]).isAutomatic)
        XCTAssertFalse(DayFold([DayEvent(.header, 1, id: "a", tool: "cursor-agent"), DayEvent(.request, 2, text: "x")]).isAutomatic)
    }
}
