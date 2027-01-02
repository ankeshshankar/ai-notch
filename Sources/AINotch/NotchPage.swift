import NotchCore
import SwiftUI

/// The one page the notch has besides its room: VPN, from the "…" menu. Everything else you go and read is on the
/// dashboard. A prompt that waits stays above it: its agent stands still until it is answered.
struct NotchVPNPage: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var approvals: ApprovalCenter
    @ObservedObject var vpn: VPNStore
    /// What needs the user, asked for again whenever one of the stores changes.
    var needs: () -> [NotchNeed]
    var back: () -> Void
    /// The tallest it may be.
    var maxHeight: CGFloat
    /// How tall it is, for the shape around it.
    var onHeight: (CGFloat) -> Void
    @State private var headerHeight: CGFloat = 40
    private static let top: CGFloat = 8, bottom: CGFloat = 14, spacing: CGFloat = 10

    var body: some View {
        let needs = needs()
        VStack(alignment: .leading, spacing: Self.spacing) {
            header(NeedsYou.words(needs.things))
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { if headerHeight != $0 { headerHeight = $0 } }
            PanelLine()
            CappedHeight(cap: max(140, maxHeight - Self.top - Self.bottom - 2 * Self.spacing - headerHeight)) {
                PanelScroll {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(needs.compactMap { if case .ask(let ask) = $0 { ask } else { nil } }) { prompt($0) }
                        VPNPanel(vpn: vpn, now: store.now)
                    }
                }
            }
        }
        .padding(.horizontal, NotchSize.side).padding(.top, Self.top).padding(.bottom, Self.bottom)
        .environment(\.colorScheme, .dark)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: onHeight)
    }

    private func header(_ waiting: String?) -> some View {
        HStack(spacing: 8) {
            NotchHover(key: "page:back") { over in
                Button(action: back) {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)).foregroundStyle(over ? Palette.ink : Palette.ink2)
                        .frame(width: 28, height: 28).background(over ? NotchInk().hover : .clear, in: .rect(cornerRadius: NotchSize.control, style: .continuous)).contentShape(.rect)
                }
                .buttonStyle(.plain).help("Back").accessibilityLabel("Back")
            }
            .padding(.leading, -8)
            Text("VPN").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            if let waiting {
                Button(action: back) { Text(waiting).font(Typo.subtitle(.medium)).foregroundStyle(Palette.waiting).lineLimit(1).contentShape(.rect) }
                    .buttonStyle(.plain).help("Back to what needs you")
            }
            Spacer(minLength: 8)
        }
    }

    // MARK: a prompt

    /// A tool's permission on one row; a question or a plan with its whole card.
    @ViewBuilder private func prompt(_ ask: NotchAsk) -> some View {
        let isPlain = ask.pending.request.allQuestions.isEmpty && ask.pending.request.tool != "ExitPlanMode", waited = "waiting " + Self.time(max(0, store.now - ask.since))
        if isPlain {
            NotchApprovalCard(center: approvals, item: ask.pending, chat: ask.chat, more: ask.more, compact: (ask.project.isEmpty ? ask.kind : ask.project, waited))
                .id(ask.pending.id)
                .padding(.vertical, 6)
        } else {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "hand.raised.fill").font(Typo.title()).foregroundStyle(Palette.waiting).frame(width: NotchSize.mark).padding(.top, 1).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(ask.chat).font(Typo.title(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                        Text(ask.kind).font(Typo.subtitle()).foregroundStyle(Palette.ink3).fixedSize()
                        if ask.more > 0 { Text("+\(ask.more) more").font(Typo.subtitle()).foregroundStyle(Palette.ink3).fixedSize() }
                        Spacer(minLength: 8)
                        Text(waited).font(Typo.subtitle(digits: true)).foregroundStyle(Palette.ink3).fixedSize()
                    }
                    NotchApprovalCard(center: approvals, item: ask.pending, chat: ask.chat, more: ask.more).id(ask.pending.id)
                }
            }
            .padding(.vertical, 8)
        }
    }

    private static func time(_ s: Double) -> String {
        let m = Int(s) / 60
        return m < 1 ? "\(Int(s)) s" : m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min"
    }
}
