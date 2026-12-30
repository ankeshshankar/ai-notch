import AppKit
import NotchCore
import ReviewCore
import SwiftUI

// Pull requests on screen: one list, the PRs section with every open pull request, Mine | To
// review (plus the Board, in BoardViews). The PRs chip and its hover card open it, and a
// session's link jumps to its row. The data is ReviewStore's.

/// A row's state at a glance: review requested (and by whom), approvals x/y, changes requested,
/// new comments, the build as a dot, draft.
struct PRStatusGlyphs: View {
    var pr: PullRequest
    /// One I review: the review state is the row's badge, the new-comments marker is quiet.
    var compact = false

    var body: some View {
        HStack(spacing: 8) {
            if pr.needs.contains(.reviewRequested), !compact {
                glyph("hourglass", "Review" + (pr.requester.map { " · \($0.name)" } ?? ""), Palette.waiting)
                    .help("\(pr.requester?.name ?? "The author") asked for your review")
            }
            if pr.approvalsNeeded > 0 {
                glyph("checkmark", "\(pr.approvals)/\(pr.approvalsNeeded)", pr.approvals > 0 ? Palette.done : Palette.ink3)
                    .help("Approvals: \(pr.approvals) of \(pr.approvalsNeeded)")
            }
            if !pr.changesRequestedBy.isEmpty {
                glyph("xmark", pr.changesRequestedBy.count == 1 ? pr.changesRequestedBy[0] : "\(pr.changesRequestedBy.count)", Palette.waiting)
                    .help("Changes requested by " + pr.changesRequestedBy.joined(separator: ", "))
            }
            if pr.newComments > 0 {
                glyph("bubble.left.fill", "\(pr.newComments) new", compact ? Palette.ink3 : Palette.ink2)
                    .help("\(pr.newComments) new comment\(pr.newComments == 1 ? "" : "s") since you last looked")
            }
            if let build = pr.build {
                HStack(spacing: 3) {
                    Circle().fill(Self.color(build.state)).frame(width: 6, height: 6)
                    if build.state == .failed {
                        Text("build failed").font(Typo.body(.medium)).foregroundStyle(Palette.failed)
                    }
                }
                .fixedSize()
                .help("Build: \(build.state.rawValue)")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Build \(build.state.rawValue)")
            }
            if pr.isDraft {
                Text("Draft").font(Typo.body(.medium)).foregroundStyle(Palette.ink3)
            }
        }
        .lineLimit(1)
    }

    private func glyph(_ icon: String, _ text: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(Typo.label(.semibold)).decorative()
            Text(text).font(Typo.body(.medium, digits: true))
        }
        .foregroundStyle(color)
        .fixedSize()
    }

    static func color(_ state: BuildState) -> Color {
        switch state {
        case .failed: return Palette.failed
        case .running, .queued: return Palette.running
        case .succeeded: return Palette.done
        default: return Palette.ink3
        }
    }
}

/// The rows' right-click menu: mute, mark seen, open.
struct PRMenu: View {
    var pr: PullRequest
    @ObservedObject var reviews: ReviewStore
    var open: () -> Void

    var body: some View {
        Button(reviews.isMuted(pr) ? "Unmute this pull request" : "Mute this pull request") { reviews.toggleMute(pr) }
        Button("Mark seen") { reviews.markRowSeen(pr) }
        if PRReviewStore.supports(pr) {
            Divider()
            Button("Open the review") { PRReviewWindowController.shared.openPullRequest(id: pr.id) }
            let auto = reviews.autoReview
            let phase = auto.record(for: pr)?.record.phase
            if phase == .queued || phase == .reviewing {
                Button("Cancel review") { auto.cancel(pr) }
            } else {
                Button(phase == nil ? "Review now" : "Re-review") { auto.reviewNow(pr) }
            }
            if let found = auto.record(for: pr), let url = auto.reportURL(found.record) {
                Button("View report") { NSWorkspace.shared.open(url) }
            }
        }
        Divider()
        Button("Open on bitbucket.org", action: open)
    }
}

/// How the counts read: "25 pull requests to look at, 3 ready for your decision". Not "need you": that is the one
/// shared number (`WorkCounts`), and this one also has the user's own with comments or conflicts in it.
enum PRCounts {
    static func look(_ count: Int) -> String { "\(count) pull request\(count == 1 ? "" : "s") to look at" }
    static func text(need: Int, ready: Int) -> String {
        look(need) + (ready > 0 ? ", \(ready) ready for your decision" : "")
    }
}

/// Every open pull request, Mine | To review, across the full width like Usage. A row opens on
/// the web (a pull request I review opens its review); Details shows its branches, reviews, tasks and build, and reads its merge checks once.
struct PullRequestsPanel: View {
    @ObservedObject var reviews: ReviewStore
    @ObservedObject var controller: NotchController
    var now: Double
    @State private var detailId: String?
    @State private var merge: [String: MergeState] = [:]
    /// The row a session's link asked for: ringed for a moment.
    @State private var highlighted: String?

    enum MergeState: Equatable { case loading, loaded(PRMergeability), unknown }

    var body: some View {
        ScrollViewReader { proxy in
            content
                .onAppear { focus(proxy) }
                .onChange(of: controller.focusedPullRequest) { focus(proxy) }
        }
    }

    /// A session's link (or the Board's) asked for this pull request: open its details, scroll to it, ring it.
    private func focus(_ proxy: ScrollViewProxy) {
        guard let id = controller.focusedPullRequest else { return }
        controller.focusedPullRequest = nil
        guard let pr = (reviews.mine + reviews.toReview).first(where: { $0.id == id }) else { return }
        withAnimation(Motion.reshape) { detailId = id; highlighted = id }
        if merge[id] == nil || merge[id] == .unknown { loadMerge(pr) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { withAnimation(Motion.reshape) { proxy.scrollTo(id, anchor: .center) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { if highlighted == id { withAnimation(Motion.ease(0.3)) { highlighted = nil } } }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: NotchSize.section) {
            HStack(spacing: 6) {
                if let status = reviews.status {
                    Text(status.text).font(Typo.subtitle()).foregroundStyle(Palette.ink3).lineLimit(1)
                    InfoMark(text: status.help)
                } else if !reviews.attention.isEmpty {
                    Text(PRCounts.look(reviews.attention.count)).font(Typo.subtitle(.medium)).foregroundStyle(Palette.waiting)
                }
                InfoMark(text: about)
                Spacer()
                PRRefreshButton(state: reviews.refresh, updatedAt: reviews.updatedAt, now: now, showsLabel: true) { reviews.refreshNow(repoKey: nil) }
            }
            group("Mine", reviews.mine)
            group("To review", reviews.toReviewSorted)
        }
    }

    private var about: String {
        "Your open pull requests and the ones waiting for your review, in the repositories of bitbucket in \(BuildsConfig.displayPath). Mine every 2 minutes, review lists every 10 (20 while a pipeline of yours runs), details only for what changed, merge checks only when you open Details. \(reviews.requestSummary.isEmpty ? "" : reviews.requestSummary + ".") Right-click a row to mute it or mark it seen. Pull requests you review are reviewed automatically (Claude, read only); the verdict shows on the row; click it to open the review, with the findings as comments to pick from, a chat about the review and Approve (only when it is safe, after a click and a confirm). Nothing is merged, and nothing is commented without your click and confirm."
    }

    private func group(_ title: String, _ prs: [PullRequest]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            PanelTitle(text: title, count: prs.count)
            if prs.isEmpty { Text(reviews.status == nil ? "None open" : "—").font(Typo.title()).foregroundStyle(Palette.ink3).frame(height: 28) }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(prs) { pr in
                    VStack(alignment: .leading, spacing: 0) {
                        if pr.id != prs.first?.id { PanelLine() }
                        row(pr)
                    }
                    .transition(Motion.listRow)
                }
            }
            .animation(Motion.reshape, value: prs.map(\.id))
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func row(_ pr: PullRequest) -> some View {
        let isOpen = detailId == pr.id
        let open = {
            guard let url = pr.url else { return }
            controller.collapse()
            SafeLink.open(url, for: .bitbucket)
        }
        // A pull request I review opens its review; the others open on Bitbucket.
        let click = {
            if PRReviewStore.supports(pr) {
                controller.collapse()
                PRReviewWindowController.shared.openPullRequest(id: pr.id)
            } else {
                open()
            }
        }
        let key = "pr-panel-" + pr.id
        return VStack(alignment: .leading, spacing: 4) {
        PRRowHover(key: key) { hovered in
        ZStack(alignment: .bottomTrailing) {
            Button(action: click) {
                PRPanelRowView(pr: pr, now: now, isMuted: reviews.isMuted(pr), isDetailed: isOpen, merge: merge[pr.id], stage: reviews.stages[pr.id], review: reviews.autoReview)
                    .contentShape(Rectangle())
            }
            .buttonStyle(RowButtonStyle(hoverKey: key))
            .help(PRReviewStore.supports(pr) ? "Open the review" : "Open on bitbucket.org")
            .contextMenu { PRMenu(pr: pr, reviews: reviews, open: open) }

            HStack(spacing: 6) {
            if hovered || (PRRowActions.pinned && reviews.toReviewSorted.first?.id == pr.id), !isOpen { PRRowActions(pr: pr, reviews: reviews, stage: reviews.stages[pr.id], controller: controller) }
            Button {
                withAnimation(Motion.reshape) { detailId = isOpen ? nil : pr.id }
                if !isOpen, merge[pr.id] == nil || merge[pr.id] == .unknown { loadMerge(pr) }
            } label: {
                MoreWords(text: isOpen ? "Less" : "Details", open: isOpen)
            }
            .buttonStyle(.plain)
            .ax(isOpen ? "Hide details" : "Show details", value: pr.title)
            }
            .padding(.bottom, 2)
        }
        .overlay(RoundedRectangle(cornerRadius: NotchSize.control, style: .continuous).strokeBorder(Palette.ink, lineWidth: highlighted == pr.id ? 1.5 : 0).padding(.horizontal, -8).allowsHitTesting(false))
        }
        }
        .id(pr.id)
    }

    /// Merge checks, read once when Details opens (one request).
    private func loadMerge(_ pr: PullRequest) {
        merge[pr.id] = .loading
        let id = pr.id
        Task { @MainActor in
            let result = await reviews.mergeability(for: pr)
            merge[id] = result.map { .loaded($0) } ?? .unknown
        }
    }
}

/// A row of the pull requests panel, two lines: the title and one status badge, then which one it is and what is on it
/// at a glance (repository and number, author, approvals, new comments, build, age); with Details, the rest.
struct PRPanelRowView: View {
    var pr: PullRequest
    var now: Double
    var isMuted: Bool
    var isDetailed: Bool
    var merge: PullRequestsPanel.MergeState?
    /// Where a pull request I review stands (nil on mine).
    var stage: PRStage? = nil
    /// The automatic review's ledger on a row I review, for the badge.
    var review: PRReviewStore? = nil
    @ObservedObject private var progress = ReviewProgressCenter.shared

    var body: some View {
        let record = review?.record(for: pr)?.record
        let queue = record?.phase == .queued ? (review?.queueView(for: pr) ?? .plain) : .plain
        let badge = PRBadge.make(pr: pr, stage: stage, record: record, now: now, progress: record?.phase == .reviewing ? progress.progress[pr.ref.key] : nil, queue: queue)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // Nothing waits on you there: a step quieter. Details shows the whole title.
                Text(pr.title).font(Typo.title(.medium)).foregroundStyle(waits && !isMuted ? Palette.ink : Palette.ink2)
                    .lineLimit(isDetailed ? nil : 1).truncationMode(.tail).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if let badge { PRBadgeView(badge: badge).layoutPriority(1) }
            }
            HStack(spacing: 8) {
                Text(verbatim: pr.ref.label).font(Typo.body(digits: true)).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
                if isMuted {
                    Image(systemName: "bell.slash").font(Typo.label()).foregroundStyle(Palette.ink3).help("Muted").accessibilityLabel("Muted")
                }
                if pr.role == .reviewing {
                    Text(pr.author.name).font(Typo.body()).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.tail)
                }
                PRStatusGlyphs(pr: pr, compact: pr.role == .reviewing).layoutPriority(1)
                if pr.updatedAt > 0 {
                    Text(ago(now - pr.updatedAt)).font(Typo.body()).foregroundStyle(Palette.ink3).lineLimit(1).fixedSize()
                        .layoutPriority(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.trailing, 64)
            if isDetailed {
                details
                Color.clear.frame(height: 20)
            }
        }
        .padding(.vertical, 8)
        .reviewProgress(record: record, folder: record.flatMap { review?.folder(for: $0) })
    }

    private var waits: Bool { stage.map(\.needsMe) ?? pr.needsSomething }

    private var details: some View {
        var rows: [(String, String, Color)] = []
        if pr.source != nil || pr.destination != nil {
            rows.append(("Branch", "\(pr.source ?? "—") → \(pr.destination ?? "—")", Palette.ink2))
        }
        if pr.role == .reviewing { rows.append(("Author", pr.author.name, Palette.ink2)) }
        if !pr.participants.isEmpty {
            let reviews = pr.participants.map { p -> String in
                switch p.review {
                case .approved: return "\(p.person.name) ✓"
                case .changesRequested: return "\(p.person.name) ✕"
                case .none: return p.person.name
                }
            }
            rows.append(("Reviews", reviews.joined(separator: " · "), Palette.ink2))
        }
        rows.append(("Activity", "\(pr.taskCount) open task\(pr.taskCount == 1 ? "" : "s") · \(pr.commentCount) comment\(pr.commentCount == 1 ? "" : "s")" + (pr.newComments > 0 ? " (\(pr.newComments) new)" : ""), Palette.ink2))
        if let build = pr.build { rows.append(("Build", build.state.rawValue, build.state == .failed ? Palette.failed : Palette.ink2)) }
        switch merge {
        case .loading?: rows.append(("Merge", "checking…", Palette.ink3))
        case .loaded(let checks)?:
            if checks.checks.isEmpty {
                rows.append(("Merge", "no checks reported", Palette.ink3))
            } else if checks.canMerge {
                rows.append(("Merge", "can merge", Palette.done))
            } else {
                rows.append(("Merge", "blocked: " + checks.blocking.map { Self.checkName($0.name) }.joined(separator: ", "), Palette.waiting))
            }
        case .unknown?: rows.append(("Merge", "not known (no answer)", Palette.ink3))
        case nil: break
        }
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(rows, id: \.0) { row in
                HStack(alignment: .top, spacing: 8) {
                    Text(row.0).font(Typo.body()).foregroundStyle(Palette.ink3).frame(width: 56, alignment: .leading)
                    Text(row.1).font(Typo.body()).foregroundStyle(row.2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NotchInk().raised, in: .rect(cornerRadius: NotchSize.control, style: .continuous))
        .padding(.top, 4)
    }

    /// "minimum_approvals" → "minimum approvals".
    static func checkName(_ name: String) -> String { name.replacingOccurrences(of: "_", with: " ") }
}

// MARK: A session's pull request

/// The line along a session row's bottom: "PR #123 · build failed", which jumps to its row in the PRs section,
/// and "Send to agent" when there is feedback to act on. Sending only reads the pull request and
/// hands text over; nothing is approved, merged or commented from here.
struct SessionPRLine: View {
    var controller: NotchController
    @ObservedObject var links: SessionPRStore
    var session: SessionState
    var pr: PullRequest

    var body: some View {
        let tone = PRLine.tone(pr)
        let color: Color = tone == .bad ? Palette.failed : tone == .attention ? Palette.waiting : tone == .good ? Palette.done : Palette.ink3
        HStack(spacing: 8) {
            Button {
                // Jumps to the pull request's row in the PRs section; the row opens it on the web.
                withAnimation(Motion.reshape) {
                    controller.focusedPullRequest = pr.id
                    controller.openPanel = NotchController.pullRequestsPanel
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.pull").font(Typo.label(.semibold)).decorative()
                    Text(PRLine.text(pr)).font(Typo.body(.medium)).lineLimit(1).truncationMode(.tail)
                }
                .foregroundStyle(color).frame(height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(pr.title). Shows it in the pull requests list.")
            .ax("Pull request \(pr.ref.id)", value: PRLine.text(pr), hint: "Shows it in the pull requests list")
            if let notice = links.notices[session.id] {
                Text(notice).font(Typo.body(.medium)).foregroundStyle(Palette.done).lineLimit(1).truncationMode(.tail)
            } else if !pr.feedbackKinds.isEmpty {
                Button { links.send(session) } label: {
                    Label("Send to agent", systemImage: links.sending.contains(session.id) ? "ellipsis" : "paperplane")
                }
                .buttonStyle(NotchGlass()).controlSize(.small)
                .disabled(links.sending.contains(session.id))
                .help(session.phase != .idle && AgentControls.kind(of: session) == .hooked
                      ? "Reads the failed build's log and the new comments and hands them to Claude as a note for its next step."
                      : "Reads the failed build's log and the new comments and copies them as a short brief; the chat's window comes forward to paste it into.")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}


// MARK: Status badge and hover actions

/// The one status a row shows, on its right: a short word and a number, one colour per state.
struct PRBadge: Equatable {
    var text: String
    var symbol: String
    var color: Color
    var help: String

    /// "now", "3m", "2h", "4d".
    static func short(_ seconds: Double) -> String {
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        if seconds < 86_400 { return "\(Int(seconds / 3600))h" }
        return "\(Int(seconds / 86_400))d"
    }

    /// Nil for one of mine (its glyphs say it) and for one with nothing to say.
    static func make(pr: PullRequest, stage: PRStage?, record: ReviewRecord?, now: Double, progress: ReviewProgress? = nil, queue: PRQueueView = .plain) -> PRBadge? {
        guard let stage else { return nil }
        switch stage {
        case .ready(let verdict, let findings, let followUp, let commits):
            let comments = findings.blocking + findings.shouldFix + findings.preExisting + findings.nits
            let tone = verdict == .approve ? Palette.done : Palette.waiting
            let text: String
            if followUp {
                text = commits.map { "Follow-up · \($0) new commit\($0 == 1 ? "" : "s")" } ?? "Follow-up · ready"
            } else if verdict == .requestChanges {
                text = "Ready · Request changes"
            } else {
                text = comments > 0 ? "Ready · \(comments) comment\(comments == 1 ? "" : "s")" : "Ready · Approve"
            }
            let what = verdict == .approve ? "Claude would approve" : "Claude would request changes"
            return PRBadge(text: text, symbol: verdict == .approve ? "checkmark.seal" : "xmark.seal", color: followUp ? Palette.running : tone,
                           help: "\(followUp ? "The follow-up review is done" : "The review is done"): \(what)" + (comments > 0 ? ", \(findings.text)" : "") + ". Nothing is posted until you decide.")
        case .reviewing(let followUp, let since):
            if record?.phase == .queued {
                if case .previousRunning(_, let restarts) = queue, let text = queue.previousCommitText {
                    return PRBadge(text: text, symbol: "ellipsis", color: Palette.running, help: ReviewQueueRules.newCommitLine(newHead: record?.head ?? "", restarts: restarts))
                }
                return PRBadge(text: "Queued", symbol: "clock", color: Palette.ink3, help: queue.behindText ?? "Waits for the review in progress; one runs at a time.")
            }
            if let progress, let quiet = progress.quietSeconds(now: now, since: since) {
                return PRBadge(text: "Reviewing \u{00B7} quiet \(short(Double(quiet)))", symbol: "pause.circle", color: Palette.waiting,
                               help: "Nothing written for \(short(Double(quiet))). A very large pull request can be slow. Open it to stop or restart the review.")
            }
            var age = since.map { " · " + short(max(0, now - $0)) } ?? ""
            // "Reviewing · 4m · 3/9": the run's own steps, once the folder says anything.
            if let progress, progress.current?.id != "reading" || progress.shortCount != nil {
                let suffix = progress.suffix(elapsed: since.map { max(0, now - $0) })
                if !suffix.isEmpty { age = " · " + suffix }
            }
            return PRBadge(text: (followUp ? "Follow-up" : "Reviewing") + age, symbol: "ellipsis", color: Palette.running,
                           help: followUp ? "Claude is checking the new commits against the earlier findings." : "Claude is reviewing this pull request (read only).")
        case .newCommits:
            return PRBadge(text: "Follow-up · new commits", symbol: "arrow.triangle.2.circlepath", color: Palette.running,
                           help: "New commits since your decision. Open it to run a follow-up review.")
        case .asked:
            if record?.phase == .failed { return PRBadge(text: "Review failed", symbol: "exclamationmark.triangle", color: Palette.failed, help: record?.error ?? "The review did not finish.") }
            return PRBadge(text: "To review", symbol: "hourglass", color: Palette.ink2, help: "\(pr.author.name) asked for your review.")
        case .posted:
            return PRBadge(text: "Posted", symbol: "paperplane", color: Palette.ink2, help: "You posted from the review. Bitbucket does not show your decision yet.")
        case .waitingAuthor:
            return PRBadge(text: "Waiting on author", symbol: "person", color: Palette.ink3, help: "You asked for changes and nothing was pushed since.")
        case .approvedByMe:
            return PRBadge(text: "Approved by you", symbol: "checkmark", color: Palette.done, help: "You approved and nothing was pushed since.")
        case .draft:
            return PRBadge(text: "Draft", symbol: "pencil", color: Palette.ink3, help: "A draft waits for the author.")
        }
    }
}

struct PRBadgeView: View {
    var badge: PRBadge

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: badge.symbol).font(Typo.label(.semibold)).decorative()
            Text(badge.text).font(Typo.body(.medium, digits: true)).lineLimit(1)
        }
        .foregroundStyle(badge.color)
        .fixedSize()
        .help(badge.help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Status: \(badge.text)")
        .accessibilityHint(badge.help)
    }
}

/// Hover over a row, from the notch's pointer tick (HoverHub) or, outside the notch, onHover.
struct PRRowHover<Content: View>: View {
    var key: String
    @Environment(\.hoverHub) private var hub
    @State private var isHovered = false
    @ViewBuilder var content: (Bool) -> Content

    var body: some View {
        if let hub {
            HoverZone(hub: hub, key: key) { content($0) }
        } else {
            content(isHovered).onHover { isHovered = $0 }
        }
    }
}

/// The buttons a row shows under the pointer: the review, Approve (only when Claude's verdict
/// is approve, the write token is there and the gate is open; it opens the review on its
/// confirm, nothing is posted from here) and bitbucket.org.
struct PRRowActions: View {
    var pr: PullRequest
    var reviews: ReviewStore
    /// Watched, so Approve appears when the write-token check answers.
    @ObservedObject private var auto: PRReviewStore
    var stage: PRStage?
    var controller: NotchController
    init(pr: PullRequest, reviews: ReviewStore, stage: PRStage?, controller: NotchController) {
        self.pr = pr
        self.reviews = reviews
        self.stage = stage
        self.controller = controller
        _auto = ObservedObject(wrappedValue: reviews.autoReview)
    }
    /// `--preview --prs-row-hover`: the first row of the main view shows them, for a screenshot.
    static let pinned = CommandLine.arguments.contains("--preview") && CommandLine.arguments.contains("--prs-row-hover")

    /// Whether Approve is offered on a row.
    static func offersApprove(stage: PRStage?, hasWriteToken: Bool, gateAllows: Bool) -> Bool {
        if case .ready(.approve, _, _, _)? = stage { return hasWriteToken && gateAllows }
        return false
    }

    var body: some View {
        let supports = PRReviewStore.supports(pr)
        let approve = Self.offersApprove(stage: stage, hasWriteToken: auto.hasWriteToken, gateAllows: auto.gate(.approve, for: pr).isAllowed)
        HStack(spacing: 4) {
            if supports {
                button("doc.text.magnifyingglass", "Open review", "Open the review") {
                    controller.collapse()
                    PRReviewWindowController.shared.openPullRequest(id: pr.id)
                }
            }
            if approve {
                button("checkmark", "Approve", "Opens the review window on the Approve confirm; nothing is sent until you confirm there", tint: Palette.done) {
                    controller.collapse()
                    PRReviewWindowController.shared.openPullRequest(id: pr.id, confirm: .approve)
                }
            }
            if let url = pr.url {
                button("arrow.up.right.square", "Open on Bitbucket", "Open on bitbucket.org") {
                    controller.collapse()
                    SafeLink.open(url, for: .bitbucket)
                }
            }
        }
        .background(Color(nsColor: Palette.graphiteNS), in: .rect(cornerRadius: 6, style: .continuous))
        .onAppear { if supports { auto.refreshWriteToken() } }
    }

    private func button(_ symbol: String, _ label: String, _ help: String, tint: Color = Palette.ink2, action: @escaping () -> Void) -> some View {
        NotchHover(key: "pr:\(label):\(pr.id)") { over in
            Button(action: action) {
                Image(systemName: symbol).font(Typo.body(.medium)).foregroundStyle(tint)
                    .frame(width: 24, height: 24)
                    .background(over ? NotchInk().pressed : NotchInk().hover, in: .rect(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .help(help)
        .ax(label, value: "\(pr.ref.repo) \(pr.ref.id)", hint: help)
    }
}

extension PullRequestRef {
    /// "acme-api #3524": a plain number, never "3,524" (a Text built from an Int groups digits).
    var label: String { "\(repo) #\(id)" }
}

/// The manual Refresh: an arrow that spins while the lists are read, disabled for 60 s after.
/// `updatedAt` (when given) adds a muted "Updated 2m ago" label; the tooltip carries the same.
struct PRRefreshButton: View {
    @ObservedObject var state: PRRefreshState
    var updatedAt: Double = 0
    var now: Double = Date().timeIntervalSince1970
    var showsLabel = false
    var action: () -> Void

    var body: some View {
        let updated = updatedAt > 0 ? "Updated \(ago(max(0, now - updatedAt)))" : nil
        let help = [state.help(cooldown: state.cooling), state.refreshing || state.note != nil ? nil : updated].compactMap { $0 }.joined(separator: " · ")
        HStack(spacing: 4) {
            if showsLabel, let updated, state.note == nil {
                Text(updated).font(Typo.body()).foregroundStyle(Palette.ink3).lineLimit(1)
            } else if showsLabel, let note = state.note {
                Text(note).font(Typo.body()).foregroundStyle(Palette.waiting).lineLimit(1)
            }
            Button(action: action) {
                ZStack {
                    if state.spinning {
                        Spinner(color: adaptiveNS(light: gray(0, 0.58), dark: gray(1, 0.5)), size: 11)
                    } else {
                        Image(systemName: "arrow.clockwise").font(Typo.label(.semibold)).foregroundStyle(state.cooling ? Palette.ink3.opacity(0.5) : Palette.ink3)
                    }
                }
                .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(state.spinning || state.cooling)
            .help(help)
            .ax("Refresh pull requests", value: help)
        }
    }
}
