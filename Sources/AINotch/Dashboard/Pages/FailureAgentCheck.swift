import AppKit
import ReviewCore
import SwiftUI

/// "Send to agent", part of `--pull-request-page-check`: what would run, in which folder, with which text. A stub
/// stands in for Claude Code and for the terminal, on a repository made in a temporary folder: no agent, no window, no
/// network.
@MainActor
enum FailureAgentCheck {
    typealias Say = PullRequestDetailCheck.Say

    static func run(_ expect: @escaping Say) {
        words(expect)
        secrets(expect)
        keys(expect)
        voice(expect)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ai-notch-send-check-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var isDone = false
        // The real path: /var is a link, and the stub's `pwd` names what is behind it.
        let place = realpath(root.path, nil).map { p in defer { free(p) }; return String(cString: p) } ?? root.path
        Task { await starts(Stub(place), expect); isDone = true }
        let end = Date().addingTimeInterval(90)
        while !isDone, Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
        expect(isDone, "the starts end in time")
    }

    // MARK: What the page and the sheet say

    private static func words(_ expect: Say) {
        func state(_ name: String) -> PullRequestDetailState { PullRequestDetailFixture.shown(name).state }
        let text = state("mine").failed?.brief?.text { Redact.mask($0) }
        expect(text == """
        The pipeline for \u{201C}Search in the visitor list\u{201D} failed at Unit tests, on commit 3f9a1c2.

        Failing tests:
        1. Visitor list finds a guest by phone
        2. Visitor list clears the search
        Expected 1 guest, received 0
        at VisitorList.test.tsx:64

        Find the cause, fix it, and run these two tests again.
        Do not push or merge. Tell me what you changed.
        """, "the text is the approved one (\(text ?? "none"))")
        expect(state("mine-unread").failed?.brief == nil, "steps not read: nothing to send")
        for name in PullRequestDetailFixture.names where !name.hasPrefix("mine") { expect(state(name).failed?.brief == nil, "\(name): nothing to send from someone else's pull request") }
        for name in FailureFixture.lines {
            let s = state(name), line = s.agent
            expect(line != nil && (s.failed?.brief == nil) == line?.isAtWork, "\(name): the agent or the button, never both while it works")
            expect(line?.title.isEmpty == false && line?.line.isEmpty == false && line?.line.contains("..") == false, "\(name): says something (\(line?.title ?? ""), \(line?.line ?? ""))")
        }
        let atWork = Set(["starting", "working", "terminal", "question", "permission", "reading"].map { "mine-agent-" + $0 })
        expect(FailureFixture.lines.filter { state($0).agent?.isAtWork == true }.allSatisfy(atWork.contains) && atWork.allSatisfy { state($0).agent?.isAtWork == true }, "which states count as at work")
        expect(state("mine-agent-working").agent?.buttons.map(\.title) == ["Show in Agents"], "working: a link to the Agents tab")
        expect(state("mine-agent-question").agent?.line == "Should guests from other towers be hidden or shown in grey?" && state("mine-agent-question").agent?.buttons.map(\.title) == ["Answer", "Open chat"], "a question: its words, and Answer")
        expect(state("mine-agent-finished").agent?.title == "The agent finished, not pushed" && state("mine-agent-finished").agent?.buttons.first?.act == .agents, "finished: says it is not pushed, and shows the changes")
        expect(state("mine-agent-unchanged").agent?.title == "The agent changed nothing", "nothing changed is said")

        func sheet(_ name: String) -> FailureSheetState { FailureFixture.sheet(name) ?? .init(branch: "") }
        for name in FailureFixture.sheets {
            let may = ["mine-send", "mine-send-unsaved-here", "mine-send-copy", "mine-send-copy-new"].contains(name)
            expect(sheet(name).canStart == may, "\(name): Start agent is \(may ? "on" : "off")")
        }
        expect(sheet("mine-send-missing").trouble == .init(title: "This folder is not there any more", line: "It was moved, renamed or deleted.", isBad: true), "a missing folder")
        expect(sheet("mine-send-branch").trouble == .init(title: "The failure is on another branch", line: "A separate copy opens feature/visitor-search beside your folder."), "another branch")
        expect(sheet("mine-send-unsaved").trouble == .init(title: "4 files have unsaved changes", line: "A separate copy keeps the agent away from them.") && sheet("mine-send-unsaved").canAccept, "unsaved changes")
        expect(!sheet("mine-send-branch").canAccept, "another branch is never worked on as it is")
        expect(FailureModel.allCases.map(\.rawValue) == ["claude-opus-5-6", "claude-sonnet-5-6", "claude-fable-5-2"] && FailureSheetState(branch: "").model == .opus, "the models, Opus first")
    }

    /// Token-looking strings in the log, the test names and the title never reach the text.
    private static func secrets(_ expect: Say) {
        let tail = "Zx81Qw7Lm20Pk93Rt65Yb48Nc", hidden = ["ATBB" + tail, "ghp_" + tail, "hunter2-\(tail)", "eyJhbGciOi.\(tail).\(tail)"]
        var i = PullRequestDetailFixture.input("mine")
        i.pr.title = "Search with \(hidden[1])"
        i.run?.tests["{s3}"] = nil; i.run?.lines["{s3}"] = nil
        i.run?.take(PRReviewCIFacts.StepLog(["  1 passing", "  1 failing", "", "  1) Visitor list signs in with \(hidden[0]):", "     Error: request failed", "     API_TOKEN=\(hidden[2])", "     Authorization: Bearer \(hidden[3])", "     at https://bot:\(hidden[2])@bitbucket.org/x"]), step: "{s3}")
        i.facts = OpenedRun.facts(i.run, build: i.pr.build, held: i.held)
        let state = PullRequestDetailState.make(i), text = state.failed?.brief?.text { Redact.mask($0) } ?? ""
        expect(text.contains("Error: request failed"), "secrets: the log's lines are in the text (\(text.count) characters)")
        expect(text.contains("***"), "secrets: something was masked")
        expect(!text.contains(tail) && !hidden.contains(where: text.contains), "secrets: no token-looking string is in the text")
        expect(text.hasSuffix(FailureBrief.ending), "secrets: the last line stays")
    }

    /// Escape cancels, Return starts, and a second Return while it starts does nothing.
    private static func keys(_ expect: Say) {
        func press(_ name: String, _ key: String, _ code: UInt16, held: Bool = false) -> [String] {
            var did: [String] = []
            guard let state = FailureFixture.sheet(name) else { return [] }
            let actions = FailureSheetActions(cancel: { did.append("cancel") }, start: { did.append("start") }, choose: { did.append("choose") }, useCopy: { did.append("copy") }, again: { did.append("again") })
            let host = NSHostingView(rootView: FailureSheet(state: state, text: .constant("Text"), actions: actions))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: held, keyCode: code) {
                // Through the queue, so that it is the app's current event, as a real one is.
                NSApplication.shared.postEvent(event, atStart: true)
                if let current = NSApp.nextEvent(matching: .keyDown, until: Date().addingTimeInterval(1), inMode: .default, dequeue: true) { _ = host.performKeyEquivalent(with: current) }
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            window.close()
            return did
        }
        let enter = ("\r", UInt16(36)), escape = ("\u{1b}", UInt16(53))
        expect(press("mine-send", enter.0, enter.1) == ["start"], "Return starts from the full sheet")
        expect(press("mine-send", enter.0, enter.1, held: true) == [], "but not a Return still held from before the sheet")
        expect(press("mine-send", escape.0, escape.1) == ["cancel"], "Escape cancels")
        expect(press("mine-send-unsaved", enter.0, enter.1) == ["copy"], "unsaved changes: Return takes the safe way and starts nothing")
        expect(press("mine-send-missing", enter.0, enter.1) == ["choose"], "missing folder: Return chooses a folder")
        expect(press("mine-send-starting", enter.0, enter.1) == [] && press("mine-send-starting", escape.0, escape.1) == [], "while it starts, neither key does anything")
    }

    /// What VoiceOver finds in the sheet and in the agent's line.
    private static func voice(_ expect: Say) {
        // SwiftUI makes its tree only when someone listens.
        NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true), with: "AXEnhancedUserInterface")
        func names<V: View>(_ view: V) -> [String] {
            let host = NSHostingView(rootView: view)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            var out: [String] = []
            func text(_ item: NSObject, _ name: String) -> String? {
                let get = NSSelectorFromString(name)
                return item.responds(to: get) ? item.perform(get)?.takeUnretainedValue() as? String : nil
            }
            func walk(_ item: NSObject, _ depth: Int) {
                guard depth < 40 else { return }
                let words = ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].compactMap { text(item, $0) }.filter { !$0.isEmpty }
                out.append("\(text(item, "accessibilityRole") ?? "")|\(words.first ?? "")")
                let get = NSSelectorFromString("accessibilityChildren")
                guard item.responds(to: get), let children = item.perform(get)?.takeUnretainedValue() as? [NSObject] else { return }
                for child in children { walk(child, depth + 1) }
            }
            walk(host, 0)
            window.close()
            return out
        }
        let sheet = names(FailureSheet(state: FailureFixture.sheet("mine-send") ?? .init(branch: ""), text: .constant("Text")))
        for want in ["AXHeading|Send this failure to an agent?", "AXGroup|Folder", "AXStaticText|No unsaved changes", "AXGroup|Branch", "AXGroup|Model", "AXTextArea|What the agent gets", "AXButton|Cancel", "AXButton|Start agent"] {
            expect(sheet.contains(want), "VoiceOver finds \(want)")
        }
        // A menu keeps its name from this walk (a plain SwiftUI one too): only that both are there.
        expect(sheet.filter { $0.hasPrefix("AXMenuButton") }.count == 2, "VoiceOver finds the folder and the model menus")
        let line = names(PRDetailAgentLine(line: FailureFixture.line("mine-agent-question", now: 1_000) ?? .starting, act: { _ in }))
        expect(["AXGroup|The agent for this failure", "AXHeading|The agent has a question", "AXButton|Answer", "AXButton|Open chat"].allSatisfy(line.contains), "VoiceOver finds the agent's line and its buttons")
    }

    // MARK: Starts with a stub

    /// The stub's world: a repository, a Claude that writes down how it was called, and a terminal that is a plain process.
    @MainActor final class Stub {
        let root: String, clone: String, claude: String, got: String
        var opened = 0, isSignedIn = true, opens = true, delay: Double = 0, wait: Double = 10
        private(set) var agents: FailureAgents!
        var head = ""

        init(_ root: String) {
            self.root = root; clone = root + "/work/mobile-app"; claude = root + "/claude"; got = root + "/got"
            try? FileManager.default.createDirectory(atPath: got, withIntermediateDirectories: true)
            // Its folder, then each argument in a file of its own; then it works until it is let go.
            write(claude, """
            #!/bin/sh
            n=$(ls '\(got)' | wc -l | tr -d ' ')
            d='\(got)'/call-$n; mkdir "$d"
            pwd > "$d/folder"
            i=0; for a in "$@"; do i=$((i+1)); printf %s "$a" > "$d/arg-$i"; done
            echo changed > by-the-agent.txt
            touch "$d/ready"
            while [ ! -e "$d/go" ] && [ -d "$d" ]; do sleep 0.05; done
            """, 0o700)
            fresh()
        }
        func fresh(_ name: String = "runs") {
            agents = FailureAgents(root: URL(fileURLWithPath: root + "/" + name, isDirectory: true), launcher: launcher)
        }
        private var launcher: FailureLauncher {
            FailureLauncher(claude: { [claude] in claude }, signedIn: { [weak self] _ in await self?.isSignedIn ?? false }, open: { [weak self] url in await self?.open(url) ?? false }, wait: wait)
        }
        private func open(_ url: URL) async -> Bool {
            opened += 1
            guard opens else { return false }
            let process = Process()
            process.executableURL = url
            process.standardInput = FileHandle.nullDevice; process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
            if delay > 0 { Task { try? await Task.sleep(for: .seconds(delay)); try? process.run() }; return true }
            return (try? process.run()) != nil
        }
        func write(_ path: String, _ text: String, _ mode: Int = 0o644) {
            try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: path, contents: Data(text.utf8), attributes: [.posixPermissions: mode])
        }
        @discardableResult func git(_ arguments: String..., at folder: String? = nil) async -> String {
            (await FailureGit.run("/usr/bin/git", ["-C", folder ?? clone, "-c", "user.name=Check", "-c", "user.email=check@example.invalid", "-c", "commit.gpgsign=false"] + arguments, in: nil, seconds: 20) ?? "failed").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var calls: Int { (try? FileManager.default.contentsOfDirectory(atPath: got))?.count ?? 0 }
        struct Call { var folder: String, arguments: [String] }
        /// The call with this number, once the stub wrote it whole.
        func call(_ number: Int) async -> Call? {
            for _ in 0..<100 {
                let d = got + "/call-\(number - 1)"
                if FileManager.default.fileExists(atPath: d + "/ready") {
                    var out: [String] = []
                    while let a = try? String(contentsOfFile: d + "/arg-\(out.count + 1)", encoding: .utf8) { out.append(a) }
                    return Call(folder: ((try? String(contentsOfFile: d + "/folder", encoding: .utf8)) ?? "").trimmingCharacters(in: .newlines), arguments: out)
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return nil
        }
        func letGo() { for n in 0..<calls { write(got + "/call-\(n)/go", "") } }
        /// Waits until the followed agent of the pull request has an end.
        func ended(_ pr: String) async -> FailureRun.End? {
            for _ in 0..<100 { agents.follow(); if let end = agents.runs[pr]?.end { return end }; try? await Task.sleep(for: .milliseconds(100)) }
            return nil
        }
    }

    private static let branch = "feature/visitor-search", repo = "acme/mobile-app"

    private static func starts(_ stub: Stub, _ expect: Say) async {
        expect(FailureLauncher.isDevRun && FailureLauncher.real.claude() == nil, "a check never finds the real Claude Code")
        let opensReal = await FailureLauncher.real.open(URL(fileURLWithPath: stub.claude))
        expect(!opensReal, "a check never opens a terminal")

        let fm = FileManager.default
        try? fm.createDirectory(atPath: stub.clone, withIntermediateDirectories: true)
        await stub.git("init", "-q", "-b", "main")
        await stub.git("remote", "add", "origin", "https://bitbucket.org/acme/mobile-app.git")
        // Never the network, whatever is asked of the remote.
        await stub.git("config", "url.file:///nowhere/.insteadOf", "https://bitbucket.org/")
        stub.write(stub.clone + "/a.txt", "one"); await stub.git("add", "."); await stub.git("commit", "-qm", "one")
        await stub.git("switch", "-qc", branch)
        stub.write(stub.clone + "/a.txt", "two"); await stub.git("commit", "-qam", "two")
        stub.head = String(await stub.git("rev-parse", "HEAD").prefix(12))
        expect(FailureBrief.isCommit(stub.head), "the made-up repository is there")

        let brief = FailureBrief(title: "Search in the visitor list", commit: stub.head, steps: [.init(name: "Unit tests", tests: ["It's \"found\" by $(phone) `now`"], lines: ["API_TOKEN=abcdef0123456789", "Expected 1 guest, received 0"])])
        func sheet(_ pr: Int, _ clone: String?, _ closed: @escaping () -> Void = {}) async -> FailureSheetModel {
            let m = FailureSheetModel(agents: stub.agents, pr: "\(repo)#\(pr)", repoKey: repo, branch: branch, commit: stub.head, brief: brief, clone: clone, close: closed)
            await m.load()
            return m
        }

        // 1. The plain case, pressed twice at once.
        var closed = 0
        let one = await sheet(1, stub.clone) { closed += 1 }
        expect(one.state.fit == .ready && one.state.canStart && one.state.folder?.path == stub.clone, "the folder is ready")
        expect(!one.text.contains("abcdef0123456789") && one.text.contains("API_TOKEN=***"), "the sheet shows the masked text")
        let shown = one.text
        async let first: Void = one.start()
        async let second: Void = one.start()
        _ = await (first, second)
        let call = await stub.call(1), run = stub.agents.runs["\(repo)#1"]
        expect(stub.opened == 1 && stub.calls == 1 && closed == 1, "two presses start one agent (\(stub.opened) opened, \(stub.calls) ran)")
        expect(call?.folder == stub.clone, "it runs in the folder of the sheet")
        expect(call?.arguments == ["--model", "claude-opus-5-6", "--session-id", run?.id ?? "", shown], "it gets the model, the chat's id and exactly the text shown (\(call?.arguments.count ?? 0) arguments)")
        let words = ["permission", "dangerous", "allow", "bypass", "yolo", "accept", "print", "settings"]
        expect(call?.arguments.dropLast().contains { a in words.contains { a.lowercased().contains($0) } } == false && call?.arguments.contains("-p") == false, "no option that skips a question, and a chat you can see")
        let home = stub.root + "/runs/" + (run?.id ?? "")
        func mode(_ path: String) -> Int? { (try? fm.attributesOfItem(atPath: path))?[.posixPermissions] as? Int }
        expect(mode(home) == 0o700 && mode(home + "/text.txt") == 0o600, "only you can read the text's file")
        expect(stub.agents.line(pr: "\(repo)#1", commit: stub.head, now: Date().timeIntervalSince1970)?.kind == .working, "the page shows it at work")
        var i = PullRequestDetailFixture.input("mine")
        i.agent = stub.agents.line(pr: "\(repo)#1", commit: stub.head, now: Date().timeIntervalSince1970)
        expect(PullRequestDetailState.make(i).failed?.brief == nil, "with an agent at work the button is gone")
        let again = await stub.agents.start(.init(pr: "\(repo)#1", repoKey: repo, branch: branch, commit: stub.head, folder: stub.clone, copy: nil, model: "claude-opus-5-6", text: shown))
        expect(again == .busy && stub.opened == 1, "a start beside an agent at work does nothing")
        expect(stub.agents.line(pr: "\(repo)#1", commit: stub.head, now: Date().timeIntervalSince1970 + 60)?.kind == .terminal, "silent for long: it waits in its window")
        stub.fresh()
        expect(stub.agents.runs["\(repo)#1"]?.id == run?.id && stub.agents.isBusy("\(repo)#1"), "after the app starts again it is still followed")
        stub.letGo()
        let end = await stub.ended("\(repo)#1")
        expect(end?.files == 1 && end?.pushed == false && end?.kind == .closed, "its end: one file changed, not pushed (\(end?.files ?? -1))")
        i.agent = stub.agents.line(pr: "\(repo)#1", commit: stub.head, now: Date().timeIntervalSince1970)
        expect(i.agent?.kind == .closed && PullRequestDetailState.make(i).failed?.brief != nil, "afterwards a new one can be sent")
        expect(stub.agents.line(pr: "\(repo)#1", commit: "0000000aaaaa", now: 0) == nil, "a newer commit no longer shows the old agent")

        // 2. The agent's file is now an unsaved change: nothing starts until a way round is chosen.
        let two = await sheet(2, stub.clone)
        expect(two.state.fit == .unsaved(1) && !two.state.canStart, "unsaved changes are found")
        await two.start()
        expect(stub.opened == 1, "with unsaved changes a press starts nothing")
        two.actions.useCopy()
        expect(two.state.canStart && two.state.copy?.branch == branch + "-agent" && !fm.fileExists(atPath: two.state.copy?.path ?? "/"), "the copy is shown before it is made")
        stub.isSignedIn = false
        two.text = shown + "\nLook at the date first."
        await two.start()
        if case .failed(let why) = two.state.step { expect(why.offersTerminal && why.copy == nil, "signed out: says so, offers a terminal, makes nothing") } else { expect(false, "signed out: the start fails") }
        expect(!fm.fileExists(atPath: two.state.copy?.path ?? "/") && stub.opened == 1, "signed out: no copy, no window")
        two.actions.again()
        let reopened = await sheet(2, stub.clone)
        expect(two.state.canStart && two.text.hasSuffix("Look at the date first.") && reopened.text == two.text, "your text is kept")
        stub.isSignedIn = true; stub.opens = false
        await two.start()
        if case .failed(let why) = two.state.step { expect(why.copy == two.state.copy?.path, "no window: says the copy was made") } else { expect(false, "no window: the start fails") }
        stub.opens = true
        two.actions.again(); await two.start()
        let copied = await stub.call(2)
        expect(stub.calls == 2 && copied?.folder == two.state.copy?.path && copied?.arguments.last == two.text, "it runs in the copy with your own text (\(stub.calls) ran)")
        let inCopy = await stub.git("rev-parse", "--abbrev-ref", "HEAD", at: two.state.copy?.path), inFolder = await stub.git("rev-parse", "--abbrev-ref", "HEAD"), still = await stub.git("status", "--porcelain")
        expect(inCopy == branch + "-agent" && inFolder == branch && still == "?? by-the-agent.txt", "your folder, its branch and its changes are as they were")
        expect(stub.agents.drafts.isEmpty, "a text that was sent is not kept")

        // 3. The folder changes between the look and the press.
        let three = await sheet(3, stub.clone)
        three.actions.accept()
        expect(three.state.canStart && three.state.trouble == nil, "one unsaved file, accepted")
        stub.write(stub.clone + "/b.txt", "mine")
        let before = stub.opened
        await three.start()
        expect(stub.opened == before && three.state.changed && three.state.fit == .unsaved(2) && !three.state.canStart, "a folder that changed since is asked about again")

        // 4. The terminal answers too late: the start is given up, and the late window runs nothing.
        stub.letGo()
        stub.delay = 2; stub.wait = 0.4; stub.fresh("late")
        let four = await sheet(4, stub.clone), ran = stub.calls
        four.actions.accept()
        await four.start()
        if case .failed(let why) = four.state.step { expect(why.title == "The terminal window did not start it", "too late: the start fails") } else { expect(false, "too late: the start fails") }
        try? await Task.sleep(for: .seconds(2.5))
        expect(stub.calls == ran && stub.agents.runs.isEmpty, "too late: the window runs nothing afterwards")
        stub.delay = 0; stub.wait = 10; stub.fresh("other")

        // 5. Folders that can't be used, and a folder on another branch.
        let gone = await sheet(5, stub.root + "/work/gone"), none = await sheet(5, nil)
        expect(gone.state.fit == .missing && !gone.state.canStart && !none.state.canStart && none.state.trouble?.isBad == true, "a missing folder, and none at all")
        try? fm.createDirectory(atPath: stub.root + "/work/else", withIntermediateDirectories: true)
        await stub.git("init", "-q", at: stub.root + "/work/else")
        await stub.git("remote", "add", "origin", "https://bitbucket.org/acme/backend.git", at: stub.root + "/work/else")
        let other = await sheet(5, stub.root + "/work/else")
        expect(other.state.fit == .otherRepository && !other.state.canStart, "another repository's folder")
        try? fm.removeItem(atPath: stub.clone + "/b.txt"); try? fm.removeItem(atPath: stub.clone + "/by-the-agent.txt")
        await stub.git("switch", "-q", "main")
        let six = await sheet(6, stub.clone)
        expect(six.state.fit == .otherBranch && six.state.copy?.branch == branch && six.state.copy?.isNewBranch == false, "on main: the copy opens the branch itself")
        six.actions.useCopy(); six.actions.model(.sonnet); await six.start()
        let opened = await stub.call(3), mainStill = await stub.git("rev-parse", "--abbrev-ref", "HEAD")
        expect(opened?.folder == six.state.copy?.path && opened?.arguments.prefix(2) == ["--model", "claude-sonnet-5-6"] && mainStill == "main", "it runs in the copy, on the model you chose, and your folder stays on main")
        stub.letGo()
        try? await Task.sleep(for: .milliseconds(300))
    }
}
