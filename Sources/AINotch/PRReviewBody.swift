import AppKit
import ReviewCore
import SwiftUI

// The review body, drawn with native controls: merge gate, Claude's summary, replies, existing comments,
// suggested comments (one row each, a switch for Add), the bottom bar and the chat composer.

// MARK: Severity and follow-up words

extension CommentSeverity {
    var symbol: String {
        switch self {
        case .blocking: "xmark.octagon.fill"
        case .shouldFix: "exclamationmark.triangle.fill"
        case .preExisting: "clock.arrow.circlepath"
        case .nit: "circle"
        }
    }

    var tint: Color {
        switch self {
        case .blocking: .red
        case .shouldFix: .yellow
        case .preExisting: .orange
        case .nit: .secondary
        }
    }
}

struct SeverityLabel: View {
    var severity: CommentSeverity
    var body: some View {
        Label { Text(severity.label).foregroundStyle(severity.tint) } icon: {
            Image(systemName: severity.symbol).symbolRenderingMode(.hierarchical).foregroundStyle(severity.tint)
        }
        .font(.subheadline.weight(.semibold))
    }
}

/// "Fixed" / "Still open" / "Unclear": what the follow-up found about a comment.
struct PRFollowUpBadge: View {
    var status: FollowUpStatus
    var reason: String?

    private var look: (String, Color) {
        switch status {
        case .fixed: ("checkmark.circle.fill", .green)
        case .stillOpen: ("circle", .secondary)
        case .unclear: ("questionmark.circle", .secondary)
        case .unconfirmed: ("questionmark.circle", .yellow)
        }
    }

    var body: some View {
        Label(status.badge, systemImage: look.0)
            .symbolRenderingMode(.hierarchical)
            .labelStyle(TintedIconLabel(color: look.1))
            .font(.subheadline).foregroundStyle(.secondary)
            .help(reason ?? "")
            .ax("Follow-up: \(status.badge)", value: reason ?? "")
    }
}

// MARK: Merge gate

/// Ready to merge / Not ready / Needs your look, the reasons beside the facts behind them.
struct PRReviewGateBlock: View {
    var gate: GateFile
    var older: Bool
    @State private var open = false

    private var look: (symbol: String, color: Color) {
        switch gate.gate {
        case .ready: ("checkmark.circle.fill", .green)
        case .notReady: ("xmark.octagon.fill", .red)
        case .needsLook: ("eye.fill", .yellow)
        }
    }

    private func reasonLook(_ code: String) -> (String, Color) {
        switch gate.gate {
        case .notReady: ("xmark.octagon.fill", .red)
        case .needsLook: ("eye.fill", .yellow)
        case .ready: ("checkmark.circle.fill", .green)
        }
    }

    private func fact(_ key: String, _ value: String, color: Color = .primary, help: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(key).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).num().foregroundStyle(color).multilineTextAlignment(.trailing)
            if let help { InfoMark(text: help) }
        }
    }

    private var reasons: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(gate.shownReasons.enumerated()), id: \.offset) { _, reason in
                let look = reasonLook(reason.code)
                Label {
                    Text(reason.text + (reason.refs.isEmpty ? "" : " (\(reason.refs.joined(separator: ", ")))"))
                } icon: {
                    Image(systemName: look.0).symbolRenderingMode(.hierarchical).foregroundStyle(look.1)
                }
            }
            if gate.shownReasons.isEmpty {
                Label("No problems found", systemImage: "checkmark.circle.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.green)
            }
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let line = gate.filesLine {
                fact("Files read", line, color: gate.unreadCount > 0 ? .yellow : .primary,
                     help: (gate.coverage?.unread.isEmpty ?? true) ? nil : "Not read:\n" + (gate.coverage?.unread.joined(separator: "\n") ?? ""))
            }
            if let line = gate.pipelineLine { fact("Pipeline", line, color: gate.ci?.state == "red" ? .red : .primary) }
            if let line = gate.othersLine {
                fact("Others' open comments", line, color: gate.othersOpen.contains(where: \.isHard) ? .red : .yellow,
                     help: gate.othersOpen.map { "#\($0.id) \($0.author), \($0.severity)" }.joined(separator: "\n"))
            }
            if !gate.cannotVerify.isEmpty {
                fact("Not verified", "\(gate.cannotVerify.count)", color: gate.cannotVerify.contains(where: \.risky) ? .yellow : .primary,
                     help: gate.cannotVerify.map { "\($0.risky ? "Risky: " : "")\($0.path): \($0.what)" }.joined(separator: "\n"))
            }
            if let line = gate.nitsLine { fact("Nits", line) }
            let ran = gate.packChecks.filter { $0.state != "na" }
            if !ran.isEmpty {
                fact("Pack checks", "\(ran.count) ran", help: ran.map { "\($0.state): \($0.text)" }.joined(separator: "\n"))
            }
            if !gate.followUps.isEmpty {
                DisclosureGroup("Follow-ups (\(gate.followUps.count))", isExpanded: $open) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(gate.followUps.enumerated()), id: \.offset) { _, item in
                            Text("\(item.title)  \(item.location)")
                        }
                    }
                    .foregroundStyle(.secondary).padding(.top, 4)
                }
            }
        }
    }

    var body: some View {
        GroupBox {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 36) {
                    reasons.frame(maxWidth: .infinity, alignment: .topLeading)
                    facts.frame(width: 380, alignment: .topLeading)
                }
                .frame(minWidth: 640)
                VStack(alignment: .leading, spacing: 10) { reasons; Divider(); facts }
            }
            .padding(.vertical, 2)
        } label: {
            HStack {
                Label { Text(gate.gate.title).font(.headline) } icon: {
                    Image(systemName: look.symbol).symbolRenderingMode(.hierarchical).foregroundStyle(look.color)
                }
                if older { Text("\u{00B7} older commit").foregroundStyle(.secondary) }
                Spacer()
                Text("Merge gate").foregroundStyle(.secondary)
                InfoMark(text: "The review's merge gate. It only suggests: Approve and Request changes always ask first and name what is wrong. Problems that were there before the PR are listed but cap this at Needs your look. \(gate.deepCheck ? "A second, deeper check ran on this pull request." : "")")
            }
        }
    }
}

// MARK: Suggested comment row

private struct CheckOption: View {
    var title: String
    var on: Bool
    var help: String
    var set: (Bool) -> Void

    var body: some View {
        Toggle(title, isOn: Binding(get: { on }, set: set)).toggleStyle(.checkbox).help(help)
    }
}

struct PRCommentCard: View {
    var card: SuggestedComment
    @ObservedObject var session: PRChatSession
    var pr: PullRequest
    var own = false
    var focused = false
    @ObservedObject var model: PRReviewWindowModel
    @State private var draft = ""
    @State private var editing = false
    @FocusState private var textFocused: Bool

    var body: some View {
        let duplicate = session.duplicate(of: card)
        let problems = CommentPolicy.problems(in: card.body)
        let dimmed = !card.isPosted && (card.status == .fixed || !card.include)
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                SeverityLabel(severity: card.severity)
                if let location = card.location { locationLink(location) } else {
                    Text("General comment").foregroundStyle(.secondary)
                }
                if let status = card.status { PRFollowUpBadge(status: status, reason: card.statusReason) }
                if card.unchecked == true, !card.isPosted {
                    Label("Not checked", systemImage: "questionmark.circle").foregroundStyle(.yellow)
                        .font(.subheadline)
                        .help("The final check did not keep this finding: it is not in the checked report, so it starts switched off.")
                }
                if let badge = card.badge, !card.isPosted { Text(badge).font(.subheadline).foregroundStyle(.secondary) }
            }
            .frame(width: 190, alignment: .leading)
            VStack(alignment: .leading, spacing: 8) {
                if let title = card.title, !title.isEmpty, !card.isPosted { Text(title).font(.headline) }
                bodyText
                if let code = card.suggestion, !own {
                    Text(code).font(.body.monospaced()).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                    if !card.isPosted {
                        if card.canSuggest {
                            CheckOption(title: "Post as suggestion", on: card.asSuggestion ?? true,
                                        help: "Posts the code as a suggested change the author can apply with one click. Off: the code is left out of the comment.") { session.setSuggestionOn(card.id, $0) }
                        } else {
                            Text("Needs a file and line to post as a suggestion").foregroundStyle(.secondary)
                        }
                    }
                }
                if !card.isPosted, !own, card.severity == .blocking {
                    CheckOption(title: "Also add a task", on: card.wantsTask,
                                help: "After the comment posts, adds a Bitbucket task linked to it, so the pull request cannot merge until it is done.") { session.setTask(card.id, $0) }
                }
                if card.isPosted, card.taskID != nil { Label("Task added", systemImage: "checklist").foregroundStyle(.secondary) }
                if !card.isPosted, !own {
                    HStack(spacing: 14) {
                        Button("Edit text") { editing.toggle(); textFocused = editing }.buttonStyle(.link)
                        if !problems.isEmpty {
                            Label("Reword before posting: \(problems.joined(separator: ", ")).", systemImage: "exclamationmark.triangle.fill")
                                .symbolRenderingMode(.hierarchical).foregroundStyle(.red).font(.subheadline)
                        } else {
                            Button("Reword before posting") { model.focusChat += 1 }.buttonStyle(.link)
                        }
                    }
                }
                if let duplicate, !card.isPosted {
                    Label("Already commented here by \(duplicate.author): \u{201C}\(String(duplicate.text.replacingOccurrences(of: "\n", with: " ").prefix(80)))\u{201D}", systemImage: "text.bubble")
                        .foregroundStyle(.yellow).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.vertical, 12)
        .opacity(dimmed && !own ? 0.6 : 1)
        .background(focused ? Color.accentColor.opacity(0.08) : .clear)
        .id("card-" + card.id)
        .contentShape(Rectangle())
        .onTapGesture { model.focusedCard = card.id }
    }

    @ViewBuilder private var bodyText: some View {
        if card.isPosted || own {
            Text(card.body).foregroundStyle(card.done == true ? .tertiary : .secondary)
                .strikethrough(card.done == true).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        } else if editing {
            TextField("Comment", text: $draft, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...12).focused($textFocused)
                .onAppear { draft = card.body }
                .onChange(of: draft) { if draft != card.body { session.setBody(card.id, draft) } }
                .onChange(of: card.body) { if draft != card.body { draft = card.body } }
                .ax("Comment text", value: card.body)
        } else {
            Text(card.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }

    @ViewBuilder private var trailing: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if own {
                Toggle("Done", isOn: Binding(get: { card.done == true }, set: { session.setDone(card.id, $0) })).toggleStyle(.checkbox)
            } else if card.isPosted {
                Label("Posted", systemImage: "checkmark.circle.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.green)
                if card.resolved == true {
                    Label("Resolved", systemImage: "checkmark.bubble.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.green)
                } else if card.status == .fixed {
                    Button("Resolve") { model.overlay = .resolve(card.id) }.disabled(session.posting)
                        .help("Marks this comment thread resolved on Bitbucket, after a confirm.")
                }
            } else {
                Toggle("Add", isOn: Binding(get: { card.include }, set: { session.setInclude(card.id, $0) }))
                    .toggleStyle(.switch)
                    .ax("Add or skip this comment", value: card.include ? "Add" : "Skip")
            }
        }
        .frame(minWidth: 90, alignment: .trailing)
    }

    private func locationLink(_ location: String) -> some View {
        Button {
            if let path = card.path, let base = pr.url?.absoluteString,
               let url = URL(string: BitbucketLinks.lineURL(prURL: base, path: path, line: card.line)) {
                SafeLink.open(url, for: .bitbucket)
            }
        } label: {
            Text(location).font(.body.monospaced()).lineLimit(1).truncationMode(.middle)
        }
        .buttonStyle(.link)
        .help("Open this line on Bitbucket")
        .ax("Open \(location) on Bitbucket")
    }
}

// MARK: The review body

struct PRReviewTimeline: View {
    @ObservedObject var model: PRReviewWindowModel
    @ObservedObject var store: PRReviewStore
    var pr: PullRequest
    @ObservedObject var session: PRChatSession
    @State private var input = ""
    @State private var fullReport = false
    @State private var showExisting = false
    @FocusState private var listFocused: Bool
    @FocusState private var inputFocused: Bool

    private var own: Bool { pr.role == .mine || store.record(for: pr)?.record.own == true }
    private var reviewFolder: URL? { store.record(for: pr).flatMap { store.folder(for: $0.record) } }

    /// The cards in the order they show, for the arrow keys.
    private var shownCards: [SuggestedComment] { session.cards.filter { c in !session.log.messages.contains { $0.newCards.contains(c.id) } } }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        gateBlock
                        reviewMessage
                        if pr.ref.id < 0 { sinceLastReview } else { followUpNotes }
                        if !own { repliesBar }
                        if pr.ref.id > 0 { existingSection }
                        cardsSection
                        if own, pr.ref.id > 0 { PROthersSection(handoff: model.handoff(for: pr), folder: reviewFolder) }
                        if !session.log.messages.isEmpty || session.running { chatSection }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 28).padding(.vertical, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: session.log.messages.count) { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onChange(of: session.streaming) { proxy.scrollTo("bottom", anchor: .bottom) }
                .onAppear { if let id = model.focusedCard { DispatchQueue.main.async { proxy.scrollTo("card-" + id, anchor: .center) } } }
                .focusable()
                .focused($listFocused)
                .focusEffectDisabled()
                .onKeyPress(phases: .down) { press in handle(press, proxy: proxy) }
            }
            Divider()
            footer
        }
        .background(shortcutButtons)
        .onAppear { DispatchQueue.main.async { if !model.sidebarFocused { listFocused = true } }; if own { model.handoff(for: pr).load(folder: reviewFolder) } else if !session.existingLoaded { session.loadExisting(maxAge: 30) } }
        .onChange(of: model.focusChat) { inputFocused = true }
    }

    // MARK: Keyboard

    private func handle(_ press: KeyPress, proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !press.modifiers.contains(.command) else { return .ignored }
        let key: String
        switch press.key {
        case .upArrow: key = "up"
        case .downArrow: key = "down"
        default: key = press.characters
        }
        guard let action = ReviewKeys.action(key: key, command: false, typing: inputFocused) else { return .ignored }
        perform(action, proxy: proxy)
        return .handled
    }

    private func perform(_ action: ReviewKeyAction, proxy: ScrollViewProxy? = nil) {
        let ids = shownCards.map(\.id)
        switch action {
        case .previousCard, .nextCard:
            model.focusedCard = ReviewKeys.move(current: model.focusedCard, ids: ids, by: action == .nextCard ? 1 : -1)
            if let id = model.focusedCard { withAnimation(.easeOut(duration: 0.15)) { proxy?.scrollTo("card-" + id, anchor: .center) } }
        case .add, .skip:
            if let id = model.focusedCard, !own { session.setInclude(id, action == .add) }
        case .post:
            if !own, !PostPlan.pending(session.cards).isEmpty, PostPlan.blocked(session.cards).isEmpty, !session.posting { model.overlay = .post }
        case .focusChat:
            inputFocused = true
        }
    }

    /// Command-return and command-L work wherever the focus is (also in the text boxes).
    private var shortcutButtons: some View {
        ZStack {
            Button("Post") { perform(.post) }.keyboardShortcut(.return, modifiers: .command)
            Button("Chat") { perform(.focusChat) }.keyboardShortcut("l", modifiers: .command)
            if own {
                Button("Copy") {
                    let handoff = model.handoff(for: pr)
                    if ReviewHandoff.canCopy(cards: session.cards, others: handoff.others) { handoff.copy(pr: pr, store: store, session: session) }
                }.keyboardShortcut("c", modifiers: [.command, .shift])
            }
        }
        .opacity(0).frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
    }

    // MARK: Sections

    @ViewBuilder private var gateBlock: some View {
        let found = store.record(for: pr)
        if let gate = found?.record.mergeGate, found?.record.phase == .done, found?.record.own != true {
            PRReviewGateBlock(gate: gate, older: found?.outdated == true)
        }
    }

    private var reviewMessage: some View {
        let found = store.record(for: pr)
        let record = found?.record
        let lines = session.reportText.components(separatedBy: "\n")
        let long = lines.count > 14
        let shown = fullReport || !long ? session.reportText : lines.prefix(14).joined(separator: "\n")
        let line = ReviewStateVocabulary.line(record: record, outdated: found?.outdated ?? false, reviewersDone: nil, reviewersTotal: nil, own: own)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Claude").font(.headline)
                Text(record?.baseHead != nil ? "follow-up on \(String((record?.head ?? "").prefix(7)))" : "review of \(String((record?.head ?? "").prefix(7)))")
                    .font(.subheadline.monospaced()).foregroundStyle(.secondary)
                Spacer()
                if record != nil { ReviewStateLabel(line: line).font(.subheadline) }
            }
            PRMarkdownView(text: shown)
            if long {
                Button(fullReport ? "Show less" : "Show the full review") { withAnimation(.easeOut(duration: 0.2)) { fullReport.toggle() } }.buttonStyle(.link)
            }
        }
    }

    /// A branch review's "Since the last review": what the newest pass found against the one before it.
    @ViewBuilder private var sinceLastReview: some View {
        if let note = session.log.followUps.last {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("Since the last review").font(.headline)
                    Text("of \(note.fromHead.prefix(7))").font(.subheadline.monospaced()).foregroundStyle(.secondary)
                }
                if note.fixed > 0 { Label("\(note.fixed) finding\(note.fixed == 1 ? "" : "s") fixed", systemImage: "checkmark.circle.fill").symbolRenderingMode(.multicolor).foregroundStyle(.primary) }
                if note.stillOpen > 0 { Label("\(note.stillOpen) still open", systemImage: "circle.dashed").foregroundStyle(.primary) }
                if note.newCards > 0 { Label("\(note.newCards) new from the last \(note.commits ?? 0) commits", systemImage: "plus.circle").foregroundStyle(.primary) }
            }
        }
    }

    /// "Follow-up on 3 new commits": what the quick pass over the new commits found.
    @ViewBuilder private var followUpNotes: some View {
        ForEach(session.log.followUps) { note in
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Label(note.title, systemImage: "arrow.triangle.2.circlepath").font(.headline)
                    Text("\(note.fromHead.prefix(7)) \u{2192} \(note.toHead.prefix(7))").font(.subheadline.monospaced()).foregroundStyle(.secondary)
                    Spacer()
                    Text(note.verdict.rawValue).foregroundStyle(note.verdict == .approve ? Color.green : .yellow)
                }
                Text(note.counts).foregroundStyle(.secondary)
                if !note.summary.isEmpty { Text(note.summary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
            }
        }
    }

    /// "Resolve N fixed": one button for every open thread of mine that is found fixed; the confirm lists them.
    @ViewBuilder private var resolveAllButton: some View {
        let count = session.resolvableThreads(currentHead: pr.head).count
        if count > 0 {
            Button("Resolve \(count) fixed") { model.overlay = .resolveAll }
                .disabled(session.posting || store.acting[pr.id] != nil)
                .help("Marks every open thread of yours that is found fixed (by the follow-up or the reply read) resolved on Bitbucket, after one confirm.")
        } else if session.replies.myRoots?.isEmpty == false || session.log.cards.contains(where: { $0.isPosted }) {
            let hold = session.resolveHold(currentHead: pr.head)
            Button("Nothing to resolve") {}.disabled(true).help(hold.lines.joined(separator: " "))
        }
    }

    /// The threads the last bulk resolve could not resolve, and why.
    @ViewBuilder private var resolveFailures: some View {
        if !session.bulkFailures.isEmpty {
            GroupBox {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(session.bulkFailures.enumerated()), id: \.offset) { _, failure in
                        Text("\(failure.label): \(failure.why)").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } label: {
                HStack {
                    Label("Not resolved", systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.red)
                    Spacer()
                    Button("Dismiss") { session.clearBulkFailures() }
                }
            }
            .ax("Threads not resolved", value: session.bulkFailures.map { "\($0.label): \($0.why)" }.joined(separator: "; "))
        }
    }

    /// Replies under my comments that are not cards, and the bar to refresh them and have them read.
    @ViewBuilder private var repliesBar: some View {
        let threads = session.replies.threads
        if !threads.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Label("Replies", systemImage: "arrowshape.turn.up.left").font(.headline)
                    Text(session.newReplyIDs.isEmpty ? ReplySeen.label(threads.reduce(0) { $0 + $1.replies.count }) : "\(session.newReplyIDs.count) new")
                        .foregroundStyle(.secondary)
                    InfoMark(text: "What the authors answered under the comments you posted. Read replies has Claude check each thread against the code (read only) and draft an answer; nothing is posted or resolved until you click and confirm.")
                    Spacer(minLength: 0)
                    if !own { resolveAllButton }
                    if !session.unreadThreads.isEmpty {
                        Button(session.readingReplies ? "Reading\u{2026}" : "Read replies") { session.readReplies() }
                            .disabled(session.readingReplies || session.running)
                    }
                    Button { session.loadExisting() } label: { Image(systemName: "arrow.clockwise") }.help("Refresh replies")
                }
                ForEach(session.otherThreads) { thread in PRReplyThreadView(thread: thread, session: session, model: model, showsRoot: true) }
            }
        }
    }

    @ViewBuilder private var existingSection: some View {
        if !session.existing.isEmpty {
            DisclosureGroup(isExpanded: $showExisting) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(session.existing) { comment in
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(comment.author)" + (comment.path.map { " \u{00B7} \($0)" + (comment.line.map { ":\($0)" } ?? "") } ?? ""))
                                .lineLimit(1).truncationMode(.middle)
                            Text(comment.text).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.top, 6)
            } label: {
                Text("Already on the pull request \u{00B7} \(session.existing.count)").font(.headline)
            }
        }
    }

    private var cardsSection: some View {
        let cards = session.cards
        let toAdd = PostPlan.pending(cards).count
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text(own ? "To fix" : "Suggested comments").font(.headline)
                Text(cards.isEmpty ? "" : own ? "\(cards.filter { $0.done == true }.count) of \(cards.count) done" : "\(toAdd) to add \u{00B7} \(cards.count) total")
                    .foregroundStyle(.secondary)
                InfoMark(text: own ? "The findings as a checklist for you. Nothing here is posted anywhere." : "Pick the ones to post under your name: Add is on for blocking, should-fix and was-already-there findings, off for nits. Edit the text, or ask in the chat to draft or soften one. Nothing is posted until you confirm.")
                Spacer(minLength: 0)
                if own { PRCopyForChat(handoff: model.handoff(for: pr), store: store, pr: pr, session: session, cards: session.cards) }
                if session.needsDraft {
                    Button(session.drafting ? "Drafting\u{2026}" : "Draft comments") { session.draftComments() }.disabled(session.running)
                }
            }
            if !own { resolveFailures }
            if cards.isEmpty {
                Text(session.needsDraft ? "This review has no comments drafted yet." : "No comments to post. Ask in the chat to draft one.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            }
            Divider().padding(.top, 6)
            ForEach(shownCards) { card in
                VStack(alignment: .leading, spacing: 0) {
                    PRCommentCard(card: card, session: session, pr: pr, own: own, focused: model.focusedCard == card.id, model: model)
                    if !own, let thread = session.thread(forCard: card) {
                        PRReplyThreadView(thread: thread, session: session, model: model).padding(.leading, 210).padding(.bottom, 10)
                    }
                    Divider()
                }
            }
        }
    }

    private var chatSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Divider()
            Text("Chat about this review").font(.headline)
            ForEach(session.log.messages) { message in messageView(message) }
            if session.running { streamingView }
        }
    }

    @ViewBuilder private func messageView(_ message: ChatMessage) -> some View {
        if message.role == .user {
            HStack {
                Spacer(minLength: 80)
                Text(message.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.28), in: RoundedRectangle(cornerRadius: 10))
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Claude").font(.subheadline.weight(.semibold))
                if message.isError {
                    Label(message.text, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.yellow).fixedSize(horizontal: false, vertical: true)
                } else {
                    PRMarkdownView(text: message.text)
                }
                if !message.revisedCards.isEmpty {
                    Label("Revised \(message.revisedCards.count == 1 ? "a comment" : "\(message.revisedCards.count) comments")", systemImage: "pencil")
                        .foregroundStyle(.secondary)
                }
                ForEach(message.newCards, id: \.self) { id in
                    if let card = session.card(id) { PRCommentCard(card: card, session: session, pr: pr, own: own, focused: model.focusedCard == card.id, model: model) }
                }
            }
        }
    }

    private var streamingView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Claude").font(.subheadline.weight(.semibold))
            HStack(spacing: 8) {
                DashSpinner(size: 12)
                Text(session.activity ?? "Thinking\u{2026}").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            if !session.streaming.isEmpty { PRMarkdownView(text: session.streaming) }
        }
    }

    // MARK: Bottom bar

    private var footer: some View {
        let pending = PostPlan.pending(session.cards)
        let blocked = PostPlan.blocked(session.cards)
        let posted = session.cards.filter(\.isPosted).count
        return VStack(alignment: .leading, spacing: 8) {
            if !session.cards.isEmpty, own {
                Text("For you only: nothing is posted from here.").foregroundStyle(.secondary)
            } else if !session.cards.isEmpty {
                HStack(spacing: 10) {
                    Text(pending.isEmpty ? (posted > 0 ? "\(posted) posted" : "Nothing switched on") : "\(pending.count) switched on" + (posted > 0 ? " \u{00B7} \(posted) posted" : ""))
                        .num().foregroundStyle(.secondary)
                    if let notice = session.notice {
                        Text(notice).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    let options = store.combinedOptions(for: pr, pending: pending)
                    if !options.isEmpty {
                        Menu("With a verdict") {
                            ForEach(options, id: \.action) { option in
                                Button(option.action.title(count: pending.count)) { model.overlay = .combined(option.action) }
                                    .disabled(!(option.gate.isAllowed && blocked.isEmpty && !session.posting && store.acting[pr.id] == nil))
                            }
                        }
                        .fixedSize()
                        .help("Posts the comments, then approves or asks for changes, after one confirm that lists both.")
                    }
                    Button(session.posting ? "Posting\u{2026}" : "Post \(pending.count) comment\(pending.count == 1 ? "" : "s")") { model.overlay = .post }
                        .buttonStyle(.borderedProminent)
                        .disabled(pending.isEmpty || !blocked.isEmpty || session.posting)
                        .help(blocked.isEmpty ? "Posts the switched-on comments after a confirm." : "Reword the flagged comments first.")
                }
            } else if let notice = session.notice {
                Text(notice).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                TextField(session.canChat ? "Ask about this review\u{2026}" : "No chat to continue: use Re-review", text: $input)
                    .textFieldStyle(.roundedBorder)
                    .disabled(!session.canChat)
                    .focused($inputFocused)
                    .onSubmit(send)
                    .ax("Message")
                if session.running {
                    Button { session.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                } else {
                    Button(action: send) { Label("Send", systemImage: "arrow.up") }
                        .disabled(!session.canChat || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Button { model.showKeys = true } label: { Image(systemName: "keyboard") }
                    .help("Keyboard shortcuts")
                    .ax("Keyboard shortcuts")
            }
            if !session.denied.isEmpty {
                HStack(spacing: 6) {
                    Label("Claude Code refused: \(session.denied.joined(separator: ", "))", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    InfoMark(text: "The last chat reply asked for a tool that is not in the allowed list, so it was refused. The reply may be missing what that tool would have read.")
                }
                .font(.footnote)
            }
            Text("Chat is read only: it can reword comments but never posts.").font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 28).padding(.vertical, 12)
        .background(.bar)
    }

    private func send() {
        guard session.canChat, !session.running else { return }
        let text = input
        input = ""
        session.send(text)
    }
}
