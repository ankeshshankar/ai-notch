import DashCore
import NotchCore
import SwiftUI

/// The Agents page's other look: one chat's run as branches. Over it the street of its agents, on the planks the counts
/// that filter it, at the foot a time line to play it again.
struct BranchesBoard: View {
    @ObservedObject var page: AgentsPageModel
    @ObservedObject var model: BranchesModel
    /// The other chats, to change to one of them or to see them together.
    @ObservedObject var lanes: BranchesLanes
    let room: PageRoom
    @State private var sight = BranchSight()
    @Environment(\.dkSmall) private var small
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var row: AgentsRow? { page.snapshot.rows.first { $0.id == model.chat } }

    /// What one of this chat's agents asks, as the page's own ask card knows it.
    private func ask(_ id: String) -> AgentsAsk? { page.asks.first { $0.session == model.chat && ($0.pending?.request.agent ?? BranchRun.chat) == id } }
    /// What is asked by anyone who does not stand on this map keeps its card over it.
    private var others: [AgentsAsk] { page.asks.filter { a in a.session != model.chat || (a.pending != nil && model.run.map { $0.agents[a.pending?.request.agent ?? BranchRun.chat] == nil } ?? true) } }

    var body: some View {
        let run = model.run, name = row?.name ?? "This chat", words = none
        BranchesFrame(room: room, street: street, words: run.map { BranchesStreet.spoken("this chat and each of its agents", $0.counts(at: model.at)) } ?? words?.title ?? "", picked: isOpen ? model.selected : nil, asks: others, page: page, tag: tag,
                      pick: { id in withAnimation(reduce ? nil : .dashSmooth) { model.selected = model.selected == id ? nil : id } }, hasMap: run != nil) {
            BranchesHeader(page: page, lanes: lanes, room: room, current: model.chat, name: model.chat == nil ? words?.title ?? "" : name, small: line ?? words?.title, asked: asked ?? words?.line, isEmpty: run == nil)
        } counts: {
            BranchesBack(lanes: lanes, isBig: room.isBig)
            BranchCounts(counts: run?.counts(at: model.at) ?? [:], filter: model.filter, isBig: room.isBig) { model.selected = nil; model.filter = $0 }
        } map: {
            if let run { map(run) }
        } foot: {
            if let run { foot(run) }
        }
        .onChange(of: page.picked) { model.choose(page.picked) }
    }

    private var isOpen: Bool { model.selected.map { model.run?.isOn($0, at: model.at) ?? false } ?? false }
    private var street: BranchesStreet {
        if let run = model.run { return BranchesStreet(run, chat: model.chat, at: model.at, end: model.end, filter: model.filter, room: room) }
        var empty = BranchesStreet(room: room, isEmpty: true)
        if model.chat == nil, page.snapshot.source.hasData { empty.scene.host = Double(room.pad + room.pick(60, 42)); empty.scene.isHostGlad = true } else { empty.scene.isFog = page.snapshot.source.isSetUp }
        return empty
    }
    /// Nothing to draw: why.
    private var none: (title: String, line: String)? {
        guard model.run == nil else { return nil }
        if !page.snapshot.source.hasData { return AgentsStreet.verdict(page.snapshot) }
        return model.chat == nil ? ("No chats are open", "A chat and its agents show here when one starts.") : ("Reading this chat", "Its steps come from its own log.")
    }
    private func tag(_ id: String) -> (title: String, line: String, tone: DKTone)? {
        guard let run = model.run, let a = run.agents[id] else { return nil }
        let state = run.state(of: id, at: model.at)
        return (a.name, state.kind == .done ? a.resultWords : state.line, BranchBadge.tone(state.kind))
    }

    private var sideWidth: CGFloat { BranchesSide.width(small) + 32 }

    private func map(_ run: BranchRun) -> some View {
        // The map keeps its size and slides aside for the opened agent, so nothing on it changes place.
        BranchMap(model: model, ask: ask, actions: page.actions, canOpen: row?.canOpen ?? true, cut: isOpen ? sideWidth + 22 : 0, sight: sight)
            .offset(x: isOpen ? -sideWidth : 0)
            .overlay(alignment: .leading) { if isOpen { LinearGradient(colors: [BranchInk.ground, BranchInk.ground.opacity(0)], startPoint: .leading, endPoint: .trailing).frame(width: 30).allowsHitTesting(false).transition(.opacity) } }
            .overlay(alignment: .topTrailing) {
                if isOpen, let id = model.selected {
                    BranchesSide(id: id, run: run, at: model.at, isLive: model.isLive, ask: ask(id), now: page.now, actions: page.actions, chat: model.chat, canOpen: row?.canOpen ?? true,
                                 pick: { next in withAnimation(reduce ? nil : .dashSmooth) { model.selected = next } })
                        .id(id).frame(maxHeight: .infinity, alignment: .topLeading).padding(.trailing, small ? 12 : 18).padding(.leading, small ? 20 : 14).padding(.top, 10).frame(width: sideWidth)
                        .transition(reduce ? .identity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
            // Cut at the page's edge, where the map slides out.
            .clipped()
    }

    private func foot(_ run: BranchRun) -> some View {
        let end = max(model.end, run.start + 1), told = model.happened(until: end)
        return VStack(spacing: room.isShort ? 3 : room.pick(10, 5)) {
            BranchesLegend(hasAnswers: run.agents.keys.contains { run.isOn($0, at: model.at) && !run.answered($0, at: model.at).isEmpty }, all: model.all || run.counts(at: model.at)[.done] ?? 0 > 0 ? model.all : nil, near: model.near, sight: sight,
                           fold: { model.all.toggle() }) { model.near.toggle() }.equatable()
            BranchesReplay(start: run.start, end: end, at: model.at, isLive: model.isLive, isPlaying: model.isPlaying, moments: told.moments, waits: told.waits,
                           play: { model.isPlaying ? model.pause() : model.play() }, seek: { model.pause(); model.seek($0) }, goLive: model.goLive, isLow: room.isShort)
        }
    }

    private var asked: String? { model.run?.agents[BranchRun.chat]?.task.map { "You asked: \u{201C}\($0)\u{201D}" } }
    private var line: String? {
        guard let run = model.run else { return nil }
        let n = run.on(at: model.at).count, time = BranchRun.length(model.at - run.start)
        let agents = n == 0 ? "No agents" : n == 1 ? "1 agent" : "\(n) agents", until = model.isGoing || !model.isLive ? " so far" : " in all"
        // The past needs no "so far": the time line says which moment it is.
        if let money = run.money(at: model.at).words { return "\(agents), \(time), \(money)" + (model.isLive ? until : "") }
        // A tool without logs tells no cost, now or later.
        return "\(agents), \(time)\(until)" + (run.agents[BranchRun.chat]?.isPartial == true ? "" : until == " in all" ? ", cost not known" : ", cost not known yet")
    }
}

/// In the sky: how much there is, the chat's name (a menu when there are several), and what you asked.
struct BranchesHeader: View {
    @ObservedObject var page: AgentsPageModel
    @ObservedObject var lanes: BranchesLanes
    let room: PageRoom
    /// The chat shown; nil: all of them.
    let current: String?
    let name: String, small: String?, asked: String?
    /// No street under it: the whole sky is free.
    var isEmpty = false
    private var width: CGFloat { min(room.w - 2 * room.pad, room.pick(1100, 760)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 18) {
                let line = small == name ? "" : small ?? ""
                Text(line).font(.page(room.pick(14, 12.5), 600)).foregroundStyle(PageInk.line).lineLimit(1).fixedSize()
                // A small window has no room for a third line over the roofs.
                if !room.isBig, !isEmpty, let asked { AgentsText(asked, room.w - 2 * room.pad - 24 - DKFit.width(line, 12.5, .semibold), page: 12.5).foregroundStyle(PageInk.quiet) }
            }.frame(height: room.pick(20, 17))
            Group { if page.snapshot.rows.count > 1 || lanes.isMany { menu } else { title } }.frame(height: room.pick(36, 27)).padding(.top, room.pick(2, 1))
            if room.isBig || isEmpty, let asked { AgentsText(asked, width, page: room.pick(15, 13)).foregroundStyle(PageInk.line).padding(.top, room.pick(5, 3)) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var menu: some View {
        Menu {
            if lanes.atWork > 1 || lanes.isMany {
                Toggle(isOn: Binding(get: { current == nil }, set: { _ in lanes.showAll() })) { Text("All chats at work") }.badge(Text("\(lanes.atWork) together"))
                Divider()
            }
            ForEach(page.snapshot.rows) { row in
                Toggle(isOn: Binding(get: { row.id == current }, set: { _ in page.picked = row.id; lanes.show(row.id) })) { Text(row.name) }.badge(Self.words(row, lanes.run(of: row.id), at: lanes.now).map { Text($0) })
            }
        } label: {
            HStack(spacing: room.pick(11, 8)) {
                title
                PageChevron(size: room.pick(14, 11)).foregroundStyle(PageInk.quiet)
            }.contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help(current == nil ? "Choose one chat" : "Choose another chat").accessibilityLabel(current == nil ? name : "Chat: \(name)")
    }

    private var title: some View {
        AgentsText(name, width - 40, page: room.pick(28, 21), 600).foregroundStyle(PageInk.strong).fixedSize().accessibilityAddTraits(.isHeader)
    }
    /// What a chat is about now: "waits for you", "3 agents at work". Whether one of its agents looks stuck is known only
    /// for a chat whose log was read.
    static func words(_ row: AgentsRow, _ run: BranchRun?, at now: Double) -> String? {
        if let counts = run?.laneCounts(at: now), run?.isGoing(at: now) == true {
            if counts[.you] ?? 0 > 0 { return "waits for you" }
            if let n = counts[.stuck], n > 0 { return n == 1 ? "1 looks stuck" : "\(n) look stuck" }
        }
        let n = run.map { run in run.on(at: now).filter { run.isLive($0, at: now) }.count } ?? row.kids.filter { !$0.isBackground && $0.tone == .working }.count
        if row.tone == .waiting { return "waits for you" }
        if n > 0 { return "\(n) \(n == 1 ? "agent" : "agents") at work" }
        return switch row.tone { case .working: "working"; case .done: "finished"; case .failed: "failed"; default: nil }
    }
}

/// On the planks: back to all chats at work.
struct BranchesBack: View {
    @ObservedObject var lanes: BranchesLanes
    let isBig: Bool
    @State private var over = false
    var body: some View {
        if lanes.isMany, lanes.opened != nil {
            Button { lanes.back() } label: {
                Text("\u{2039} " + (lanes.atWork > 1 ? "All \(lanes.atWork) chats" : "All chats")).font(.page(isBig ? 13 : 12, 600)).foregroundStyle(.white).fixedSize()
                    .padding(.horizontal, 8).frame(height: isBig ? 24 : 20).background(.white.opacity(over ? 0.2 : 0.1), in: .rect(cornerRadius: 7, style: .continuous)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { over = $0 }.padding(.leading, -8).help("Back to all chats at work").accessibilityLabel("Back to all chats at work")
        }
    }
}

/// On the planks: how many are in which state; each shows only its own.
struct BranchCounts: View {
    let counts: [BranchState.Kind: Int], filter: BranchState.Kind?, isBig: Bool
    let choose: (BranchState.Kind?) -> Void
    @State private var over: BranchState.Kind?
    var body: some View {
        HStack(spacing: isBig ? 12 : 5) {
            ForEach([BranchState.Kind.you, .stuck, .working, .done].filter { counts[$0] ?? 0 > 0 || filter == $0 }, id: \.self) { kind in
                let n = counts[kind] ?? 0, on = filter == kind
                Button { choose(on ? nil : kind) } label: {
                    // On dark wood, by day too.
                    Text(Self.words(kind, n)).font(.page(isBig ? 13 : 12, 600)).fixedSize()
                        .foregroundStyle(kind == .you ? Color(red: 1, green: 0.796, blue: 0.51) : kind == .stuck ? Color(red: 1, green: 0.68, blue: 0.66) : kind == .working ? .white : Color(red: 0.85, green: 0.82, blue: 0.79))
                        .padding(.horizontal, 8).frame(height: isBig ? 24 : 20)
                        .background(.white.opacity(on ? 0.2 : over == kind ? 0.12 : 0), in: .rect(cornerRadius: 7, style: .continuous)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).onHover { over = $0 ? kind : over == kind ? nil : over }.help(on ? "Show all agents" : "Show only these").accessibilityAddTraits(on ? .isSelected : [])
            }
        }.padding(.leading, -8)
    }
    static func words(_ kind: BranchState.Kind, _ n: Int) -> String {
        switch kind {
        case .you: n == 1 ? "1 needs you" : "\(n) need you"
        case .stuck: n == 1 ? "1 looks stuck" : "\(n) look stuck"
        case .done: "\(n) finished"
        default: "\(n) working"
        }
    }
}

/// Beside the page's search, in both looks.
struct AgentsLookSwitch: View {
    @Binding var look: AgentsLook
    var body: some View { DKSegments(label: "Show agents as", items: [(.list, "List"), (.branches, "Branches")], selection: $look, height: 20, pad: 11).frame(height: 24) }
}

/// A state's mark beside its words.
struct BranchBadge: View {
    let kind: BranchState.Kind
    var size: CGFloat = 14
    var body: some View {
        let name = switch kind {
        case .you: "exclamationmark.circle.fill"
        case .stuck: "clock.fill"
        case .working: "circle.circle"
        case .waiting: "pause.circle.fill"
        case .done: "checkmark.circle.fill"
        }
        Image(systemName: name).font(.system(size: size, weight: kind == .working ? .semibold : .regular)).foregroundStyle(Self.color(kind)).accessibilityHidden(true)
    }
    static func color(_ kind: BranchState.Kind) -> Color {
        switch kind {
        case .you: BranchInk.you
        case .stuck: BranchInk.stuck
        case .working: BranchInk.work
        case .waiting: BranchInk.quiet
        case .done: BranchInk.done
        }
    }
    static func tone(_ kind: BranchState.Kind) -> DKTone { switch kind { case .you: .waiting; case .stuck: .failed; case .working: .working; case .waiting: .idle; case .done: .done } }
}

/// What the bars mean, and the two ways to see more or less of the run.
struct BranchesLegend: View, Equatable {
    let hasAnswers: Bool
    /// All finished ones are shown; nil: there are none to fold.
    let all: Bool?
    /// Only the last minutes are shown.
    let near: Bool
    /// Of a map that can hide some of its rows: what is under its lower edge is said here, where it covers none.
    var sight: BranchSight?
    var fold: () -> Void = {}
    let look: () -> Void
    @Environment(\.dkSmall) private var small
    /// A step of the replay changes none of it.
    nonisolated static func == (a: Self, b: Self) -> Bool { a.hasAnswers == b.hasAnswers && a.all == b.all && a.near == b.near && a.sight === b.sight }
    var body: some View {
        HStack(spacing: small ? 13 : 18) {
            key("Reading", BranchInk.read, 7); key("Editing", BranchInk.edit, 12); key("Running a command", BranchInk.run, 18)
            HStack(spacing: 8) {
                HStack(spacing: 4) { ForEach(0..<4, id: \.self) { _ in Circle().fill(PageInk.quiet).frame(width: 3.5, height: 3.5) } }.accessibilityHidden(true)
                Text("No steps").font(.dk(.rowSub)).foregroundStyle(PageInk.quiet).fixedSize()
            }
            if hasAnswers {
                HStack(spacing: 7) {
                    Canvas { c, size in BranchDrawing.ring(&c, CGPoint(x: size.width / 2, y: size.height / 2), 6.5, .tick) }.frame(width: 16, height: 18).accessibilityHidden(true)
                    Text("You answered").font(.dk(.rowSub)).foregroundStyle(PageInk.quiet).fixedSize()
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
            if let sight { BranchBeyond(sight: sight, isAbove: false).padding(.trailing, small ? 0 : 6) }
            if let all { Button(all ? "Fold finished" : "Show all finished", action: fold).buttonStyle(.page(small ? 24 : 26)) }
            Button(near ? "Show whole run" : "Show last 20 min", action: look).buttonStyle(.page(small ? 24 : 26))
            }.layoutPriority(1)
        }
        .frame(height: small ? 24 : 26)
    }
    private func key(_ words: String, _ color: Color, _ height: CGFloat) -> some View {
        HStack(spacing: 7) {
            Capsule().fill(color).frame(width: 3.5, height: height).frame(height: 18).accessibilityHidden(true)
            Text(words).font(.dk(.rowSub)).foregroundStyle(PageInk.quiet).fixedSize()
        }
    }
}

/// The run's time line: drag it, or play the run again. Its marks are what really happened.
struct BranchesReplay: View {
    let start: Double, end: Double, at: Double, isLive: Bool, isPlaying: Bool
    let moments: [BranchRun.Moment], waits: [ClosedRange<Double>]
    let play: () -> Void, seek: (Double) -> Void, goLive: () -> Void
    /// In a short window it leaves its margins to the map.
    var isLow = false
    @State private var width: CGFloat = 900

    var body: some View {
        let share = (at - start) / (end - start)
        HStack(alignment: .bottom, spacing: 16) {
            Button(isPlaying ? "Pause" : isLive || at >= end - 1 ? "Replay" : "Play", action: play)
                .buttonStyle(.page(28)).frame(width: 80, alignment: .leading).help("Plays the whole run again in \(Int(BranchesModel.playTime)) seconds")
            VStack(spacing: isLow ? 2 : 3) {
                BranchMarks(start: start, end: end, width: width, moments: moments, seek: seek).equatable().frame(height: 18)
                BranchTrack(share: min(1, max(0, share)), waits: waits.map { ($0.lowerBound - start) / (end - start)...($0.upperBound - start) / (end - start) }, words: BranchRun.clock(at), move: { p in seek(start + p * (end - start)) })
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
            }
            Button("Back to live", action: goLive).buttonStyle(.page(28)).opacity(isLive ? 0 : 1).disabled(isLive).accessibilityHidden(isLive)
        }
        .frame(height: isLow ? 40 : 44)
    }
    /// The words that are complete within so many letters.
    private static func whole(_ words: Substring, _ most: Int) -> String {
        let start = words.prefix(most)
        return String(words.count <= most ? words : start.lastIndex(of: " ").map { start[..<$0] } ?? start).trimmingCharacters(in: .whitespaces)
    }
    static func short(_ words: String) -> String {
        guard words.count > 30 else { return words }
        // The name gives way, never what happened to it.
        for end in [" asks you", " goes quiet", " starts", " done", " failed", " stopped"] where words.hasSuffix(end) { return whole(words.dropLast(end.count), 29 - end.count) + "\u{2026}" + end }
        return whole(words[...], 29) + "\u{2026}"
    }
}

/// The words over the time line, each at its moment. A step of the replay changes none of them.
private struct BranchMarks: View, Equatable {
    let start: Double, end: Double, width: CGFloat
    let moments: [BranchRun.Moment]
    let seek: (Double) -> Void
    nonisolated static func == (a: Self, b: Self) -> Bool { a.start == b.start && a.end == b.end && a.width == b.width && a.moments == b.moments }
    var body: some View {
        ZStack(alignment: .topLeading) {
            let marks = BranchRun.fitting(moments, x: { ($0 - start) / (end - start) * width }, width: { Double(DKFit.width(BranchesReplay.short($0), 12, .regular)) }, within: 0...max(1, width), slack: 24)
            ForEach(marks, id: \.moment.id) { m in
                Button { seek(m.moment.at + 1) } label: { Text(BranchesReplay.short(m.moment.words)).font(.dk(.rowSub)).foregroundStyle(PageInk.quiet).fixedSize().frame(height: 18).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("\(BranchRun.clock(m.moment.at))  \(m.moment.words)").accessibilityLabel("Go to \(BranchRun.clock(m.moment.at)), \(m.moment.words)").position(x: m.x, y: 9)
            }
        }
    }
}

/// When somebody waited for you, on the time line; what is still to come is paler. Drawn again only when the knob passes one.
private struct BranchWaits: View, Equatable {
    let waits: [ClosedRange<Double>]
    let passed: Int
    nonisolated static func == (a: Self, b: Self) -> Bool { a.passed == b.passed && a.waits == b.waits }
    var body: some View {
        Canvas { c, size in
            let w = size.width, y = size.height / 2
            for (i, wait) in waits.enumerated() {
                let x = w * wait.lowerBound, wide = max(4, w * (wait.upperBound - wait.lowerBound))
                // The ground's own colour around it, so two close ones stay two.
                c.fill(Path(roundedRect: CGRect(x: x - 1.5, y: y - 4, width: wide + 3, height: 8), cornerRadius: 4), with: .color(BranchInk.ground))
                c.fill(Path(roundedRect: CGRect(x: x, y: y - 2.5, width: wide, height: 5), cornerRadius: 2.5), with: .color(BranchInk.you.opacity(i < passed ? 1 : 0.45)))
            }
        }
    }
}

/// A slider that is only a line and a knob; the system's own steps with the arrow keys and for VoiceOver.
private struct BranchTrack: View {
    let share: Double
    /// When somebody waited for you.
    let waits: [ClosedRange<Double>]
    let words: String
    let move: (Double) -> Void
    @FocusState private var focused: Bool
    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(PageInk.track).frame(height: 5)
                Capsule().fill(LinearGradient(colors: [BranchInk.work.opacity(0.35), BranchInk.work], startPoint: .leading, endPoint: .trailing)).frame(width: max(6, w * share), height: 5)
                BranchWaits(waits: waits, passed: waits.count { $0.lowerBound <= share }).equatable().allowsHitTesting(false)
                Circle().fill(BranchInk.ground).frame(width: 17, height: 17).offset(x: (w - 14) * share - 1.5)
                Circle().fill(DK.main).frame(width: 14, height: 14).modifier(KeyRing(isOn: focused, shape: Circle().inset(by: -2), width: 3)).offset(x: (w - 14) * share)
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { move(min(1, max(0, $0.location.x / max(1, w)))) })
        }
        .frame(height: 20)
        .focusable().focused($focused).focusEffectDisabled()
        .onMoveCommand { d in if d == .left || d == .right { move(min(1, max(0, share + (d == .left ? -0.01 : 0.01)))) } }
        .accessibilityRepresentation { Slider(value: Binding(get: { share }, set: { move(min(1, max(0, $0))) }), in: 0...1, step: 0.02) { Text("Time") }.accessibilityValue(words) }
    }
}
