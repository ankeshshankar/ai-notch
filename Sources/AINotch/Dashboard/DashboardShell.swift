import AppKit
import BoardCore
import Combine
import DashCore
import SwiftUI

// The window around every page: the sky, the bar with the pages (a picture and its name, always) and search at its right,
// the week as a line of light under it, then the page. The window's own three buttons stand at the bar's left.
//
// How a page lives in it
// - A page gets the whole width and starts under the line of the week: `DK.bar` points down. It draws no background of its
//   own; the sky shows between its panels.
// - Colours, night and day: `DK`. Sizes: `DashShellSize`; `@Environment(\.dkSmall)` is true under `DK.smallWidth` points.
// - Going from Today to another page moves towards the place in the street that page is about, and back the same way
//   (`DashStage`). From one page to another the new one fades in. Both can turn round half way.

/// The numbers beside the pages' pictures, seen on every page but Today, which shows the things themselves: each is a number its page shows too, by that page's own rule. A page without one
/// has nothing to say, or its source was not read yet.
struct DashCounts: Equatable {
    struct Count: Equatable {
        var number: Int
        /// What it counts, for the tooltip and VoiceOver: "need you".
        var words: String
        /// Set when it asks for something: the number takes its colour.
        var tone: DKTone?
    }
    private var all: [DashTab: Count] = [:]
    subscript(_ tab: DashTab) -> Count? { all[tab] }

    /// Nil is not known. Neither that nor a zero is shown.
    init(needsYou: Int? = nil, agents: Int? = nil, pullRequests: Int? = nil, alerts: Int? = nil) {
        func set(_ tab: DashTab, _ n: Int?, _ words: String, _ tone: DKTone? = nil) { if let n, n > 0 { all[tab] = Count(number: n, words: words, tone: tone) } }
        set(.today, needsYou, needsYou == 1 ? "needs you" : "need you", .waiting)
        set(.agents, agents, "waiting or running")
        set(.pullRequests, pullRequests, pullRequests == 1 ? "needs you" : "need you")
        set(.production, alerts, alerts == 1 ? "alert" : "alerts", .failed)
    }

    /// From the counts and the rules the pages use themselves; nothing is read for it.
    @MainActor
    static func live(_ model: ReleaseBoardModel, now: Double = Date().timeIntervalSince1970) -> DashCounts {
        guard let sessions = model.sessions else { return DashCounts() }
        let counts = WorkCounts.live(model, now: now), asking = Set(sessions.approvals.pending.map(\.request.session))
        // As on Today: a guess is worse than no number.
        var isKnown = TodaySource.of(model.prod?.snapshot, now: now) != .reading
        if let b = model.builds {
            let runs = TodaySource.worst([TodaySource.of(on: b.bitbucketOn, status: b.bitbucket.status, at: b.bitbucket.fetchedAt, now: now), TodaySource.of(on: b.easOn, status: b.eas.status, at: b.eas.fetchedAt, now: now)])
            isKnown = isKnown && (runs.hasData || !runs.isSetUp)
        }
        let reviews = model.reviews.map { TodaySource.of(on: $0.isOn, status: $0.status, at: $0.updatedAt, now: now).hasData } ?? false
        return DashCounts(needsYou: isKnown ? counts.needsYou : nil,
                          agents: AgentsSnapshot.active(sessions.shown, asking: asking, now: now),
                          pullRequests: reviews ? counts.pullRequestsNeedingYou.count : nil, alerts: counts.production)
    }
}

private struct DKPictureKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// A picture drawn off the screen, where nothing moves.
    var dkPicture: Bool { get { self[DKPictureKey.self] } set { self[DKPictureKey.self] = newValue } }
}

/// The window's measures.
enum DashShellSize {
    /// From this width the pages have their large sizes.
    static let big: CGFloat = 1240
    static func isBig(_ window: CGFloat) -> Bool { window >= big }
    /// The bar, and the band of the line of the week, whose middle is `rail` points down.
    static let bar: CGFloat = 56, week: CGFloat = 20, rail: CGFloat = 62
    /// A page in the bar.
    static func tab(isBig: Bool) -> CGFloat { isBig ? 88 : 80 }
    /// The middle of a page's place in the bar, from the window's left edge.
    static func middle(_ tab: DashTab, _ window: CGFloat) -> CGFloat {
        let all = DashTab.allCases, i = CGFloat(all.firstIndex(of: tab) ?? 0)
        return window / 2 + (i + 0.5 - CGFloat(all.count) / 2) * DashShellSize.tab(isBig: isBig(window))
    }
    static func search(isBig: Bool) -> CGFloat { isBig ? 250 : 186 }
    /// The window's three buttons end 79 points from its left edge.
    static let buttons: CGFloat = 92
    /// Around a pane that floats on the window (Setup's), and between its edge and its rows.
    static let inset: CGFloat = 8
}

struct DashShell<Ground: View, Bar: View, Page: View>: View {
    /// Under the bar, over the whole window: the street of Today.
    @ViewBuilder var ground: Ground
    @ViewBuilder var bar: (_ isBig: Bool) -> Bar
    @ViewBuilder var page: Page

    /// The room given, not the room the page takes: a page too wide for it must still turn to its small form.
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .top) {
                ground.frame(maxWidth: .infinity, maxHeight: .infinity)
                // The page is drawn over the bar: a question on it dims the whole window.
                bar(DashShellSize.isBig(g.size.width))
                page.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .environment(\.dkSmall, g.size.width < DK.smallWidth)
            .frame(width: g.size.width, height: g.size.height)
        }
        .background { DashSky() }
    }
}
extension DashShell where Ground == EmptyView {
    init(@ViewBuilder bar: @escaping (_ isBig: Bool) -> Bar, @ViewBuilder page: () -> Page) { self.init(ground: { EmptyView() }, bar: bar, page: page) }
}

// MARK: From page to page

/// Today and the page that shows. Today stays where it is while another page is in front: the way back is as quick as the
/// way there. It is told that it is not seen, and then does nothing.
struct DashStage<Today: View, Page: View>: View {
    let pane: DashPane
    @ViewBuilder var today: (_ isAway: Bool) -> Today
    @ViewBuilder var page: (DashPane) -> Page
    /// Today is made when it is first shown.
    @State private var hasToday = false

    var body: some View {
        let away = pane != .today
        ZStack(alignment: .top) {
            if hasToday || !away { today(away).zIndex(0).accessibilityHidden(away) }
            if away {
                page(pane).padding(.top, DK.bar).id(pane).zIndex(1)
                    .transition(.asymmetric(insertion: .modifier(active: DashPageFade(there: 0), identity: DashPageFade(there: 1)), removal: .modifier(active: DashPageFade(there: 0), identity: DashPageFade(there: 1))))
            }
        }
        .animation(DashStageMotion.turn, value: pane)
        .onAppear { if !away { hasToday = true } }
        .onChange(of: pane) { if pane == .today { hasToday = true } }
    }
}

enum DashStageMotion {
    /// The way there and back; Today's own movement (its picture and its words) has the same time.
    static let seconds = 0.62
    @MainActor static var turn: Animation { Motion.reduce ? .easeInOut(duration: 0.16) : .spring(duration: seconds, bounce: 0) }
    static func step(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }
}

/// A page comes in the second half of the way, and is the first to go on the way back.
private struct DashPageFade: ViewModifier, Animatable {
    var there: Double
    var animatableData: Double { get { there } set { there = newValue } }
    func body(content: Content) -> some View { content.opacity(DashStageMotion.step(0.45, 1, there)).allowsHitTesting(there > 0.6) }
}

// MARK: The bar

/// The bar with its numbers and the week. They follow the window's own clock and the board's changes: no reads and no timer.
struct DashLiveBar: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var state: DashboardState
    let isBig: Bool
    @AppStorage(AgentsLook.key) private var look = AgentsLook.list
    @AppStorage(UsageMeasure.key) private var measure = UsageMeasure.cost
    @State private var counts = DashCounts()
    @State private var week = DashWeek()

    var body: some View {
        DashBar(pane: state.pane, counts: counts, week: week, isBig: isBig, prompt: DashBarWords.prompt(state.pane), query: $model.query, pick: { [state] in state.tab = $0 }) {
            if state.pane == .agents { AgentsLookSwitch(look: $look) }
            if state.pane == .usage { UsageMeasureSwitch(measure: $measure) }
        }
        .onAppear(perform: count)
        .onReceive(model.$now) { _ in count() }
        .onReceive(model.$snapshot) { _ in count() }
    }

    private func count() {
        let next = model.fixture ? DashCounts.sample : DashCounts.live(model)
        if next != counts { counts = next }
        let line = model.fixture ? DashWeek.sample : DashWeek.live(model, now: Date().timeIntervalSince1970)
        if line != week { week = line }
    }
}

enum DashBarWords {
    static func prompt(_ pane: DashPane) -> String { pane == .pullRequests ? "Search pull requests" : pane == .today ? "Search today" : "Search" }
}

/// The pages in the middle, search at the right, and beside it the choice of how the page is shown, where a page has one.
struct DashBar<Choice: View>: View {
    let pane: DashPane
    let counts: DashCounts
    let week: DashWeek
    let isBig: Bool
    let prompt: String
    @Binding var query: String
    let pick: (DashTab) -> Void
    @ViewBuilder var choice: Choice
    @State private var isSearching = false

    var body: some View {
        ZStack(alignment: .top) {
            DashDragArea().frame(height: DashShellSize.bar)
            DashNav(tab: pane.tab, counts: counts, isBig: isBig, pick: pick).equatable()
            HStack(spacing: 10) {
                // A page that is not its tab's first says its own name.
                if pane != pane.tab.panes[0] { Text(pane.title).font(StudioFont.system(13, 600)).foregroundStyle(DK.ink1).lineLimit(1).fixedSize().allowsHitTesting(false).accessibilityAddTraits(.isHeader) }
                Spacer(minLength: 0)
                // The field takes its place while it is open.
                choice.opacity(isSearching ? 0 : 1).allowsHitTesting(!isSearching).accessibilityHidden(isSearching).padding(.trailing, 38)
            }
            .frame(height: 32).padding(.top, 12).padding(.leading, DashShellSize.buttons).padding(.trailing, 16)
            DashSearch(query: $query, isOpen: $isSearching, prompt: prompt, width: DashShellSize.search(isBig: isBig))
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 12).padding(.trailing, 16)
            DashWeekLine(week: week) { pick(.usage) }.equatable().padding(.top, DashShellSize.rail - DashShellSize.week / 2)
        }
        .animation(.easeOut(duration: 0.16), value: isSearching)
    }
}

/// The seven pages. The arrow keys go from one to the next once the keyboard is here.
struct DashNav: View, Equatable {
    let tab: DashTab
    let counts: DashCounts
    let isBig: Bool
    let pick: (DashTab) -> Void
    @FocusState private var focused: Bool
    /// A click brings the arrow keys here too, but the ring is only for the keyboard.
    @State private var hasRing = false
    @State private var over: DashTab?

    nonisolated static func == (a: DashNav, b: DashNav) -> Bool { a.tab == b.tab && a.counts == b.counts && a.isBig == b.isBig }

    var body: some View {
        HStack(spacing: 0) { ForEach(DashTab.allCases) { item($0) } }
            .focusable().focused($focused).focusEffectDisabled()
            .onChange(of: focused) { hasRing = focused && !PageFocus.isByMouse }
            .onMoveCommand { hasRing = true; move($0) }
            .accessibilityElement(children: .contain).accessibilityLabel("Pages")
    }

    private func item(_ t: DashTab) -> some View {
        let on = t == tab, count = counts[t], strong = on || over == t
        return Button { pick(t) } label: {
            ZStack(alignment: .top) {
                DashIconView(icon: t.icon).padding(.top, 9)
                Text(t.title).font(StudioFont.system(isBig ? 12 : 11.5, on ? 600 : 500)).lineLimit(1).fixedSize().frame(height: 15).padding(.top, 30)
                if let count {
                    Text("\(count.number)").font(StudioFont.system(11, 650)).monospacedDigit().foregroundStyle(count.tone == .waiting ? DK.navNeed : count.tone == .failed ? DK.navBad : DK.navCount)
                        .fixedSize().frame(height: 13).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, DashShellSize.tab(isBig: isBig) / 2 + 14).padding(.top, 5)
                        .opacity(tab == .today ? 0 : 1).animation(.easeInOut(duration: 0.2), value: tab == .today)
                }
                if on { Capsule().fill(DK.navLine).frame(width: 16, height: 2).padding(.top, 50) }
            }
            .foregroundStyle(strong ? DK.navOn : DK.nav)
            .frame(width: DashShellSize.tab(isBig: isBig), height: DashShellSize.bar, alignment: .top)
            .overlay { if focused, hasRing, on { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(DK.ring, lineWidth: 2).padding(EdgeInsets(top: 3, leading: 3, bottom: 1, trailing: 3)) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .onHover { over = $0 ? t : over == t ? nil : over }
        .animation(.easeOut(duration: 0.12), value: strong)
        .help(count.map { "\(t.title), \($0.number) \($0.words)" } ?? "")
        .accessibilityLabel(t.title).accessibilityValue(count.map { "\($0.number) \($0.words)" } ?? "")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func move(_ d: MoveCommandDirection) {
        let all = DashTab.allCases
        guard let i = all.firstIndex(of: tab) else { return }
        if d == .up || d == .left, i > 0 { pick(all[i - 1]) }
        if d == .down || d == .right, i + 1 < all.count { pick(all[i + 1]) }
    }
}

extension DashTab {
    var icon: DashIcon {
        switch self {
        case .today: .today
        case .agents: .agents
        case .pullRequests: .pullRequests
        case .releases: .releases
        case .production: .production
        case .issues: .issues
        case .usage: .usage
        }
    }
}

/// Dragging it moves the window and a double click zooms it, as a title bar does.
private struct DashDragArea: View {
    var body: some View {
        Color.clear.contentShape(Rectangle())
            .onTapGesture(count: 2) { NSApp.keyWindow?.performZoom(nil) }
            .gesture(WindowDragGesture())
            .accessibilityHidden(true)
    }
}

/// A glass that opens to a field. Esc clears it and closes it; left empty it closes by itself.
struct DashSearch: View {
    @Binding var query: String
    @Binding var isOpen: Bool
    let prompt: String
    let width: CGFloat
    @FocusState private var focused: Bool
    @State private var isOver = false
    @State private var isReady = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous), open = isOpen || !query.isEmpty
        ZStack(alignment: .trailing) {
            shape.fill(DK.field).overlay(shape.strokeBorder(focused ? DK.ring.opacity(0.55) : DK.hair, lineWidth: 1))
                .frame(width: open ? width : 32).opacity(open ? 1 : 0)
            HStack(spacing: 0) {
                DashIconView(icon: .search, size: 18, weight: 1.6).foregroundStyle(isOver || open ? DK.navOn : DK.nav).frame(width: 32, height: 32)
                // Always there, so that opening the search makes nothing new while it moves.
                TextField("", text: $query, prompt: Text(prompt).foregroundStyle(DK.ink3)).textFieldStyle(.plain).font(StudioFont.system(13.5, 400)).foregroundStyle(DK.ink1)
                    .focused($focused)
                    .onExitCommand(perform: close)
                    .accessibilityLabel(prompt)
                    .opacity(open ? 1 : 0).disabled(!open && !isReady).allowsHitTesting(open).accessibilityHidden(!open)
                if open {
                    if !query.isEmpty {
                        Button(action: close) { DashIconView(icon: .close, size: 12, weight: 2).foregroundStyle(DK.ink2).frame(width: 30, height: 32).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }
            }
            .frame(width: open ? width : 32, alignment: .leading)
        }
        .frame(width: open ? width : 32, height: 32, alignment: .trailing)
        .contentShape(shape)
        .onHover { isOver = $0 }
        .onTapGesture { start() }
        .animation(Motion.reduce ? .easeOut(duration: 0.12) : .spring(duration: 0.28, bounce: 0.06), value: open)
        .accessibilityElement(children: open ? .contain : .ignore).accessibilityLabel("Search").accessibilityAddTraits(open ? [] : .isButton).accessibilityAction { start() }
        .help(open ? "" : "Search (\u{2318}F)")
        .onReceive(NotificationCenter.default.publisher(for: .boardFocusSearch)) { _ in start() }
        .onChange(of: isReady) { if isReady { focused = true; DispatchQueue.main.async { isOpen = true } } }
        .onChange(of: focused) { if !focused { isReady = false; if query.isEmpty { isOpen = false } } }
        .onChange(of: query) { if !query.isEmpty { isOpen = true } }
        .onAppear { if !query.isEmpty { isOpen = true } }
    }

    /// It takes the keyboard first and opens after that: the first time, AppKit needs a while to set up typing, and
    /// nothing should move then.
    private func start() {
        if isReady { focused = true; isOpen = true } else { isReady = true }
    }
    private func close() { query = ""; focused = false; isReady = false; isOpen = false }
}

// MARK: Pictures

extension DashCounts {
    /// Made up, for pictures.
    static let sample = DashCounts(needsYou: 2, agents: 5, pullRequests: 3)
}
extension DashWeek {
    @MainActor static let sample = DashWeek(TodayFixture.today().snapshot.limit)
}

/// A page drawn off the screen in the window it lives in, so that it has the room it really has.
struct DashPicture<Page: View>: View {
    let pane: DashPane
    var counts = DashCounts.sample
    var week = DashWeek.sample
    var query = ""
    var look = AgentsLook.list
    var measure = UsageMeasure.cost
    @ViewBuilder var page: Page

    var body: some View {
        DashShell {
            DashBar(pane: pane, counts: counts, week: week, isBig: $0, prompt: DashBarWords.prompt(pane), query: .constant(query), pick: { _ in }) {
                if pane == .agents { AgentsLookSwitch(look: .constant(look)) }
                if pane == .usage { UsageMeasureSwitch(measure: .constant(measure)) }
            }
        } page: { page.padding(.top, DK.bar) }
        .environment(\.dkPicture, true)
    }
}
