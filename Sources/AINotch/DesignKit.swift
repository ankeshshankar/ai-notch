import AppKit
import SwiftUI

// The dashboard's design foundation, shared by every pane. Rules (docs/redesign-lanes.md):
// status is an SF Symbol plus a word, text uses the system styles (nothing under 10 pt) with
// monospaced digits for numbers, colour is semantic and the second signal, dark only. No
// gradients, pills, chips, uppercase micro-labels or card grids.

/// The one status vocabulary. Colour is only the second signal: the symbol and the word carry it.
enum DashStatus: Equatable, Sendable {
    case ok, warn, bad, idle, run

    var symbol: String {
        switch self {
        case .ok: "checkmark.circle.fill"
        case .warn: "exclamationmark.triangle.fill"
        case .bad: "xmark.octagon.fill"
        case .idle: "clock"
        case .run: "circle.dotted"
        }
    }

    var color: Color {
        switch self {
        case .ok: .green
        case .warn: .yellow
        case .bad: .red
        case .idle, .run: .secondary
        }
    }

    /// The default word, for a place that has nothing more specific to say.
    var word: String {
        switch self {
        case .ok: "Healthy"
        case .warn: "Degraded"
        case .bad: "Failing"
        case .idle: "Idle"
        case .run: "Running"
        }
    }
}

/// A status as symbol plus word. `.run` shows the render-server spinner (a LoopLayer).
struct StatusLabel: View {
    let status: DashStatus
    let text: String

    init(_ status: DashStatus, _ text: String? = nil) {
        self.status = status
        self.text = text ?? status.word
    }

    var body: some View {
        Label {
            Text(text)
        } icon: {
            if status == .run {
                DashSpinner(size: 12)
            } else {
                Image(systemName: status.symbol).symbolRenderingMode(.hierarchical).foregroundStyle(status.color)
            }
        }
    }
}

/// A section the way macOS does it: a bold headline, a quiet detail, an optional trailing control.
struct DashBlock<Content: View, Trailing: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.headline)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                Spacer(minLength: 8)
                trailing
            }
            content
        }
    }
}

extension DashBlock where Trailing == EmptyView {
    init(_ title: String, detail: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.detail = detail; self.trailing = EmptyView(); self.content = content()
    }
}

extension DashBlock {
    init(_ title: String, detail: String? = nil, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.title = title; self.detail = detail; self.trailing = trailing(); self.content = content()
    }
}

/// A quiet list: one row per item, a hairline between.
struct DashRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    @ViewBuilder var row: (Item) -> Row

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                row(item).padding(.vertical, 6)
                if index < items.count - 1 { Divider() }
            }
        }
    }
}

/// A page: scrolls, fills the pane, sits on the window background.
struct DashPage<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var viewport: CGFloat = 0

    var body: some View {
        ScrollView {
            content
                .padding(.horizontal, 28).padding(.vertical, 20)
                .frame(maxWidth: .infinity, minHeight: viewport, alignment: .topLeading)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// A plain placeholder for a pane its lane has not built yet.
struct DashPlaceholder: View {
    let title: String
    let symbol: String
    let detail: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(detail)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// The text styles. System styles only, so Dynamic Type and the user's settings apply; none is
/// under 10 pt on macOS.
extension View {
    /// Numbers: monospaced digits so they do not jitter as they change.
    func num() -> some View { monospacedDigit() }
    /// A page's or block's title.
    func dashTitle() -> some View { font(.title2.weight(.semibold)) }
    /// A section headline.
    func dashHeadline() -> some View { font(.headline) }
    /// Body text.
    func dashBody() -> some View { font(.body) }
    /// Quiet supporting text.
    func dashDetail() -> some View { font(.subheadline).foregroundStyle(.secondary) }
    /// The smallest text the dashboard uses (10 pt), for a footer or axis.
    func dashFootnote() -> some View { font(.caption).foregroundStyle(.secondary) }
    /// A big figure with monospaced digits; pair with `dashNumeric(_:)` to roll it as it changes.
    func dashFigure() -> some View { font(.title.weight(.semibold)).monospacedDigit() }
}
