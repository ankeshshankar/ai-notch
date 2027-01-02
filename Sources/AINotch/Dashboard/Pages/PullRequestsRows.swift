import DashCore
import NotchCore
import ReviewCore
import SwiftUI

// The rows of the Pull requests page. A row is 10 points wider than its words at both sides, for the field behind it.

/// The state a row is drawn in, and the heights of the rows.
struct PullRequestsLook: Equatable {
    /// `isLead`: the one the words in the sky speak of.
    var isOver = false, isRing = false, isLead = false
    static func row(_ isBig: Bool) -> CGFloat { isBig ? 52 : 39 }
    /// `full`: with its biggest change and the AI review on lines of their own, while all fit.
    static func review(_ isBig: Bool, full: Bool) -> CGFloat { full ? (isBig ? 110 : 90) : isBig ? 76 : 62 }
    /// The last line of one to review, as high as the button at its end.
    static func last(_ isBig: Bool) -> CGFloat { isBig ? 24 : 20 }
    /// What is free under the last words of a list: the row's own margin and that of the list.
    static func end(_ isBig: Bool) -> CGFloat { isBig ? 14 : 10 }
}
private extension View {
    func field(_ look: PullRequestsLook, _ over: @escaping (Bool) -> Void) -> some View {
        padding(.horizontal, 10).contentShape(Rectangle())
            .pageRow(PageRowField(isOver: look.isOver || look.isRing, isLead: look.isLead, hasRing: look.isRing))
            .onHover(perform: over)
    }
}
private extension CGFloat {
    static func title(_ isBig: Bool) -> CGFloat { isBig ? 13.5 : 12.5 }
    static func second(_ isBig: Bool) -> CGFloat { isBig ? 12 : 11 }
}

/// The longest of some lines that fits on one line of a known width; whole words of the last one where none does.
struct PullRequestsFit: View {
    let options: [String], width: CGFloat, size: CGFloat
    var css: CGFloat = 400
    var body: some View {
        let weight: NSFont.Weight = css >= 600 ? .semibold : css >= 500 ? .medium : .regular
        AgentsText(options.first { DKFit.width($0, size, weight) <= width } ?? options.last ?? "", width, page: size, css)
    }
}

/// A title, and one quiet line under it: the longest of `lines` that fits.
struct PullRequestsLine: View {
    let title: String, lines: [String], width: CGFloat, isBig: Bool
    /// Nothing is left to do about it.
    var isOver = false
    var end = ""
    let look: PullRequestsLook, over: (Bool) -> Void
    var body: some View {
        let gone = end.isEmpty ? 0 : DKFit.width(end, .second(isBig), .regular) + 10
        VStack(alignment: .leading, spacing: isBig ? 1 : 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                AgentsText(title, width - gone, page: .title(isBig), isOver ? 450 : 550).foregroundStyle(isOver ? PageInk.line : PageInk.row)
                if !end.isEmpty { Spacer(minLength: 0); Text(end).font(.page(.second(isBig))).foregroundStyle(PageInk.quiet).fixedSize() }
            }.frame(height: isBig ? 19 : 17)
            PullRequestsFit(options: lines, width: width, size: .second(isBig)).foregroundStyle(PageInk.quiet).frame(height: isBig ? 17 : 15)
        }
        .frame(width: width, height: PullRequestsLook.row(isBig), alignment: .leading).field(look, over)
    }
}

/// Its news is muted: a crossed-out bell at the right of its title; VoiceOver says the word.
struct PullRequestsMuted: View {
    static let help = "Muted: no notifications about this pull request until it closes."
    static func size(_ isBig: Bool) -> CGFloat { isBig ? 11 : 10 }
    /// What it takes from the title, with the gap before it.
    static func width(_ isBig: Bool, gap: CGFloat) -> CGFloat { size(isBig) + 2 + gap }
    let isBig: Bool
    var body: some View {
        Image(systemName: "bell.slash.fill").font(.system(size: Self.size(isBig) - 1, weight: .semibold)).foregroundStyle(PageInk.quiet)
            .frame(width: Self.size(isBig) + 2).help(Self.help).accessibilityLabel("Muted")
    }
}

/// A row's menu: the way to mute one whose page is on Bitbucket.
struct PullRequestsMenu: View {
    let id: String, isMuted: Bool, isOnBitbucket: Bool, actions: PullRequestsActions
    var word: String { isMuted ? "Unmute notifications" : "Mute notifications" }
    /// What a click on the row does, where it is not the page here.
    var note: String { (isMuted ? "\n" + PullRequestsMuted.help : "") + (isOnBitbucket ? "\nOpens on Bitbucket: this Mac has no clone of the repository" : "") }
    /// What the row says to VoiceOver, with the mute after it.
    func said(_ text: String) -> String { isMuted ? (text.hasSuffix(".") ? String(text.dropLast()) : text) + ". Muted" : text }
    func mute() { actions.mute(id) }
    var body: some View {
        Button(isOnBitbucket ? "Open on Bitbucket" : "Open the pull request") { actions.open(id) }
        Button(word, action: mute)
    }
}

/// My pull request whose tests failed: a click opens it, the button opens the log.
struct PullRequestsFailedRow: View {
    let f: PullRequestsData.Failed, width: CGFloat, isBig: Bool, look: PullRequestsLook, over: (Bool) -> Void, actions: PullRequestsActions, menu: PullRequestsMenu
    var body: some View {
        let label = f.log == nil ? "See details" : "Open the log", button = DKFit.width(label, 12.5, .semibold) + 24, room = width - button - 12
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: isBig ? 1 : 0) {
                HStack(spacing: 8) {
                    AgentsText(f.title, room - (menu.isMuted ? PullRequestsMuted.width(isBig, gap: 8) : 0), page: .title(isBig), 550).foregroundStyle(PageInk.row)
                    if menu.isMuted { Spacer(minLength: 0); PullRequestsMuted(isBig: isBig) }
                }.frame(height: isBig ? 19 : 17)
                PullRequestsFit(options: [f.line, f.what], width: room, size: .second(isBig), css: 500).foregroundStyle(PageInk.bad).frame(height: isBig ? 17 : 15)
            }
            .frame(width: room, alignment: .leading).contentShape(Rectangle()).onTapGesture { actions.open(f.id) }
            .accessibilityElement(children: .ignore).accessibilityLabel(menu.said("\(f.title), \(f.repo), yours. \(f.line)")).accessibilityAddTraits(.isButton)
            .accessibilityAction { actions.open(f.id) }.accessibilityAction(named: menu.word, menu.mute)
            Button(label) { if let log = f.log { actions.log(log) } else { actions.open(f.id) } }.buttonStyle(.page(isBig ? 28 : 25)).accessibilityLabel("\(label): \(f.title)")
        }
        .frame(width: width, height: PullRequestsLook.row(isBig), alignment: .leading).help("\(f.title)\n\(f.repo), yours" + menu.note).field(look, over)
        .contextMenu { menu }
    }
}

/// One to review, or mine that failed and the sky speaks of: what it does, its biggest change, what the AI review said, and
/// the facts.
struct PullRequestsReviewRow: View {
    let item: PullRequestsData.Review
    let change: PullRequestsReader.Change?
    let width: CGFloat, isBig: Bool, isFull: Bool
    var isFailed = false
    let look: PullRequestsLook, over: (Bool) -> Void
    let open: () -> Void, again: () -> Void, menu: PullRequestsMenu

    private var ready: PullRequestChange? { if case .ready(let c) = change { c } else { nil } }
    private var isUnread: Bool { if case .failed = change { true } else { false } }
    static func byline(_ pr: PullRequest) -> String {
        (pr.role == .mine ? "Yours" : "By \(pr.author.name)") + (pr.source.map { ", \($0)" + (pr.destination.map { " into \($0)" } ?? "") } ?? "")
    }

    var body: some View {
        let pr = item.pr, repo = RepoName.shown(pr.ref.repo), age = item.opened.replacingOccurrences(of: "Opened ", with: "").replacingOccurrences(of: " ago", with: ""), size = CGFloat.second(isBig), high: CGFloat = isBig ? 17 : 14
        let place = min(DKFit.width(repo, size, .regular), width * 0.45), room = width - DKFit.width(age, size, .regular) - 10 - (menu.isMuted ? PullRequestsMuted.width(isBig, gap: 9) : 0)
        // The name of the repository stands after the title only where both are whole.
        let both = DKFit.width(pr.title, .title(isBig), .medium) + 9 + place <= room
        // The failed one is mine: there is nothing to review.
        let last = PullRequestsLook.last(isBig), free = isFailed ? width : width - DKFit.width("Review", 12.5, .semibold) - 24 - 12
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    AgentsText(pr.title, both ? room - place - 9 : room, page: .title(isBig), 600).foregroundStyle(PageInk.strong).fixedSize(horizontal: both, vertical: false)
                    if both { AgentsText(repo, place, page: size).foregroundStyle(PageInk.quiet).fixedSize(horizontal: true, vertical: false) }
                    Spacer(minLength: 0)
                    if menu.isMuted { PullRequestsMuted(isBig: isBig) }
                    Text(age).font(.page(size)).foregroundStyle(PageInk.quiet).fixedSize()
                }.frame(height: isBig ? 20 : 17)
                AgentsText(ready?.summary ?? Self.byline(pr), width, page: isBig ? 13 : 12).foregroundStyle(PageInk.line).frame(height: isBig ? 18 : 15, alignment: .leading)
                if isFull {
                    fact("Biggest change", ready?.biggest ?? (change == nil ? "Reading files" : "Not known"), size, high)
                    fact("AI review", item.ai ?? "Not run", size, high)
                }
                facts(repo: both ? nil : repo, free).foregroundStyle(PageInk.quiet).frame(height: last).padding(.top, 2)
            }
            .frame(width: width, height: PullRequestsLook.review(isBig, full: isFull), alignment: .leading).field(look, over)
        }
        .buttonStyle(.plain).help(help)
        .accessibilityElement(children: .ignore).accessibilityLabel(menu.said(spoken(repo))).accessibilityAddTraits(.isButton).accessibilityAction { open() }.accessibilityAction(named: menu.word, menu.mute)
        .overlay(alignment: .bottomLeading) {
            // On top of the row, not in its button: it takes its own click.
            if isUnread {
                Button(action: again) { Text("Couldn\u{2019}t read the files. Try again").font(.page(size, 550)).foregroundStyle(PageInk.need).padding(.horizontal, 6).frame(height: high + 4).background(PageInk.chip, in: .rect(cornerRadius: 6, style: .continuous)) }
                    .buttonStyle(.plain).padding(.leading, 10).padding(.bottom, isBig ? 7.5 : 5).help(help).accessibilityLabel("Couldn\u{2019}t read the changed files. Try again")
            }
        }
        // It says what a click on the row does.
        .overlay(alignment: .bottomTrailing) {
            if !isFailed { Button("Review", action: open).buttonStyle(.page(last)).padding(.trailing, 10).padding(.bottom, isBig ? 6 : 4).accessibilityLabel("Review: \(pr.title)") }
        }
        .contextMenu { menu }
    }

    private func fact(_ label: String, _ value: String, _ size: CGFloat, _ high: CGFloat) -> some View {
        let first: CGFloat = isBig ? 100 : 88
        return HStack(spacing: 0) {
            Text(label).foregroundStyle(PageInk.quiet).fixedSize().frame(width: first, alignment: .leading)
            AgentsText(value, width - first, page: size).foregroundStyle(PageInk.label)
        }.font(.page(size)).frame(height: high)
    }
    @ViewBuilder private func facts(repo: String?, _ width: CGFloat) -> some View {
        let files: [String] = ready.map { ["\($0.filesText), \($0.linesText)"] } ?? (change == nil && !isFull ? ["Reading files"] : [])
        let ai: [String] = isFull ? [] : item.ai.map { ["AI: " + ($0.hasPrefix("Read it, ") ? String($0.dropFirst(9)) : $0)] } ?? []
        let all = files + [item.approved], dot = " \u{00B7} "
        if isUnread { Color.clear } else {
            let place = repo.map { [$0] } ?? []
            // What failed is said however little room there is.
            let tests = isFailed ? "Tests failed" + dot : "", first = tests.isEmpty ? 0 : DKFit.width(tests, .second(isBig), .medium) + 1
            HStack(spacing: 0) {
                if isFailed { Text(tests).font(.page(.second(isBig), 500)).foregroundStyle(PageInk.bad).fixedSize().frame(width: first, alignment: .leading) }
                PullRequestsFit(options: ((isFailed ? [] : [["Tests passed"] + all + ai + place]) + [all + ai + place, all + ai, all + place, all, [all[0]]]).map { $0.joined(separator: dot) }, width: width - first, size: .second(isBig))
            }
        }
    }
    private var help: String {
        var out = [item.pr.title, RepoName.shown(item.pr.ref.repo) + ". " + item.opened]
        if let c = ready { if let s = c.summary { out.append(s) }; if let b = c.biggest { out.append("Biggest change: \(c.biggestPath ?? b)") } }
        if case .failed(_, let why) = change { out.append("Couldn\u{2019}t read the changed files: \(why)") }
        if let ai = item.ai { out.append("AI review: \(ai)") }
        return out.joined(separator: "\n") + menu.note
    }
    private func spoken(_ repo: String) -> String {
        var out = ["\(item.pr.title), \(repo), \(item.opened)", ready?.summary ?? Self.byline(item.pr), isFailed ? "Tests failed" : "Tests passed", item.approved]
        if let c = ready { out.append("\(c.filesText), \(c.added) lines added, \(c.removed) removed"); if let b = c.biggest { out.append("Biggest change: \(c.biggestPath ?? b)") } } else if change == nil { out.append("Reading files") }
        if let ai = item.ai { out.append("AI review: \(ai)") }
        // A sentence that has its own full stop keeps one.
        return out.map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }.joined(separator: ". ")
    }
}

/// One that waits on others, with "Remind me" at its right while the pointer is on it.
struct PullRequestsWaitingRow: View {
    let r: PullRequestsData.Row, width: CGFloat, isBig: Bool, look: PullRequestsLook, over: (Bool) -> Void
    @ObservedObject var reminders: Reminders
    let more: PullRequestsMenu, open: () -> Void
    @State private var menu = false

    private var set: Reminder? { reminders.list[r.thing.id] }
    private var shows: Bool { look.isOver || menu || set != nil || reminders.pinned == r.thing.id }

    var body: some View {
        // The pill's room; the pill itself is on top of the row, not in its button.
        let narrow = width < 290, pill = shows ? RemindFace.width(set, now: reminders.clock(), small: narrow) : 0, words = width - (shows ? pill + 10 : 0), size = CGFloat.second(isBig), age = shows ? "" : r.age
        let status = [r.status, r.why].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
        Button(action: open) {
            VStack(alignment: .leading, spacing: isBig ? 1 : 0) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    AgentsText(r.title, words - (age.isEmpty ? 0 : DKFit.width(age, size, .regular) + 10) - (more.isMuted ? PullRequestsMuted.width(isBig, gap: 10) : 0), page: .title(isBig), 550).foregroundStyle(PageInk.row)
                    if more.isMuted || !age.isEmpty { Spacer(minLength: 0) }
                    if more.isMuted { PullRequestsMuted(isBig: isBig) }
                    if !age.isEmpty { Text(age).font(.page(size)).foregroundStyle(PageInk.quiet).fixedSize() }
                }.frame(height: isBig ? 19 : 17)
                PullRequestsFit(options: ["\(status) \u{00B7} \(r.repo)", status, "\(r.status) \u{00B7} \(r.repo)", r.status], width: words, size: size).foregroundStyle(PageInk.quiet).frame(width: words, height: isBig ? 17 : 15, alignment: .leading)
            }
            .frame(width: width, height: PullRequestsLook.row(isBig), alignment: .leading)
            .overlay(alignment: .trailing) { if shows { Color.clear.frame(width: pill, height: RemindFace.height).anchorPreference(key: RemindPlace.self, value: .bounds) { $0 } } }
            .field(look, over)
        }
        .buttonStyle(.plain).help(r.help + more.note)
        .accessibilityElement(children: .ignore).accessibilityLabel(more.said("\(r.title), \(r.repo). \(r.why.isEmpty ? "" : r.why + ". ")\(r.status), open for \(r.age)")).accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }.accessibilityAction(named: more.word, more.mute)
        .modifier(RemindRotor(thing: r.thing, store: reminders))
        .contextMenu { more }
        .overlayPreferenceValue(RemindPlace.self) { place in
            GeometryReader { g in
                if let place {
                    let box = g[place]
                    RemindPill(thing: r.thing, store: reminders, menu: $menu, small: narrow).frame(width: box.width, height: box.height, alignment: .trailing).position(x: box.midX, y: box.midY)
                }
            }
        }
    }
}

/// Kept, not counted. A click shows them.
struct PullRequestsQuiet: View {
    let q: PullRequestsData.Quiet, width: CGFloat, isBig: Bool
    @Binding var isOpen: Bool
    @State private var isOver = false
    var body: some View {
        let word = isOpen ? "Hide" : "Show", end = DKFit.width(word, 12, .medium) + 26, room = width - end
        Button { withAnimation(.dashSmooth) { isOpen.toggle() } } label: {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: isBig ? 1 : 0) {
                    AgentsText(q.title, room, page: .title(isBig), 500).foregroundStyle(PageInk.line).frame(height: isBig ? 19 : 17)
                    PullRequestsFit(options: [q.detail, "Not counted."], width: room, size: .second(isBig)).foregroundStyle(PageInk.quiet).frame(height: isBig ? 17 : 15)
                }.frame(width: room, alignment: .leading)
                HStack(spacing: 5) { Text(word).font(.page(12, 550)); PageChevron(isOpen: isOpen) }.foregroundStyle(PageInk.line).frame(width: end, alignment: .trailing)
            }
            .frame(width: width, height: PullRequestsLook.row(isBig)).field(PullRequestsLook(isOver: isOver)) { isOver = $0 }
        }
        .buttonStyle(.plain).help("\(q.title)\n\(q.detail)").accessibilityLabel("\(q.title). \(q.detail)").accessibilityValue(isOpen ? "Shown" : "Hidden").accessibilityHint("\(word) them")
    }
}

struct PullRequestsNone: View {
    let text: String
    var body: some View { Text(text).font(.page(13)).foregroundStyle(PageInk.quiet).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 10).padding(.vertical, 6) }
}

