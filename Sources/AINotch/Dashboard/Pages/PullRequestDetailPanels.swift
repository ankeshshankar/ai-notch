import AppKit
import ReviewCore
import SwiftUI

// What stands under the picture of a pull request: the pipeline step by step, the review's findings, and the parts that
// open in their place (files, commits, reviewers, branch). Lines of words, no boxes: only the printed words of a log
// stand on a field of their own.

/// The type of the lists here, in the two window sizes. Rows reach 10 points out at both sides, like every list.
private enum Rows {
    static func high(_ big: Bool) -> CGFloat { big ? 36 : 29 }
    static func main(_ big: Bool) -> CGFloat { big ? 13.5 : 12.5 }
    static func sub(_ big: Bool) -> CGFloat { big ? 12.5 : 11.5 }
    static func log(_ big: Bool) -> Font { .system(size: big ? 12 : 11, design: .monospaced) }
}

/// The state of a step in the picture's own colours: passed is quiet, failed red, running lamp-warm.
struct PRDetailStepMark: View {
    let state: PipelineFacts.Step.State
    var body: some View {
        switch state {
        case .passed: Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(PageInk.quiet)
        case .failed: PRDetailDot(tone: .failed)
        case .running: DashSpinner(size: 12)
        case .stopped: Image(systemName: "stop.fill").font(.system(size: 9)).foregroundStyle(PageInk.quiet)
        case .waiting, .notRun: PRDetailDot(tone: .idle)
        }
    }
}

/// Something that was not read: what, why, and the way to try again.
private struct Unread: View {
    let what: String, isBig: Bool
    var detail: String?
    let again: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: isBig ? 6 : 4) {
            HStack(spacing: 8) {
                DashIconView(icon: .trouble, size: 15, weight: 1.6).foregroundStyle(PageInk.need).accessibilityHidden(true)
                Text("Couldn\u{2019}t read \(what)").font(.page(Rows.main(isBig), 550)).foregroundStyle(PageInk.row).fixedSize(horizontal: false, vertical: true)
            }
            if let detail { Text(detail).font(.page(Rows.sub(isBig))).foregroundStyle(PageInk.quiet).fixedSize(horizontal: false, vertical: true) }
            Button("Try again", action: again).buttonStyle(.page(isBig ? 30 : 26)).accessibilityLabel("Read \(what) again").padding(.top, 4)
        }
        .padding(.horizontal, 10).padding(.top, 4)
    }
}
private struct Reading: View {
    let what: String, isBig: Bool
    var body: some View {
        HStack(spacing: 9) { DashSpinner(size: 13).accessibilityHidden(true); Text("Reading \(what)").font(.page(Rows.main(isBig))).foregroundStyle(PageInk.line) }
            .padding(.horizontal, 10).frame(minHeight: Rows.high(isBig)).accessibilityElement(children: .combine)
    }
}
private struct EndNote: View {
    let text: String, isBig: Bool
    var body: some View { Text(text).font(.page(Rows.sub(isBig))).foregroundStyle(PageInk.quiet).padding(.horizontal, 10).padding(.top, 10) }
}

// MARK: The pipeline

struct PRDetailPipeline: View {
    let pipeline: PullRequestDetailState.Pipeline
    @Binding var open: Bool
    let actions: PullRequestDetailActions
    let width: CGFloat, isBig: Bool
    /// A step's row and its door light up together.
    var hovered: (String, Bool) -> Void = { _, _ in }
    var isOver: (String) -> Bool = { _ in false }

    private typealias Step = PullRequestDetailState.Pipeline.Step
    private var steps: [Step] { pipeline.steps }

    var body: some View {
        PullRequestsColumn(isBig: isBig) {
            switch pipeline.kind {
            case .none: PullRequestsNone(text: "No pipeline has run for this pull request.")
            case .reading: Reading(what: "the pipeline", isBig: isBig)
            case .unread(let why):
                Unread(what: "the pipeline", isBig: isBig, detail: [why, pipeline.last].compactMap { $0 }.joined(separator: "\n"), again: actions.readPipeline)
                if let url = pipeline.url { PageLink("Open on Bitbucket", isBig: isBig) { actions.open(url) }.padding(.leading, 10).padding(.top, 8) }
            case .passed, .steps: rows
            case .branch: EmptyView()
            }
        }
    }

    @ViewBuilder private var rows: some View {
        let first = steps.prefix { $0.state == .passed }
        // A small window needs the room for the step that failed or runs.
        if !isBig, !open, first.count > 1, first.count < steps.count {
            Button { open = true } label: { row(Self.folded(Array(first))) }.buttonStyle(.plain).help("Show each step")
            ForEach(steps.dropFirst(first.count)) { block($0) }
        } else {
            ForEach(steps) { block($0) }
        }
    }

    private static func folded(_ list: [Step]) -> Step {
        let sum = list.compactMap(\.seconds).reduce(0, +)
        return Step(id: -1, name: "\(list.count) steps passed", state: .passed, time: sum > 0 ? PullRequestDetailState.time(sum) : "", seconds: sum, failure: nil)
    }

    private func row(_ s: Step) -> some View {
        let quiet = s.state == .notRun || s.state == .waiting, loud = s.state == .failed || s.state == .running, id = PullRequestDetailStreet.door(s.id)
        let time = s.time.isEmpty ? 0 : DKFit.width(s.time, Rows.sub(isBig), .regular) + 12
        return HStack(spacing: 10) {
            PRDetailStepMark(state: s.state).frame(width: 13)
            AgentsText(s.name, width - 23 - time, page: Rows.main(isBig), loud ? 650 : 450).foregroundStyle(loud ? PageInk.strong : quiet ? PageInk.quiet : PageInk.row)
            Spacer(minLength: 0)
            Text(s.time).font(.page(Rows.sub(isBig))).foregroundStyle(s.state == .failed ? PageInk.bad : PageInk.quiet).fixedSize()
        }
        .padding(.horizontal, 10).frame(height: Rows.high(isBig))
        .pageRow(PageRowField(isOver: isOver(id)))
        .contentShape(Rectangle()).onHover { hovered(id, $0) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(s.name), \(s.state == .passed ? "passed, " : "")\(s.time)").accessibilityAddTraits(.isStaticText)
    }

    @ViewBuilder private func block(_ s: Step) -> some View {
        row(s)
        if let failure = s.failure { box(failure, step: s.name).padding(.leading, 33).padding(.trailing, 10).padding(.top, 2).padding(.bottom, isBig ? 14 : 9) }
        if s.state == .running, let printed = pipeline.printed, !printed.isEmpty {
            DKWords(printed).font(Rows.log(isBig)).foregroundStyle(PageInk.line)
                .padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading).frame(height: isBig ? 30 : 26)
                .background(PageInk.fill, in: .rect(cornerRadius: 8, style: .continuous))
                .padding(.leading, 33).padding(.trailing, 10).padding(.bottom, 10)
        }
    }

    /// Right under the failed step: whose it is, which tests, the words of the log and where to go on.
    private func box(_ f: PullRequestDetailState.Pipeline.Failure, step: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if f.cause != nil { Text(f.causeText).font(.page(Rows.main(isBig))).foregroundStyle(PageInk.row).fixedSize(horizontal: false, vertical: true) }
            if let main = f.main { Text(main).font(.page(Rows.sub(isBig))).foregroundStyle(PageInk.line).fixedSize(horizontal: false, vertical: true).padding(.top, 1) }
            if let count = f.count {
                Text(count).font(.page(Rows.main(isBig), 600)).foregroundStyle(PageInk.strong).padding(.top, f.cause == nil && f.main == nil ? 0 : isBig ? 9 : 6).padding(.bottom, 2)
                ForEach(Array(f.tests.enumerated()), id: \.offset) { _, test in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(PageInk.bad).frame(width: 11).accessibilityHidden(true)
                        FailedTestName(name: test, whole: f.tests.count < 3).font(.page(Rows.sub(isBig))).foregroundStyle(PageInk.row)
                    }
                    .padding(.vertical, isBig ? 2.5 : 1.5)
                }
                if f.more > 0 { Text("and \(f.more) more").font(.page(Rows.sub(isBig))).foregroundStyle(PageInk.quiet).padding(.leading, 19).frame(height: 20) }
            }
            if let over = f.over { Text(over).font(.page(Rows.sub(isBig))).foregroundStyle(PageInk.line).fixedSize(horizontal: false, vertical: true).padding(.top, 3) }
            if !f.lines.isEmpty {
                VStack(alignment: .leading, spacing: 3) { ForEach(Array(f.lines.enumerated()), id: \.offset) { _, line in Text(line).fixedSize(horizontal: false, vertical: true) } }
                    .font(Rows.log(isBig)).foregroundStyle(PageInk.line).textSelection(.enabled).padding(.horizontal, 10).padding(.vertical, isBig ? 8 : 6).frame(maxWidth: .infinity, alignment: .leading)
                    .background(PageInk.fill, in: .rect(cornerRadius: 8, style: .continuous)).padding(.top, isBig ? 8 : 5)
                    .accessibilityElement(children: .combine).accessibilityLabel((f.over == nil ? "Error: " : "End of the log: ") + f.lines.joined(separator: ", ")).accessibilityAddTraits(.isStaticText)
            }
            if let note = f.note { Text(note).font(.page(Rows.sub(isBig))).foregroundStyle(PageInk.line).padding(.top, 5) }
            HStack(spacing: 8) {
                if let log = f.log { PageLink("Open the log", isBig: isBig) { actions.open(log) }.accessibilityLabel("Open the log of \(step)") }
                if let url = pipeline.url { PageLink(isBig ? "Open on Bitbucket" : "Bitbucket", isBig: isBig) { actions.open(url) }.accessibilityLabel("Open the pipeline on Bitbucket") }
                if f.note != nil { PageLink("Try again", isBig: isBig, action: actions.readPipeline) }
            }
            .padding(.top, isBig ? 6 : 3)
        }
    }
}

// MARK: The review

struct PRDetailReview: View {
    let review: PullRequestDetailState.Review
    @Binding var ui: PullRequestDetailUI
    let actions: PullRequestDetailActions
    /// Nothing in the sky is the one thing to do.
    var isFirst = true
    let width: CGFloat, isBig: Bool
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let attempt = review.attempt {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(attempt + ". This is the review from before.").font(.page(Rows.sub(isBig))).foregroundStyle(PageInk.need).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    PageLink("Review again", isBig: isBig, isInline: true, action: actions.startReview)
                }
                .padding(.horizontal, 10).padding(.top, isBig ? 14 : 9)
            }
            switch review.kind {
            case .ready: ready
            case .notReviewed:
                quiet("Not reviewed yet", review.own ? "Claude reads every changed file and makes a to-do list for you. Nothing is posted." : "Claude reads every changed file and lists what matters. Nothing is posted.", start: review.start)
            case .queued(let words): quiet("Waiting to start", words)
            case .running(let words): quiet("", words)
            case .failed(let why): quiet("The review failed", why, start: "Review again")
            case .cancelled: quiet("The review was stopped", "Nothing was posted.", start: review.start)
            case .noFiles: quiet("Reviewed", "The review\u{2019}s files are not on this Mac, so its comments can\u{2019}t be shown.", start: "Review again")
            }
        }
    }

    /// No title: the sky says it.
    private func quiet(_ title: String, _ words: String, start: String? = nil) -> some View {
        PullRequestsColumn(isBig: isBig) {
            VStack(alignment: .leading, spacing: isBig ? 5 : 3) {
                if !title.isEmpty { Text(title).font(.page(isBig ? 16 : 14, 600)).foregroundStyle(PageInk.strong) }
                if !words.isEmpty { Text(words).font(.page(Rows.main(isBig))).foregroundStyle(PageInk.line).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).frame(maxWidth: 460, alignment: .leading) }
                if start != nil || review.cancel != nil || review.stopRunning != nil {
                    HStack(spacing: 8) {
                        if let start { Button(start, action: actions.startReview).buttonStyle(.page(main: isFirst, isBig ? 34 : 30)) }
                        if let stop = review.stopRunning { Button(stop, action: actions.stopRunning).buttonStyle(.page(isBig ? 34 : 30)) }
                        if let cancel = review.cancel { Button(cancel, action: actions.cancelReview).buttonStyle(.page(isBig ? 34 : 30)) }
                    }
                    .padding(.top, isBig ? 9 : 6)
                }
            }
            .padding(.horizontal, 10).padding(.top, 4)
        }
    }

    // MARK: Findings

    @ViewBuilder private var ready: some View {
        ScrollViewReader { proxy in
            PullRequestsColumn(isBig: isBig) {
                if review.findings.isEmpty { PullRequestsNone(text: "The review found nothing to fix.") }
                ForEach(review.findings) { finding($0).id($0.id) }
            }
            .focusable().focused($focused).focusEffectDisabled()
            .onKeyPress(phases: .down) { key($0, proxy) }
        }
        .onAppear { DispatchQueue.main.async { focused = true } }
        if !review.own, review.post != nil || review.postNote != nil {
            let button = review.post.map { DKFit.width($0, 12.5, .semibold) + 32 } ?? 0
            HStack(spacing: 10) {
                if let post = review.post { Button(post, action: actions.post).buttonStyle(.page(isBig ? 30 : 26)).disabled(!review.canPost).opacity(review.canPost ? 1 : 0.5).help("Asks first (\u{2318}\u{21A9})") }
                if let note = review.postNote, isBig || review.post == nil || !review.canPost { AgentsText(note, width - button, page: Rows.sub(isBig), lines: 2).foregroundStyle(PageInk.quiet).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.horizontal, 10).padding(.top, isBig ? 8 : 5).padding(.bottom, 2)
        }
    }

    private func key(_ press: KeyPress, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !press.modifiers.contains(.command) else { return .ignored }
        let name = press.key == .upArrow ? "up" : press.key == .downArrow ? "down" : press.characters
        guard let action = ReviewKeys.action(key: name, command: false, typing: false) else { return .ignored }
        switch action {
        case .previousCard, .nextCard:
            ui.focused = ReviewKeys.move(current: ui.focused, ids: review.findings.map(\.id), by: action == .nextCard ? 1 : -1)
            if let id = ui.focused { proxy.scrollTo(id) }
        case .add, .skip:
            if let id = ui.focused, !review.own { actions.set(id, action == .add) }
        case .post, .focusChat: return .ignored
        }
        return .handled
    }

    private func finding(_ f: PullRequestDetailState.Finding) -> some View {
        let done = f.posted || (review.own && f.on)
        let words = [f.must ? "Must change" : nil, f.posted ? "Posted" : nil, f.tag].compactMap { $0 }
        let edit = f.posted ? "Open" : "Edit", sub = Rows.sub(isBig)
        // The place takes what the words before it and the link after it leave.
        let left = width - 26 - DKFit.width(edit, sub, .semibold) - 24 - words.reduce(0) { $0 + DKFit.width($1, sub, .semibold) + 12 }
        return HStack(alignment: .top, spacing: 10) {
            Button { actions.set(f.id, !f.on) } label: {
                Image(systemName: f.posted ? "checkmark.circle.fill" : review.own ? (f.on ? "checkmark.circle.fill" : "circle") : f.on ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14)).foregroundStyle(done ? PageInk.line : f.on ? PageInk.strong : PageInk.quiet).frame(width: 16, height: isBig ? 19 : 17).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(f.posted)
            .accessibilityLabel(f.posted ? "Posted" : review.own ? "Done" : "Post this comment").accessibilityValue(f.on ? "On" : "Off")
            VStack(alignment: .leading, spacing: isBig ? 3 : 2) {
                Text(f.title).font(.page(Rows.main(isBig), 550)).foregroundStyle(done ? PageInk.line : PageInk.strong).fixedSize(horizontal: false, vertical: true)
                if !f.body.isEmpty { Text(f.body).font(.page(isBig ? 13 : 12)).foregroundStyle(PageInk.line).lineLimit(6).fixedSize(horizontal: false, vertical: true) }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if f.must { Text("Must change").font(.page(sub, 600)).foregroundStyle(PageInk.bad).fixedSize() }
                    if f.posted { Text("Posted").font(.page(sub, 550)).foregroundStyle(PageInk.line).fixedSize() }
                    if let tag = f.tag { Text(tag).font(.page(sub, 550)).foregroundStyle(PageInk.line).fixedSize() }
                    if let place = f.place { PRDetailPlace(place: place, width: max(left, 60), isBig: isBig, open: f.url.map { url in { actions.open(url) } }) }
                    Spacer(minLength: 0)
                    Button(edit) { actions.edit(f.id) }.buttonStyle(.words(Rows.sub(isBig), 600, ink: PageInk.line)).padding(.horizontal, -7).padding(.vertical, -2.5).accessibilityLabel("\(edit): \(f.title)")
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, isBig ? 9 : 6)
        .background { PageRowField(isLit: ui.focused == f.id) }
        .accessibilityElement(children: .contain)
    }
}

/// A file and its line: the name's end says which file it is, so what does not fit goes from the front.
private struct PRDetailPlace: View {
    let place: String, width: CGFloat, isBig: Bool
    let open: (() -> Void)?
    @State private var over = false
    var body: some View {
        let shown = Text(place).font(Rows.log(isBig)).lineLimit(1).truncationMode(.head).frame(maxWidth: width, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        if let open { Button(action: open) { shown.foregroundStyle(PageInk.row).underline(over) }.buttonStyle(.plain).onHover { over = $0 }.help("Open \(place) on Bitbucket").accessibilityLabel("Open \(place) on Bitbucket") }
        else { shown.foregroundStyle(PageInk.quiet).help(place) }
    }
}
// MARK: Behind a click

struct PRDetailFiles: View {
    let details: PullRequestDetailState.Details
    let actions: PullRequestDetailActions
    let width: CGFloat, isBig: Bool

    var body: some View {
        switch details.files {
        case .reading: Reading(what: "the changed files", isBig: isBig)
        case .unread: Unread(what: "the changed files", isBig: isBig, again: actions.readFiles)
        case .ready where details.fileRows.isEmpty: PullRequestsNone(text: "This pull request changes no files.")
        case .ready:
            ForEach(details.fileRows) { row($0) }
            if details.moreFiles { EndNote(text: "There are more files than this. Bitbucket has them all.", isBig: isBig) }
        }
    }

    private func row(_ f: PullRequestDetailState.FileRow) -> some View {
        let side: CGFloat = isBig ? 52 : 44, tag = f.tag.map { DKFit.width($0, Rows.sub(isBig), .medium) + 10 } ?? 0, free = width - 2 * side - tag - 10
        let name = min(DKFit.width(f.name, Rows.main(isBig), .semibold), free)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(f.name).font(.page(Rows.main(isBig), 550)).foregroundStyle(PageInk.row).lineLimit(1).truncationMode(.middle).frame(width: name + 2, alignment: .leading)
            if let tag = f.tag { Text(tag).font(.page(Rows.sub(isBig), 550)).foregroundStyle(PageInk.line).fixedSize() }
            if free - name > 90 { Text(f.folder).font(.page(Rows.sub(isBig))).foregroundStyle(PageInk.quiet).lineLimit(1).truncationMode(.head) }
            Spacer(minLength: 0)
            Text(f.added > 0 ? "+\(f.added)" : "0").foregroundStyle(f.added > 0 ? PageInk.row : PageInk.quiet).frame(width: side - 10, alignment: .trailing)
            Text(f.removed > 0 ? "\u{2212}\(f.removed)" : "0").foregroundStyle(f.removed > 0 ? PageInk.row : PageInk.quiet).frame(width: side - 10, alignment: .trailing)
        }
        .font(.page(Rows.sub(isBig))).padding(.horizontal, 10).frame(height: Rows.high(isBig)).help(f.id)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([f.id, f.tag, "\(f.added) added", "\(f.removed) removed"].compactMap { $0 }.joined(separator: ", ")).accessibilityAddTraits(.isStaticText)
    }
}

struct PRDetailCommits: View {
    let details: PullRequestDetailState.Details
    let actions: PullRequestDetailActions
    let width: CGFloat, isBig: Bool

    var body: some View {
        switch details.commits {
        case .reading: Reading(what: "the commits", isBig: isBig)
        case .unread: Unread(what: "the commits", isBig: isBig, again: actions.readFiles)
        case .ready where details.commitRows.isEmpty: PullRequestsNone(text: "This pull request has no commits.")
        case .ready:
            ForEach(details.commitRows) { c in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(String(c.id.prefix(7))).font(Rows.log(isBig)).foregroundStyle(PageInk.quiet).fixedSize()
                    AgentsText(c.title, width - (isBig ? 76 : 70) - DKFit.width(c.when, Rows.sub(isBig), .regular) - 12, page: Rows.main(isBig), 450).foregroundStyle(PageInk.row)
                    Spacer(minLength: 0)
                    Text(c.when).font(.page(Rows.sub(isBig))).foregroundStyle(PageInk.quiet).fixedSize()
                }
                .padding(.horizontal, 10).frame(height: Rows.high(isBig)).accessibilityElement(children: .combine)
            }
            if details.moreCommits { EndNote(text: "There are more commits than this. Bitbucket has them all.", isBig: isBig) }
        }
    }
}

struct PRDetailReviewers: View {
    let details: PullRequestDetailState.Details
    let width: CGFloat, isBig: Bool
    var body: some View {
        if details.reviewers.isEmpty { PullRequestsNone(text: "Nobody is asked to review it.") }
        ForEach(details.reviewers) { r in
            HStack(spacing: 10) {
                PRDetailDot(tone: r.tone)
                AgentsText(r.name, width - 30 - DKFit.width(r.word, Rows.sub(isBig), .regular), page: Rows.main(isBig), 450).foregroundStyle(PageInk.row)
                Spacer(minLength: 0)
                Text(r.word).font(.page(Rows.sub(isBig))).foregroundStyle(PageInk.line).fixedSize()
            }
            .padding(.horizontal, 10).frame(height: Rows.high(isBig)).accessibilityElement(children: .combine)
        }
    }
}

struct PRDetailBranch: View {
    let details: PullRequestDetailState.Details
    let menu: PullRequestDetailState.Menu
    let actions: PullRequestDetailActions
    let clone: () -> AnyView
    let width: CGFloat, isBig: Bool
    var body: some View {
        pair("From", details.source)
        pair("Into", details.target)
        pair("Commit", details.commit)
        clone().padding(.horizontal, 10).padding(.top, 8)
        HStack(spacing: 8) {
            if !details.commit.isEmpty { Button("Copy commit", action: actions.copyCommit).buttonStyle(.page(isBig ? 30 : 26)) }
            if menu.clone { Button("Show in Finder", action: actions.reveal).buttonStyle(.page(isBig ? 30 : 26)) }
        }
        .padding(.horizontal, 10).padding(.top, 12)
    }
    private func pair(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(label).font(.page(Rows.main(isBig))).foregroundStyle(PageInk.quiet).frame(width: isBig ? 90 : 76, alignment: .leading)
            Text(value.isEmpty ? "Not known" : value).font(value.isEmpty ? .page(Rows.main(isBig)) : Rows.log(isBig)).foregroundStyle(value.isEmpty ? PageInk.quiet : PageInk.row).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(value)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).frame(height: Rows.high(isBig)).accessibilityElement(children: .combine)
    }
}

/// A failed test as "suite › test". Its own title is the last part, so what does not fit goes from the front; one or two
/// names are shown whole, on as many lines as they need.
private struct FailedTestName: View {
    let name: String
    let whole: Bool
    var body: some View {
        if whole {
            Text(name).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ViewThatFits(in: .horizontal) {
                ForEach(Array(LogFailures.shorterNames(name).enumerated()), id: \.offset) { Text($0.element).lineLimit(1).fixedSize() }
                DKWords(LogFailures.shorterNames(name).last ?? name)
            }
            .help(name).accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityAddTraits(.isStaticText)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
