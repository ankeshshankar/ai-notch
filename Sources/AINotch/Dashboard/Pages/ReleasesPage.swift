import BoardCore
import DashCore
import SwiftUI

/// The Releases page is the way out: at the left the parcels that wait on the quay, one for each change, then the houses
/// of Dev and Stage, and at the end the lighthouse, which is Production. What is on its way is lit, what failed is red,
/// what is not known lies in fog. Under it what the next version holds, its steps, and the one that is opened. Nothing
/// here starts or stops anything; the one action is the roll back of the last production update, which asks first.
struct ReleasesPage: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore
    @ObservedObject var state: DashboardState
    @StateObject private var page: ReleasesPageModel

    init(model: ReleaseBoardModel, board: ReleaseBoardStore, state: DashboardState) {
        self.model = model; self.board = board; self.state = state
        _page = StateObject(wrappedValue: model.fixture ? ReleasesPageModel(ReleasesSample.make()) : ReleasesPageModel(model))
    }

    var body: some View {
        ReleasesContent(snapshot: page.snapshot, query: model.query, retry: { state.refresh() }) { ReleasesMenu(model: model, board: board, state: state) }
            .onAppear { page.setVisible(state.visible) }
            .onChange(of: state.visible) { page.setVisible(state.visible) }
            .onDisappear { page.setVisible(false) }
    }
}

struct ReleasesContent<Controls: View>: View {
    let snapshot: ReleasesSnapshot
    var query = ""
    /// For pictures and checks: what is opened, and what is under the pointer.
    var picked: ReleasesPick?, over: ReleasesPick?
    var retry: () -> Void = {}
    @ViewBuilder var controls: Controls
    @StateObject private var touch = ReleasesTouch()
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { g in page(ReleasesPlan(width: g.size.width, height: g.size.height)) }
            .onAppear { if let picked { touch.picked = picked }; if let over { touch.point(over, inPicture: true) } }
            .onChange(of: picked) { touch.picked = picked }
            .onChange(of: over) { touch.point(over, inPicture: true) }
    }

    /// What the page shows apart from what is pointed at and opened.
    private struct Shown: Equatable { var plan: ReleasesPlan, snapshot: ReleasesSnapshot, query: String }
    private struct Reached: Equatable { var shown: Shown, picked: ReleasesPick? }

    private func page(_ plan: ReleasesPlan) -> some View {
        let s = snapshot, q = query.trimmingCharacters(in: .whitespaces), changes = s.changes(q), today = s.today(q), big = plan.isBig
        let stand = plan.parcels(changes)
        // One that is gone is not opened any more; then the first step is, the most urgent one.
        let picked = touch.picked.flatMap { p in ReleasesOpened(p, in: s, isFirst: false) == nil || (p.isChange && !changes.contains { p == .change($0.id) }) ? nil : p }
        let opened = picked ?? s.steps.first.map { .step($0.id) }
        let shown = opened.flatMap { ReleasesOpened($0, in: s, isFirst: $0 == s.steps.first.map { .step($0.id) }) }
        let over = touch.over, base = Shown(plan: plan, snapshot: s, query: q)
        let marks = (over.map { [$0] } ?? []) + [over, picked].compactMap { p -> [ReleasesPick]? in if case .step(let id) = p { s.parts(of: id) } else { nil } }.flatMap(\.self)
        return ZStack(alignment: .topLeading) {
            DashKept.view(base) {
                ZStack(alignment: .topLeading) {
                    IssuesGround().frame(width: plan.width, height: plan.listsHigh).offset(y: plan.ground)
                    ReleasesScene(plan: plan, look: look(plan, stand.all, stand.more)).contentShape(Rectangle()).onTapGesture { touch.toggle(nil) }
                }
            }
            ReleasesMarks(plan: plan, parcels: stand.all, over: marks, picked: picked)
            if stand.more > 0, let last = stand.all.map(\.x).max() {
                Text("+\(stand.more)").font(StudioFont.system(big ? 13 : 12, 600).monospacedDigit()).foregroundStyle(IssuesInk.head).fixedSize()
                    .offset(x: last + plan.slot * 0.5 + 7, y: plan.quay - plan.pick(22, 18)).help("\(stand.more) more in the list")
            }
            DashKept.view(base) {
                ZStack(alignment: .topLeading) {
                    ReleasesLabels(snapshot: s, plan: plan)
                    words(plan)
                    headings(plan, changes)
                }
            }
            lists(plan, changes, today, q, opened)
            side(plan, base, today, shown, picked)
            DashKept.view(Reached(shown: base, picked: picked)) { ReleasesReach(snapshot: s, plan: plan, parcels: stand.all, changes: changes, touch: touch, picked: picked) }
                .focusable(interactions: .activate).focused($focused).focusEffectDisabled()
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return, .escape]) { key($0.key, opened, changes) }
                .accessibilityElement(children: .contain).accessibilityLabel("The way to production")
            card(plan, stand.all, changes)
        }
        .frame(width: plan.width, height: plan.height, alignment: .topLeading)
    }

    private func look(_ plan: ReleasesPlan, _ parcels: [ReleasesParcel], _ more: Int) -> ReleasesScene.Look {
        let s = snapshot, end = (parcels.map(\.x).max() ?? plan.pad) + (parcels.isEmpty ? 0 : plan.slot * (more > 0 ? 1.6 : 0.7))
        let fog = s.changes.isEmpty ? (s.isReadingChanges || s.changesNote != nil ? 1 : 0) : s.changesNote != nil || s.isReadingChanges ? 0.7 : 0
        return ReleasesScene.Look(parcels: parcels, lights: s.panels.map { $0.rows.map(s.light) }, health: s.health, fog: fog, fogFrom: fog > 0 ? end : 0)
    }

    // MARK: Keys

    /// Up and down go through the list of the one that is opened, left and right to the next list.
    private func key(_ key: KeyEquivalent, _ opened: ReleasesPick?, _ changes: [ReleasesChange]) -> KeyPress.Result {
        let all: [[ReleasesPick]] = [changes.map { .change($0.id) }, snapshot.steps.map { .step($0.id) }, snapshot.panels.flatMap { p in p.rows.map { .part(p.place, $0.name) } }].filter { !$0.isEmpty }
        let list = opened.flatMap { o in all.firstIndex { $0.contains(o) } }
        func go(_ p: ReleasesPick) { touch.point(nil, inPicture: false); touch.isFollowed = true; touch.picked = p }
        switch key {
        case .upArrow, .downArrow:
            guard let list, let opened, let at = all[list].firstIndex(of: opened) else { return .ignored }
            go(all[list][min(max(at + (key == .downArrow ? 1 : -1), 0), all[list].count - 1)])
        case .leftArrow, .rightArrow:
            guard let list else { return .ignored }
            let next = list + (key == .rightArrow ? 1 : -1)
            guard all.indices.contains(next) else { return .handled }
            go(all[next][0])
        case .return:
            guard let o = opened.flatMap({ ReleasesOpened($0, in: snapshot, isFirst: false) }), let url = o.url else { return .ignored }
            SafeLink.open(url, for: o.link)
        default:
            guard touch.picked != nil else { return .ignored }
            touch.picked = nil
        }
        return .handled
    }

    // MARK: The sentence, and what is not as fresh as it should be

    private func words(_ plan: ReleasesPlan) -> some View {
        let big = plan.isBig, size: CGFloat = big ? 28 : 21, s = snapshot
        return HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(s.label).font(StudioFont.system(big ? 14.5 : 13, 650)).foregroundStyle(IssuesInk.head).fixedSize()
                    controls.frame(height: big ? 18 : 13)
                }
                .frame(height: big ? 18 : 13).padding(.bottom, 3)
                if let bad = s.failure {
                    DKWords(bad).font(StudioFont.system(big ? 14 : 12.5, 600).monospacedDigit()).foregroundStyle(DK.red).frame(height: big ? 18 : 16).padding(.bottom, big ? 3 : 1)
                        .help(bad).accessibilityElement(children: .ignore).accessibilityLabel(bad)
                }
                ViewThatFits(in: .horizontal) {
                    title(size); title(size * 0.86)
                    Text(DKFit.name(s.title, width: 400, size: size * 0.8, weight: .semibold, lines: 1).first ?? s.title).font(StudioFont.system(size * 0.8, 600)).foregroundStyle(IssuesInk.head).fixedSize()
                }
                .frame(height: big ? 34 : 26).help(s.title).accessibilityElement(children: .ignore).accessibilityLabel(s.title).accessibilityAddTraits(.isHeader)
                DKWords(s.detail).font(StudioFont.system(big ? 15 : 13, 400)).foregroundStyle(ReleasesInk.detail).frame(height: big ? 20 : 17).padding(.top, big ? 4 : 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            notes(plan).fixedSize()
        }
        .frame(width: plan.quayEnd - plan.pad - plan.pick(24, 6), alignment: .topLeading)
        .offset(x: plan.pad, y: big ? 12 : 0)
    }
    private func title(_ size: CGFloat) -> some View {
        Text(snapshot.title).font(StudioFont.system(size, 600)).tracking(plan(size)).foregroundStyle(IssuesInk.head).lineLimit(1).fixedSize()
    }
    private func plan(_ size: CGFloat) -> CGFloat { size > 24 ? -0.5 : -0.3 }

    /// Only when something is not fresh or a service is not well: what could not be read, and when it last was.
    private func notes(_ plan: ReleasesPlan) -> some View {
        let s = snapshot, isStale = !s.appSource.isFresh || !s.runsSource.isFresh, font = StudioFont.system(plan.isBig ? 12.5 : 12, 400)
        return VStack(alignment: .trailing, spacing: plan.isBig ? 5 : 2) {
            if !s.troubles.isEmpty {
                HStack(spacing: 16) {
                    ForEach(s.troubles) { t in
                        HStack(spacing: 7) {
                            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(DK.amber).accessibilityHidden(true)
                            Text(t.id).font(font).foregroundStyle(IssuesInk.agent).fixedSize()
                        }.help(t.detail).accessibilityElement(children: .combine).accessibilityHint(t.detail)
                    }
                }
            }
            if isStale {
                note(s.runsSource, "pipelines", font)
                note(s.appSource, "app releases", font)
                if s.isAppOld { Text("The app rows are from an earlier read.").font(font).foregroundStyle(ReleasesInk.detail).fixedSize() }
            }
        }
    }
    /// The kit's note for old data gives the time alone; two sources need their names.
    private func note(_ source: DKSource, _ what: String, _ font: Font) -> some View {
        HStack(spacing: 7) {
            if case .old = source { Text(what.prefix(1).uppercased() + what.dropFirst()).font(font).foregroundStyle(IssuesInk.agent).fixedSize() }
            DKSourceNote(source, what: what, retry: retry)
        }
    }

    // MARK: On the quay

    private func headings(_ plan: ReleasesPlan, _ changes: [ReleasesChange]) -> some View {
        let big = plan.isBig, y = plan.quay + (big ? 11 : 7), high: CGFloat = big ? 20 : 17
        return ZStack(alignment: .topLeading) {
            ReleasesChangesHeading(snapshot: snapshot, changes: changes, query: query.trimmingCharacters(in: .whitespaces), isBig: big)
                .frame(width: plan.parcelsEnd - plan.pad, height: high, alignment: .leading).offset(x: plan.pad, y: y)
            ForEach(snapshot.panels) { p in
                ReleasesPlaceHeading(panel: p, isBig: big).frame(width: plan.headWide(p.place.index), height: high, alignment: .leading).offset(x: plan.headLeft(p.place.index), y: y)
            }
        }
    }

    // MARK: Under it

    private func lists(_ plan: ReleasesPlan, _ changes: [ReleasesChange], _ today: [ReleasesToday], _ q: String, _ opened: ReleasesPick?) -> some View {
        let top = plan.pick(12, 8), high = max(0, plan.listsHigh - top - 6)
        return ZStack(alignment: .topLeading) {
            ReleasesChangeList(snapshot: snapshot, changes: changes, query: q, isBig: plan.isBig, touch: touch, over: touch.over, opened: opened, isFollowed: touch.isFollowed, isFocused: focused)
                .frame(width: plan.wide(0) + 20, height: high, alignment: .topLeading).offset(x: plan.left(0) - 10, y: plan.ground + top)
            ReleasesStepList(snapshot: snapshot, isBig: plan.isBig, touch: touch, over: touch.over, opened: opened, isFollowed: touch.isFollowed, isFocused: focused)
                .frame(width: plan.wide(1) + 20, height: high, alignment: .topLeading).offset(x: plan.left(1) - 10, y: plan.ground + top)
        }
    }

    private func side(_ plan: ReleasesPlan, _ base: Shown, _ today: [ReleasesToday], _ shown: ReleasesOpened?, _ picked: ReleasesPick?) -> some View {
        let top = shown == nil ? plan.pick(12, 8) : plan.pick(15, 10)
        return VStack(alignment: .leading, spacing: 0) {
            if let shown {
                ReleasesSide(opened: shown, isBig: plan.isBig, wide: plan.wide(2), isPicked: picked != nil) { touch.picked = nil }
                Rectangle().fill(DK.ink(0.09)).frame(height: 1).padding(.top, plan.pick(16, 10)).padding(.bottom, plan.pick(8, 5))
            }
            DashKept.view(base) { ReleasesTodayList(snapshot: base.snapshot, rows: today, query: base.query, isBig: plan.isBig) }.frame(width: plan.wide(2) + 20).padding(.horizontal, -10)
        }
        .frame(width: plan.wide(2), height: max(0, plan.listsHigh - top - 6), alignment: .topLeading)
        .offset(x: plan.left(2), y: plan.ground + top)
    }

    // MARK: Pointing

    @ViewBuilder private func card(_ plan: ReleasesPlan, _ parcels: [ReleasesParcel], _ changes: [ReleasesChange]) -> some View {
        if touch.isOnPicture, let over = touch.over {
            Group {
                switch over {
                case .change(let id):
                    if let c = changes.first(where: { $0.id == id }), let at = parcels.first(where: { $0.id == id }) {
                        ReleasesCard(title: c.full, line: ReleasesWords.line(c), tone: c.hasFailed ? .failed : .idle, x: at.x, top: at.y - plan.layer, plan: plan)
                    }
                case .part(let place, let name):
                    if let row = snapshot.part(place, name), let i = ReleasesReach.names.firstIndex(of: name) {
                        let box = plan.spot(place.index, i)
                        ReleasesCard(title: "\(place.title), \(name)", line: [[row.version, row.detail].compactMap(\.self).joined(separator: ", "), row.help].filter { !$0.isEmpty }.joined(separator: "\n"), tone: row.tone, x: box.x + box.wide / 2, top: box.y, plan: plan)
                    }
                case .step: EmptyView()
                }
            }
            .id(over).transition(.opacity.animation(.easeOut(duration: 0.12)))
        }
    }
}

/// Over the parcels' list: what they are, how many, and whether all of them came through.
private struct ReleasesChangesHeading: View {
    let snapshot: ReleasesSnapshot, changes: [ReleasesChange]
    let query: String, isBig: Bool

    var body: some View {
        // How they came through is said of all of them, also while a search shows a part.
        let n = changes.count, every = snapshot.changes.count, failed = snapshot.changes.filter(\.hasFailed).count, size: CGFloat = isBig ? 13.5 : 12.5
        let end = every == 0 ? nil : failed == 0 ? (snapshot.changesNote == nil ? "All merged" : "Not all read") : "\(every - failed) merged, \(failed) failed"
        HStack(spacing: isBig ? 8 : 6) {
            Text(snapshot.changesTitle).font(StudioFont.system(size, 650)).foregroundStyle(IssuesInk.head).fixedSize().accessibilityAddTraits(.isHeader)
            if n > 0 { Text(query.isEmpty ? "\(n) \(n == 1 ? "change" : "changes")" : "\(n) of \(snapshot.changes.count)").font(StudioFont.system(isBig ? 12.5 : 11.5, 450).monospacedDigit()).foregroundStyle(IssuesInk.agent).fixedSize().help(end ?? "") }
            InfoMark(text: "Pull requests on the main branch that production does not have, from the code on this Mac as it was last fetched. They are sorted by what their titles say: feat, fix, chore and the like. The rest is under Other.")
            Spacer(minLength: 0)
            if snapshot.isReadingChanges, n > 0 { DashSpinner(size: 11) }
            if let end { ViewThatFits(in: .horizontal) { said(end, failed); if failed > 0 { said("\(failed) failed", failed) }; Color.clear.frame(width: 0, height: 1) } }
        }
        .lineLimit(1)
    }
    private func said(_ text: String, _ failed: Int) -> some View {
        var out = AttributedString(text)
        if failed > 0, let r = out.range(of: "\(failed) failed") { out[r].foregroundColor = DK.red }
        return Text(out).font(StudioFont.system(isBig ? 12 : 11.5, 450).monospacedDigit()).foregroundStyle(IssuesInk.agent).fixedSize()
    }
}

/// At the foot of each place: its name, the version there, and whom it is for.
private struct ReleasesPlaceHeading: View {
    let panel: ReleasesPanel, isBig: Bool
    var body: some View {
        let size: CGFloat = isBig ? 13.5 : 12.5, isUnknown = panel.version == "Not known" || panel.version == "Reading"
        let name = Text(panel.place.title).font(StudioFont.system(size, 650)).foregroundStyle(IssuesInk.head)
        let version = Text(panel.version).font(StudioFont.system(size, 500).monospacedDigit()).foregroundStyle(isUnknown ? ReleasesInk.detail : IssuesInk.head)
        let who = Text(panel.place.who).font(StudioFont.system(isBig ? 12.5 : 11.5, 400)).foregroundStyle(ReleasesInk.detail)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 7) { name; version; who }.fixedSize()
            HStack(alignment: .firstTextBaseline, spacing: 7) { name; version }.fixedSize()
            name.fixedSize()
        }
        .lineLimit(1).help("\(panel.place.title), \(panel.version). \(panel.place.who)")
        .accessibilityElement(children: .ignore).accessibilityLabel("\(panel.place.title), \(panel.version). \(panel.place.who)").accessibilityAddTraits(.isHeader)
    }
}

/// The kit's mark; for something that is only not there, an empty ring, so it does not look like a finished one.
struct ReleasesMark: View {
    let tone: DKTone
    var size: CGFloat = 14
    var body: some View {
        if tone == .idle { Circle().strokeBorder(DK.ink3, lineWidth: 1.4).frame(width: size, height: size).accessibilityHidden(true) }
        else { DKMark(tone, size: size) }
    }
}

extension ReleasesWords {
    /// Without its first part: "Today, 10:50 AM" as "10:50 AM"; else the first word: "Failed 12 min ago" as "Failed".
    static func shorter(_ text: String) -> [String] {
        if let comma = text.range(of: ", ") { let rest = text[comma.upperBound...]; return [rest.prefix(1).uppercased() + rest.dropFirst()] }
        return text.contains(" ") ? [String(text.prefix { $0 != " " })] : []
    }
    static func line(_ c: ReleasesChange, now: Double = Date().timeIntervalSince1970) -> String {
        c.hasFailed ? "\(c.source), pipeline failed" : "\(c.source), \(c.isMerge ? "merged" : "added") \(ReleasesTime.day(c.at, now: now))"
    }
}

