import AppKit
import SwiftUI

// What lies over the room only when it is asked for: names and details for the pointer, the notices in the top row, the menu.

/// What the pointer can rest on, and a click can open.
enum StudioSpot: Hashable { case agent(String), window, rail, reel, host, words(String) }

/// A name and a few short lines about it: under the pointer, and for VoiceOver.
struct StudioTag: Equatable {
    enum Tone { case plain, amber, red }
    struct Line: Equatable {
        var text: String
        var tone = Tone.plain
    }
    var title: String
    var lines: [Line] = []
    var spoken: String { lines.map(\.text).joined(separator: ", ") }
}

/// A thing to know, in the top row while the notch is open; a click opens where it belongs.
struct StudioNotice: Equatable, Identifiable {
    var id: String
    var text: String
    var isCalm = false
}
struct StudioMenuItem: Equatable, Identifiable {
    var id: String
    var title: String
}

/// The words for what the room shows without words, beside the scene. Nil: there is nothing to say about it.
struct StudioHints: Equatable {
    var window: StudioTag?
    var rail: StudioTag?
    var reel: StudioTag?
    var host = StudioTag(title: "Notch", lines: [.init(text: "Nothing needs you")])
    var notices: [StudioNotice] = []
    var menu: [StudioMenuItem] = []
}

/// Names, details, notices and the menu: which are there, how far they are faded in, and where they stand.
@MainActor
final class StudioOver {
    /// A short fade. It has no swing, so it is no spring.
    private struct Fade {
        var x = 0.0, t = 0.0, speed = 14.0
        mutating func step(_ dt: Double, _ calm: Bool) {
            x = calm ? t : x + (t - x) * (1 - exp(-dt * speed))
            if abs(t - x) < 0.004 { x = t }
        }
        var isStill: Bool { x == t }
    }

    var hints = StudioHints() { didSet { if hints != oldValue { rewrite(from: oldValue) } } }
    var actions = StudioActions()
    private(set) var isMenuOpen = false
    /// What the pointer rests on; `seen` is what the tag still says while it fades.
    private(set) var spot: StudioSpot?

    private let engine: StudioEngine, keys: StudioKeys
    private unowned let view: NSView
    private var names: [String: (piece: StudioPiece, text: String)] = [:]
    private let tag = StudioPiece(), left = StudioPiece(), right = StudioPiece(), more = StudioPiece(), menu = StudioPiece()
    private var nameFade = Fade(), tagFade = Fade(speed: 20), menuFade = Fade(speed: 20)
    private var said: StudioTag?, tagPlace = SIMD2(0.0, 0.0), extra = 0
    /// The pointer has come to rest here: names come up when it slows down, not when it passes through.
    private var dwell = 0.0, isIn = false, before: (at: SIMD2<Double>, time: Double)?, helpFrom: (key: String, time: Double)?

    init(engine: StudioEngine, keys: StudioKeys, view: NSView) {
        self.engine = engine
        self.keys = keys
        self.view = view
        for piece in [left, right, more, tag, menu] { view.addSubview(piece) }
    }

    /// What takes clicks, the uppermost last.
    var pieces: [StudioPiece] { [left, right, more, menu] }
    /// Where one of them is seen, for a check that clicks it.
    func button(_ id: String) -> CGRect? { pieces.lazy.compactMap { $0.button(id) }.first }
    /// All of it, for pictures.
    var all: [StudioPiece] { names.values.map(\.piece) + [left, right, more, tag, menu] }
    var isMoving: Bool { !nameFade.isStill || !tagFade.isStill || !menuFade.isStill }
    private var isFree: Bool { engine.isOpen && engine.p.x > 0.9 && engine.page == nil && !isMenuOpen }

    // MARK: the pointer

    /// `words` names what the pointer is on among the words, and where the words about it go.
    func track(_ at: SIMD2<Double>?, words: (key: String, tag: StudioTag, x: Double, y: Double)?, now: Double = CACurrentMediaTime()) {
        let dt = min(0.1, before.map { now - $0.time } ?? 0), way = at.flatMap { a in before.map { hypot(a.x - $0.at.x, a.y - $0.at.y) } } ?? 0
        before = at.map { ($0, now) }
        let isOver = at.map { isFree && $0.y > 38 && $0.y < StudioSize.quiet - (engine.stage.x > 0.5 ? 7 : 0) && abs($0.x) < engine.width.x / 2 } ?? false
        if !isOver { dwell = 0; isIn = false } else if !isIn, dt > 0, way / dt < 450 { dwell += dt; isIn = dwell >= 0.12 }
        // Words about a button wait longer: it says what it does.
        if words?.key != helpFrom?.key { helpFrom = words.map { ($0.key, now) } }
        let helps = words.map { $0.key == "studio:more" || now - (helpFrom?.time ?? now) > 0.5 } ?? false
        rest(at: isIn ? at : nil, words: helps && isFree ? words : nil)
    }
    /// The pointer stands there: at once, for pictures and checks.
    func rest(at: SIMD2<Double>?, words: (key: String, tag: StudioTag, x: Double, y: Double)? = nil) {
        spot = words.map { .words($0.key) } ?? at.flatMap(hit)
        if case .agent(let id)? = spot { engine.hovered = id } else { engine.hovered = nil }
        // Without Metal there are no characters to know the chats by.
        nameFade.t = isFree && ((at?.y ?? 0) > 84 || keys.areShown || StudioRenderer.isMissing) ? 1 : 0
        if let words { write(words.tag, words.x, words.y) } else if let spot, let it = about(spot) {
            let x: Double, y: Double
            switch spot {
            case .agent(let id): x = engine.crew.first { $0.id == id }.map { StudioSize.slotX($0.slot) } ?? 0; y = 54
            case .rail: x = max(-240, min(240, at?.x ?? 0)); y = 60
            case .window: x = 0; y = 130
            case .reel: x = -54; y = 84
            default: x = 0; y = 84
            }
            write(it, x, y)
        } else { tagFade.t = 0 }
    }
    private func write(_ it: StudioTag, _ x: Double, _ y: Double) {
        if said != it { said = it; tag.show(StudioTagWords(tag: it)) }
        tagPlace = SIMD2(x, y)
        tagFade.t = 1
    }

    /// What is at that place in the room.
    func hit(_ at: SIMD2<Double>) -> StudioSpot? {
        guard isFree, at.y > 38, at.y < StudioSize.quiet - (engine.stage.x > 0.5 ? 7 : 0), abs(at.x) < engine.width.x / 2 else { return nil }
        if at.y > 84, let w = engine.crew.first(where: { $0.mood != .gone && $0.slot < StudioSize.places && abs(at.x - StudioSize.slotX($0.slot)) < 33 }) { return .agent(w.id) }
        for (spot, box) in places where box.contains(CGPoint(x: at.x, y: at.y)) { return spot }
        return nil
    }
    /// The things that have words, the smaller before what is behind it.
    var places: [(spot: StudioSpot, box: CGRect)] {
        var list: [(StudioSpot, CGRect)] = []
        if hints.reel != nil { list.append((.reel, CGRect(x: -72, y: 136, width: 36, height: 34))) }
        list.append((.host, CGRect(x: -26, y: 122, width: 52, height: 48)))
        if hints.rail != nil { list.append((.rail, CGRect(x: -engine.width.t / 2 + 26, y: 39, width: engine.width.t - 52, height: 14))) }
        if hints.window != nil { list.append((.window, CGRect(x: -62, y: 56, width: 124, height: 68))) }
        return list
    }
    /// What there is to say about it.
    func about(_ spot: StudioSpot) -> StudioTag? {
        switch spot {
        case .agent(let id): engine.scene.agents.first { $0.id == id }.map { agent in Self.about(agent, item: engine.items.first { $0.agent == id }) }
        case .window: hints.window
        case .rail: hints.rail
        case .reel: hints.reel
        case .host: hints.host
        case .words: nil
        }
    }
    static func about(_ agent: StudioScene.Agent, item: StudioItem?) -> StudioTag {
        let line: StudioTag.Line = switch agent.status {
        case .working: .init(text: [agent.step.isEmpty ? "Working" : agent.step, agent.minutes > 0 ? "\(agent.minutes) min" : nil].compactMap { $0 }.joined(separator: ", "))
        case .waiting: .init(text: "Waits for you", tone: .amber)
        case .failed: .init(text: item.map { $0.what.prefix(1).uppercased() + $0.what.dropFirst() } ?? "Stopped", tone: .red)
        case .finished: .init(text: agent.minutes > 0 ? "Finished \(PlainTime.ago(Double(agent.minutes) * 60))" : "Finished just now")
        case .resting: .init(text: agent.minutes > 0 ? "Finished \(PlainTime.ago(Double(agent.minutes) * 60))" : "Resting")
        }
        return StudioTag(title: agent.name, lines: [line])
    }

    // MARK: the menu

    func setMenu(_ open: Bool) {
        guard open != isMenuOpen, !open || !hints.menu.isEmpty else { return }
        isMenuOpen = open
        menuFade.t = open ? 1 : 0
        if open { rest(at: nil) }
    }

    // MARK: every frame

    func step(_ dt: Double, calm: Bool) {
        if !engine.isOpen { nameFade.t = 0; tagFade.t = 0; menuFade.t = 0; isMenuOpen = false; spot = nil; isIn = false }
        nameFade.step(dt, calm)
        tagFade.step(dt, calm)
        menuFade.step(dt, calm)
    }
    /// `x` is where the notch's middle is in the view.
    func place(_ x: Double) {
        let w = engine.isRoomShown ? engine.words : StudioEngine.Words(), half = w.width / 2, chrome = w.chrome, room = chrome * engine.room
        for (id, name) in names where !engine.scene.agents.contains(where: { $0.id == id }) { name.piece.removeFromSuperview(); names[id] = nil }
        for w in engine.crew where w.mood != .gone && w.slot < StudioSize.places {
            guard let agent = engine.scene.agents.first(where: { $0.id == w.id }) else { continue }
            var name = names[w.id] ?? { let made = StudioPiece(); view.addSubview(made, positioned: .below, relativeTo: left); return (made, "") }()
            if name.text != agent.name { name.text = agent.name; name.piece.show(StudioNameWords(name: agent.name)) }
            names[w.id] = name
            name.piece.put(x + StudioSize.slotX(w.slot) - 34, StudioSize.bench + 3, nameFade.x * room * clamp01(w.sp.there.x))
        }
        left.put(x - half + 46, 8, hints.notices.isEmpty ? 0 : chrome)
        right.put(x + engine.notch.width / 2 + 8, 8, hints.notices.isEmpty ? 0 : chrome)
        if engine.scene.extra != extra {
            extra = engine.scene.extra
            more.show(StudioRowButton(id: "extra", text: "\(extra) more", ink: StudioInk.plate, size: 11.5) { [weak self] in self?.actions.go(.host) })
        }
        more.put(x + half - 46 - Double(more.frame.width), 7, extra > 0 ? chrome : 0)
        let wide = Double(tag.frame.width), room2 = half - 8
        tag.put((x + min(room2 - wide, max(-room2, tagPlace.x - wide / 2))).rounded(), tagPlace.y.rounded(), tagFade.x * room)
        menu.put(x - half + 8, 40, menuFade.x * chrome)
    }

    // MARK: words

    private func rewrite(from old: StudioHints) {
        if hints.menu != old.menu { menu.show(StudioMenuWords(items: hints.menu) { [weak self] in self?.actions.choose($0) }) }
        if hints.notices != old.notices { arrange() }
        if let spot, spot != .words("studio:more"), let it = about(spot), it != said, tagFade.t == 1 { said = it; tag.show(StudioTagWords(tag: it)) }
    }
    /// As many notices as there is room for: beside the menu first, then on the other side of the camera.
    private func arrange() {
        let font = StudioFont.ns(12, 550), side = (StudioSize.wide - engine.notch.width) / 2
        var free = [side - 46 - 6, side - 8 - 104], rows: [[StudioNotice]] = [[], []], used = 0.0
        for notice in hints.notices {
            let wide = Double(WholeWords.width(notice.text, font)) + 18 + 2
            guard let i = free.firstIndex(where: { $0 >= wide }) else { continue }
            free[i] -= wide
            rows[i].append(notice)
            if i == 0 { used += wide }
        }
        let actions = { [weak self] (id: String) in if let self { self.actions.notice(id) } }
        for (piece, row) in zip([left, right], rows) {
            piece.show(HStack(spacing: 2) {
                ForEach(row) { notice in StudioRowButton(id: "notice:\(notice.id)", text: notice.text, ink: notice.isCalm ? StudioInk.quiet : StudioInk.notice) { actions(notice.id) } }
            }.fixedSize())
        }
        engine.leastWidth = hints.notices.isEmpty ? 0 : min(StudioSize.wide, max(rows[1].isEmpty ? 0 : StudioSize.wide, 2 * (46 + used + 10) + engine.notch.width))
    }
    /// Colours changed with the system's contrast: everything is written again.
    func renew() {
        for piece in all { piece.forget() }
        for (id, name) in names { name.piece.show(StudioNameWords(name: name.text)); names[id] = name }
        if let said { tag.show(StudioTagWords(tag: said)) }
        extra = -1
        arrange()
        menu.show(StudioMenuWords(items: hints.menu) { [weak self] in self?.actions.choose($0) })
    }
}

/// An agent's name under its place, on two lines at most.
private struct StudioNameWords: View {
    var name: String
    var body: some View {
        Text(WholeWords.lines(name, 2, width: 68, font: StudioFont.ns(10.5, 500))).font(StudioFont.system(10.5, 500)).foregroundStyle(StudioInk.plate).lineHeight(.exact(points: 12))
            .multilineTextAlignment(.center).lineLimit(2).frame(width: 68, height: 26).accessibilityHidden(true)
    }
}

private struct StudioTagWords: View {
    var tag: StudioTag
    var body: some View {
        let lines = tag.lines.filter { !$0.text.isEmpty }
        let wide = lines.map { WholeWords.width($0.text, .systemFont(ofSize: 12.5)) }.reduce(WholeWords.width(tag.title, StudioFont.ns(13, 600)), max)
        VStack(alignment: .leading, spacing: 1) {
            if !tag.title.isEmpty { Text(tag.title).font(StudioFont.system(13, 600)).foregroundStyle(StudioInk.name).lineHeight(.exact(points: 17)) }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line.text).font(.system(size: 12.5)).foregroundStyle(line.tone == .amber ? StudioInk.amber : line.tone == .red ? StudioInk.bad : StudioInk.tag).lineHeight(.exact(points: 17))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: min(270, max(96, wide + 1)), alignment: .leading)
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 9, trailing: 12))
        .studioSheet(11)
        .accessibilityHidden(true)
    }
}

/// Words in the top row that open something.
private struct StudioRowButton: View {
    var id: String, text: String, ink: Color
    var size: CGFloat = 12
    var run: () -> Void
    var body: some View {
        StudioHover(key: "studio:\(id)") { over in
            Button(action: run) {
                Text(text).font(StudioFont.system(size, 550)).foregroundStyle(over && id == "extra" ? .white : ink).fixedSize().padding(.horizontal, 9).frame(height: 24)
                    .background(Color.white.opacity(over ? 0.08 : 0), in: .rect(cornerRadius: 8)).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

private struct StudioMenuWords: View {
    var items: [StudioMenuItem]
    var choose: (String) -> Void
    var body: some View {
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { i in
                GridRow { cell(items[i]); if i + 1 < items.count { cell(items[i + 1]) } else { Color.clear.frame(width: 159, height: 25) } }
            }
        }
        .padding(6).studioSheet(14)
        .accessibilityElement(children: .contain).accessibilityLabel("Menu")
    }
    private func cell(_ item: StudioMenuItem) -> some View {
        StudioHover(key: "studio:menu:\(item.id)") { over in
            Button { choose(item.id) } label: {
                Text(item.title).font(.system(size: 13)).foregroundStyle(over ? StudioInk.keyInk : StudioInk.text).padding(.horizontal, 10).frame(width: 159, height: 25, alignment: .leading)
                    .background(over ? StudioInk.key : .clear, in: .rect(cornerRadius: 7)).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

private extension View {
    /// The dark sheet that names and the menu stand on, over the room.
    func studioSheet(_ radius: CGFloat) -> some View {
        background(StudioInk.sheet, in: .rect(cornerRadius: radius)).overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Color.white.opacity(StudioInk.isStrong ? 0.5 : 0.11), lineWidth: 1) }
            .shadow(color: .black.opacity(0.6), radius: 12, y: 8)
    }
}
