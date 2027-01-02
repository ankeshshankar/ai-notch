import Combine
import NotchCore
import SwiftUI

// The Code tab: the lines Claude Code wrote, beside what git has. Every month of the last 26 weeks is a house, every day a
// window in it (`CodePicture.swift`); under it the repositories of the last 30 days, and those of the day pointed at or
// chosen. The sums are `CodeCount`'s. It only reads.

struct CodePage: View {
    @ObservedObject var model: ReleaseBoardModel
    @EnvironmentObject private var window: DashboardState
    @StateObject private var feed = CodePageFeed()

    var body: some View {
        CodeBoard(state: model.fixture ? CodePageFixture.state("normal", query: model.query) : feed.state, usage: { window.pane = .usage })
            .onAppear { feed.show(query: model.query); feed.set(window.visible ? model.sessions : nil) }
            .onDisappear { feed.set(nil) }
            .onChange(of: window.visible) { _, seen in feed.set(seen ? model.sessions : nil) }
            .onChange(of: model.query) { feed.show(query: model.query) }
    }
}

/// Follows the session store while the page is in sight, and publishes only what changed on the page.
@MainActor
final class CodePageFeed: ObservableObject {
    @Published private(set) var state = CodePageState()
    private weak var sessions: SessionStore?
    private var query = ""
    private var following: AnyCancellable?

    func set(_ next: SessionStore?) {
        guard let next else { following = nil; return }
        guard following == nil else { return }
        sessions = next
        // Git's history is read when somebody looks, and not again for five minutes.
        next.codePageOpened()
        following = Publishers.Merge3(next.$usage.map { _ in () }, next.$gitLines.map { _ in () }, next.$now.map { Int($0 / 60) }.removeDuplicates().map { _ in () })
            .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] in MainActor.assumeIsolated { self?.make() } }
        make()
    }
    func show(query: String) { self.query = query; if following != nil { make() } }

    private func make() {
        guard let store = sessions else { return }
        let next = CodePageState.make(.init(lines: store.usage.lines, git: store.gitLines, isScanning: store.usage.isScanning, now: store.now, query: query))
        if next != state { state = next }
    }
}

/// The page itself, from plain values.
struct CodeBoard: View {
    let state: CodePageState
    var usage: () -> Void = {}
    /// For pictures: the day the pointer is on, counted back from today.
    var pointed: Int?

    private enum Part: Hashable { case street }
    private typealias S = CodePageState
    /// The day the pointer is on, the one the keyboard is on, and the one that was chosen and stays.
    @State private var spot: String?
    @State private var keyed: String?
    @State private var chosen: String?
    @FocusState private var focus: Part?
    @State private var isQuiet = false

    private var isBare: Bool { state.source == .reading || state.isEmpty }
    private var words: CodeWords { CodeWords(state: state) }
    /// The day the pointer, or the keyboard, is on.
    private var over: String? {
        if let pointed { return state.days.dropLast(pointed).last?.id }
        return spot ?? (focus == .street && !isQuiet ? keyed : nil)
    }

    var body: some View {
        PageFrame { room in
            let at = CodePlace(room, isWhole: isBare), set = CodeHouses(state, place: at)
            PageStill(scene: CodeScene(look: .init(houses: set, isWriting: !isBare && state.today?.wrote.isEmpty == false, sleeper: state.source == .ready && state.isEmpty, isFog: state.source == .reading)), water: at.water - DK.bar)
                .frame(width: room.w, height: at.ground - DK.bar).placed(0, DK.bar)
            PageCalm(room: room, top: at.floor + 1, width: room.w, height: at.ground - at.floor - 1)
            names(at, set)
            title(at)
            if !isBare { ever(at) }
            pointing(at, set)
            PageGround().frame(width: room.w, height: max(room.h - at.ground, 0)).placed(0, at.ground)
            if !isBare {
                lists(room).placed(0, at.ground + room.pick(5, 6))
                PageFoot(text: CodeWords.covers, isBig: room.isBig).help(UsageLines.help).placed(room.pad, room.h - room.pick(29, 22))
            }
            PageTagLayer(tag: tag(at, set), width: room.w).frame(width: room.w, height: room.h)
        }
        .onChange(of: focus) { _, now in
            isQuiet = now != nil && PageFocus.isByMouse
            keyed = now == nil || isQuiet ? nil : chosen ?? state.today?.id
        }
        // A day that is no longer in the 26 weeks.
        .onChange(of: state.days.first?.id) { if let c = chosen, !state.days.contains(where: { $0.id == c }) { chosen = nil } }
    }

    // MARK: Words on the picture

    private func title(_ at: CodePlace) -> some View {
        let room = at.room, big = room.isBig
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("Code").font(.page(big ? 13.5 : 12.5, 650)).foregroundStyle(PageInk.strong)
                InfoMark(text: CodeWords.about)
            }
            HStack(spacing: 9) {
                if state.source == .reading { DashSpinner(size: 14) }
                ProductionName(words.headline).font(.page(big ? 28 : 21, 600)).foregroundStyle(PageInk.strong)
            }
            .padding(.top, big ? 3 : 1).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            ProductionName(words.line).font(.page(big ? 15 : 13)).foregroundStyle(PageInk.line).padding(.top, big ? 2 : 1)
        }
        .frame(width: room.w - 2 * room.pad - (isBare ? 0 : room.pick(300, 220)), alignment: .leading).placed(room.pad, DK.bar + room.pick(14, 6))
    }

    /// All that is on record, and the way to the tokens.
    private func ever(_ at: CodePlace) -> some View {
        let room = at.room, big = room.isBig
        return VStack(alignment: .trailing, spacing: 0) {
            Text(state.since.map { "Since \($0)" } ?? "On record").font(.page(big ? 13.5 : 12.5, 450)).foregroundStyle(PageInk.label)
            Text(CodeWords.sum(state.ever)).font(.page(big ? 18 : 15, 600)).foregroundStyle(PageInk.strong).padding(.top, big ? 6 : 4)
            Text(CodeWords.count(state.ever.files, "edit")).font(.page(big ? 13 : 12)).foregroundStyle(PageInk.line).padding(.top, big ? 2 : 1)
        }
        .fixedSize().placedRight(at.x1, DK.bar + room.pick(14, 6))
        .accessibilityElement(children: .ignore).accessibilityLabel(state.since.map { "Since \($0)" } ?? "On record").accessibilityValue(CodeWords.spoken(state.ever, git: nil)).accessibilityAddTraits(.isStaticText)
    }

    /// The weekdays at the left, and under each house its month with the lines of it.
    private func names(_ at: CodePlace, _ set: CodeHouses) -> some View {
        let room = at.room, size: CGFloat = room.isBig ? 12 : 11
        return DashKept.view(set) {
            ZStack(alignment: .topLeading) {
                ForEach([(0, "Mon"), (2, "Wed"), (4, "Fri"), (6, "Sun")], id: \.0) { row, name in
                    if let f = set.frame(row) { Text(name).font(.page(size, 450)).foregroundStyle(PageInk.axis).fixedSize().placedRight(at.x0 - room.pick(12, 9), f.midY - room.pick(8, 7)) }
                }
                ForEach(set.all, id: \.id) { h in
                    let sum = h.added > 0 ? CodeWords.short(h.added) : "", isWide = DKFit.width(h.name + "  " + sum, size, .semibold) <= h.width
                    Text("\(Text(h.name).font(.page(size, 600)).foregroundStyle(h.added > 0 ? PageInk.strong : PageInk.far))\(Text(isWide && !sum.isEmpty ? "  " + sum : "").font(.page(size, 450)).foregroundStyle(PageInk.label))")
                        .fixedSize().placedMiddle(h.left + h.width / 2, at.floor + room.pick(10, 7))
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    // MARK: Pointing

    private func pointing(_ at: CodePlace, _ set: CodeHouses) -> some View {
        let room = at.room, top = set.eaves, last = state.days.count - 1, isKeyed = focus == .street && !isQuiet, index = { (id: String?) in id.flatMap { d in state.days.firstIndex { $0.id == d } } }
        func find(_ p: CGPoint) -> String? { isBare ? nil : set.day(at: CGPoint(x: p.x, y: p.y + top)).map { state.days[$0].id } }
        return ZStack(alignment: .topLeading) {
            if !isBare, let f = set.frame(last) { ring(f, top, PageInk.strong.opacity(0.5), 1) }
            if let i = index(chosen), let f = set.frame(i) { ring(f, top, PageInk.strong, 1.5) }
            if let i = index(over), let f = set.frame(i) { ring(f, top, isKeyed && spot == nil ? DK.ring : PageInk.strong.opacity(0.85), isKeyed && spot == nil ? 2 : 1) }
            Color.clear.contentShape(Rectangle())
                .onContinuousHover { phase in
                    let next: String? = if case .active(let p) = phase { find(p) } else { nil }
                    if next != spot { spot = next }
                }
                .onTapGesture { p in if let id = find(p) { choose(id) } }
        }
        .frame(width: room.w, height: at.floor - top)
        .focusable(!isBare).focused($focus, equals: .street).focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            guard !isBare, last >= 0 else { return .ignored }
            isQuiet = false
            let i = index(keyed) ?? last, step = switch press.key { case .leftArrow: -7; case .rightArrow: 7; case .upArrow: -1; default: 1 }
            // A step out of the weeks stays where it is, but the newest day is always reached.
            keyed = state.days[i + step < 0 ? i : min(i + step, last)].id
            return .handled
        }
        .onKeyPress(.return) { if let keyed { choose(keyed); return .handled } else { return .ignored } }
        .onKeyPress(.escape) { if chosen != nil { chosen = nil; return .handled } else { return .ignored } }
        .accessibilityElement(children: .ignore).accessibilityLabel("Lines of code by day, 26 weeks").accessibilityValue(CodeChartWords(state).spoken).accessibilityChartDescriptor(CodeChartWords(state))
        .accessibilityChildren { ForEach(state.days.filter { !$0.wrote.isEmpty }) { d in Button(d.full) { choose(d.id) }.accessibilityValue(CodeWords.spoken(d.wrote, git: d.git)).accessibilityAddTraits(chosen == d.id ? .isSelected : []) } }
        .accessibilityHidden(isBare)
        .placed(0, top)
    }
    private func ring(_ f: CGRect, _ top: CGFloat, _ color: Color, _ width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(color, lineWidth: width).frame(width: f.width + 6, height: f.height + 6).placed(f.minX - 3, f.minY - top - 3).allowsHitTesting(false)
    }
    private func choose(_ id: String) { chosen = chosen == id ? nil : id }

    private func tag(_ at: CodePlace, _ set: CodeHouses) -> PageTag? {
        guard !isBare, let id = over, let i = state.days.firstIndex(where: { $0.id == id }), let f = set.frame(i) else { return nil }
        return PageTag(title: id == state.today?.id ? "Today" : state.days[i].title, line: CodeWords.day(state.days[i]), at: CGPoint(x: f.midX, y: f.minY - 2))
    }

    // MARK: The lists

    private func lists(_ room: PageRoom) -> some View {
        let gap = room.pick(64, 30), all = room.w - 2 * room.pad - gap, long = (all * 0.56).rounded(.down)
        return PageLists(room: room, top: CodePlace(room).ground, spacing: gap) {
            repoList(room, width: long).frame(width: long, alignment: .topLeading)
            dayList(room, width: all - long).frame(width: all - long, alignment: .topLeading)
        }
    }

    private func repoList(_ room: PageRoom, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                PageHeading(title: "By repository", note: "30 days", isBig: room.isBig)
                mark("Claude Code", PageInk.bar, room.isBig)
                if state.repos.contains(where: { $0.git != nil }) { mark("Git", PageInk.copy, room.isBig) }
            }
            if state.repos.isEmpty { quiet("Claude Code changed nothing in a repository in 30 days.", room.isBig) }
            // Before the rows: after them it is below the fold as soon as there are more than a few repositories.
            if let outside = words.outside { quiet(outside, room.isBig).help(words.outsideHelp).padding(.bottom, room.pick(4, 2)) }
            rows(state.repos, room, width)
            PageLink("Tokens and cost", isBig: room.isBig) { usage() }.padding(.top, room.pick(10, 6))
        }
    }
    private func mark(_ name: String, _ color: Color, _ big: Bool) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color).frame(width: 9, height: 9)
            Text(name).font(.page(big ? 12.5 : 11.5)).foregroundStyle(PageInk.label).fixedSize()
        }
        .accessibilityHidden(true)
    }

    /// The day the pointer or the keyboard is on, else the chosen one, else today.
    private func dayList(_ room: PageRoom, width: CGFloat) -> some View {
        let id = over ?? chosen ?? state.today?.id ?? "", day = state.days.first { $0.id == id } ?? S.Day(id: id), repos = state.byDay[id] ?? [], big = room.isBig, isToday = id == state.today?.id
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                PageHeading(title: isToday ? "Today" : day.title, total: day.wrote.isEmpty ? nil : CodeWords.sum(day.wrote), isBig: big)
                if chosen != nil { Button("Back to today") { chosen = nil }.buttonStyle(.words(big ? 12.5 : 11.5, height: big ? 20 : 18, pad: 6)).fixedSize() }
            }
            if repos.isEmpty { quiet(isToday ? "Claude Code has changed nothing yet today." : "Claude Code changed nothing that day.", big) }
            rows(repos, room, width)
            if let git = day.git { quiet("Git has \(CodeWords.sum(git)) \(isToday ? "today" : "that day"), by everyone.", big).padding(.top, big ? 6 : 3) }
            // Before the first edit of a day, the last day that had some is worth more than an empty page.
            if isToday, repos.isEmpty, let last = state.lastDay {
                PageHeading(title: last.title, note: "the last day with edits", total: CodeWords.sum(last.wrote), isBig: big).padding(.top, big ? 22 : 12)
                rows(state.byDay[last.id] ?? [], room, width)
            }
        }
    }
    private func quiet(_ text: String, _ big: Bool) -> some View { Text(text).font(.page(big ? 12.5 : 11.5)).foregroundStyle(PageInk.quiet).fixedSize(horizontal: false, vertical: true).padding(.top, 4) }

    /// A bar for what Claude Code wrote and a thinner one for git, on one scale.
    private func rows(_ repos: [S.Repo], _ room: PageRoom, _ width: CGFloat) -> some View {
        let big = room.isBig, size: CGFloat = big ? 13.5 : 12.5, small: CGFloat = big ? 12.5 : 11.5, most = Double(max(repos.map { max($0.wrote.added, $0.git?.added ?? 0) }.max() ?? 0, 1))
        let name = min(max(big ? 130 : 100, (repos.map { DKFit.width($0.name, size, .regular) }.max() ?? 0) + 4), width * 0.36)
        let sum = (repos.map { DKFit.width(CodeWords.sum($0.wrote, isShort: true), size, .semibold) }.max() ?? 0) + 4, git = (repos.compactMap(\.git).map { DKFit.width(Self.git($0), small, .medium) }.max() ?? 0) + 2
        return LazyVStack(spacing: 0) {
            ForEach(repos) { r in
                HStack(spacing: 10) {
                    ProductionName(r.name).font(.page(size)).foregroundStyle(PageInk.row).frame(width: name, alignment: .leading)
                    VStack(spacing: 2) {
                        UsageShare(share: Double(r.wrote.added) / most, height: 6, color: PageInk.bar).frame(height: 6)
                        if let g = r.git { UsageShare(share: Double(g.added) / most, height: 4, color: PageInk.copy).frame(height: 4) }
                    }
                    Text(CodeWords.sum(r.wrote, isShort: true)).font(.page(size, 550)).foregroundStyle(PageInk.strong).fixedSize().frame(width: sum, alignment: .trailing)
                    if git > 2 { Text(r.git.map(Self.git) ?? "").font(.page(small)).foregroundStyle(PageInk.quiet).fixedSize().frame(width: git, alignment: .trailing) }
                }
                .frame(height: big ? 28 : 23).contentShape(Rectangle()).pageRow(PageRowField(), out: 10)
                .help(r.id.isEmpty ? "" : (r.id as NSString).abbreviatingWithTildeInPath)
                .accessibilityElement(children: .ignore).accessibilityLabel(r.name).accessibilityValue(CodeWords.spoken(r.wrote, git: r.git)).accessibilityAddTraits(.isStaticText)
            }
        }
    }
    private static func git(_ t: LineTally) -> String { t.isEmpty ? "nothing in git" : "git +\(CodeWords.short(t.added))" }
}

/// For VoiceOver: the days as a chart it can play.
struct CodeChartWords: AXChartDescriptorRepresentable {
    let state: CodePageState
    init(_ s: CodePageState) { state = s }
    var spoken: String {
        guard let today = state.today, let most = state.days.max(by: { $0.wrote.added < $1.wrote.added }), !most.wrote.isEmpty else { return "Nothing on record" }
        return "Today: \(CodeWords.count(today.wrote.added, "line")). Most: \(most.full), \(most.wrote.added.formatted())."
    }
    func makeChartDescriptor() -> AXChartDescriptor {
        let x = AXCategoricalDataAxisDescriptor(title: "Day", categoryOrder: state.days.map(\.full))
        let y = AXNumericDataAxisDescriptor(title: "Lines", range: 0...Double(max(state.days.map(\.wrote.added).max() ?? 0, 1)), gridlinePositions: []) { CodeWords.count(Int($0), "line") }
        return AXChartDescriptor(title: "Lines of code by day", summary: spoken, xAxis: x, yAxis: y, series: [
            AXDataSeriesDescriptor(name: "Lines", isContinuous: false, dataPoints: state.days.map { AXDataPoint(x: $0.full, y: Double($0.wrote.added)) })])
    }
}
