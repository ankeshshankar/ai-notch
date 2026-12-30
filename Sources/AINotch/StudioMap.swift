import DashCore
import Foundation
import NotchCore

/// From the app's own state to the studio's scene: the only place that knows both.
enum StudioMap {
    /// The places at the bench.
    static let places = 8
    /// A finished chat keeps its place this long.
    static let restsFor: Double = 3600

    // MARK: what waits

    /// `page`: which question of a prompt is on the board; `picks`: what is picked so far, by question. `asking`: the notch
    /// opened by itself because this agent has waited. A question shows its options at once; anything else is one sentence
    /// first, since a command or a plan is read before it is answered.
    static func item(_ need: NotchNeed, now: Double, page: Int = 0, picks: [Int: Set<String>] = [:], asking: AgentStop? = nil) -> StudioItem {
        typealias Action = StudioItem.Action
        func made(_ name: String, _ what: String, _ body: StudioItem.Body, agent: String? = nil, isRed: Bool = false, sign: String? = nil, more: [String] = [], after: Int = 0, page: Int = 0, _ actions: [Action]) -> StudioItem {
            StudioItem(id: need.id, agent: agent ?? need.session, isRed: isRed, sign: Self.sign(sign ?? name), name: name, what: what, more: more, body: body, after: after, actions: actions, page: page)
        }
        func ago(_ at: Double) -> String { PlainTime.ago(now - at) }
        let quiet = Action(id: "quiet", title: "Not now")
        switch need {
        case .ask(let ask):
            let r = ask.pending.request, questions = r.allQuestions, name = ask.chat + (r.agentType.map { " (\($0))" } ?? "")
            var more = ["Waiting \(PlainTime.length(now - ask.since))"]
            if ask.more > 0 { more.append("\(ask.more) more from this chat after it") }
            more.append(ApprovalWords.note(r))
            if !questions.isEmpty { return question(questions, min(page, questions.count - 1), picks) }
            let isPlan = r.tool == "ExitPlanMode", lines = r.preview ?? []
            if let asking {
                return made(name, "waits for you", .say(StopWords.asksLine(asking, now: now)), sign: ask.chat, more: more, after: ask.more, page: -1, [Action(id: "answer", title: "Answer", isPrimary: true), quiet])
            }
            let hasDetail = !r.detail.isEmpty && r.detail != r.tool
            let body: StudioItem.Body = isPlan ? (lines.isEmpty ? .say(hasDetail ? r.detail : "Its plan is ready.") : .plan(lines.map(\.text)))
                : !lines.isEmpty ? .change(lines.map { .init(kind: $0.kind == .added ? .added : $0.kind == .removed ? .removed : .same, text: $0.text) }, file: hasDetail ? r.detail : "")
                : hasDetail ? .command(r.detail) : .say(capital(ApprovalWords.wants(r)) + ".")
            return made(name, wants(r), body, sign: ask.chat, more: more, after: ask.more, approvalActions(isPlan: isPlan, rules: r.askRule == nil ? r.sessionRules : []))

            func question(_ all: [ApprovalRequest.Question], _ page: Int, _ picks: [Int: Set<String>]) -> StudioItem {
                let q = all[page], isOneClick = all.count == 1 && !q.multiSelect, isLast = page == all.count - 1
                func isDone(_ i: Int) -> Bool { !(picks[i] ?? []).isEmpty }
                let options = q.options.map { StudioItem.Option(title: $0, detail: q.description(of: $0), isPicked: picks[page]?.contains($0) == true) }
                var actions: [Action] = []
                if !isOneClick {
                    if page > 0 { actions.append(Action(id: "back", title: "Back")) }
                    let count = all.count == 1 ? picks[0]?.count ?? 0 : all.count
                    actions.append(isLast ? Action(id: "submit", title: count == 0 ? "Send" : count == 1 ? "Send 1 answer" : "Send \(count) answers", isPrimary: true, mood: .glad, isOff: !all.indices.allSatisfy(isDone))
                                   : Action(id: "next", title: "Next question", isPrimary: true, isOff: !isDone(page)))
                }
                if isOneClick || asking == nil { actions.append(Action(id: "open", title: "Answer in the chat", help: "For anything else than these.")) }
                if asking != nil { actions.append(quiet) }
                let waited = asking.map { "has waited \(PlainTime.length(now - $0.since))" } ?? "asks"
                let what = [waited, all.count > 1 ? "\(page + 1) of \(all.count)" : nil, q.multiSelect ? "choose one or more" : nil].compactMap { $0 }.joined(separator: ", ")
                return made(name, what, .ask(q.text, options: options, isMany: q.multiSelect), sign: ask.chat, more: more, after: ask.more, page: page, actions)
            }
        case .chat(let chat):
            let since = "Waiting \(PlainTime.length(now - chat.since))"
            if let asking { return made(chat.name, "waits for you", .say(StopWords.asksLine(asking, now: now)), more: [since], [Action(id: "open", title: "Answer", isPrimary: true), quiet]) }
            return made(chat.name, "waits for you", .say(chat.reason.flatMap { $0.isEmpty ? nil : sentence($0) } ?? "It has waited for you for \(PlainTime.length(now - chat.since))."), more: [since], [Action(id: "open", title: "Answer in the chat", isPrimary: true)])
        case .failure(let work):
            var more = work.at > 0 ? [capital(ago(work.at))] : []
            if !work.stopped.isEmpty { more.append("Its agent was stopped by an error") }
            let log = Action(id: "log", title: "Open the log", isPrimary: work.handOver == nil, isOff: work.url == nil)
            let send: Action? = work.handOver.map { state in
                switch state {
                case .ready: Action(id: "send", title: "Send to agent", isPrimary: true, mood: .glad, help: "Its chat gets the failure and the end of its log at its next step.")
                case .sending: Action(id: "send", title: "Sending", isPrimary: true, isOff: true)
                case .sent: Action(id: "send", title: "Sent", isPrimary: true, isOff: true, help: "Its chat gets it at its next step.")
                case .copied: Action(id: "open", title: "Copied, open chat", isPrimary: true, help: "The agent finished first. Paste it in its chat.")
                }
            }
            var item = made(work.name, work.title.prefix(1).lowercased() + work.title.dropFirst(), .say(work.line ?? work.title + "."), agent: work.session, isRed: true, more: more,
                            [send, log, Action(id: "hide", title: "Hide", help: "Takes it off the count until the same work fails again.")].compactMap { $0 })
            item.hasRack = work.title == "Tests failed"
            return item
        case .production(let alert):
            let open = alert.since.map { "open \(PlainTime.length(now - $0))" }, many = alert.names.count > 1 ? "\(alert.names.count) alerts" : nil
            return made("Production", many == nil && open == nil ? "alert" : [many, open].compactMap { $0 }.joined(separator: ", "), .say(alert.names.first ?? "An alert is open."), isRed: true,
                        more: alert.names.dropFirst().map { "Also open: \($0)" },
                        [Action(id: "alert", title: "Open the alert", isPrimary: true), Action(id: "datadog", title: "Open in Datadog"), Action(id: "snooze", title: "Snooze 1 h", help: "What is open now stays quiet for an hour.")])
        case .stopped(let agent):
            return made(agent.name, "stopped by an error", .say(agent.reason.flatMap { $0.isEmpty ? nil : sentence($0) } ?? "An error stopped it."), isRed: true, more: ["Stopped \(ago(agent.at))"],
                        [Action(id: "open", title: "Open chat", isPrimary: true), Action(id: "hide", title: "Hide", help: "Takes it off the count until this agent is stopped again.")])
        case .stuck(let stops):
            return made(stops.count == 1 ? stops[0].name : "\(stops.count) agents", stops.count == 1 ? "looks stuck" : "look stuck", .say(StopWords.stuckLine(stops, now: now)), agent: stops.first?.session,
                        [Action(id: "why", title: "See why", isPrimary: true), Action(id: "quiet", title: "Not now", help: "Quiet until it moves and stops again.")])
        case .reminder(let due):
            return made(due.reminder.name, "your reminder", .say(due.line),
                        [Action(id: "remind", title: due.reminder.kind == .agent ? "Open chat" : "Open pull request", isPrimary: true), Action(id: "later", title: "In 30 min"), Action(id: "done", title: "Done")])
        }
    }
    static func approvalActions(isPlan: Bool = false, rules: [String]) -> [StudioItem.Action] {
        var list = [StudioItem.Action(id: "allow", title: isPlan ? "Approve plan" : "Allow once", key: "⌃⌥Y", isPrimary: true, mood: .glad)]
        if !rules.isEmpty {
            list.append(.init(id: "chat", title: isPlan ? "Approve, accept edits" : "Allow for this chat", mood: .glad, help: (isPlan ? "Approve, and for this chat: " : "Until this chat closes: ") + rules.joined(separator: ", ")))
        }
        list.append(.init(id: "deny", title: isPlan ? "Keep planning" : "Deny", key: "⌃⌥N", mood: .sad))
        return list
    }
    static func decision(_ action: String) -> ApprovalDecision? { ["allow": .allow, "chat": .allowSession, "deny": .deny][action] }

    /// After the chat's name; a file by its own name, since the whole path stands on the board.
    static func wants(_ r: ApprovalRequest) -> String {
        if r.server != nil { return ApprovalWords.wants(r) }
        let file = r.detail.contains("/") || r.detail.contains(".") ? r.detail.split(separator: "/").last.map(String.init) : nil
        switch r.tool {
        case "Bash": return "wants to run"
        case "Edit", "MultiEdit", "NotebookEdit": return file.map { "wants to edit \($0)" } ?? ApprovalWords.wants(r)
        case "Write": return file.map { "wants to write \($0)" } ?? ApprovalWords.wants(r)
        case "Read": return file.map { "wants to read \($0)" } ?? ApprovalWords.wants(r)
        default: return ApprovalWords.wants(r)
        }
    }

    /// Beside the closed notch: whole words, short.
    static func sign(_ name: String) -> String { WholeWords.fit(name, width: 150, font: StudioFont.ns(13, 550)) }
    private static func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
    private static func sentence(_ text: String) -> String { capital(text) + (text.last.map { ".!?\u{2026}".contains($0) } == true ? "" : ".") }

    // MARK: who is there

    /// What a chat holds in its hands: by the words of its step when they are known, else by the tool it runs.
    static func tool(_ s: SessionState, phrase: String?) -> StudioScene.Tool {
        let now = s.current ?? s.lastTool
        if !s.runningAgents.isEmpty, s.current == nil || ["Task", "Agent"].contains(s.current?.name ?? "") { return .helpers }
        if let words = phrase?.lowercased() {
            func says(_ list: String...) -> Bool { list.contains { words.contains($0) } }
            if says("test", "types", "style", "verif", "check") { return .tests }
            if says("build", "compil", "install", "push", "commit", "deploy", "starting") { return .builds }
            if says("browser", "screen", "picture", "simulator") { return .looks }
            if says("reading", "web", "searching", "looking") { return .reads }
            if says("changing", "editing", "writing", "fixing") { return .writes }
        }
        guard let now else { return .writes }
        if let server = now.server?.lowercased() { return ["chrome", "browser", "playwright", "figma", "simulator", "penpot"].contains { server.contains($0) } ? .looks : .reads }
        switch now.name {
        case "Read", "NotebookRead", "Grep", "Glob", "LS", "WebFetch", "WebSearch", "Skill", "BashOutput", "TaskOutput": return .reads
        case "Bash", "Shell", "Monitor": return .builds
        case "Task", "Agent": return .helpers
        default: return .writes
        }
    }

    /// Who gets a place, most pressing first; the engine keeps everyone where they already sit.
    static func agents(_ all: [StudioScene.Agent]) -> (shown: [StudioScene.Agent], extra: Int) {
        func rank(_ a: StudioScene.Agent) -> Int { switch a.status { case .waiting: 0; case .failed: 1; case .working: 2; case .finished: 3; case .resting: 4 } }
        let sorted = all.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        return (Array(sorted.prefix(places)), max(0, sorted.count - places))
    }

    /// Nil: it ended too long ago to be there.
    static func status(_ s: SessionState, asks: Bool, isRed: Bool, now: Double) -> StudioScene.Status? {
        if asks { return isRed ? .failed : .waiting }
        switch s.phase {
        case .waiting: return .waiting
        case .working: return .working
        case .idle:
            if let end = s.finishedAt { return now - end < restsFor ? .finished : nil }
            return now - s.updatedAt < restsFor ? .resting : nil
        }
    }

    // MARK: the closed notch's few words

    struct Word: Equatable { var id: String, text: String, seconds: Double }
    static func limitWord(_ limits: ToolLimits?, now: Double) -> Word? {
        let five = current(limits?.fiveHour, now: now)?.usedPercent, week = current(limits?.weekly, now: now)?.usedPercent
        guard let limit = NotchFooter.limit(fiveHour: five, weekly: week), limit.percent >= 90 else { return nil }
        return Word(id: "limit", text: "\(max(0, Int((100 - limit.percent).rounded())))% of the \(limit.percent == week ? "week" : "5 hours") left", seconds: 6)
    }
}
