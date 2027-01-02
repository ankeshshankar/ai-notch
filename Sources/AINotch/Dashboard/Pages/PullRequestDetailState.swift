import DashCore
import Foundation
import NotchCore
import ReviewCore

// Everything one drawing of a pull request's page needs, worked out from what the app holds. Pure: the live page, the
// previews and the check all go through `make`, so they show the same words.

struct PullRequestDetailState: Equatable {
    /// One pull request in the list at the left.
    struct Item: Equatable, Identifiable {
        var id: String, title: String, line: String, tone: DKTone
        var pinned = false, canPin = true, url: URL?
    }
    struct Group: Equatable, Identifiable { var id: String { title }; var title: String, items: [Item] }

    struct Side: Equatable {
        var groups: [Group] = []
        /// Opened more than a month ago: behind "Show".
        var old: [Item] = []
        var selected: String?
        /// What is searched for, when that is what the list shows.
        var query = ""
        var all: [Item] { groups.flatMap(\.items) }
    }

    struct Verdict: Equatable {
        enum Face: Equatable { case approve, notYet, look, newCommits, none, working, failed }
        enum Mark: Equatable { case bad, minor, look, note, good, old }
        struct Line: Equatable, Identifiable { var mark: Mark, text: String; var id: String { text } }
        struct Note: Equatable { var text: String, isBad = false, canClear = false }
        var face = Face.none, title = "", asOf = ""
        var lines: [Line] = []
        /// The button's words; nil: not offered.
        var approve: String?, requestChanges = false, reviewAgain: String?
        /// The one drawn as the main button; a suggestion, never a press.
        var main: ReviewAction?
        /// A click is being sent.
        var busy = false
        var note: Note?

        var tone: DKTone {
            switch face { case .approve: .done; case .notYet, .failed: .failed; case .look, .newCommits: .waiting; case .working: .working; case .none: .idle }
        }
    }

    struct Pipeline: Equatable {
        enum Kind: Equatable { case steps, passed, none, reading, unread(String), branch }
        struct Step: Equatable, Identifiable { var id: Int, name: String, state: PipelineFacts.Step.State, time: String, seconds: Double?, failure: Failure? }
        struct Failure: Equatable {
            enum Cause: Equatable { case related, unrelated, unknown }
            var cause: Cause?, causeText = "", main: String?
            var tests: [String] = [], lines: [String] = []
            /// "3 tests failed", and how many of them have no row here.
            var count: String?, more = 0
            /// Said over the lines when they are the log's end, not an error.
            var over: String?
            /// The log could not be read, so the error is not known here.
            var note: String?
            /// The step's own page on Bitbucket.
            var log: URL?
        }
        var kind = Kind.reading, note = "", total = ""
        var steps: [Step] = []
        /// What the running step printed last.
        var printed: String?
        /// Under "couldn't read": what was known before.
        var last: String?
        var url: URL?
    }

    struct Finding: Equatable, Identifiable {
        var id: String, title: String, body: String, place: String?, url: URL?
        var must = false, tag: String?
        /// Switched on to be posted; for my own work: ticked off.
        var on = false, posted = false
    }

    struct Review: Equatable {
        enum Kind: Equatable {
            case notReviewed, queued(String), running(String), ready, failed(String), cancelled, noFiles
        }
        var kind = Kind.notReviewed, own = false, counts = ""
        var findings: [Finding] = []
        /// The words on the post button; nil: nothing is switched on.
        var post: String?, canPost = false, postNote: String?
        /// "Stop review of 3f9a1c2" and "Skip new commit", where they apply.
        var stopRunning: String?, cancel: String?
        /// The last try ended without a result; the earlier review still stands.
        var attempt: String?
        var start = "Start review"
    }

    struct FileRow: Equatable, Identifiable { var id: String, name: String, folder: String, tag: String?, added: Int, removed: Int }
    struct CommitRow: Equatable, Identifiable { var id: String, title: String, when: String }
    struct Reviewer: Equatable, Identifiable { var id: Int, name: String, word: String, tone: DKTone }
    enum Read: Equatable { case reading, unread, ready }

    struct Details: Equatable {
        var files = Read.reading, fileRows: [FileRow] = [], added = 0, removed = 0, moreFiles = false
        var commits = Read.reading, commitRows: [CommitRow] = [], moreCommits = false
        var reviewers: [Reviewer] = [], approvals = 0
        var source = "", target = "", commit = "", replies = 0
        var hasRequest = true

        var filesWord: String { Self.word(files, fileRows.count, moreFiles) }
        var commitsWord: String { Self.word(commits, commitRows.count, moreCommits) }
        static func word(_ read: Read, _ n: Int, _ more: Bool) -> String {
            switch read { case .reading: "reading"; case .unread: "not read"; case .ready: n == 0 ? "none" : "\(n)\(more ? "+" : "")" }
        }
    }

    struct Menu: Equatable {
        var review = "", canReview = false, hard = false, model = "", hasReport = false, clone = false, pinned = false, canPin = false
        var lessons = 0, updated: String?
        /// Nil where there is nothing to mute: a branch, a preview.
        var muted: Bool?
    }

    var side = Side()
    var id = "", title = "", byline = "", url: URL?
    /// Asked for from outside, and no longer in the list.
    var notListed = false
    /// Mine, and its pipeline failed (PullRequestDetailFailed.swift).
    var failed: Failed?
    /// The agent that got the failure.
    var agent: FailureLine?
    var verdict = Verdict(), pipeline = Pipeline(), review = Review(), details = Details(), menu = Menu()
    /// Another report to show: the review's commit and whether it is done.
    var reportID = ""
}

// MARK: From what the app holds

extension PullRequestDetailState {
    struct Input {
        var pr: PullRequest
        var record: ReviewRecord?
        var outdated = false
        var attempt: ReviewRecord?
        var suggestion: ReviewSuggestion?
        var facts = PipelineFacts(state: .unread)
        /// The run as it was read for this page, and the same one or the target's as the builds list has them.
        var run: OpenedRun?
        var held: PipelineRun?
        var targetRun: PipelineRun?
        var cards: [SuggestedComment] = []
        var changes: PRChanges?
        var changesUnread = false
        var queue = PRQueueView.plain
        var progress: ReviewProgress?
        var approve = ReviewGate.blocked(""), requestChanges = ReviewGate.blocked("")
        var acting: String?, notice: String?, noticeFailed = false
        var behind: String?
        var agent: FailureLine?
        var posting = false, replies = 0
        var side = Side(), notListed = false, menu = Menu()
        var now: Double
    }

    static func make(_ i: Input) -> PullRequestDetailState {
        let pr = i.pr, branch = pr.ref.id < 0
        let own = pr.role == .mine || i.record?.own == true
        var s = PullRequestDetailState()
        s.side = i.side; s.menu = i.menu; s.notListed = i.notListed
        s.id = pr.id; s.title = pr.title; s.url = pr.url
        s.byline = ([RepoName.shown(pr.ref.repo), branch ? "branch, for you only" : own ? "yours" : "by \(pr.author.name)"]
            + [pr.openedAt.map { "opened \(PageAge.ago(max(0, i.now - $0)))" }].compactMap { $0 }).joined(separator: ", ")
        s.verdict = verdict(i, own: own)
        s.pipeline = branch ? Pipeline(kind: .branch) : pipeline(i)
        s.agent = i.agent
        s.failed = failed(i, own: own, s.pipeline)
        s.review = review(i, own: own)
        s.details = details(i)
        s.reportID = "\(pr.id)@\(i.record?.head ?? "none")\(i.record?.phase.rawValue ?? "")\(i.record?.finishedAt ?? 0)"
        return s
    }

    // MARK: The suggestion

    static func verdict(_ i: Input, own: Bool) -> Verdict {
        typealias Line = Verdict.Line
        var v = Verdict()
        let facts = known(i)
        if let s = i.suggestion {
            v.asOf = i.record?.finishedAt.map { "Final check, \(PageAge.ago(max(0, i.now - $0)))" } ?? ""
            let lines = s.reasons.map { r -> Line in
                let mark: Verdict.Mark = switch r.tone { case .bad: .bad; case .minor: .minor; case .look: .look; case .note: .note; case .good: .good }
                return Line(mark: mark, text: r.text)
            }
            if s.outOfDate.contains(ReviewSuggestion.newCommits) || i.outdated {
                // Nobody approves code no review has read: what the older one said is only told.
                v.face = .newCommits; v.title = ReviewSuggestion.newCommits
                let count = i.behind.map { $0.replacingOccurrences(of: " since the review", with: "") }.flatMap { $0.first?.isNumber == true ? "\($0) " : nil } ?? ""
                v.lines = [Line(mark: .old, text: count.isEmpty ? "The review read an older commit" : "\(count)came after it"),
                           Line(mark: .note, text: "Before that it said: \(ReviewSuggestion.plain(s.title))")] + facts.prefix(1)
                if !own { v.note = .init(text: "Approve needs a review of these commits.") }
                v.reviewAgain = "Review again"
            } else {
                v.face = switch s.kind { case .approve: .approve; case .notYet: .notYet; case .look: .look }
                v.title = s.title
                v.lines = s.outOfDate.map { Line(mark: .old, text: "Out of date: " + ReviewSuggestion.lower($0)) } + lines
                if !s.outOfDate.isEmpty { v.lines = Array(v.lines.prefix(4)) }
                v.main = s.main
            }
        } else {
            v.lines = facts
            switch i.record?.phase {
            case .reviewing?:
                let since = max(0, i.now - (i.record?.startedAt ?? i.record?.queuedAt ?? i.now))
                v.face = .working; v.title = since < 60 ? "Reviewing, just started" : "Reviewing, \(PageAge.short(since)) so far"
            case .queued?:
                if case .previousRunning = i.queue { v.face = .working; v.title = "Reviewing an older commit" } else { v.title = "Waiting to be reviewed" }
            case .failed?: v.face = .failed; v.title = "The review failed"
            case .cancelled?: v.title = "The review was stopped"
            default: v.title = "No suggestion yet"
            }
        }
        if own {
            v.note = .init(text: "For you only")
        } else if v.reviewAgain == nil, i.record?.phase == .done, i.record?.verdict != nil {
            v.approve = i.approve.isAllowed ? ["Approve", i.facts.failingWords].compactMap { $0 }.joined(separator: " ") : nil
            v.requestChanges = i.requestChanges.isAllowed
            if v.approve == nil {
                if i.pr.myReview == .approved { v.note = .init(text: "You approved this") }
                else if case .blocked(let why) = i.approve, !why.isEmpty { v.note = .init(text: why.prefix(1).uppercased() + why.dropFirst()) }
            } else if i.pr.myReview == .changesRequested { v.note = .init(text: "You asked for changes") }
            if v.main == .approve, v.approve == nil { v.main = nil }
        }
        if let acting = i.acting { v.busy = true; v.note = .init(text: acting) }
        else if let notice = i.notice { v.note = .init(text: notice, isBad: i.noticeFailed, canClear: true) }
        return v
    }

    /// What is known without a review.
    private static func known(_ i: Input) -> [Verdict.Line] {
        guard i.pr.ref.id > 0 else { return [] }
        var out: [Verdict.Line] = []
        let names = i.facts.failedSteps.map(\.name)
        switch i.facts.state {
        case .failed: out.append(.init(mark: .bad, text: names.isEmpty ? "The pipeline failed" : names.count == 1 ? "\(names[0]) failed" : "\(names.count) pipeline steps failed"))
        case .passed: out.append(.init(mark: .good, text: i.facts.steps.count > 1 ? "All \(i.facts.steps.count) pipeline steps passed" : "The pipeline passed"))
        case .running: out.append(.init(mark: .note, text: "The pipeline is still running"))
        case .stopped: out.append(.init(mark: .note, text: "The pipeline was stopped"))
        case .none: out.append(.init(mark: .note, text: "No pipeline has run"))
        case .unread: if let run = i.run, run.answer != .reading { out.append(.init(mark: .note, text: "The pipeline couldn\u{2019}t be read")) }
        }
        let asked = i.pr.changesRequestedBy
        if !asked.isEmpty { out.append(.init(mark: .minor, text: asked.count == 1 ? "\(asked[0]) asked for changes" : "\(asked.count) reviewers asked for changes")) }
        if i.pr.taskCount > 0 { out.append(.init(mark: .look, text: "\(PageAge.count(i.pr.taskCount, "task")) still open")) }
        return out
    }

    // MARK: The pipeline

    /// "40 s", "6 min 50 s", "14 min", "1 h 5 min".
    static func time(_ seconds: Double) -> String {
        let s = Int(max(0, seconds).rounded())
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\(s / 60) min" + (s % 60 > 0 ? " \(s % 60) s" : "") }
        return "\(s / 3600) h" + (s % 3600 / 60 > 0 ? " \(s % 3600 / 60) min" : "")
    }

    private static func pipeline(_ i: Input) -> Pipeline {
        var p = Pipeline()
        let facts = i.facts
        // The run of another number is not the one the list means.
        let held = i.held, read = i.run
        p.url = held?.url ?? read?.url ?? i.pr.build?.url
        let ended = held?.completedAt ?? (read?.state?.isFinished == true ? read?.endedAt : nil) ?? i.pr.build?.failedAt
        let started = held?.createdAt ?? read?.startedAt
        let ago = ended.map { " " + PageAge.ago(max(0, i.now - $0)) } ?? ""
        switch facts.state {
        case .failed: p.note = "Failed" + ago
        case .passed: p.note = "Passed" + ago
        case .stopped: p.note = "Stopped" + ago
        case .running: p.note = "Running" + (started.map { " for " + PageAge.short(max(0, i.now - $0)) } ?? "")
        case .none, .unread: p.note = ""
        }
        if facts.state == .none { p.kind = .none; return p }
        if facts.steps.isEmpty {
            switch read?.answer {
            case nil, .reading?: p.kind = .reading
            case .none?: p.kind = .none
            case .notFound?: p.kind = .unread("This run is not among the newest ones on Bitbucket."); p.last = nil
            case .failed(let why)?:
                p.kind = .unread(why)
                if facts.state == .running { p.last = "It was running when it was last read. That may be out of date." }
            case .ready?: p.kind = .unread("Bitbucket lists no steps for this run.")
            }
            return p
        }
        let sum = facts.steps.compactMap(\.seconds).reduce(0, +)
        let over = facts.state != .running
        if over, sum > 0 { p.total = time(sum) }
        // The judged cause is about the run on screen, or it is not shown.
        let judged = i.record?.phase == .done && !i.outdated ? i.record?.mergeGate?.ci.flatMap { $0.covers(facts) ? $0 : nil } : nil
        p.steps = facts.steps.map { step in
            let time = step.seconds.map(Self.time)
            let words: String = switch step.state {
            case .passed: time ?? "Passed"
            case .failed: time.map { "Failed after \($0)" } ?? "Failed"
            case .stopped: time.map { "Stopped after \($0)" } ?? "Stopped"
            case .running: (held?.steps[safe: step.id] ?? read?.steps[safe: step.id])?.startedAt.map { "Running for \(PageAge.short(max(0, i.now - $0)))" } ?? "Running"
            case .waiting: "Waiting"
            case .notRun: "Did not run"
            }
            return .init(id: step.id, name: step.name, state: step.state, time: words, seconds: step.seconds,
                         failure: step.state == .failed ? failure(i, step, judged, log: logURL(p.url, (read?.steps[safe: step.id] ?? held?.steps[safe: step.id])?.id)) : nil)
        }
        if facts.state == .passed { p.kind = .passed; p.note += (ago.isEmpty ? " " : ", ") + "\(PageAge.count(facts.steps.count, "step"))" + (sum > 0 ? " in \(Self.time(sum))" : "") }
        else { p.kind = .steps }
        if facts.state == .running { p.printed = held?.logLine }
        return p
    }

    /// The step's page, where Bitbucket shows its log.
    private static func logURL(_ run: URL?, _ step: String?) -> URL? {
        guard let run, run.path.contains("/pipelines/results/"), let step, let id = step.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-"))) else { return nil }
        return URL(string: run.absoluteString + "/steps/" + id)
    }

    /// As many failed tests as the box names; the rest are counted.
    static let shownTests = 6

    private static func failure(_ i: Input, _ step: PipelineFacts.Step, _ judged: ReviewCI?, log: URL?) -> Pipeline.Failure {
        var f = Pipeline.Failure(tests: Array(step.tests.prefix(shownTests)), lines: step.lines, log: log)
        if step.failedTests > 0 { f.count = step.failedTests == 1 ? "1 test failed" : "\(step.failedTests) tests failed" }
        f.more = f.tests.isEmpty ? 0 : step.failedTests - f.tests.count
        if step.unnamed { f.over = step.lines.isEmpty ? "The log doesn\u{2019}t name the failing test." : "The log doesn\u{2019}t name the failing test. Its last lines:" }
        if let judged, let cause = judged.judgedCause {
            let why = judged.causeReason.map(ReviewSuggestion.lower)
            switch cause {
            case .thisPR: f.cause = .related; f.causeText = why.map { "Looks related: \($0)" } ?? "Looks related to this PR"
            case .notThisPR: f.cause = .unrelated; f.causeText = why.map { "Looks unrelated: \($0)" } ?? "Looks unrelated to this PR"
            case .unknown: f.cause = .unknown; f.causeText = why.map { "Cause not known: \($0)" } ?? "The review could not tell the cause"
            }
        } else if i.record?.phase == .done, !i.outdated {
            f.cause = .unknown; f.causeText = "The review did not check the cause"
        }
        // Only what really ran on the target branch: the same step in the run the app holds, else the review's own look.
        let target = i.pr.destination ?? "The target"
        if let run = i.targetRun, let same = run.steps.first(where: { $0.name == step.name }), let at = run.completedAt ?? same.completedAt {
            if same.state == .failed { f.main = "\(target) fails at this step too, last at \(DKSource.clock(at))" }
            else if same.state == .succeeded { f.main = "\(target) passed this step at \(DKSource.clock(at))" }
        }
        if f.main == nil, let passed = judged?.targetPassed {
            let at = judged?.targetAt.map { " at \(DKSource.clock($0.timeIntervalSince1970))" } ?? ""
            f.main = passed ? "The last pipeline on \(target) passed\(at)" : "The last pipeline on \(target) failed too\(at)"
        }
        if f.lines.isEmpty, f.tests.isEmpty, f.over == nil {
            f.note = i.run?.noLog == true ? "The log couldn\u{2019}t be read" : i.run == nil || i.run?.answer == .reading ? "Reading the log" : "The log names no error"
        }
        return f
    }

    // MARK: The review

    private static func review(_ i: Input, own: Bool) -> Review {
        var r = Review(own: own)
        r.start = own ? "Review my PR" : "Start review"
        if i.pr.ref.id < 0 { r.start = "Review this branch" }
        if let attempt = i.attempt, i.record?.isActive != true {
            r.attempt = attempt.phase == .failed ? "The last try failed: \(attempt.error ?? "it did not finish")" : "The last try was stopped"
        }
        if case .previousRunning(let running, let restarts) = i.queue {
            r.kind = .running(ReviewQueueRules.newCommitLine(newHead: i.pr.head ?? running.head, restarts: restarts))
            r.stopRunning = "Stop review of \(running.head.prefix(7))"
            r.cancel = "Skip \(i.pr.head.map { String($0.prefix(7)) } ?? "new commit")"
            return r
        }
        switch i.record?.phase {
        case nil: r.kind = .notReviewed
        case .cancelled?: r.kind = .cancelled
        case .failed?: r.kind = .failed(i.record?.error ?? "It did not finish.")
        case .queued?:
            r.kind = .queued(i.queue.behindText ?? "It starts on its own and can take several minutes.")
            r.cancel = "Skip new commit"
        case .reviewing?:
            // For how long stands in the sky.
            let steps = i.progress.map { p in p.reviewers.isEmpty ? p.current?.title ?? "" : "\(p.reviewersDone) of \(PageAge.count(p.reviewersTotal, "reviewer")) done" }
            r.kind = .running(steps ?? "")
            r.cancel = "Stop review"
        case .done?:
            guard i.record?.verdict != nil else { r.kind = .noFiles; return r }
            r.kind = .ready
            let cards = i.cards.filter { $0.status != .fixed && $0.resolved != true }
            r.findings = cards.sorted { rank($0.severity) < rank($1.severity) }.map { card in
                let words = card.title?.isEmpty == false ? (card.title ?? "", card.body) : split(card.body)
                let base = i.pr.url?.absoluteString
                return Finding(id: card.id, title: plain(words.0), body: plain(words.1, under: words.0), place: card.path.map { p in (p as NSString).lastPathComponent + (card.line.map { ":\($0)" } ?? "") },
                               url: card.path.flatMap { path in base.flatMap { URL(string: BitbucketLinks.lineURL(prURL: $0, path: path, line: card.line)) } },
                               must: card.severity == .blocking, tag: card.severity == .preExisting ? "Was there before" : card.unchecked == true ? "Not checked" : nil,
                               on: own ? card.done == true : card.include, posted: card.isPosted)
            }
            let must = r.findings.filter(\.must).count, rest = r.findings.count - must
            r.counts = [must > 0 ? "\(must) must change" : nil, rest > 0 ? (must > 0 ? "\(rest) small" : PageAge.count(rest, "small comment")) : nil].compactMap { $0 }.joined(separator: ", ")
            if !own {
                let pending = PostPlan.pending(i.cards), blocked = PostPlan.blocked(i.cards)
                if !pending.isEmpty { r.post = "Post \(PageAge.count(pending.count, "comment"))" }
                r.canPost = !pending.isEmpty && blocked.isEmpty && !i.posting && i.acting == nil
                let done = i.cards.filter(\.isPosted).count
                r.postNote = i.posting ? "Posting" : !blocked.isEmpty ? "\(PageAge.count(blocked.count, "comment")) can\u{2019}t go out as written. Open Edit."
                    : pending.isEmpty ? (done > 0 ? "\(PageAge.count(done, "comment")) posted" : "No comment is switched on.") : "Nothing is posted until you confirm."
            }
        }
        return r
    }

    private static func rank(_ s: CommentSeverity) -> Int { switch s { case .blocking: 0; case .shouldFix: 1; case .nit: 2; case .preExisting: 3 } }

    /// A card without a title: its first sentence stands in.
    static func split(_ body: String) -> (String, String) {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let end = text.firstIndex(where: { $0 == "\n" || $0 == "." }), text.index(after: end) < text.endIndex, text[text.index(after: end)].isWhitespace || text[end] == "\n" else { return (text, "") }
        return (String(text[..<end]), text[text.index(after: end)...].trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// A comment as it reads on the page: no Markdown marks, no empty lines, and no first line that only says the title again.
    /// What gets posted, and what Edit shows, stays as written.
    static func plain(_ text: String, under title: String? = nil) -> String {
        let bare = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        var lines = bare.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let title, let first = lines.first {
            let name = plain(title).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            let line = first.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            if !name.isEmpty, line.hasSuffix(name), line.count - name.count <= 24 { lines.removeFirst() }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Behind a click

    private static func details(_ i: Input) -> Details {
        var d = Details()
        d.files = i.changes.map { $0.filesRead ? .ready : .unread } ?? (i.changesUnread ? .unread : .reading)
        d.commits = i.changes.map { $0.commitsRead ? .ready : .unread } ?? (i.changesUnread ? .unread : .reading)
        if let c = i.changes {
            d.fileRows = c.files.map { f in
                let path = f.path as NSString
                let tag: String? = switch f.change.lowercased() { case "added", "new", "a": "New"; case "removed", "deleted", "d": "Deleted"; case "renamed", "r": "Renamed"; default: nil }
                return FileRow(id: f.path, name: path.lastPathComponent, folder: path.deletingLastPathComponent, tag: tag, added: f.added, removed: f.removed)
            }
            d.added = c.added; d.removed = c.removed; d.moreFiles = c.moreFiles; d.moreCommits = c.moreCommits
            d.commitRows = c.commits.map { CommitRow(id: $0.hash, title: $0.title, when: $0.when) }
        }
        d.reviewers = i.pr.reviewers.enumerated().map { n, p in
            switch p.review {
            case .approved: Reviewer(id: n, name: p.person.name, word: "Approved", tone: .done)
            case .changesRequested: Reviewer(id: n, name: p.person.name, word: "Asked for changes", tone: .failed)
            case .none: Reviewer(id: n, name: p.person.name, word: "No answer yet", tone: .idle)
            }
        }
        d.approvals = i.pr.reviewers.filter { $0.review == .approved }.count
        d.source = i.pr.source ?? ""; d.target = i.pr.destination ?? ""
        d.commit = i.pr.head.map { String($0.prefix(7)) } ?? ""
        d.replies = i.replies; d.hasRequest = i.pr.ref.id > 0
        return d
    }
}

extension ReviewSuggestion {
    /// The title inside another sentence: "Suggests: approve" becomes "approve".
    static func plain(_ title: String) -> String { lower(title.replacingOccurrences(of: "Suggests: ", with: "")) }
}

private extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }

// MARK: The list at the left

extension PullRequestDetailState {
    struct SideRow {
        var pr: PullRequest
        var group: SidebarGroup?
        var record: ReviewRecord?, outdated = false, replies = 0, step: String?, pinned = false, isBranch = false
        /// Its repository has no copy on this Mac: it cannot be reviewed here, a click opens it in Bitbucket.
        var isElsewhere = false
    }

    /// What needs me (`needs`: the ids `WorkCounts` counts, so the number is the one on the Pull requests page, pinned ones
    /// included), what is mine to look at but not ready, what waits on others. The ones opened long ago stand behind "Show".
    static func side(_ rows: [SideRow], needs counted: Set<String>, pins: [String], selected: String?, query: String, now: Double) -> Side {
        var side = Side(selected: selected, query: query.trimmingCharacters(in: .whitespaces))
        var needs: [Item] = [], notReady: [Item] = [], waits: [Item] = [], pinned: [String: Item] = [:], first: [String: Item] = [:]
        for row in rows {
            let item = item(row)
            if counted.contains(row.pr.id) { if row.pinned { first[row.pr.id] = item } else { needs.append(item) }; continue }
            if row.pinned { pinned[row.pr.id] = item; continue }
            if side.query.isEmpty, !row.isBranch, let at = row.pr.openedAt ?? Optional(row.pr.updatedAt), now - at >= ReviewRule.days * 86_400, row.pr.id != selected { side.old.append(item); continue }
            if isMine(row) { notReady.append(item) } else { waits.append(item) }
        }
        needs = pins.compactMap { first[$0] } + needs
        let kept = pins.compactMap { pinned[$0] }
        if side.query.isEmpty {
            side.groups = [Group(title: "Pinned", items: kept), Group(title: "Yours to fix or review", items: needs), Group(title: "Not ready yet", items: notReady), Group(title: "Waiting on others", items: waits)].filter { !$0.items.isEmpty }
        } else {
            let hits = kept + needs + notReady + waits
            side.groups = hits.isEmpty ? [] : [Group(title: "Matches", items: hits)]
        }
        return side
    }

    /// Not counted, and still nobody else's move: tests that did not pass yet, a new reply, new commits after my answer,
    /// changes asked for on mine, a branch review.
    static func isMine(_ row: SideRow) -> Bool {
        if row.isBranch { return row.record?.isActive != true }
        if row.pr.role == .mine { return row.pr.build?.state == .failed || !row.pr.changesRequestedBy.isEmpty }
        return row.group == .needsYou
    }

    static func item(_ row: SideRow) -> Item {
        let pr = row.pr, words = line(row)
        return Item(id: pr.id, title: pr.title, line: words.0, tone: words.1, pinned: row.pinned, canPin: !row.isBranch && !row.isElsewhere, url: row.isBranch ? nil : pr.url)
    }

    /// A few words on where it stands, and the mark in front.
    static func line(_ row: SideRow) -> (String, DKTone) {
        let pr = row.pr, record = row.record, build = pr.build?.state
        if row.isElsewhere { return ("Opens in Bitbucket", .idle) }
        if record?.phase == .reviewing { return ("Reviewing", .working) }
        if record?.phase == .queued { return ("Waiting to be reviewed", .working) }
        if row.replies > 0 { return (PageAge.count(row.replies, "new reply", "new replies"), .waiting) }
        if row.isBranch { return record?.phase == .done ? ("Reviewed, for you only", .done) : record?.phase == .failed ? ("The review failed", .failed) : ("Branch, not reviewed", .idle) }
        if pr.myReview == .approved, !row.outdated { return ("You approved", .done) }
        if pr.myReview == .changesRequested, !row.outdated { return ("Author is fixing", .idle) }
        if build == .failed { return ((row.step ?? "Pipeline") + " failed", .failed) }
        if build?.isActive == true { return ("Tests are running", .working) }
        if pr.role == .mine {
            if !pr.changesRequestedBy.isEmpty { return ("Changes asked for", .waiting) }
            let left = pr.approvalsNeeded - pr.approvals
            return left <= 0 ? ("Approved", .done) : left == 1 ? ("Needs one approval", .idle) : ("Needs \(left) approvals", .idle)
        }
        if pr.isDraft { return ("Draft", .idle) }
        if record?.phase == .failed { return ("The review failed", .failed) }
        guard record?.phase == .done else { return ("Not reviewed", .idle) }
        if row.outdated { return ("New commits since the review", .waiting) }
        if build == nil { return ("Reviewed, no pipeline", .idle) }
        return build == .succeeded ? ("Reviewed, tests passed", .done) : ("Reviewed, tests stopped", .idle)
    }
}
