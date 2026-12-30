import AppKit

// The studio for VoiceOver: the characters and things of the room as named elements, in the order they matter. The words
// on the board, the buttons and the pages are SwiftUI's own and speak for themselves.

/// One thing of the room: its name, how it stands, and a press that does what a click on it does.
final class StudioVoice: NSAccessibilityElement {
    private let spot: StudioSpot
    private weak var view: StudioView?

    @MainActor init(_ spot: StudioSpot, in view: StudioView) {
        self.spot = spot
        self.view = view
        super.init()
    }
    private func ask<T: Sendable>(_ what: @MainActor (StudioView) -> T?) -> T? { MainActor.assumeIsolated { view.flatMap(what) } }

    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { ask { $0.over.about(spot)?.title } }
    override func accessibilityValue() -> Any? { ask { $0.over.about(spot)?.spoken } }
    override func accessibilityParent() -> Any? { view }
    override func accessibilityWindow() -> Any? { MainActor.assumeIsolated { view?.window } }
    override func accessibilityTopLevelUIElement() -> Any? { MainActor.assumeIsolated { view?.window } }
    override func accessibilityFrame() -> NSRect { ask { $0.place(of: spot).map(view!.onScreen) } ?? .zero }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityPerformPress() -> Bool { ask { $0.actions.go(spot); return true } ?? false }
}

extension StudioView {
    func onScreen(_ rect: CGRect) -> NSRect { NSAccessibility.screenRect(fromView: self, rect: rect) }

    /// Where a thing of the room is, in this view's points.
    func place(of spot: StudioSpot) -> CGRect? {
        if case .agent(let id) = spot {
            return engine.crew.first { $0.id == id }.map { CGRect(x: bounds.midX + StudioSize.slotX($0.slot) - 33, y: 84, width: 66, height: StudioSize.bench + 29 - 84) }
        }
        return over.places.first { $0.spot == spot }.map { $0.box.offsetBy(dx: bounds.midX, dy: 0) }
    }
    /// The characters from left to right, then the things behind them.
    private var room: [StudioSpot] {
        engine.crew.filter { $0.mood != .gone && $0.slot < StudioSize.places }.sorted { StudioSize.slotX($0.slot) < StudioSize.slotX($1.slot) }.map { .agent($0.id) }
            + [.host, .window, .rail, .reel].filter { spot in over.places.contains { $0.spot == spot } }
    }

    /// The board and its buttons first, then the room, then the top row. Over the room, only what lies over it.
    var heard: [Any] {
        guard engine.isOpen else { return [] }
        func words(_ pieces: [StudioPiece]) -> [Any] { NSAccessibility.unignoredChildren(from: pieces.filter { !$0.isHidden }) }
        if over.isMenuOpen { return words([menuMark] + over.pieces.suffix(1)) }
        if engine.page != nil { return words([menuMark, boardMark]) + (pageView.map { NSAccessibility.unignoredChildren(from: [$0]) } ?? []) }
        let front = engine.cards.last { !$0.isOut }.flatMap { cards[$0.item.card] }, spots = room
        voices = voices.filter { spots.contains($0.key) }
        let things = spots.map { spot in voices[spot] ?? { let made = StudioVoice(spot, in: self); voices[spot] = made; return made }() }
        return words(front.map { [$0.board, $0.counter] } ?? []) + things as [Any] + words(Array(over.pieces.dropLast()) + [menuMark, boardMark])
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { engine.isOpen ? .group : .button }
    override func accessibilityLabel() -> String? { "AI Notch" }
    override func accessibilityValue() -> Any? { engine.isOpen ? nil : StudioAbout.closed(engine.scene, isLidAwake: LidAwake.shared.isActive) + (engine.standing.map { ", \($0.text) of the plan used" } ?? "") }
    override func accessibilityHelp() -> String? { engine.isOpen ? nil : "Opens the notch" }
    override func accessibilityFrame() -> NSRect { onScreen(shape) }
    override func accessibilityChildren() -> [Any]? { heard }
    override func accessibilityPerformPress() -> Bool {
        guard !engine.isOpen else { return false }
        actions.open()
        return true
    }
    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard engine.isOpen, !over.isMenuOpen, engine.page == nil else { return super.accessibilityHitTest(point) }
        return heard.lazy.compactMap { $0 as? StudioVoice }.first { $0.accessibilityFrame().contains(point) } ?? super.accessibilityHitTest(point)
    }
    /// Another item, a page, the menu, opened or closed: VoiceOver looks again.
    func speakUp() { if NSWorkspace.shared.isVoiceOverEnabled { NSAccessibility.post(element: self, notification: .layoutChanged) } }
}
