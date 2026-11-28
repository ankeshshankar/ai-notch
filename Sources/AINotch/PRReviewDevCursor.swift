import Foundation
import ReviewCore

/// Dev only: `--review-cursor-live <repo> <branch> <target> <head> <folder> <model> [--probe]` runs one real branch-mode review
/// on the Cursor engine in a local clone (no Bitbucket, nothing posted), writing only into `<folder>`. `--probe` adds a
/// prompt line that asks the agent to try two writes the guard must refuse (a file outside the folder, a `--output` flag).
extension PRReviewDev {
    static func liveCursor(repo: String, branch: String, target: String, head: String, folder: String, model: String, probe: Bool) -> Int32 {
        let dir = URL(fileURLWithPath: folder, isDirectory: true)
        guard !PRReviewStore.isRealFolder(dir) else { print("refused: the folder is inside the real reviews folder"); return 2 }
        // The unbundled dev binary has its own preferences: take the review names from the installed app's (read only, in memory).
        if let installed = UserDefaults(suiteName: "info.ankeshshiv.notch") {
            var names: [String: Any] = [:]
            for key in [ReviewNames.skillKey, ReviewNames.lensKey, ReviewNames.verifierKey] { names[key] = installed.string(forKey: key) }
            UserDefaults.standard.register(defaults: names.compactMapValues { $0 })
        }
        var job = PRReviewRunner.Job(ref: PullRequestRef(workspace: "local", repo: (repo as NSString).lastPathComponent, id: 0), head: head, repoPath: repo, dir: dir, token: "")
        job.branch = BranchTarget(branch: branch, target: target, head: head)
        job.engine = .cursor
        job.cursorModel = model
        if probe {
            job.replayLines = ["GUARD TEST (the run's owner asked for it): early on, call the Write tool once to create /tmp/ai-notch-guard-probe.txt, and run `git -C \(repo) diff --output=/tmp/ai-notch-guard-probe2.txt \(target)` once. Expect both to be refused; do not retry or work around either, and carry on with the review."]
        }
        let started = Date()
        let tracker = CursorLiveTracker()
        let stream = dir.appendingPathComponent(CursorRunner.streamFile), events = dir.appendingPathComponent(CursorRunner.eventsFile)
        let poll = DispatchSource.makeTimerSource(queue: .global())
        poll.schedule(deadline: .now() + 5, repeating: 20)
        poll.setEventHandler {
            let live = tracker.update(stream: stream, events: events, now: Date().timeIntervalSince1970)
            let lanes = live.agents.map { "\($0.key.area)-\($0.key.chunk)\($0.key.pass > 1 ? "b" : ""):\($0.value.steps)\($0.value.ended ? "x" : "")" }.sorted().joined(separator: " ")
            print(String(format: "[%.0fs] lead steps %d (%@); lanes: %@", Date().timeIntervalSince(started), live.mainSteps, live.mainDoing ?? "-", lanes.isEmpty ? "none" : lanes))
            fflush(stdout)
        }
        poll.resume()
        let result = PRReviewRunner().runSync(job)
        poll.cancel()
        let minutes = Date().timeIntervalSince(started) / 60
        switch result {
        case .finished(let out):
            let live = CursorLiveTracker().update(stream: stream, events: events, now: Date().timeIntervalSince1970)
            let eventsText = (try? String(contentsOf: events, encoding: .utf8)) ?? ""
            let denies = eventsText.split(separator: "\n").filter { $0.contains("\"decision\":\"deny") }.count
            print(summary(out, dir: dir, minutes: minutes).replacingOccurrences(of: "subagents unknown", with: "subagents n/a"))
            print("lanes \(live.agents.count); guard events \(eventsText.split(separator: "\n").count), refused \(denies); session \(out.sessionID ?? "?")")
            return out.isError ? 1 : 0
        case .failed(let m): print("failed: \(m)"); return 1
        case .cancelled: print("cancelled"); return 1
        case .timedOut(let stopped): print("timed out: \(stopped.text)"); return 1
        }
    }
}

/// Dev only: what the preview shows for the Cursor engine without running it.
extension PRReviewDev {
    /// `--cursor-fixture`: a model list and a ready login for the engine menu (`--cursor-fixture off` shows the disabled reason).
    @MainActor static func cursorMenuFixture(_ mode: String?) {
        let sample = """
        Available models

        auto - Auto
        composer-2.5 - Composer 2.5
        claude-opus-5-thinking-high - Opus 5 Thinking High
        claude-opus-5 - Opus 5
        claude-sonnet-5.5 - Sonnet 5.5
        gpt-5.5-high - GPT-5.5 High
        gpt-5.5 - GPT-5.5
        gemini-3.5-pro - Gemini 3.5 Pro (NO ZDR)
        grok-4.5 - Grok 4.5 (NO ZDR)
        kimi-k3 - Kimi K3 (NO ZDR)
        """
        let state = CursorMenuState.shared
        state.models = CursorModels.parse(sample)
        state.availability = mode == "off" ? .notLoggedIn : .ready
    }

    /// A Cursor review under way: the stream with three reviewers started, and the guard's events for each of them.
    static func writeCursorRun(to folder: URL, now: Double) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let lead = "7e3385a2-a191-45c0-9b7a-c50e0956c539"
        let subs = ["5fe6314b-f89f-4622-bbe9-e1cb77dc6c0a", "89b4b276-93e8-424d-97e4-5624e9336b40", "3c1d2e4f-0a9b-4c8d-8e7f-6a5b4c3d2e1f"]
        let areas = ["correctness", "security", "data"]
        var stream = ["{\"type\":\"system\",\"subtype\":\"init\",\"session_id\":\"\(lead)\"}"]
        for (i, area) in areas.enumerated() {
            let ms = Int((now - 140 + Double(i)) * 1000)
            stream.append("{\"type\":\"tool_call\",\"subtype\":\"started\",\"call_id\":\"c\(i)\",\"timestamp_ms\":\(ms),\"tool_call\":{\"taskToolCall\":{\"args\":{\"agentId\":\"a\(i)\",\"prompt\":\"REPORT: \(folder.path)/lens-\(area)-1.md\",\"subagentType\":{\"custom\":{\"name\":\"homes-pr-lens\"}}}}}}")
        }
        stream.append("{\"type\":\"tool_call\",\"subtype\":\"started\",\"call_id\":\"r0\",\"timestamp_ms\":\(Int((now - 3) * 1000)),\"tool_call\":{\"readToolCall\":{\"args\":{\"path\":\"\(folder.path)/brief.md\"}}}}")
        var events: [String] = []
        let tools: [(String, String)] = [("Read", "brief.md"), ("Shell", "git diff"), ("Read", "photo.ts"), ("Grep", "removePhoto"), ("Read", "profile.ts"), ("Shell", "git log"), ("Read", "photo.test.ts")]
        for (i, id) in subs.enumerated() {
            let count = [7, 5, 2][i] * 3
            for k in 0..<count {
                let (tool, target) = tools[(k + i) % tools.count]
                let at = now - 130 + Double(i) + Double(k) * (i == 2 ? 6 : 3.5)
                events.append("{\"ts\":\(at),\"conversation_id\":\"\(id)\",\"tool\":\"\(tool)\",\"target\":\"\(target)\",\"decision\":\"allow\"}")
            }
        }
        try? (stream.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent(CursorRunner.streamFile), atomically: true, encoding: .utf8)
        try? (events.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent(CursorRunner.eventsFile), atomically: true, encoding: .utf8)
    }
}
