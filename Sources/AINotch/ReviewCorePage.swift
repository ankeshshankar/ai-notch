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
    @State private var pictureH = 0.0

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
                case .tall: tall(diagram, fit: fit, now: now, width: width, height: height)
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

    private func tall(_ diagram: CoreDiagram, fit: CoreFit, now: Double, width: Double, height: Double) -> some View {
        let live = CoreFeed.items(progress: progress, now: now, limit: 12).count
        let found = progress.reportedFindings(limit: 40)
        let avail = height - (pictureH > 0 ? pictureH : fit.height) - 12 - 8
        func make(_ zoom: Double) -> CoreTallPlan {
            CoreTallPlan.make(avail: avail / zoom, width: width / zoom, live: live, kinds: diagram.arcs.count,
                              findings: found.shown.count, files: progress.fileMap.count, hasReviewers: !progress.reviewers.isEmpty)
        }
        // Little to show: the sections are drawn bigger, so the pane is used rather than left empty.
        let first = make(1)
        let zoom = min(1.7, max(1, avail / max(first.used, 1)))
        let plan = zoom > 1.03 ? make(zoom) : first
        let z = zoom > 1.03 ? zoom : 1
        return VStack(alignment: .leading, spacing: 12) {
            picture(diagram, fit: fit).frame(maxWidth: .infinity)
                .onGeometryChange(for: Double.self) { Double($0.size.height) } action: { pictureH = $0 }
            lower(diagram, plan: plan, now: now, width: width / z, minHeight: max(0, avail) / z)
                .frame(width: width / z, height: z > 1 ? max(0, avail) / z : nil, alignment: .topLeading)
                .scaleEffect(z, anchor: .topLeading)
                .frame(width: width, height: z > 1 ? max(0, avail) : nil, alignment: .topLeading)
                .frame(minHeight: max(0, avail), alignment: .topLeading)
        }
    }

    private func lower(_ diagram: CoreDiagram, plan: CoreTallPlan, now: Double, width: Double, minHeight: Double) -> some View {
        VStack(alignment: .leading, spacing: plan.gap) {
            Color.clear.frame(height: 0)
            HStack(alignment: .top, spacing: 12) {
                CoreLiveCard(progress: progress, diagram: diagram, now: now, limit: plan.live, fill: true, pitch: plan.pitch)
                VStack(spacing: 12) {
                    CoreReviewCard(progress: progress, diagram: diagram, spread: true)
                    CoreGateCard(diagram: diagram)
                }
                .frame(width: min(320, max(240, width * 0.34)))
            }
            .frame(minHeight: CoreTallPlan.cardsMin + plan.cardsExtra, alignment: .top)
            .fixedSize(horizontal: false, vertical: true)
            if plan.kinds { CoreKindCard(progress: progress, diagram: diagram, pitch: plan.pitch) }
            if plan.findings { CoreFindingsList(progress: progress, final: diagram.decided != nil, rows: plan.findingRows, detail: plan.detail, pitch: plan.pitch) }
            if plan.files { CoreCard(title: "Files", grow: true) { FileMapView(cells: progress.fileMap, reported: progress.filesReported, stopped: diagram.stopped, maxHeight: plan.fileHeight)  } }
        }
        .frame(minHeight: minHeight, alignment: .top)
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
    /// Take all the height the layout offers (the tall page lines the cards of a row up).
    var fill = false
    /// Takes any height left over in a taller layout (a spacer under the content).
    var grow = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title.uppercased()).font(Typo.label(.semibold)).tracking(1).foregroundStyle(Palette.ink3)
                accessory
                Spacer(minLength: 0)
            }
            content
            if grow { Spacer(minLength: 0) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(dashed ? Color.clear : Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Palette.ink3.opacity(dashed ? 0.55 : 0.18), style: StrokeStyle(lineWidth: 1, dash: dashed ? [4, 4] : [])))
    }
}

struct CoreLiveCard: View {
    var progress: ReviewProgress
    var diagram: CoreDiagram
    var now: Double
    /// How many rows to show; a tall pane shows more.
    var limit = 5
    var fill = false
    /// Extra height per row.
    var pitch = 0.0

    var body: some View {
        let items = CoreFeed.items(progress: progress, now: now, limit: limit)
        let running: Bool = { switch diagram.stage { case .preparing, .reviewing, .checking: return true; default: return false } }()
        CoreCard(title: "Live", accessory: AnyView(
            ZStack {
                if running { LoopLayer(kind: .dot, color: Palette.failedNS, animated: !Motion.reduce) } else { Circle().fill(Palette.ink3.opacity(0.5)) }
            }.frame(width: 6, height: 6)
        ), fill: fill) {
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
                .padding(.vertical, pitch / 2)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct CoreReviewCard: View {
    var progress: ReviewProgress
    var diagram: CoreDiagram
    /// Spread the three figures over the card's height (a tall pane gives it more).
    var spread = false

    var body: some View {
        let stats = CoreStats(progress: progress, stopped: diagram.stopped)
        CoreCard(title: "This review", accessory: AnyView(InfoMark(text: "Files checked are the ones a reviewer's report lists. Findings are what the reviewers wrote so far; the final check re-opens each one in the code and keeps only what it can confirm.")), fill: spread) {
            stat("\(stats.filesChecked) / \(stats.filesTotal)", "files checked", Palette.done)
            if spread { Spacer(minLength: 0) }
            stat("\(stats.reading)", "reviewer\(stats.reading == 1 ? "" : "s") reading", Palette.claude)
            if spread { Spacer(minLength: 0) }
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
    /// How many rows fit before the list scrolls inside its card.
    var rows = 8
    /// Show the line after each finding (its fix) when there is room.
    var detail = false
    var pitch = 0.0

    var body: some View {
        let list = progress.reportedFindings(limit: rows >= 8 ? 40 : 8)
        let scrolls = rows < list.shown.count
        let rowHeight = CoreTallPlan.findingRow(detail: detail) + pitch
        CoreCard(title: "Findings so far", accessory: AnyView(HStack(spacing: 4) {
            if !final { Text("not yet confirmed by the final check").font(Typo.label(.medium)).foregroundStyle(Palette.waiting) }
            InfoMark(text: "What the reviewers wrote in their finished reports, worst first. The final check re-opens each one in the code and drops what it cannot confirm; only what it keeps becomes a comment.")
        })) {
            if list.shown.isEmpty {
                Text("None reported yet.").font(Typo.label()).foregroundStyle(Palette.ink3)
            }
            if scrolls {
                ScrollView(.vertical) { rowsView(list.shown) }
                    .scrollIndicators(.hidden)
                    .frame(height: rowHeight * Double(rows))
            } else {
                rowsView(list.shown)
            }
            if list.more > 0 { Text("+ \(list.more) more").font(Typo.label()).foregroundStyle(Palette.ink3) }
        }
    }

    private func rowsView(_ shown: [ReportedFinding]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, f in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(f.severity.words.prefix(1).uppercased() + f.severity.words.dropFirst())
                        .font(Typo.label(.semibold)).foregroundStyle(ReviewTone.severity(f.severity))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(ReviewTone.severity(f.severity).opacity(0.14)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(f.title).font(Typo.body(.medium)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                        Text(f.path + (f.line.map { ":\($0)" } ?? "")).font(Typo.label(mono: true)).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
                        if detail, !f.detail.isEmpty { Text(f.detail).font(Typo.label()).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.tail) }
                    }
                    Spacer(minLength: 6)
                    Text(f.reviewer).font(Typo.label()).foregroundStyle(Palette.ink3).lineLimit(1)
                }
                .padding(.vertical, 4 + pitch / 2)
            }
        }
    }
}

// MARK: By kind

/// One row per kind of reviewer: how far it is, how many are reading, what it found. The same numbers as the ring's arcs.
struct CoreKindCard: View {
    var progress: ReviewProgress
    var diagram: CoreDiagram
    var pitch = 0.0

    var body: some View {
        CoreCard(title: "By kind") {
            ForEach(Array(diagram.arcs.enumerated()), id: \.offset) { _, arc in
                let found = progress.reported.filter { $0.area == arc.area }
                HStack(spacing: 10) {
                    Text(arc.name).font(Typo.body(.semibold)).foregroundStyle(Palette.ink).lineLimit(1).frame(width: 96, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.ink3.opacity(0.2))
                            Capsule().fill(CoreTone.arc(arc.state)).frame(width: geo.size.width * Double(arc.done) / Double(max(arc.total, 1)))
                        }
                    }
                    .frame(height: 6)
                    Text("\(arc.done) / \(arc.total)").font(Typo.label(digits: true)).foregroundStyle(Palette.ink2).frame(width: 52, alignment: .trailing)
                    Text(arc.reading > 0 ? "\(arc.reading) reading" : "").font(Typo.label()).foregroundStyle(Palette.claude).frame(width: 66, alignment: .leading)
                    HStack(spacing: 4) {
                        pill(found.filter { $0.severity == .blocking }.count, .blocking)
                        pill(found.filter { $0.severity == .shouldFix }.count, .shouldFix)
                        pill(found.filter { $0.severity == .nit }.count, .nit)
                    }
                    .frame(width: 96, alignment: .trailing)
                }
                .padding(.vertical, pitch / 2)
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private func pill(_ count: Int, _ severity: FindingSeverity) -> some View {
        if count > 0 {
            Text("\(count)").font(Typo.label(.semibold, digits: true)).foregroundStyle(ReviewTone.severity(severity))
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(Capsule().fill(ReviewTone.severity(severity).opacity(0.16)))
                .help(severity.words)
        }
    }
}

// MARK: How a tall pane is filled

/// What a tall pane shows below the diagram, and how it spends the height: first more rows (live, findings, their detail),
/// then a bigger file map, then even extra height in every row and an even gap between the sections. Heights are close
/// estimates; the page scrolls if one is a little off.
struct CoreTallPlan {
    var live = 3, findingRows = 1
    var kinds = false, findings = false, files = false, detail = false
    var fileHeight = 96.0
    var pitch = 0.0
    var gap = 12.0
    /// Height added to the top cards and the file card once the gaps are as wide as they should get.
    var cardsExtra = 0.0, filesExtra = 0.0
    /// The height the sections take before the leftover is spread.
    var used = 0.0

    static let chrome = 46.0
    static let liveRow = 38.0, kindRow = 22.0, cardsMin = 258.0
    static func findingRow(detail: Bool) -> Double { detail ? 62 : 46 }

    static func make(avail: Double, width: Double, live liveAvail: Int, kinds kindCount: Int, findings findingAvail: Int, files fileCount: Int, hasReviewers: Bool) -> CoreTallPlan {
        var p = CoreTallPlan()
        p.kinds = kindCount > 0
        p.findings = hasReviewers
        func cards() -> Double { max(cardsMin, chrome + liveRow * Double(max(p.live, 1))) }
        func kindsH() -> Double { p.kinds ? 12 + chrome + kindRow * Double(kindCount) : 0 }
        func findH() -> Double { p.findings ? 12 + chrome + (findingAvail == 0 ? 18 : findingRow(detail: p.detail) * Double(min(max(p.findingRows, 1), findingAvail))) : 0 }
        func gridHeight() -> Double { ReviewFileGrid.layout(width: width - 24, count: fileCount, maxHeight: p.fileHeight).height }
        func filesH() -> Double { p.files ? 12 + chrome + gridHeight() + 70 : 0 }
        func total() -> Double { 12 + cards() + kindsH() + findH() + filesH() }
        p.live = min(liveAvail, 4)
        p.findingRows = min(findingAvail, 2)
        var grew = true
        while grew {
            grew = false
            if p.live < min(liveAvail, 8), total() + liveRow <= avail { p.live += 1; grew = true }
            if p.findings, p.findingRows < findingAvail, p.findingRows < 30, total() + findingRow(detail: p.detail) <= avail { p.findingRows += 1; grew = true }
        }
        // The fix line under each finding, when there is room for one more line per row.
        let lines = Double(min(max(p.findingRows, 1), findingAvail)) * 16
        if p.findings, findingAvail > 0, total() + lines <= avail { p.detail = true }
        // A file map in what is left.
        if fileCount > 0, avail - total() >= 140 {
            p.files = true
            p.fileHeight = 96
            while total() + 24 <= avail, p.fileHeight < 360 { p.fileHeight += 24 }
        }
        p.used = total()
        var left = avail - total()
        if left > 0 {
            let rows = Double(p.live + (p.kinds ? kindCount : 0) + (p.findings ? min(max(p.findingRows, 1), max(findingAvail, 1)) : 0))
            p.pitch = min(left / max(rows, 1), 16)
            left = avail - total() - p.pitch * rows
            let gaps = 1.0 + (p.kinds ? 1 : 0) + (p.findings ? 1 : 0) + (p.files ? 1 : 0)
            let room = max(0, left)
            let spread = min(room / gaps, avail * 0.04)
            p.gap = 12 + spread
            let extra = max(0, room - spread * gaps)
            p.cardsExtra = p.files ? min(extra / 2, 60) : extra
            p.filesExtra = 0
        }
        return p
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
