import AppKit
import Combine
import NotchCore
import SwiftUI

// The collapsed notch: a pet and a few words about the agents on the left, and on the right one
// status only when something needs you (a session waiting, a prod alert, a failed build, work
// done) or the machine is wrong (VPN dropped, memory high).
//
// Everything it shows is derived once, by pure functions, into a `StripState` and a `ClosedStrip`
// summary; `StripModel` publishes a new state only when it differs. The strip takes narrow,
// equatable slices of it, so it does not redraw on the session store's one-second clock.

// MARK: Sessions as dots

/// What one session's dot says. Raw values rank urgency, for the "+n" that hides some.
enum DotState: Int, Equatable, Comparable {
    case idle, done, working, failed, waiting

    static func < (a: DotState, b: DotState) -> Bool { a.rawValue < b.rawValue }

    var word: String {
        switch self {
        case .idle: return "idle"
        case .done: return "done"
        case .working: return "working"
        case .failed: return "failed"
        case .waiting: return "waiting"
        }
    }
}

enum StripDots {
    /// A finished turn reads as "just done" for this long, then as idle.
    static let doneFor: Double = 30

    static func state(of session: SessionState, now: Double) -> DotState {
        switch session.phase {
        case .waiting: return .waiting
        case .working: return .working
        case .idle:
            // The turn ended on an API error: red until you ask again.
            if session.isFailed { return .failed }
            // A subagent of the latest turn that failed.
            let turn = session.turnStartedAt ?? 0
            if session.agents.contains(where: { $0.outcome == .failed && ($0.endedAt ?? 0) >= turn }) { return .failed }
            if let finished = session.finishedAt, now - finished < doneFor, now >= finished { return .done }
            return .idle
        }
    }

    /// Every session's dot in a stable order (when it began, then its id), so a dot never jumps
    /// when a state changes.
    static func list(_ sessions: [SessionState], now: Double) -> [DotState] {
        sessions
            .sorted { $0.startedAt != $1.startedAt ? $0.startedAt < $1.startedAt : $0.id < $1.id }
            .map { state(of: $0, now: now) }
    }
}

// MARK: What needs the user, and the pet

/// Whether something wants the user now: a session waiting, or something that failed or alerts.
enum Attention: Equatable {
    case none, waiting, alarm

    static func of(waiting: Int, slot: WingSlot, sessionFailed: Bool) -> Attention {
        if waiting > 0 { return .waiting }
        if sessionFailed { return .alarm }
        switch slot {
        case .sessionFailed, .vpnDropped, .memoryCritical, .prodAlert, .deployWorse, .watchdog, .buildFailure: return .alarm
        default: return .none
        }
    }
}

enum PetPose: Equatable {
    case asleep, focused, waving, alarmed, celebrate

    /// Highest first: waiting on you, something wrong, just finished, working, idle.
    static func resolve(waiting: Bool, alarm: Bool, celebrating: Bool, working: Bool) -> PetPose {
        if waiting { return .waving }
        if alarm { return .alarmed }
        if celebrating { return .celebrate }
        if working { return .focused }
        return .asleep
    }
}

// MARK: Motion

enum EffectMode: Equatable {
    /// Nothing drawn.
    case hidden
    /// The style as a still picture, dimmed: the calm resting state.
    case resting
    /// The style as a still picture at full strength: the cue under Reduce Motion.
    case still
    case animated
}

enum GlowKind: Equatable {
    case amber, red
}

enum EffectGate {
    /// What the edge effect does. A waiting session has the amber glow to itself (as it always
    /// has). With "Calm until needed" the style rests until something failed or alerts, then
    /// loops as the cue (still, under Reduce Motion); resting is a still picture for Neon and
    /// Lights and nothing for Scanner and Aurora, which only make sense moving. Without it the
    /// style loops while an agent works (or always, when "Only while working" is off).
    static func mode(style: EffectsPrefs.Style, calm: Bool, reduceMotion: Bool, attention: Attention, busy: Bool, onlyWhileWorking: Bool) -> EffectMode {
        guard style != .off, attention != .waiting else { return .hidden }
        let moving: EffectMode = reduceMotion ? .still : .animated
        if !calm { return busy || !onlyWhileWorking ? moving : .hidden }
        if attention == .alarm { return moving }
        guard style == .neon || style == .lights, busy || !onlyWhileWorking else { return .hidden }
        return .resting
    }

    /// The outline that pulses (still under Reduce Motion) for a cue the edge effect does not
    /// give: amber while a session waits; red for a failure or alert when the style is off.
    static func glow(attention: Attention, calm: Bool, style: EffectsPrefs.Style) -> GlowKind? {
        switch attention {
        case .waiting: return .amber
        case .alarm: return calm && style == .off ? .red : nil
        case .none: return nil
        }
    }
}

/// The system's Reduce Motion setting, live.
@MainActor
final class MotionPrefs: ObservableObject {
    static let shared = MotionPrefs()
    @Published private(set) var reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private var observer: Any?

    private init() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                if now != self.reduce { self.reduce = now }
            }
        }
    }
}

/// Animations that honour Reduce Motion: nil (an instant change) when the system asks for less.
@MainActor
enum Motion {
    static var reduce: Bool { MotionPrefs.shared.reduce }
    /// The open/close slide of a section or detail.
    static var slide: Animation? { reduce ? nil : .spring(response: 0.3, dampingFraction: 0.86) }
    static func spring(_ response: Double, _ damping: Double) -> Animation? { reduce ? nil : .spring(response: response, dampingFraction: damping) }
    static func ease(_ duration: Double) -> Animation? { reduce ? nil : .easeOut(duration: duration) }
    static func easeInOut(_ duration: Double) -> Animation? { reduce ? nil : .easeInOut(duration: duration) }
    /// A row that appears: slides in from the top, or only fades under Reduce Motion.
    static var rowIn: AnyTransition { reduce ? .opacity : .move(edge: .top).combined(with: .opacity) }
    /// The expanded body: springs down from the strip (a small slide and scale from the top edge,
    /// with a fade); under Reduce Motion a plain, quick fade with no movement.
    static var bodyIn: AnyTransition {
        if reduce {
            return .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.12)), removal: .opacity.animation(.easeIn(duration: 0.08)))
        }
        return .asymmetric(
            insertion: AnyTransition.opacity.combined(with: .scale(scale: 0.96, anchor: .top)).combined(with: .offset(y: -8))
                .animation(.spring(response: 0.34, dampingFraction: 0.82).delay(0.02)),
            removal: AnyTransition.opacity.animation(.easeIn(duration: 0.08)))
    }
    /// A row of a list (build, pull request, deploy) that appears or goes.
    static var listRow: AnyTransition { reduce ? .opacity : .asymmetric(insertion: rowIn, removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .top))) }
}

// MARK: Labels

enum WingLabels {
    static func left(dots: [DotState], builds: Int, lidAwake: Bool = false) -> String {
        var text: String
        if dots.isEmpty {
            text = "No sessions"
        } else {
            let counts = Dictionary(grouping: dots, by: { $0 }).mapValues(\.count)
            let parts = [DotState.waiting, .failed, .working, .done, .idle].compactMap { state in counts[state].map { "\($0) \(state.word)" } }
            text = "\(dots.count) \(dots.count == 1 ? "session" : "sessions"): \(parts.joined(separator: ", "))"
        }
        if builds > 0 { text += ". \(builds) \(builds == 1 ? "build" : "builds") running" }
        if lidAwake { text += ". Staying awake with the lid closed" }
        return text + "."
    }
}

// MARK: The state the wings show

struct StripState: Equatable {
    var dots: [DotState] = []
    var builds = 0
    var slot: WingSlot = .none
    var pose: PetPose = .asleep
    var attention: Attention = .none
    var hasSessions = false
    var waiting = 0
    var busy = false
    /// Subagents running in the listed sessions.
    var agents = 0
    var accent: AgentKind?
    var lastDoneAt: Double = 0
    var corner: Corner?
    /// A review is running: the closed strip's chip ("Review 6/18").
    var review: String?

    enum Corner: Equatable { case prod, memory }
}

/// Plain values from the stores, so the derivation is pure.
struct StripInputs {
    var sessions: [SessionState] = []
    var now: Double = 0
    var lastDoneAt: Double = 0
    var runningAgents = 0
    var buildsActive = 0
    var buildsHasUnseenFailure = false
    var buildPassedRecently = false
    var vpnSlot = false
    var memorySlot = false
    var memoryDot = false
    var prodSnoozed = false
    var prodOpenAlert = false
    var prodUnseenAlert = false
    var deployNews = false
    var watchdogNews = false
    var prNews = 0
    var review: String?
}

extension StripState {
    static let justDoneFor: Double = 4

    static func make(_ i: StripInputs) -> StripState {
        let waiting = i.sessions.filter { $0.phase == .waiting }.count
        let working = i.sessions.filter { $0.phase == .working }
        let slot = WingSlot.pick(waiting: waiting, sessionFailures: i.sessions.filter(\.isFailed).count, vpnDropped: i.vpnSlot, memoryCritical: i.memorySlot, justDone: i.now - i.lastDoneAt < justDoneFor,
                                 prodAlert: i.prodUnseenAlert, buildFailure: i.buildsHasUnseenFailure, pullRequestNews: i.prNews,
                                 deployWorse: i.deployNews, watchdog: i.watchdogNews, subagents: i.runningAgents)
        let dots = StripDots.list(i.sessions, now: i.now)
        let sessionFailed = dots.contains(.failed)
        let attention = Attention.of(waiting: waiting, slot: slot, sessionFailed: sessionFailed)
        var state = StripState()
        state.dots = dots
        state.builds = i.buildsActive
        state.slot = slot
        // The pet: waiting on you; something wrong (a session or subagent failed, prod is open,
        // a build failed); just finished (a turn, or a build that passed); working; asleep.
        let alarm = sessionFailed || i.vpnSlot || i.memorySlot || i.prodOpenAlert || i.prodUnseenAlert || i.buildsHasUnseenFailure || attention == .alarm
        let celebrating = slot == .done || i.buildPassedRecently
        state.pose = PetPose.resolve(waiting: waiting > 0, alarm: alarm, celebrating: celebrating, working: !working.isEmpty || i.runningAgents > 0 || i.buildsActive > 0 || i.review != nil)
        state.attention = attention
        state.hasSessions = !i.sessions.isEmpty
        state.waiting = waiting
        state.busy = !working.isEmpty || i.runningAgents > 0 || i.buildsActive > 0 || i.review != nil
        state.agents = i.runningAgents
        state.accent = working.first?.kind
        state.lastDoneAt = i.lastDoneAt
        state.corner = i.prodOpenAlert && !i.prodSnoozed ? .prod : i.memoryDot ? .memory : nil
        state.review = i.review
        return state
    }
}

/// Publishes the strip's `StripState` only when it changes. Its inputs publish often (the
/// session store's clock ticks every second); deriving is a few filters, and nothing redraws
/// unless the result differs.
@MainActor
final class StripModel: ObservableObject {
    @Published private(set) var state = StripState()
    private let store: SessionStore
    private let builds: BuildStore
    private let prod: ProdStore
    private let machine: MachineStore
    private let vpn: VPNStore
    private let reviews: ReviewStore
    private var bag: Set<AnyCancellable> = []

    init(store: SessionStore, builds: BuildStore, prod: ProdStore, machine: MachineStore, vpn: VPNStore, reviews: ReviewStore) {
        self.store = store
        self.builds = builds
        self.prod = prod
        self.machine = machine
        self.vpn = vpn
        self.reviews = reviews
        NotchReviewRuns.shared.attach(reviews)
        state = StripState.make(inputs())
        Publishers.MergeMany(store.objectWillChange, builds.objectWillChange, prod.objectWillChange, machine.objectWillChange,
                             vpn.objectWillChange, reviews.objectWillChange, NotchReviewRuns.shared.objectWillChange,
                             ReviewProgressCenter.shared.objectWillChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.refresh() }
            .store(in: &bag)
    }

    func refresh() {
        let next = StripState.make(inputs())
        if next != state { state = next }
    }

    private func inputs() -> StripInputs {
        var i = StripInputs()
        // A review's own session is the Reviewing chip, not a dot or an agent count.
        i.sessions = store.listed
        i.now = store.now
        i.lastDoneAt = store.lastDoneAt
        i.runningAgents = i.sessions.reduce(0) { $0 + $1.runningAgents.count }
        i.buildsActive = builds.activeCount
        i.buildsHasUnseenFailure = builds.hasUnseenFailure
        i.buildPassedRecently = builds.rows.contains { $0.state == .succeeded && store.now - ($0.finishedAt ?? 0) < StripState.justDoneFor }
        i.vpnSlot = vpn.showsSlot
        i.memorySlot = machine.showsSlot
        i.memoryDot = machine.showsDot
        i.prodSnoozed = prod.isSnoozed
        i.prodOpenAlert = prod.hasOpenAlert
        i.prodUnseenAlert = prod.hasUnseenAlert
        i.deployNews = prod.hasDeployNews
        i.watchdogNews = prod.hasWatchdogNews
        i.prNews = reviews.unseenCount
        i.review = NotchReviewRuns.shared.chip
        return i
    }
}

// MARK: What the closed notch says

/// The one status on the closed notch's right: only when something needs you or the machine is wrong.
struct ClosedStatus: Equatable {
    enum Tone: Equatable { case amber, red, green, yellow, accent }
    var text: String
    var symbol: String
    var tone: Tone
    /// What a click on it opens: the notch, on its queue.
    var opensQueue = true
    /// A ring that turns beside the text (a review at work).
    var spinning = false
    /// The review is silent: an amber chip with a still pause mark (it does not turn).
    var quiet = false
}

enum ClosedStrip {
    /// "2 running", else "Done" right after a finish, else the builds, else "Idle".
    static func leftText(_ s: StripState) -> String {
        let running = s.dots.filter { $0 == .working || $0 == .waiting }.count
        let agents = s.agents > 0 ? (s.agents == 1 ? "1 agent" : "\(s.agents) agents") : nil
        if running > 0 { return ["\(running) running", agents].compactMap { $0 }.joined(separator: " \u{00B7} ") }
        if let agents, s.slot != .done, s.builds == 0 { return agents }
        if s.slot == .done { return "Done" }
        if s.builds > 0 { return s.builds == 1 ? "1 build" : "\(s.builds) builds" }
        return "Idle"
    }

    /// What needs attention, most urgent first; nil when nothing does. Pull-request news, subagent
    /// counts and the Watchdog's quieter findings stay in the queue and the dashboard, not here.
    static func status(_ s: StripState) -> ClosedStatus? {
        switch s.slot {
        case .waiting: return ClosedStatus(text: "Approve", symbol: "hand.raised.fill", tone: .amber)
        case .sessionFailed(let n): return ClosedStatus(text: n == 1 ? "Session failed" : "\(n) failed", symbol: "exclamationmark.octagon.fill", tone: .red)
        case .vpnDropped: return ClosedStatus(text: "VPN off", symbol: "lock.shield", tone: .yellow)
        case .memoryCritical: return ClosedStatus(text: "Memory high", symbol: "memorychip", tone: .yellow)
        case .done: return ClosedStatus(text: "Done", symbol: "checkmark.circle.fill", tone: .green)
        case .prodAlert: return ClosedStatus(text: "Prod alert", symbol: "xmark.octagon.fill", tone: .red)
        case .deployWorse: return ClosedStatus(text: "Deploy worse", symbol: "chart.line.uptrend.xyaxis", tone: .red)
        case .buildFailure: return ClosedStatus(text: "Build failed", symbol: "xmark.octagon.fill", tone: .red)
        case .watchdog: return ClosedStatus(text: "Watchdog", symbol: "eye.fill", tone: .yellow)
        case .pullRequestNews, .subagents, .none:
            // A prod alert that has been seen is still open: say so until it clears.
            if s.corner == .prod { return ClosedStatus(text: "Prod alert", symbol: "xmark.octagon.fill", tone: .red) }
            // A review at work: the quietest chip, only when nothing else is on the strip.
            return s.review.map { ClosedStatus(text: $0, symbol: "circle.dotted", tone: .accent, spinning: true, quiet: $0.hasPrefix(NotchReviewRuns.quietChipPrefix)) }
        }
    }

    /// What the strip says to a screen reader.
    static func spoken(_ s: StripState, lidAwake: Bool) -> String {
        var text = WingLabels.left(dots: s.dots, builds: s.builds, lidAwake: lidAwake)
        if let status = status(s) { text += " " + status.text + "." } else { text += " Nothing needs you." }
        return text
    }

    // Widths: both wings the same width (the shape hangs from the screen's centre, where the
    // hardware notch is), as wide as the longer side needs.
    static let floor: CGFloat = 104
    static let cap: CGFloat = 156
    /// "2 running \u{00B7} 5 agents" needs more than the usual cap.
    static let capWithAgents: CGFloat = 200
    static let leadingPad: CGFloat = 14, trailingPad: CGFloat = 10, petGap: CGFloat = 6
    static let petWidth: CGFloat = 22
    static let textFont = NSFont.preferredFont(forTextStyle: .callout)
    static let bodyBold = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .regular), weight: .semibold)
    static let buttonFont = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .small), weight: .medium)

    static func textWidth(_ text: String, _ font: NSFont) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }

    static func leftWidth(_ s: StripState, petOn: Bool) -> CGFloat {
        leadingPad + (petOn ? petWidth + petGap : 0) + textWidth(leftText(s), textFont) + 10
    }

    /// A small prominent button: its icon, a gap, the words, and the button's own padding.
    static func statusWidth(_ status: ClosedStatus?) -> CGFloat {
        guard let status else { return 0 }
        // A review chip is set in the body font, with its own padding: mark, gap, words, 20 of padding.
        if status.spinning { return trailingPad + 11 + 6 + textWidth(status.text, bodyBold) + 20 + 4 }
        return trailingPad + 14 + 6 + textWidth(status.text, buttonFont) + 22
    }

    static func wing(_ s: StripState, petOn: Bool) -> CGFloat {
        min(s.agents > 0 || status(s)?.quiet == true ? capWithAgents : cap, max(floor, leftWidth(s, petOn: petOn), statusWidth(status(s)))).rounded(.up)
    }
}

// MARK: The closed notch's two wings

struct LeftWingInput: Equatable {
    var text: String
    var pose: PetPose
    var petOn: Bool
    var animated: Bool
    var spoken: String
}

/// The pet and a few words. Equatable, so it redraws only when one of them changes.
struct LeftWing: View, Equatable {
    var input: LeftWingInput

    var body: some View {
        HStack(spacing: ClosedStrip.petGap) {
            if input.petOn { PetView(pose: input.pose, animated: input.animated) }
            Text(input.text).font(.callout).foregroundStyle(.white.opacity(0.92)).monospacedDigit().lineLimit(1)
                .contentTransition(.numericText())
        }
        .padding(.leading, ClosedStrip.leadingPad)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(input.spoken)
        .help(input.spoken)
    }
}

/// The one status, a small prominent glass button; it opens the notch on its queue.
struct RightWing: View, Equatable {
    var status: ClosedStatus?
    var open: () -> Void
    static func == (a: RightWing, b: RightWing) -> Bool { a.status == b.status }

    var body: some View {
        if let status, status.spinning {
            // A review at work: a quiet chip (dark fill, warm outline, a turning ring), not a call to act.
            let tone = status.quiet ? Palette.waiting : Palette.claudeHue
            Button(action: open) {
                HStack(spacing: 6) {
                    if status.quiet {
                        Image(systemName: "pause.circle.fill").font(.system(size: 11)).frame(width: 11, height: 11).decorative()
                    } else {
                        LoopLayer(kind: .spinner(lineWidth: 1.8), color: Palette.claudeNS, animated: !Motion.reduce).frame(width: 11, height: 11)
                    }
                    Text(status.text).font(Typo.body(.semibold, digits: true))
                }
                .foregroundStyle(tone)
                .padding(.horizontal, 10).padding(.vertical, 3)
                .background(Capsule().fill(tone.opacity(0.14)))
                .overlay(Capsule().strokeBorder(tone.opacity(0.5), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .lineLimit(1)
            .padding(.trailing, ClosedStrip.trailingPad)
            .accessibilityLabel(status.text)
            .transition(.scale.combined(with: .opacity))
        } else if let status {
            Button(action: open) { Label(status.text, systemImage: status.symbol) }
                .buttonStyle(NotchGlass(prominent: true, tint: Self.tint(status.tone))).controlSize(.small)
                .foregroundStyle(status.tone == .yellow ? Color.black : Color.white)
                .lineLimit(1)
                .padding(.trailing, ClosedStrip.trailingPad)
                .accessibilityLabel(status.text)
                .transition(.scale.combined(with: .opacity))
        }
    }

    static func tint(_ tone: ClosedStatus.Tone) -> Color {
        switch tone {
        case .amber: .orange
        case .red: .red
        case .green: .green
        case .yellow: .yellow
        case .accent: Palette.claudeHue
        }
    }
}
