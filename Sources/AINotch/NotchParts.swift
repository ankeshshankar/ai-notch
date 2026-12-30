import SwiftUI

// What the notch's tool panels are made of. A panel sits straight on the notch's surface, at the page's own edge: no card
// around it and none inside it. One section title, one line, one row under the pointer, one bar, one row of segments, one
// chevron; the button is `NotchGlass` (NotchQueue.swift).

/// A section's name, its count, a quiet note and what it is about.
struct PanelTitle: View {
    var text: String
    var count: Int?
    var note: String?
    var info: String?
    var color: Color = Palette.ink2

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(text).font(Typo.body(.semibold)).foregroundStyle(color)
                if let count { Text("\(count)").font(Typo.body(digits: true)).foregroundStyle(Palette.ink3) }
                if let note { Text(note).font(Typo.body(digits: true)).foregroundStyle(Palette.ink3).lineLimit(1) }
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            if let info { InfoMark(text: info) }
        }
    }
}

/// The only line a panel draws: one device pixel, a full point under Increase Contrast.
struct PanelLine: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View { Rectangle().fill(Palette.hairline).frame(height: contrast == .increased ? 1 : 0.5) }
}

/// A panel's scrolling part: 8 pt wider than its words on both sides, so a row's fill is not cut at the edge.
struct PanelScroll<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View { ScrollView(.vertical) { content().padding(.horizontal, 8) }.padding(.horizontal, -8) }
}

/// A row that can be pressed: one step lighter under the pointer, reaching a little past its words.
struct PanelRow<Content: View>: View {
    var key: String
    var active = true
    @ViewBuilder var content: () -> Content
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        NotchHover(key: "row:\(key)") { over in
            content()
                .background {
                    if over, active {
                        RoundedRectangle(cornerRadius: NotchSize.control, style: .continuous).fill(NotchInk(strong: contrast == .increased).raised).padding(.horizontal, -8)
                    }
                }
                .contentShape(Rectangle())
        }
    }
}

/// How much of something is used: one flat colour on the track, and a lighter share of it at the start when there is one.
struct NotchBar: View {
    var part: Double
    var color: Color
    var lead: Double = 0
    var height: CGFloat = 4

    var body: some View {
        ZStack {
            Capsule().fill(Palette.track)
            BarShape(part: part, least: height).fill(color)
            if lead > 0 { BarShape(part: min(lead, part), least: 0).fill(.white.opacity(0.28)) }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    private struct BarShape: Shape {
        var part: Double
        var least: CGFloat

        func path(in rect: CGRect) -> Path {
            Capsule().path(in: CGRect(x: 0, y: 0, width: max(least, rect.width * min(1, max(0, part))), height: rect.height))
        }
    }
}

/// One choice of a few (a range): the chosen one is a step lighter in a quiet track.
struct NotchSegments<Value: Hashable>: View {
    var options: [Value]
    var chosen: Value
    var name: (Value) -> String
    var spoken: (Value) -> String
    var help: (Value) -> String? = { _ in nil }
    var pick: (Value) -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let ink = NotchInk(strong: contrast == .increased)
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let on = option == chosen
                NotchHover(key: "segment:\(name(option))") { over in
                    Button { pick(option) } label: {
                        Text(name(option)).font(Typo.body(.medium, digits: true)).foregroundStyle(on || over ? ink.ink1 : ink.ink2)
                            .padding(.horizontal, 10).frame(height: 20)
                            .background(on ? ink.pressed : .clear, in: .rect(cornerRadius: 6, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(help(option) ?? "").ax(spoken(option), selected: on)
                }
            }
        }
        .padding(2)
        .background(ink.raised, in: .rect(cornerRadius: NotchSize.control, style: .continuous))
        .fixedSize()
    }
}

/// The mark that folds a part open: one size, one weight, a fill under the pointer.
struct NotchChevron: View {
    var key: String
    var open: Bool
    var symbols = (open: "chevron.up", closed: "chevron.down")
    var help: String
    var spoken: String
    var tap: () -> Void

    var body: some View {
        NotchHover(key: "fold:\(key)") { over in
            Button(action: tap) {
                Image(systemName: open ? symbols.open : symbols.closed).font(Typo.body(.medium)).foregroundStyle(over ? Palette.ink : Palette.ink3)
                    .frame(width: 24, height: 24)
                    .background(over ? NotchInk().hover : .clear, in: .rect(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(help).ax(spoken)
        }
    }
}

/// A panel's button: small and quiet, its word red when it ends something.
struct PanelButton: View {
    var title: String
    var urgent = false
    var spoken: String?
    var action: () -> Void

    init(_ title: String, urgent: Bool = false, spoken: String? = nil, action: @escaping () -> Void) {
        (self.title, self.urgent, self.spoken, self.action) = (title, urgent, spoken, action)
    }

    var body: some View {
        Button(title, action: action).buttonStyle(NotchGlass(urgent: urgent)).controlSize(.small).accessibilityLabel(spoken ?? title)
    }
}

/// "+3 more agents", "Show fewer": words that fold a list open.
struct MoreWords: View {
    var text: String
    var open: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(text).font(Typo.body(.medium))
            Image(systemName: open ? "chevron.up" : "chevron.down").font(Typo.caption(.medium))
        }
        .foregroundStyle(Palette.ink2).frame(height: 24).contentShape(Rectangle())
    }
}
