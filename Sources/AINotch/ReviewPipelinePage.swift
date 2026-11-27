import AppKit
import ReviewCore
import SwiftUI

// The review pane as a pipeline: the map on top, then the agent timeline, the log, the findings (or, after the
// review, the comments and what the check dropped) and the detail of the one selected. Landscape puts the lower
// part in three columns (timeline over log · list · detail); portrait stacks list + detail, then timeline, log and
// files. Every long list scrolls in its own pane; the page scrolls as a whole only when the pane is too short.

// MARK: Layout

struct PipelineLayout {
    /// Landscape from this pane width when the pane is at least as wide as tall.
    static let landscapeWidth: CGFloat = 1000
    static let pad: CGFloat = 14
    static let gap: CGFloat = 12
    static let timelineColumn: CGFloat = 320
    static let listColumn: CGFloat = 290
    static let portraitList: CGFloat = 400

    static func landscape(_ size: CGSize) -> Bool { size.width >= landscapeWidth && size.width >= size.height }
}

/// The parts of a pipeline page; the shell places them.
struct PipelineShell<Map: View, Timeline: View, Log: View, List: View, Detail: View, Files: View, Ask: View>: View {
    var mapHeight: (CGFloat, Bool) -> CGFloat
    var hasAsk: Bool
    @ViewBuilder var map: (CGFloat, Bool) -> Map
    @ViewBuilder var timeline: (Bool) -> Timeline
    @ViewBuilder var log: () -> Log
    @ViewBuilder var list: () -> List
    @ViewBuilder var detail: () -> Detail
    @ViewBuilder var files: () -> Files
    @ViewBuilder var ask: () -> Ask
    var timelineRows: Int
    var logRows: Int
    var fileRows: Int
    @State private var size = CGSize.zero

    var body: some View {
        let landscape = PipelineLayout.landscape(size)
        Group {
            if size == .zero {
                Color.clear
            } else if landscape {
                landscapeBody
            } else {
                portraitBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
    }

    private var inner: CGFloat { max(0, size.width - 2 * PipelineLayout.pad) }

    private var landscapeBody: some View {
        let pad = PipelineLayout.pad, gap = PipelineLayout.gap
        let mapH = mapHeight(inner, false)
        let lowerMin: CGFloat = 430
        let lower = max(lowerMin, size.height - 2 * pad - mapH - gap)
        let fits = size.height - 2 * pad - mapH - gap >= lowerMin
        let detailW = inner - PipelineLayout.timelineColumn - PipelineLayout.listColumn - 2 * gap
        let timelineH = min(max(150, CGFloat(timelineRows) * 22 + 52), lower * 0.55)
        let content = VStack(alignment: .leading, spacing: gap) {
            map(inner, false).frame(width: inner, height: mapH, alignment: .topLeading)
            HStack(alignment: .top, spacing: gap) {
                VStack(alignment: .leading, spacing: gap) {
                    timeline(false).frame(height: timelineH)
                    log().frame(maxHeight: .infinity)
                }
                .frame(width: PipelineLayout.timelineColumn)
                list().frame(width: PipelineLayout.listColumn)
                VStack(spacing: gap) {
                    detail().frame(maxHeight: .infinity)
                    if hasAsk { ask() }
                }
                .frame(width: max(260, detailW))
            }
            .frame(height: lower)
        }
        .padding(pad)
        return Group {
            if fits { content } else { ScrollView(.vertical) { content } }
        }
    }

    private var portraitBody: some View {
        let pad = PipelineLayout.pad, gap = PipelineLayout.gap
        let tallMap = size.height >= 1200
        let mapH = mapHeight(inner, tallMap)
        let pairH = max(400, min(600, size.height * 0.30))
        let timelineH = min(CGFloat(timelineRows) * 20 + 56, 560)
        let logH = min(max(160, CGFloat(logRows) * 16.5 + 46), 560)
        let filesH = min(CGFloat(fileRows) * 23 + 40, 520)
        let listW = min(PipelineLayout.portraitList, inner * 0.42)
        return VStack(spacing: 0) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: gap) {
                    map(inner, tallMap).frame(width: inner, height: mapH, alignment: .topLeading)
                    HStack(alignment: .top, spacing: gap) {
                        list().frame(width: listW)
                        detail()
                    }
                    .frame(height: pairH)
                    timeline(true).frame(height: timelineH)
                    log().frame(height: logH)
                    files().frame(height: filesH)
                }
                .padding(pad)
            }
            if hasAsk {
                ask().padding(.horizontal, pad).padding(.bottom, pad).padding(.top, 2)
            }
        }
    }
}

/// A rounded pane with a mono caption over it.
struct PipelineSection<Content: View>: View {
    var title: String
    var note: String = ""
    var dot: Color?
    var trailing: String = ""
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title).font(Typo.label(.bold, mono: true)).tracking(1.2).foregroundStyle(Palette.ink2)
                if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
                if !note.isEmpty { Text(note).font(Typo.label(mono: true)).foregroundStyle(Palette.ink3) }
                Spacer(minLength: 0)
                if !trailing.isEmpty { Text(trailing).font(Typo.label(mono: true, digits: true)).foregroundStyle(Palette.ink3) }
            }
            .padding(.horizontal, 4)
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.panel))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

/// A rounded pane with its own header row inside (the list and the detail).
struct PipelineCard<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.panel))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// The map in its pane.
struct PipelineMapPane: View {
    var pipeline: ReviewPipeline
    var width: CGFloat
    var tall: Bool
    var ticker: PaneTicker?
    var stopped = false

    static func height(_ pipeline: ReviewPipeline, width: CGFloat, tall: Bool) -> CGFloat {
        PipelineMapGeometry.make(pipeline, width: width, tall: tall, motion: false).size.height
    }

    var body: some View {
        PipelineMapView(pipeline: pipeline, width: width, tall: tall, ticker: ticker, stopped: stopped)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.panel))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: Timeline

struct PipelineTimelineView: View {
    var pipeline: ReviewPipeline
    var ticker: PaneTicker?
    /// Portrait: a result column on the right.
    var results: Bool

    var body: some View {
        PipelineSection(title: "AGENT TIMELINE", note: "finding", dot: PipelineTone.orange) {
            if let ticker, !pipeline.finished { Ticking(pipeline: pipeline, ticker: ticker, results: results) } else {
                Chart(pipeline: pipeline, now: pipeline.finishedAt ?? Date().timeIntervalSince1970, results: results)
            }
        }
    }

    private struct Ticking: View {
        var pipeline: ReviewPipeline
        @ObservedObject var ticker: PaneTicker
        var results: Bool
        var body: some View { Chart(pipeline: pipeline, now: ticker.now, results: results) }
    }

    struct Chart: View {
        var pipeline: ReviewPipeline
        var now: Double
        var results: Bool

        var body: some View {
            let bars = pipeline.bars
            if bars.isEmpty || pipeline.startedAt == nil {
                Text("Bars appear as reviewers start").font(Typo.label(mono: true)).foregroundStyle(Palette.ink3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let base = pipeline.startedAt ?? now
                let span = max(60, now - base)
                let step = Self.step(span)
                let rowH: CGFloat = bars.count > 24 ? 14 : 20
                VStack(spacing: 0) {
                    ScrollView(.vertical) {
                        VStack(spacing: 0) {
                            ForEach(bars) { bar in row(bar, base: base, span: span, step: step, height: rowH) }
                        }
                        .padding(.top, 8)
                    }
                    axis(span: span, step: step)
                }
                .padding(.horizontal, 10).padding(.bottom, 6)
            }
        }

        static func step(_ span: Double) -> Double {
            for minutes in [1.0, 2, 5, 10, 15, 30, 60] where span / (minutes * 60) <= 8 { return minutes * 60 }
            return 3600
        }

        private var nameW: CGFloat { 52 }
        private var resultW: CGFloat { results ? 120 : 0 }

        private func row(_ bar: PipelineBar, base: Double, span: Double, step: Double, height: CGFloat) -> some View {
            HStack(spacing: 6) {
                Text(bar.id).font(Typo.label(.semibold, mono: true)).foregroundStyle(Palette.ink).frame(width: nameW, alignment: .leading)
                GeometryReader { geo in
                    let w = geo.size.width
                    let x0 = CGFloat((bar.start - base) / span) * w
                    let end = bar.end ?? now
                    let x1 = max(x0 + 4, CGFloat((end - base) / span) * w)
                    let tone: Color = bar.isCheck ? PipelineTone.purple : PipelineTone.phase(bar.phase)
                    ZStack(alignment: .leading) {
                        ForEach(Array(stride(from: step, to: span, by: step).enumerated()), id: \.offset) { _, t in
                            Rectangle().fill(Palette.hairline).frame(width: 1).offset(x: CGFloat(t / span) * w)
                        }
                        Capsule().fill(tone).frame(width: x1 - x0, height: 5).offset(x: x0)
                        if bar.end == nil, bar.phase == .running {
                            Circle().fill(Color.white).frame(width: 7, height: 7)
                                .overlay(Circle().strokeBorder(tone, lineWidth: 1.5))
                                .offset(x: x1 - 3.5)
                        }
                        ForEach(Array(bar.dots.enumerated()), id: \.offset) { i, dot in
                            Circle().fill(PipelineTone.severity(dot.severity)).frame(width: 7, height: 7)
                                .overlay(Circle().strokeBorder(Palette.panel, lineWidth: 1))
                                .offset(x: min(w - 7, CGFloat((dot.at - base) / span) * w - 3.5 - CGFloat(i) * 6))
                        }
                    }
                    .frame(width: w, height: geo.size.height, alignment: .leading)
                }
                if results {
                    Text(bar.result).font(Typo.label(mono: true)).foregroundStyle(Palette.ink2).lineLimit(1).frame(width: resultW, alignment: .leading)
                }
            }
            .frame(height: height)
            .ax("\(bar.id): \(bar.result)")
        }

        private func axis(span: Double, step: Double) -> some View {
            HStack(spacing: 6) {
                Color.clear.frame(width: nameW, height: 1)
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(stride(from: 0, through: span, by: step).enumerated()), id: \.offset) { _, t in
                            Text("\(Int(t / 60))m").font(Typo.caption(mono: true)).foregroundStyle(Palette.ink3)
                                .fixedSize()
                                .offset(x: min(geo.size.width - 22, max(0, CGFloat(t / span) * geo.size.width - 8)))
                        }
                    }
                }
                if results { Color.clear.frame(width: resultW, height: 1) }
            }
            .frame(height: 16)
            .accessibilityHidden(true)
        }
    }
}

// MARK: Log

struct PipelineLogView: View {
    var pipeline: ReviewPipeline

    static func color(_ verb: PipelineEvent.Verb) -> Color {
        switch verb {
        case .start, .plan: return PipelineTone.blue
        case .read: return Palette.ink3
        case .find: return PipelineTone.orange
        case .done: return PipelineTone.green
        case .fail: return PipelineTone.red
        case .keep: return PipelineTone.purple
        case .drop: return Palette.ink3
        case .gate: return PipelineTone.red
        }
    }

    var body: some View {
        let base = pipeline.startedAt ?? 0
        let note = pipeline.finishedAt.map { "finished at " + ReviewPipeline.clock($0 - base) } ?? "newest first"
        PipelineSection(title: pipeline.finished ? "RUN LOG" : "LIVE LOG", note: note) {
            if pipeline.events.isEmpty {
                Text("Nothing yet").font(Typo.label(mono: true)).foregroundStyle(Palette.ink3).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(pipeline.events) { event in
                            row(event, base: base).transition(Motion.rowIn)
                        }
                    }
                    .padding(.vertical, 8).padding(.horizontal, 10)
                    .animation(Motion.ease(0.25), value: pipeline.events.first?.id)
                }
            }
        }
    }

    private func row(_ e: PipelineEvent, base: Double) -> some View {
        let gate = e.verb == .gate && e.text.hasPrefix("READY")
        return HStack(spacing: 10) {
            Text(ReviewPipeline.clock(e.at - base)).font(Typo.label(mono: true, digits: true)).foregroundStyle(Palette.ink3).frame(width: 40, alignment: .leading)
            Text(e.who).font(Typo.label(.semibold, mono: true)).foregroundStyle(Palette.ink).frame(width: 46, alignment: .leading).lineLimit(1)
            Text(e.verb.rawValue).font(Typo.label(.medium, mono: true)).foregroundStyle(gate ? PipelineTone.green : Self.color(e.verb)).frame(width: 34, alignment: .leading)
            Text(e.text).font(Typo.label(mono: true)).foregroundStyle(e.isPath ? Palette.ink3 : Palette.ink2)
                .lineLimit(1).truncationMode(e.isPath ? .head : .tail)
            Spacer(minLength: 0)
        }
        .frame(height: 16.5)
        .help(e.text)
        .ax("\(ReviewPipeline.clock(e.at - base)) \(e.who) \(e.verb.rawValue) \(e.text)")
    }
}

// MARK: Files

struct PipelineFilesView: View {
    var progress: ReviewProgress

    var body: some View {
        let read = progress.fileMap.filter { $0.state != .unread }.count
        PipelineSection(title: "FILES", note: "\(read) of \(progress.fileMap.count) read") {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(progress.fileMap.enumerated()), id: \.offset) { _, cell in row(cell) }
                }
                .padding(.vertical, 6).padding(.horizontal, 10)
            }
        }
    }

    private func row(_ cell: ReviewFileCell) -> some View {
        let kinds = Array(NSOrderedSet(array: (cell.reportedBy + cell.readers).compactMap { $0.split(separator: " ").first.map(String.init) })) as? [String] ?? []
        return HStack(spacing: 8) {
            Group {
                switch cell.state {
                case .reported: Image(systemName: "checkmark.circle.fill").foregroundStyle(PipelineTone.green)
                case .reading: Image(systemName: "circle.dotted").foregroundStyle(PipelineTone.blue)
                default: Image(systemName: "circle.dashed").foregroundStyle(Palette.ink3)
                }
            }
            .font(Typo.body()).decorative()
            Text(cell.path).font(Typo.label(mono: true)).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.head)
            Spacer(minLength: 8)
            Text("Group \(cell.chunk)").font(Typo.label()).foregroundStyle(Palette.ink3).frame(width: 64, alignment: .leading)
            Text(kinds.joined(separator: ", ")).font(Typo.label()).foregroundStyle(Palette.ink2).lineLimit(1).frame(width: 180, alignment: .trailing)
        }
        .frame(height: 23)
        .help(cell.tooltip)
        .ax(cell.path, value: cell.tooltip)
    }
}

// MARK: List rows

struct PipelineListRow: View {
    var title: String
    var subtitle: String
    var tone: Color
    var selected: Bool
    var trailing: AnyView?
    var dim = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                Circle().fill(tone).frame(width: 7, height: 7).padding(.top, 5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Typo.body(.medium)).foregroundStyle(dim ? Palette.ink3 : Palette.ink).lineLimit(1).truncationMode(.tail)
                    Text(subtitle).font(Typo.label()).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if let trailing { trailing.padding(.top, 2) }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? PipelineTone.blue.opacity(0.22) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .ax(title, value: subtitle)
    }
}

struct PipelineListHeader: View {
    var title: String
    var trailing: String
    var body: some View {
        HStack {
            Text(title).font(Typo.label(.bold, mono: true)).tracking(1.2).foregroundStyle(Palette.ink2)
            Spacer(minLength: 4)
            Text(trailing).font(Typo.label()).foregroundStyle(Palette.ink3)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Palette.subcard)
    }
}

/// Severity chip from a lens finding's severity.
struct PipelineSeverityChip: View {
    var severity: FindingSeverity
    var body: some View {
        let tone = PipelineTone.severity(severity)
        Text(PipelineNames.word(severity).capitalized).font(Typo.label(.semibold)).foregroundStyle(tone)
            .padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(tone.opacity(0.18)))
    }
}

/// A file:line link that opens the line on Bitbucket.
struct PipelineLineLink: View {
    var path: String
    var line: Int?
    var prURL: URL?
    var body: some View {
        let text = path + (line.map { ":\($0)" } ?? "")
        Button {
            if let base = prURL?.absoluteString, let url = URL(string: BitbucketLinks.lineURL(prURL: base, path: path, line: line)) {
                SafeLink.open(url, for: .bitbucket)
            }
        } label: {
            Text(text).font(Typo.body(mono: true)).foregroundStyle(Palette.bitbucket).lineLimit(1).truncationMode(.middle)
        }
        .buttonStyle(.plain)
        .disabled(prURL == nil)
        .help("Open this line on Bitbucket")
        .ax("Open \(text) on Bitbucket")
    }
}

/// "SUGGESTED FIX" and the like.
struct PipelineCaption: View {
    var text: String
    var body: some View { Text(text).font(Typo.label(.bold)).tracking(0.6).foregroundStyle(Palette.ink3) }
}

/// Previous / Next and "n of m".
struct PipelineStepper: View {
    var index: Int
    var count: Int
    var move: (Int) -> Void
    var extra: AnyView?

    var body: some View {
        HStack(spacing: 8) {
            PRReviewPill(title: "‹ Previous", enabled: index > 0) { move(-1) }
            PRReviewPill(title: "Next ›", enabled: index < count - 1) { move(1) }
            if let extra { extra }
            Spacer(minLength: 4)
            Text(count == 0 ? "" : "\(index + 1) of \(count) · ↑ ↓ to move").font(Typo.label(digits: true)).foregroundStyle(Palette.ink3)
        }
    }
}

// MARK: Running page

/// A run that is going on, or ended without a result: the whole pipeline, the findings so far and the selected one.
struct ReviewPipelinePage: View {
    var progress: ReviewProgress
    var since: Double?
    var stopped = false
    var cancelled = false
    var reason: String?
    var prURL: URL?
    var onReReview: (() -> Void)?
    @StateObject private var ticker = PaneTicker()
    @State private var selected = 0
    @State private var holding = false
    @FocusState private var focused: Bool

    private var findings: [ReportedFinding] {
        progress.reported.enumerated().sorted { a, b in
            a.element.severity != b.element.severity ? a.element.severity > b.element.severity : a.offset < b.offset
        }.map(\.element)
    }

    var body: some View {
        let pipeline = ReviewPipeline.make(progress: progress, since: since, stopped: stopped || cancelled)
        let live = !stopped && !cancelled
        let diagram = CoreDiagram.make(progress: progress, stopped: stopped, cancelled: cancelled, quiet: nil)
        let list = findings
        VStack(spacing: 0) {
            if CoreEndBanner.needed(diagram.stage) {
                CoreEndBanner(stage: diagram.stage, progress: progress, reason: reason, onReReview: onReReview)
                    .padding(.horizontal, PipelineLayout.pad).padding(.top, PipelineLayout.pad)
            }
            PipelineShell(
                mapHeight: { w, tall in PipelineMapPane.height(pipeline, width: w, tall: tall) },
                hasAsk: false,
                map: { w, tall in PipelineMapPane(pipeline: pipeline, width: w, tall: tall, ticker: live ? ticker : nil, stopped: !live) },
                timeline: { results in PipelineTimelineView(pipeline: pipeline, ticker: live ? ticker : nil, results: results) },
                log: { PipelineLogView(pipeline: pipeline) },
                list: { findingsList(list) },
                detail: { findingDetail(list) },
                files: { PipelineFilesView(progress: progress) },
                ask: { EmptyView() },
                timelineRows: pipeline.bars.count, logRows: pipeline.events.count, fileRows: progress.fileMap.count)
        }
        .background(WindowProbe { ticker.attach($0) })
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { press in
            switch press.key {
            case .upArrow: selected = max(0, selected - 1); return .handled
            case .downArrow: selected = min(max(0, list.count - 1), selected + 1); return .handled
            default: return .ignored
            }
        }
        .onAppear { if live, !holding { holding = true; ticker.retain() } }
        .onDisappear { if holding { holding = false; ticker.release() } }
        .onChange(of: live) { _, now in
            if now, !holding { holding = true; ticker.retain() } else if !now, holding { holding = false; ticker.release() }
        }
    }

    private func findingsList(_ list: [ReportedFinding]) -> some View {
        PipelineCard {
            VStack(spacing: 0) {
                PipelineListHeader(title: "FINDINGS", trailing: list.isEmpty ? "none yet" : "\(list.count) · unconfirmed")
                if list.isEmpty {
                    Text("Findings show here as the reviewers report").font(Typo.label()).foregroundStyle(Palette.ink3)
                        .multilineTextAlignment(.center).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical) {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(list.enumerated()), id: \.offset) { i, f in
                                    PipelineListRow(title: f.title, subtitle: PipelineNames.spot(f.path, f.line) + " · " + PipelineNames.agentID(area: f.area, chunk: f.chunk),
                                                    tone: PipelineTone.severity(f.severity), selected: i == clamped(list.count), trailing: nil) { selected = i }
                                        .id(i)
                                    Divider().opacity(0.5)
                                }
                            }
                        }
                        .onChange(of: selected) { _, i in withAnimation(Motion.ease(0.15)) { proxy.scrollTo(i, anchor: .center) } }
                    }
                }
            }
        }
    }

    private func clamped(_ count: Int) -> Int { min(max(0, selected), max(0, count - 1)) }

    private func findingDetail(_ list: [ReportedFinding]) -> some View {
        PipelineCard {
            if list.isEmpty {
                VStack(spacing: 6) {
                    Text(stopped || cancelled ? "No findings came in" : "Nothing selected").font(Typo.title(.medium)).foregroundStyle(Palette.ink2)
                    Text("Each finding opens here with its file, line and suggested fix.").font(Typo.label()).foregroundStyle(Palette.ink3)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let i = clamped(list.count)
                let f = list[i]
                VStack(alignment: .leading, spacing: 0) {
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 8) {
                                PipelineSeverityChip(severity: f.severity)
                                Text("\(PipelineNames.agentID(area: f.area, chunk: f.chunk)) · not yet confirmed").font(Typo.body(mono: true)).foregroundStyle(Palette.ink2)
                                InfoMark(text: "The final check re-opens every finding in the code after the reviewers finish; until then a finding is the reviewer's word only.")
                            }
                            Text(f.title).font(Typo.figure(.semibold)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            PipelineLineLink(path: f.path, line: f.line, prURL: prURL)
                            let fix = PipelineFix.text(f.detail)
                            if !fix.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    PipelineCaption(text: "SUGGESTED FIX")
                                    Text(fix).font(Typo.body()).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                }
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    PipelineStepper(index: i, count: list.count, move: { selected = min(max(0, i + $0), list.count - 1) }, extra: nil)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                }
            }
        }
    }
}

/// The fix text of a lens finding: its "fix: …" line without the word.
enum PipelineFix {
    static func text(_ detail: String) -> String {
        var t = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["fix:", "Fix:", "FIX:"] where t.hasPrefix(prefix) { t = String(t.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces) }
        return t
    }
}

// MARK: Finished: the comment detail

/// A finished review's comment, with what the reviewer and the check found about it, and the comment to post.
struct PipelineCommentDetail: View {
    var card: SuggestedComment
    @ObservedObject var session: PRChatSession
    var pr: PullRequest
    var finding: ReportedFinding?
    var note: ReportNote?
    var index: Int
    var count: Int
    var move: (Int) -> Void
    @State private var draft = ""
    @State private var copied = false
    @FocusState private var editing: Bool

    private var severity: FindingSeverity {
        switch card.severity { case .blocking: return .blocking; case .shouldFix: return .shouldFix; case .preExisting: return .preExisting; case .nit: return .nit }
    }

    var body: some View {
        let duplicate = session.duplicate(of: card)
        let problems = CommentPolicy.problems(in: card.body)
        let agent = finding.map { PipelineNames.agentID(area: $0.area, chunk: $0.chunk) }
        let confirmed = card.unchecked != true
        let title = note?.title ?? finding?.title ?? card.title ?? "General comment"
        let fix = note?.fix ?? finding.map { PipelineFix.text($0.detail) } ?? ""
        PipelineCard {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            PipelineSeverityChip(severity: severity)
                            Text([agent, confirmed ? "confirmed" : "not checked"].compactMap { $0 }.joined(separator: " · "))
                                .font(Typo.body(mono: true)).foregroundStyle(confirmed ? Palette.ink2 : PipelineTone.orange)
                            if let status = card.status { PRFollowUpBadge(status: status, reason: card.statusReason) }
                            Spacer(minLength: 4)
                            postSwitch
                        }
                        Text(title).font(Typo.figure(.semibold)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        if let path = card.path { PipelineLineLink(path: path, line: card.line, prURL: pr.url) }
                        if let lines = note?.lines, !lines.isEmpty {
                            Text(lines.joined(separator: "\n")).font(Typo.body()).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                        if let code = card.suggestion {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(code).font(Typo.label(mono: true)).foregroundStyle(Palette.ink).textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.inset))
                                if !card.isPosted {
                                    if card.canSuggest {
                                        CardOption(title: "Post as suggestion", on: card.asSuggestion ?? true,
                                                   help: "Posts the code as a suggested change the author can apply with one click. Off: the code is left out of the comment.") { session.setSuggestionOn(card.id, $0) }
                                    } else {
                                        Text("Needs a file and line to post as a suggestion").font(Typo.label()).foregroundStyle(Palette.ink3)
                                    }
                                }
                            }
                        }
                        if !fix.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                PipelineCaption(text: "SUGGESTED FIX")
                                Text(fix).font(Typo.body()).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            PipelineCaption(text: card.isPosted ? "POSTED COMMENT" : "COMMENT TO POST")
                            if card.isPosted {
                                Text(card.body).font(Typo.body()).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.inset))
                            } else {
                                TextField("Comment", text: $draft, axis: .vertical)
                                    .textFieldStyle(.plain).font(Typo.body()).foregroundStyle(Palette.ink)
                                    .lineLimit(2...12)
                                    .focused($editing)
                                    .padding(10)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.inset))
                                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(editing ? Palette.bitbucket.opacity(0.7) : Palette.hairline, lineWidth: 1))
                                    .onAppear { draft = card.body }
                                    .onChange(of: card.id) { draft = card.body }
                                    .onChange(of: draft) { if draft != card.body { session.setBody(card.id, draft) } }
                                    .onChange(of: card.body) { if draft != card.body { draft = card.body } }
                                    .ax("Comment text", value: card.body)
                            }
                        }
                        if !card.isPosted, card.severity == .blocking {
                            CardOption(title: "Also add a task", on: card.wantsTask,
                                       help: "After the comment posts, adds a Bitbucket task linked to it, so the pull request cannot merge until it is done.") { session.setTask(card.id, $0) }
                        }
                        if !problems.isEmpty, !card.isPosted {
                            Label("Reword before posting: \(problems.joined(separator: ", ")).", systemImage: "exclamationmark.triangle")
                                .font(Typo.label(.medium)).foregroundStyle(Palette.failed).fixedSize(horizontal: false, vertical: true)
                        }
                        if let duplicate, !card.isPosted {
                            Label("Already commented here by \(duplicate.author): “\(String(duplicate.text.replacingOccurrences(of: "\n", with: " ").prefix(80)))”", systemImage: "text.bubble")
                                .font(Typo.label()).foregroundStyle(Palette.waiting).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                PipelineStepper(index: index, count: count, move: move, extra: AnyView(HStack(spacing: 8) {
                    if !card.isPosted { PRReviewPill(title: "Edit") { editing = true } }
                    PRReviewPill(title: copied ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(card.body, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    }
                }))
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
        }
    }

    @ViewBuilder private var postSwitch: some View {
        if card.isPosted {
            Label("Posted", systemImage: "checkmark.circle.fill").font(Typo.label(.semibold)).foregroundStyle(Palette.done).labelStyle(.titleAndIcon)
        } else {
            Toggle(isOn: Binding(get: { card.include }, set: { session.setInclude(card.id, $0) })) {
                Text("Post").font(Typo.label()).foregroundStyle(Palette.ink2)
            }
            .toggleStyle(.switch).controlSize(.small).tint(Palette.done)
            .help("On: this comment is posted with the others when you click Post.")
            .ax("Post this comment", value: card.include ? "on" : "off")
        }
    }
}

/// What the check dropped, and why.
struct PipelineDropDetail: View {
    var drop: DroppedFinding
    var prURL: URL?
    var index: Int
    var count: Int
    var move: (Int) -> Void

    var body: some View {
        PipelineCard {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            Text("Dropped").font(Typo.label(.semibold)).foregroundStyle(Palette.ink2)
                                .padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(Palette.chip))
                            Text(PipelineNames.id(fromReviewer: drop.reviewer) + " · removed by the check").font(Typo.body(mono: true)).foregroundStyle(Palette.ink2)
                        }
                        Text(drop.title).font(Typo.figure(.semibold)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        if let path = drop.path { PipelineLineLink(path: path, line: drop.line, prURL: prURL) }
                        if !drop.reason.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                PipelineCaption(text: "WHY IT WAS DROPPED")
                                Text(drop.reason).font(Typo.body()).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                PipelineStepper(index: index, count: count, move: move, extra: nil).padding(.horizontal, 16).padding(.vertical, 12)
            }
        }
    }
}

// MARK: Finished: reading the run

enum PipelineRunReader {
    /// The run's own transcript, found by its session id in the projects folder.
    static func transcript(sessionID: String?) -> URL? {
        guard let sessionID, !sessionID.isEmpty, !sessionID.contains("/") else { return nil }
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment["CLAUDE_NOTCH_PROJECTS"]
        let root = env.map { URL(fileURLWithPath: $0) } ?? fm.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        guard let dirs = try? fm.contentsOfDirectory(atPath: root.path) else { return nil }
        return dirs.lazy.map { root.appendingPathComponent($0).appendingPathComponent(sessionID + ".jsonl") }.first { fm.fileExists(atPath: $0.path) }
    }

    /// A finished full review's progress and pipeline, read once (off the main thread).
    static func read(folder: URL, sessionID: String?, since: Double?, finishedAt: Double?, gate: MergeGate) -> (ReviewProgress, ReviewPipeline)? {
        let now = Date().timeIntervalSince1970
        let live = transcript(sessionID: sessionID).map { ReviewLiveTracker().update(transcript: $0, now: now) }
        let progress = ReviewProgress.read(folder: folder, kind: .full, live: live, now: now)
        guard !progress.reviewers.isEmpty else { return nil }
        let pipeline = ReviewPipeline.make(progress: progress, since: since, finishedAt: finishedAt ?? now, gate: gate)
        return (progress, pipeline)
    }

    /// The lens finding a comment came from: same file, line within three.
    static func finding(for card: SuggestedComment, in progress: ReviewProgress) -> ReportedFinding? {
        guard let path = card.path else { return nil }
        let near = progress.reported.filter { $0.path == path && (card.line == nil || $0.line == nil || abs(($0.line ?? 0) - (card.line ?? 0)) <= 3) }
        return near.min { abs(($0.line ?? 0) - (card.line ?? 0)) < abs(($1.line ?? 0) - (card.line ?? 0)) }
    }
}
