import AppKit
import DashCore
import SwiftUI

// "Remind me" at the end of a row: shown with the pointer on the row, and always while a reminder is set.

/// How the pill looks; also keeps its room in a row's layout.
struct RemindFace: View {
    let reminder: Reminder?
    let now: Double
    /// In a narrow column: the bell alone, and the shortest words of a reminder that is set.
    var small = false
    var open = false
    var over = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: reminder == nil ? "bell" : "bell.fill").font(.system(size: 11, weight: .medium)).foregroundStyle(reminder == nil ? DK.ink2 : DK.amber)
            if let text = Self.words(reminder, now: now, small: small) { Text(text).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(reminder?.isDue == true ? DK.amber : DK.ink1).lineLimit(1).fixedSize() }
        }
        .padding(.horizontal, 10).frame(height: Self.height)
        .background(open ? DK.pressed : over ? DK.hover : DK.raised, in: shape)
        .overlay(shape.strokeBorder(open ? DK.ink3 : DK.hair, lineWidth: 1))
        .contentShape(shape)
        .fixedSize()
    }

    private let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
    static let height: CGFloat = 24, doneWidth: CGFloat = 54, gap: CGFloat = 6
    static func words(_ r: Reminder?, now: Double) -> String { r.map { ReminderWords.pill($0, now: now, clock: ReminderLines.clock) } ?? "Remind me" }
    static func words(_ r: Reminder?, now: Double, small: Bool) -> String? {
        guard small else { return words(r, now: now) }
        return r.map { r in r.isDue ? "Now" : String(words(r, now: now).prefix { $0 != "," }) }
    }
    static func width(_ r: Reminder?, now: Double, small: Bool = false) -> CGFloat {
        (words(r, now: now, small: small).map { DKFit.width($0, 12, .medium) + 41 } ?? 34).rounded(.up) + (r?.isDue == true ? gap + doneWidth : 0)
    }
}

/// The pill with its menu, and Done once the time is up.
struct RemindPill: View {
    /// The pull request or agent, as a reminder that is not set yet.
    let thing: Reminder
    @ObservedObject var store: Reminders
    @Binding var menu: Bool
    var small = false
    @State private var over = false

    var body: some View {
        let set = store.list[thing.id], now = store.clock()
        HStack(spacing: RemindFace.gap) {
            Button { menu.toggle() } label: { RemindFace(reminder: set, now: now, small: small, open: menu, over: over) }
                .buttonStyle(.plain).onHover { over = $0 }
                .help(set == nil ? "Remind me. It tells only you." : "Reminder: \(RemindFace.words(set, now: now)). Click to change or remove it.")
                .accessibilityLabel(set == nil ? "Remind me: \(thing.name)" : "Reminder for \(thing.name): \(RemindFace.words(set, now: now))")
                .popover(isPresented: $menu, arrowEdge: .bottom) { RemindMenu(thing: thing, store: store) { menu = false } }
            if set?.isDue == true { Button("Done") { store.remove(thing.id) }.buttonStyle(.dk(height: RemindFace.height, size: 12)).accessibilityLabel("Done with the reminder for \(thing.name)") }
        }
        .fixedSize()
    }
}

/// When to be reminded; Remove once one is set.
struct RemindMenu: View {
    let thing: Reminder
    @ObservedObject var store: Reminders
    var hovered: String?
    let close: () -> Void
    @State private var over: String?

    var body: some View {
        let now = store.clock(), isSet = store.list[thing.id] != nil
        VStack(alignment: .leading, spacing: 0) {
            if !isSet { Text("Remind me").font(.dk(.axisNow)).foregroundStyle(DK.ink3).padding(.horizontal, 10).padding(.top, 5).padding(.bottom, 4).accessibilityAddTraits(.isHeader) }
            ForEach(ReminderChoice.allCases, id: \.self) { choice in
                item(choice.title, symbol: Self.symbol(choice), at: isSet ? nil : ReminderLines.clock(choice.time(from: now))) { store.set(thing, choice) }
            }
            if isSet { item("Remove reminder", symbol: "bell.slash", at: nil) { store.remove(thing.id) } }
        }
        .padding(6).frame(width: 264)
    }

    private static func symbol(_ c: ReminderChoice) -> String { switch c { case .halfHour: "clock"; case .twoHours: "hourglass"; case .tomorrow: "sunrise" } }

    private func item(_ title: String, symbol: String, at: String?, act: @escaping () -> Void) -> some View {
        Button { act(); close() } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(DK.ink2).frame(width: 17)
                Text(title).font(.dk(.row)).foregroundStyle(DK.ink1)
                Spacer(minLength: 8)
                if let at { Text(at).font(.dk(.rowSub)).foregroundStyle(DK.ink3) }
            }
            .lineLimit(1).padding(.horizontal, 10).frame(height: 30)
            .background { if (over ?? hovered) == title { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DK.hover) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 ? title : over == title ? nil : over }
        .accessibilityLabel([title, at].compactMap { $0 }.joined(separator: ", "))
    }
}

/// The same choices for VoiceOver, on the row itself.
struct RemindRotor: ViewModifier {
    let thing: Reminder
    @ObservedObject var store: Reminders
    func body(content: Content) -> some View {
        content.accessibilityActions {
            ForEach(ReminderChoice.allCases, id: \.self) { c in Button("Remind me \(c.title.prefix(1).lowercased() + c.title.dropFirst())") { store.set(thing, c) } }
            if store.list[thing.id] != nil { Button("Remove reminder") { store.remove(thing.id) } }
        }
    }
}

/// Where a row keeps the pill's room: the pill is drawn there, on top of the row, so that it takes its own click.
struct RemindPlace: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}
