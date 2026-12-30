import AppKit
import DashCore
import NotchCore
import SwiftUI

/// A short time: "42 s", "38 m", "3 h", "1 d".
func treeTime(_ seconds: Double) -> String {
    let s = Int(max(0, seconds))
    if s < 60 { return "\(s) s" }
    if s < 3600 { return "\(s / 60) m" }
    if s < 86_400 { return "\(s / 3600) h" }
    return "\(s / 86_400) d"
}

/// The icon for a session's state. Static here; the animated set is `TreeStateIcon`.
struct TreeIcon {
    static func color(_ state: TreeState) -> Color {
        switch state {
        case .working: Palette.runningHue
        case .waitingOnAgents: Palette.ink2
        case .needsYou: Palette.waiting
        case .idle: Palette.ink3
        case .failed: Palette.failed
        }
    }
    static func name(_ state: TreeState) -> String {
        switch state {
        case .working: "Working"
        case .waitingOnAgents: "Waiting on helpers"
        case .needsYou: "Waiting for you"
        case .idle: "Idle"
        case .failed: "Failed"
        }
    }
}

/// The state icons as pictured: loops are LoopLayers (spinner, three dots, the needs-you ring, the orchestrator's nodes);
/// the hand bounces once when a row enters needs-you, a check pops once on done, a cross shakes once on failed; idle is
/// still. Reduce Motion turns every one of them still.
struct TreeStateIcon: View {
    var state: TreeState
    var size: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var arrivals = 0

    var body: some View {
        let box = size + 4
        Group {
            switch state {
            case .working:
                LoopLayer(kind: .spinner(lineWidth: 1.8), color: NSColor(Palette.runningHue), animated: !reduce).frame(width: size, height: size)
            case .waitingOnAgents:
                LoopLayer(kind: .dots(lineWidth: 1.5), color: NSColor(white: 1, alpha: 0.66), animated: !reduce).frame(width: size + 2, height: size + 2)
            case .needsYou:
                ZStack {
                    LoopLayer(kind: .breath(lineWidth: 1.5), color: NSColor(Palette.waiting), animated: !reduce).frame(width: size + 2, height: size + 2)
                    Image(systemName: "hand.raised.fill").font(.system(size: size * 0.55, weight: .semibold)).foregroundStyle(Palette.waiting)
                        .dashBounce(on: arrivals)
                }
            case .idle:
                Image(systemName: "moon.zzz.fill").font(.system(size: size - 3, weight: .semibold)).symbolRenderingMode(.hierarchical).foregroundStyle(Palette.ink3)
            case .failed:
                Shake(count: arrivals, still: reduce) {
                    Image(systemName: "xmark.octagon.fill").font(.system(size: size - 3, weight: .semibold)).symbolRenderingMode(.hierarchical).foregroundStyle(Palette.failed)
                }
            }
        }
        .frame(width: box, height: box)
        .onChange(of: state) { _, new in if new == .needsYou || new == .failed { arrivals += 1 } }
        .accessibilityLabel(TreeIcon.name(state))
        .help(TreeIcon.name(state))
    }
}

/// A small shake, once per change of `count`; nothing under `still`.
private struct Shake<Content: View>: View {
    var count: Int
    var still: Bool
    @ViewBuilder var content: () -> Content
    var body: some View {
        if still { content() } else {
            content().keyframeAnimator(initialValue: CGFloat(0), trigger: count) { view, x in view.offset(x: x) } keyframes: { _ in
                KeyframeTrack {
                    LinearKeyframe(-3, duration: 0.05); LinearKeyframe(3, duration: 0.07); LinearKeyframe(-2, duration: 0.07)
                    LinearKeyframe(2, duration: 0.07); LinearKeyframe(0, duration: 0.05)
                }
            }
        }
    }
}

/// A finished mark: a green disc and a check, one small pop when it turns done (still under Reduce Motion).
struct DoneMark: View {
    var done: Bool
    var failed: Bool
    var size: CGFloat = 14
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var pops = 0

    var body: some View {
        let still = reduce
        Group {
            if failed {
                TreeStateIcon(state: .failed, size: size)
            } else if done {
                ZStack {
                    Circle().fill(Palette.done.opacity(0.18))
                    Image(systemName: "checkmark").font(.system(size: size * 0.55, weight: .semibold)).foregroundStyle(Palette.done)
                }
                .frame(width: size + 2, height: size + 2)
                .keyframeAnimator(initialValue: CGFloat(1), trigger: pops) { view, s in view.scaleEffect(still ? 1 : s) } keyframes: { _ in
                    KeyframeTrack { CubicKeyframe(1.25, duration: 0.12); SpringKeyframe(1, duration: 0.25) }
                }
            } else {
                Image(systemName: "person.crop.circle.fill").font(.system(size: size)).foregroundStyle(Palette.runningHue)
            }
        }
        .frame(width: 20)
        .onChange(of: done) { _, now in if now { pops += 1 } }
    }
}

/// The elbow lines: a vertical line down the left, a tick into the row at `midY`; the line stops at the tick for the last row.
private struct TreeLine: Shape {
    var x: CGFloat
    var tick: CGFloat
    var midY: CGFloat
    var last: Bool
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: last ? midY : rect.maxY))
        p.move(to: CGPoint(x: x, y: midY)); p.addLine(to: CGPoint(x: x + tick, y: midY))
        return p
    }
}

/// The session tree in the opened notch: each launcher heads its group (idle or not), the sessions it started hang under it,
/// the sessions nobody launched are plain rows. The tree is `AgentTree` (DashCore, tested), the dashboard's Agents page
/// reads the same one, so the two always agree.
struct SessionTreeView: View {
    var tree: AgentTree
    var now: Double
    var jump: (String) -> Void
    /// The notch's details card for a session (pause, stop, a note); a chevron shows on hover.
    var details: ((TreeNode) -> AnyView?)? = nil
    /// The terminal count of a session's background tasks, by session id (the notch's Commands link).
    var taskChip: ((String) -> AnyView?)? = nil
    /// The notch's details for one subagent (tools, model, what it was asked); behind a small button on its row.
    var subDetails: ((SubagentDetail) -> AnyView?)? = nil
    @Binding var openId: String?
    @State private var more: Set<String> = []
    private static let rowHeight: CGFloat = 28, subHeight: CGFloat = 24, headHeight: CGFloat = 32, icon = NotchSize.mark, inline = 4
    private static let detail = Typo.subtitle()

    private var line: Color { Color.white.opacity(0.14) }

    var body: some View {
        VStack(alignment: .leading, spacing: NotchSize.section) {
            if tree.groups.isEmpty {
                Text("No chats open").font(Typo.title()).foregroundStyle(Palette.ink3)
                    .frame(maxWidth: .infinity).padding(.vertical, 18)
            } else {
                ForEach(tree.groups) { group($0) }
            }
        }
    }

    // MARK: A group

    private enum Item: Identifiable {
        case sub(SubagentDetail), node(TreeNode)
        var id: String { switch self { case .sub(let s): "sub-" + s.id; case .node(let n): n.id } }
    }

    @ViewBuilder private func group(_ g: TreeGroup) -> some View {
        if g.kind == .standalone {
            // Sessions with no subagents and no child sessions: plain rows, no group label.
            VStack(alignment: .leading, spacing: 0) { ForEach(g.children) { node($0) } }
        } else {
            launcher(g)
        }
    }

    private func launcher(_ g: TreeGroup) -> some View {
        let subs = g.head?.subs.filter { g.ownsAgentsOnly || !$0.done } ?? []
        let items: [Item] = subs.map { Item.sub($0) } + g.children.map { Item.node($0) }
        return VStack(alignment: .leading, spacing: 0) {
            header(g)
            if let head = g.head, openId == head.id, let details, let extra = details(head) { extra.padding(.leading, NotchSize.words).padding(.bottom, 6) }
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                let last = i == items.count - 1
                VStack(alignment: .leading, spacing: 0) {
                    switch item {
                    case .sub(let s):
                        subRow(s).frame(height: Self.subHeight)
                        if openId == "sub-" + s.id, let subDetails, let extra = subDetails(s) { extra.padding(.leading, NotchSize.words).padding(.bottom, 6) }
                    case .node(let n): node(n)
                    }
                }
                .padding(.leading, NotchSize.words)
                .background(alignment: .topLeading) {
                    TreeLine(x: NotchSize.mark / 2, tick: 14, midY: { if case .sub = item { Self.subHeight / 2 } else { Self.rowHeight / 2 } }(), last: last)
                        .stroke(line, lineWidth: 1)
                }
            }
        }
    }

    private func header(_ g: TreeGroup) -> some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(NotchInk().hover)
                if g.kind == .orchestrator {
                    LoopLayer(kind: .nodes, color: .white, animated: !Motion.reduce).frame(width: Self.icon * 0.7, height: Self.icon * 0.7)
                } else {
                    Image(systemName: "square.on.square").font(.system(size: Self.icon * 0.5, weight: .medium)).foregroundStyle(Palette.ink2)
                }
            }
            .frame(width: Self.icon, height: Self.icon)
            if let head = g.head {
                Text(head.title).font(Typo.title(.semibold)).foregroundStyle(Palette.ink).lineLimit(1).layoutPriority(1)
                if let badge = g.badge {
                    Text(badge).font(Self.detail).foregroundStyle(Palette.ink3).lineLimit(1).fixedSize()
                }
            } else {
                Text("Standalone").font(Typo.title(.semibold)).foregroundStyle(Palette.ink)
                if let summary = g.summary { Text(summary).font(Self.detail).foregroundStyle(Palette.ink3).lineLimit(1) }
            }
            Spacer(minLength: 8)
            if let head = g.head {
                if let chip = taskChip?(head.id) { chip }
                if let trailing = g.trailing {
                    TreeStateIcon(state: g.ownsAgentsOnly ? head.state : .waitingOnAgents, size: 14)
                    Text(trailing).font(Self.detail).foregroundStyle(Palette.ink2).lineLimit(1).fixedSize()
                } else {
                    TreeStateIcon(state: head.state, size: 14)
                    Text(head.stateText).font(Self.detail).foregroundStyle(Palette.ink2).lineLimit(1).fixedSize()
                }
                if details != nil { detailsButton(head.id) }
            }
        }
        .frame(height: Self.headHeight)
        .contentShape(Rectangle())
        .onTapGesture { if let head = g.head { jump(head.id) } }
        .help(g.head == nil ? "" : "Open the chat")
    }

    // MARK: Rows

    private func node(_ n: TreeNode) -> some View {
        let attention = n.state == .needsYou || n.state == .failed
        let subs = n.subs
        let all = more.contains(n.id)
        let shown = all ? subs : Array(subs.prefix(Self.inline))
        return VStack(alignment: .leading, spacing: 0) {
            PanelRow(key: "tree:" + n.id) { HStack(spacing: 8) {
                TreeStateIcon(state: n.state, size: 14).frame(width: NotchSize.mark)
                if let tag = n.tag { Text(tag).font(Typo.subtitle(.medium, mono: true)).foregroundStyle(Palette.ink) }
                Text(n.title).font(Typo.title()).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                Spacer(minLength: 8)
                if let chip = taskChip?(n.id) { chip }
                Text(n.stateText).font(attention ? Typo.subtitle(.medium) : Self.detail).foregroundStyle(attention ? TreeIcon.color(n.state) : Palette.ink3).lineLimit(1).fixedSize()
                Text(treeTime(now - n.since)).font(Self.detail).foregroundStyle(Palette.ink3).monospacedDigit().lineLimit(1).frame(width: 46, alignment: .trailing)
                if details != nil { detailsButton(n.id) }
            }
            .frame(height: Self.rowHeight) }
            .onTapGesture { jump(n.id) }
            .help("Open the chat")
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, sub in
                VStack(alignment: .leading, spacing: 0) {
                    subRow(sub).frame(height: Self.subHeight)
                    if openId == "sub-" + sub.id, let subDetails, let extra = subDetails(sub) { extra.padding(.leading, NotchSize.words).padding(.bottom, 6) }
                }
                    .padding(.leading, NotchSize.words)
                    .background(alignment: .topLeading) {
                        TreeLine(x: NotchSize.mark / 2, tick: 14, midY: Self.subHeight / 2, last: i == shown.count - 1 && subs.count <= Self.inline).stroke(line, lineWidth: 1)
                    }
            }
            if subs.count > Self.inline {
                Button { withAnimation(Motion.reshape) { if all { more.remove(n.id) } else { more.insert(n.id) } } } label: {
                    MoreWords(text: all ? "Show fewer" : "+\(subs.count - Self.inline) more helpers", open: all)
                }
                .buttonStyle(.plain).padding(.leading, NotchSize.words * 2)
            }
            if openId == n.id, let details, let extra = details(n) { extra.padding(.leading, NotchSize.words).padding(.bottom, 6) }
        }
    }

    /// One small button per session and per agent: its details stay folded until it is pressed.
    private func detailsButton(_ id: String) -> some View {
        NotchChevron(key: id, open: openId == id, help: "Details", spoken: openId == id ? "Hide details" : "Show details") {
            withAnimation(Motion.reshape) { openId = openId == id ? nil : id }
        }
        .padding(.trailing, -6)
    }

    private func subRow(_ s: SubagentDetail) -> some View {
        HStack(spacing: 8) {
            DoneMark(done: s.done, failed: s.failed, size: 13)
            Text(s.type).font(Self.detail).foregroundStyle(Palette.ink2).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 8)
            Text(s.done ? (s.failed ? "failed" : "done") : "running " + treeTime(s.elapsed)).font(Self.detail).foregroundStyle(Palette.ink3).monospacedDigit().lineLimit(1)
            if subDetails != nil { detailsButton("sub-" + s.id) }
        }
    }
}
