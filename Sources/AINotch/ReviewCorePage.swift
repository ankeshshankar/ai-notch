import AppKit
import ReviewCore
import SwiftUI

// The live review as a page: the core diagram and three cards (LIVE, THIS REVIEW, Merge gate). It uses the pane
// it is given: wide panes get the diagram on the left (as large as the height allows) and the cards in a column on
// the right; tall or narrow panes get the diagram on top, the cards in a row and the findings so far below, all
// from the top. Under a minimum size the picture gives way to tiles and a file map. A run that failed, was
// cancelled or has gone quiet says so in a banner first, with the reason.

struct ReviewCorePage: View {
    var progress: ReviewProgress
    /// When the run began; nil when unknown.
    var since: Double?
    /// The run ended without a result.
    var stopped = false
    var cancelled = false
    /// Why a stopped run stopped, in words.
    var reason: String?
    var fixedNow: Double?
    /// The Re-review action offered in the banner of a run that ended without a result.
    var onReReview: (() -> Void)?
    @State private var pane = CGSize.zero

    private static let pad = 14.0

    var body: some View {
        ScrollView(.vertical) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let now = fixedNow ?? context.date.timeIntervalSince1970
                content(now: now)
            }
            .padding(Self.pad)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { pane = $0 }
    }

    private func quiet(now: Double) -> Int? {
        if stopped || cancelled { return nil }
        if case .quiet(let seconds)? = progress.notice(now: now, since: since) { return seconds }
        return nil
    }

    @ViewBuilder private func content(now: Double) -> some View {
        let diagram = CoreDiagram.make(progress: progress, stopped: stopped, cancelled: cancelled, quiet: quiet(now: now))
        let banner = CoreEndBanner.needed(diagram.stage)
        let width = max(0, pane.width - 2 * Self.pad), height = max(0, pane.height - 2 * Self.pad - (banner ? 76 : 0))
        let fit = CoreFit.choose(width: width, height: height, labelY: diagram.labelReach)
        VStack(alignment: .leading, spacing: 12) {
            if banner { CoreEndBanner(stage: diagram.stage, progress: progress, reason: reason, onReReview: onReReview) }
            if pane.width == 0 {
                Color.clear.frame(height: 200)
            } else {
                switch fit.mode {
                case .wide: wide(diagram, fit: fit, now: now, width: width)
                case .tall: tall(diagram, fit: fit, now: now, width: width)
                case .compact: compact(diagram)
                }
            }
        }
    }

    private func picture(_ diagram: CoreDiagram, fit: CoreFit) -> some View {
        ReviewCoreView(progress: progress, diagram: diagram, scale: fit.scale, fixedNow: fixedNow)
    }

    private func wide(_ diagram: CoreDiagram, fit: CoreFit, now: Double, width: Double) -> some View {
        let leftover = width - fit.width - CoreFit.gap
        let cardWidth = min(340, max(CoreFit.sideWidth, leftover))
        return HStack(alignment: .top, spacing: CoreFit.gap) {
            picture(diagram, fit: fit).frame(maxWidth: .infinity)
            VStack(spacing: 12) { cards(diagram, now: now) }.frame(width: cardWidth)
        }
    }

    private func tall(_ diagram: CoreDiagram, fit: CoreFit, now: Double, width: Double) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            picture(diagram, fit: fit).frame(maxWidth: .infinity)
            // The three cards in a row while they fit side by side, else stacked.
            if width >= 640 {
                HStack(alignment: .top, spacing: 12) { cards(diagram, now: now) }
            } else {
                VStack(spacing: 12) { cards(diagram, now: now) }
            }
            if !progress.reviewers.isEmpty { CoreFindingsList(progress: progress, final: diagram.decided != nil) }
        }
    }

    private func compact(_ diagram: CoreDiagram) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ReviewProgressPanel(progress: progress, since: since, stopped: stopped || cancelled, fixedNow: fixedNow)
            CoreGateCard(diagram: diagram)
        }
    }

    @ViewBuilder private func cards(_ diagram: CoreDiagram, now: Double) -> some View {
        CoreLiveCard(progress: progress, diagram: diagram, now: now)
        CoreReviewCard(progress: progress, diagram: diagram)
        CoreGateCard(diagram: diagram)
    }
}

// MARK: Cards

struct CoreCard<Content: View>: View {
    var title: String
    var dashed = false
    var accessory: AnyView? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title.uppercased()).font(Typo.label(.semibold)).tracking(1).foregroundStyle(Palette.ink3)
                accessory
                Spacer(minLength: 0)
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(dashed ? Color.clear : Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Palette.ink3.opacity(dashed ? 0.55 : 0.18), style: StrokeStyle(lineWidth: 1, dash: dashed ? [4, 4] : [])))
    }
}

struct CoreLiveCard: View {
    var progress: ReviewProgress
    var diagram: CoreDiagram
    var now: Double

    var body: some View {
        let items = CoreFeed.items(progress: progress, now: now, limit: 5)
        let running: Bool = { switch diagram.stage { case .preparing, .reviewing, .checking: return true; default: return false } }()
        CoreCard(title: "Live", accessory: AnyView(
            ZStack {
                if running { LoopLayer(kind: .dot, color: Palette.failedNS, animated: !Motion.reduce) } else { Circle().fill(Palette.ink3.opacity(0.5)) }
            }.frame(width: 6, height: 6)
        )) {
            if items.isEmpty {
                Text(diagram.coreTitle.prefix(1) + diagram.coreTitle.dropFirst().lowercased() + "…").font(Typo.label()).foregroundStyle(Palette.ink3)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 8) {
                    Circle().fill(CoreTone.color(item.flow)).frame(width: 7, height: 7).padding(.top, 4)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(Typo.body(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                        Text(item.detail).font(Typo.label()).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 4)
                    Text(CoreFeed.ago(item.ago)).font(Typo.label(digits: true)).foregroundStyle(Palette.ink3)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct CoreReviewCard: View {
    var progress: ReviewProgress
    var diagram: CoreDiagram

    var body: some View {
        let stats = CoreStats(progress: progress, stopped: diagram.stopped)
        CoreCard(title: "This review", accessory: AnyView(InfoMark(text: "Files checked are the ones a reviewer's report lists. Findings are what the reviewers wrote so far; the final check re-opens each one in the code and keeps only what it can confirm."))) {
            stat("\(stats.filesChecked) / \(stats.filesTotal)", "files checked", Palette.done)
            stat("\(stats.reading)", "reviewer\(stats.reading == 1 ? "" : "s") reading", Palette.claude)
            VStack(alignment: .leading, spacing: 1) {
                Text(stats.findingsLine).font(Typo.title(.semibold)).foregroundStyle(stats.findings.blocking > 0 ? Palette.failed : stats.findings.shouldFix > 0 ? Palette.waiting : Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("findings so far").font(Typo.label()).foregroundStyle(Palette.ink3)
            }
        }
    }

    private func stat(_ figure: String, _ caption: String, _ tone: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(figure).font(Typo.figure(.bold, digits: true)).foregroundStyle(tone).contentTransition(.numericText())
            Text(caption).font(Typo.label()).foregroundStyle(Palette.ink3)
        }
        .accessibilityElement(children: .combine)
    }
}

struct CoreGateCard: View {
    var diagram: CoreDiagram

    var body: some View {
        if let gate = diagram.decided {
            let look = PRReviewGate.style(gate)
            VStack(spacing: 6) {
                Image(systemName: look.symbol).font(Typo.figure(.semibold)).decorative()
                Text(gate.title).font(Typo.title(.semibold))
            }
            .foregroundStyle(look.color)
            .frame(maxWidth: .infinity).padding(14)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(look.color.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(look.color.opacity(0.6), lineWidth: 1))
            .accessibilityElement(children: .combine)
        } else {
            VStack(spacing: 3) {
                Text("Merge gate").font(Typo.title(.semibold)).foregroundStyle(Palette.ink)
                Text(detail).font(Typo.label()).foregroundStyle(Palette.ink3).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(14)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.ink3.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
            .accessibilityElement(children: .combine)
        }
    }

    private var detail: String {
        switch diagram.stage {
        case .checking: return "the final check is running"
        case .failed, .cancelled: return "no result"
        case .stalled: return "waiting on a quiet run"
        default: return "not decided yet"
        }
    }
}

// MARK: Findings so far

struct CoreFindingsList: View {
    var progress: ReviewProgress
    var final: Bool

    var body: some View {
        let list = progress.reportedFindings(limit: 8)
        CoreCard(title: "Findings so far", accessory: AnyView(HStack(spacing: 4) {
            if !final { Text("not yet confirmed by the final check").font(Typo.label(.medium)).foregroundStyle(Palette.waiting) }
            InfoMark(text: "What the reviewers wrote in their finished reports, worst first. The final check re-opens each one in the code and drops what it cannot confirm; only what it keeps becomes a comment.")
        })) {
            if list.shown.isEmpty {
                Text("None reported yet.").font(Typo.label()).foregroundStyle(Palette.ink3)
            }
            ForEach(Array(list.shown.enumerated()), id: \.offset) { _, f in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(f.severity.words.prefix(1).uppercased() + f.severity.words.dropFirst())
                        .font(Typo.label(.semibold)).foregroundStyle(ReviewTone.severity(f.severity))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(ReviewTone.severity(f.severity).opacity(0.14)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(f.title).font(Typo.body(.medium)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                        Text(f.path + (f.line.map { ":\($0)" } ?? "")).font(Typo.label(mono: true)).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 6)
                    Text(f.reviewer).font(Typo.label()).foregroundStyle(Palette.ink3).lineLimit(1)
                }
            }
            if list.more > 0 { Text("+ \(list.more) more").font(Typo.label()).foregroundStyle(Palette.ink3) }
        }
    }
}

// MARK: Ended without a result

struct CoreEndBanner: View {
    var stage: CoreStage
    var progress: ReviewProgress
    var reason: String?
    var onReReview: (() -> Void)?

    static func needed(_ stage: CoreStage) -> Bool {
        switch stage { case .failed, .cancelled, .stalled: return true; default: return false }
    }

    private var tone: Color { stage == .failed ? Palette.failed : stage == .cancelled ? Palette.ink2 : Palette.waiting }
    private var symbol: String { stage == .failed ? "exclamationmark.octagon.fill" : stage == .cancelled ? "stop.circle.fill" : "pause.circle.fill" }

    private var title: String {
        switch stage {
        case .failed: return "The review failed"
        case .cancelled: return "The review was cancelled"
        case .stalled(let s): return "Nothing has happened for \(s >= 3600 ? "\(s / 3600)h \(s % 3600 / 60)m" : "\(max(1, s / 60)) min")"
        default: return ""
        }
    }

    private var detail: String {
        var parts: [String] = []
        var quiet = false
        if case .stalled = stage { quiet = true }
        if quiet { parts.append("It may be stuck. Waiting costs nothing; Cancel review stops it.") }
        else if let reason, !reason.isEmpty { parts.append(reason) }
        if let step = progress.current {
            parts.append((quiet ? "At: " : "Stopped at: ") + step.title + (step.id == "reviewers" ? " · \(progress.reviewersDone) of \(progress.reviewersTotal) reviewers done" : ""))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 24)).foregroundStyle(tone).decorative()
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Typo.title(.semibold)).foregroundStyle(tone)
                if !detail.isEmpty { Text(detail).font(Typo.label()).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            if let onReReview, stage == .failed || stage == .cancelled {
                PRReviewPill(title: "Re-review", symbol: "arrow.clockwise", action: onReReview)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tone.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tone.opacity(0.6), lineWidth: 1.2))
        .accessibilityElement(children: .combine)
    }
}
