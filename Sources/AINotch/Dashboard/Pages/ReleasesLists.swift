import DashCore
import SwiftUI

// Under the quay: what each place is called, and the three columns: what is in the next version, its steps, and at the
// right the one that is opened, with today's deploys under it.

/// A column that scrolls. The one that the keys or the picture opened comes into view.
private struct ReleasesScroll<Rows: View>: View {
    let isBig: Bool
    var chosen: String?
    @ViewBuilder let rows: Rows
    var body: some View {
        ScrollViewReader { reader in
            PageScroll { LazyVStack(alignment: .leading, spacing: 0) { rows }.padding(.bottom, 26) }
                .onChange(of: chosen) { if let chosen { withAnimation(.dashSnappy) { reader.scrollTo(chosen) } } }
        }
    }
}

/// "Steps  6", "New  4": a small heading in a column.
struct ReleasesHead: View {
    let title: String
    var count: String?, note: String?
    var info: String?
    let isBig: Bool
    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(StudioFont.system(isBig ? 13 : 12, 650)).foregroundStyle(IssuesInk.title)
            if let count { Text(count).font(StudioFont.system(isBig ? 13 : 12, 450).monospacedDigit()).foregroundStyle(IssuesInk.second) }
            if let info { InfoMark(text: info) }
            Spacer(minLength: 0)
            if let note { Text(note).font(StudioFont.system(isBig ? 12 : 11, 400)).foregroundStyle(IssuesInk.second) }
        }
        .lineLimit(1).fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10).frame(height: Self.height(isBig))
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
    static func height(_ isBig: Bool) -> CGFloat { isBig ? 26 : 22 }
}

// MARK: What is in it

struct ReleasesChangeList: View {
    let snapshot: ReleasesSnapshot, changes: [ReleasesChange]
    let query: String, isBig: Bool
    let touch: ReleasesTouch, over: ReleasesPick?, opened: ReleasesPick?, isFollowed: Bool, isFocused: Bool

    var body: some View {
        let hasOther = changes.contains { $0.kind == .other }
        // The three kinds always have their place; "Other" only when a title does not say, and then empty ones give way.
        let kinds = ReleasesChange.Kind.allCases.filter { k in k == .other ? hasOther : !hasOther || changes.contains { $0.kind == k } }
        ReleasesScroll(isBig: isBig, chosen: isFollowed ? id(opened) : nil) {
            if changes.isEmpty { empty } else {
                if let note = snapshot.changesNote { say("Not all changes could be read", note).padding(.bottom, 6) }
                ForEach(kinds, id: \.self) { kind in
                    let own = changes.filter { $0.kind == kind }
                    ReleasesHead(title: kind.title, count: own.isEmpty ? "None" : "\(own.count)", isBig: isBig).padding(.top, kind == kinds.first ? 0 : 6)
                    ForEach(own) { c in ReleasesChangeRow(change: c, isBig: isBig, isLit: opened == .change(c.id), isOver: over == .change(c.id), hasFocus: isFocused && opened == .change(c.id), touch: touch).equatable().id(c.id) }
                }
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel(snapshot.changesTitle)
    }
    private func id(_ p: ReleasesPick?) -> String? { if case .change(let id) = p { id } else { nil } }

    @ViewBuilder private var empty: some View {
        if !query.isEmpty, !snapshot.changes.isEmpty { say("No change matches \u{201C}\(query)\u{201D}", nil) }
        else if snapshot.isReadingChanges { HStack(spacing: 8) { DashSpinner(size: 12); Text("Reading the changes").font(StudioFont.system(isBig ? 13.5 : 12.5, 500)).foregroundStyle(IssuesInk.title) }.padding(.horizontal, 10).padding(.vertical, 5) }
        else if let note = snapshot.changesNote { say("Not all changes could be read", note) }
        else { say("Production has everything on the main branch", nil) }
    }
    private func say(_ title: String, _ line: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(StudioFont.system(isBig ? 13.5 : 12.5, 500)).foregroundStyle(IssuesInk.title)
            if let line { Text(line).font(StudioFont.system(isBig ? 12.5 : 11.5, 400)).foregroundStyle(IssuesInk.second) }
        }
        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 10).padding(.vertical, 4).accessibilityElement(children: .combine)
    }
}

private struct ReleasesChangeRow: View, Equatable {
    let change: ReleasesChange
    let isBig: Bool, isLit: Bool, isOver: Bool, hasFocus: Bool
    let touch: ReleasesTouch
    nonisolated static func == (a: Self, b: Self) -> Bool { a.change == b.change && a.isBig == b.isBig && a.isLit == b.isLit && a.isOver == b.isOver && a.hasFocus == b.hasFocus && a.touch === b.touch }

    var body: some View {
        let line = ReleasesWords.line(change), pick = ReleasesPick.change(change.id)
        Button { touch.toggle(pick) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: isBig ? 1 : 0) {
                    DKWords(change.title).font(StudioFont.system(isBig ? 13.5 : 12.5, isLit ? 600 : 500)).foregroundStyle(isLit ? IssuesInk.head : IssuesInk.title).frame(height: isBig ? 19 : 17)
                    DKWords(line, else: ReleasesWords.shorter(line), bad: change.hasFailed ? "pipeline failed" : nil).font(StudioFont.system(isBig ? 12 : 11, 400).monospacedDigit()).foregroundStyle(IssuesInk.second).frame(height: isBig ? 17 : 15)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if change.hasFailed { DKMark(.failed, size: 16) }
            }
            .padding(.horizontal, 10).frame(height: isBig ? 48 : 38)
        }
        .buttonStyle(PageRowStyle(isLit: isLit, isOver: isOver, watches: false, hasRing: hasFocus))
        .onHover { if $0 { touch.point(pick, inPicture: false) } else { touch.leave(pick) } }
        .help("\(change.full)\n\(line)")
        .accessibilityElement(children: .ignore).accessibilityLabel("\(change.full). \(line)")
        .accessibilityAddTraits(isLit ? [.isButton, .isSelected] : .isButton).accessibilityHint("Opens it at the right").accessibilityAction { touch.toggle(pick) }
    }
}

// MARK: Its steps

struct ReleasesStepList: View {
    let snapshot: ReleasesSnapshot
    let isBig: Bool
    let touch: ReleasesTouch, over: ReleasesPick?, opened: ReleasesPick?, isFollowed: Bool, isFocused: Bool

    var body: some View {
        let steps = snapshot.steps
        VStack(alignment: .leading, spacing: 0) {
            ReleasesHead(title: "Steps", count: steps.isEmpty ? nil : "\(steps.count)", note: steps.isEmpty ? nil : snapshot.openSteps == 0 ? "None left" : "\(snapshot.openSteps) to do", isBig: isBig)
            ReleasesScroll(isBig: isBig, chosen: isFollowed ? id(opened) : nil) {
                if steps.isEmpty { Text(snapshot.title == "Reading the release" ? "They show here after the first read." : "None is known.").font(StudioFont.system(isBig ? 13 : 12, 400)).foregroundStyle(IssuesInk.second).padding(.horizontal, 10).padding(.vertical, 4) }
                ForEach(steps) { s in ReleasesStepRow(step: s, isBig: isBig, isLit: opened == .step(s.id), isOver: isOver(s), hasFocus: isFocused && opened == .step(s.id), touch: touch).equatable().id(s.id) }
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Steps of this release")
    }
    private func id(_ p: ReleasesPick?) -> String? { if case .step(let id) = p { id } else { nil } }
    /// Pointed at itself, or at the part of the picture it is about.
    private func isOver(_ s: ReleasesStep) -> Bool { over.map { $0 == .step(s.id) || snapshot.parts(of: s.id).contains($0) } ?? false }
}

private struct ReleasesStepRow: View, Equatable {
    let step: ReleasesStep
    let isBig: Bool, isLit: Bool, isOver: Bool, hasFocus: Bool
    let touch: ReleasesTouch
    nonisolated static func == (a: Self, b: Self) -> Bool { a.step == b.step && a.isBig == b.isBig && a.isLit == b.isLit && a.isOver == b.isOver && a.hasFocus == b.hasFocus && a.touch === b.touch }

    var body: some View {
        let pick = ReleasesPick.step(step.id), hasButton = step.button != nil && step.url != nil
        HStack(spacing: 0) {
            Button { touch.toggle(pick) } label: {
                HStack(spacing: isBig ? 11 : 9) {
                    ReleasesMark(tone: step.tone, size: 16)
                    VStack(alignment: .leading, spacing: isBig ? 1 : 0) {
                        DKWords(step.title).font(StudioFont.system(isBig ? 13.5 : 12.5, isLit ? 600 : 500)).foregroundStyle(isLit ? IssuesInk.head : IssuesInk.title).frame(height: isBig ? 19 : 17)
                        DKWords(step.detail + step.more, else: step.more.isEmpty ? [] : [step.detail], bad: step.bad).font(StudioFont.system(isBig ? 12 : 11, 400).monospacedDigit()).foregroundStyle(step.tone == .waiting ? DK.amber : IssuesInk.second).frame(height: isBig ? 17 : 15)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // The opened one has its button at the right.
                    if !hasButton || isLit { Text(step.short).font(StudioFont.system(isBig ? 12 : 11, step.tone == .failed ? 500 : 400)).foregroundStyle(step.tone == .failed ? DK.red : IssuesInk.second).fixedSize() }
                }
                .padding(.leading, 10).padding(.trailing, hasButton && !isLit ? 6 : 10).frame(height: isBig ? 48 : 38).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore).accessibilityLabel("\(step.title). \(step.detail)\(step.more). \(step.state)").accessibilityHint(step.note)
            .accessibilityAddTraits(isLit ? [.isButton, .isSelected] : .isButton).accessibilityAction { touch.toggle(pick) }
            if !isLit, let button = step.button, let url = step.url {
                Button(button) { SafeLink.open(url, for: step.link) }.buttonStyle(.page(28)).padding(.trailing, 6).accessibilityLabel("\(button): \(step.title)")
            }
        }
        .pageRow(PageRowField(isLit: isLit, isOver: isOver, hasRing: hasFocus))
        .onHover { if $0 { touch.point(pick, inPicture: false) } else { touch.leave(pick) } }
        .help([step.detail + step.more, step.note].filter { !$0.isEmpty }.joined(separator: "\n"))
    }
}

// MARK: The one that is opened

struct ReleasesSide: View {
    let opened: ReleasesOpened
    let isBig: Bool, wide: Double
    /// The steps that are left say where they stand; what a click opened can be closed.
    let isPicked: Bool
    let close: () -> Void

    var body: some View {
        let o = opened, size: CGFloat = isBig ? 17 : 14.5, lines = DKFit.name(o.title, width: wide - 2, size: size, weight: .semibold, lines: isBig ? 3 : 2)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(o.over).font(StudioFont.system(isBig ? 12.5 : 11.5, 500)).foregroundStyle(o.isOverBad ? DK.red : IssuesInk.second).lineLimit(1)
                Spacer(minLength: 0)
                if isPicked { Button("Close", action: close).buttonStyle(.words(isBig ? 12 : 11.5, ink: IssuesInk.second)).padding(.trailing, -7).help("Back to the first step") }
            }
            .frame(height: isBig ? 20 : 18)
            VStack(alignment: .leading, spacing: 0) { ForEach(Array(lines.enumerated()), id: \.offset) { _, s in Text(s).lineLimit(1).fixedSize() } }
                .font(StudioFont.system(size, 600)).foregroundStyle(IssuesInk.head).padding(.top, isBig ? 2 : 0)
                .help(o.title).accessibilityElement(children: .ignore).accessibilityLabel(o.title).accessibilityAddTraits(.isHeader)
            DKWords(o.line, bad: o.bad).font(StudioFont.system(isBig ? 13.5 : 12.5, 400).monospacedDigit()).foregroundStyle(o.tone == .waiting ? DK.amber : IssuesInk.agent).padding(.top, isBig ? 5 : 3)
            if let f = o.fraction { ReleasesBar(fraction: f, height: 4).padding(.top, isBig ? 9 : 6) }
            if !o.note.isEmpty { Text(o.note).font(StudioFont.system(isBig ? 13 : 12, 400)).foregroundStyle(IssuesInk.second).lineLimit(isBig ? 4 : 2).fixedSize(horizontal: false, vertical: true).padding(.top, isBig ? 5 : 3).help(o.note) }
            if let b = o.button, let url = o.url { Button(b) { SafeLink.open(url, for: o.link) }.buttonStyle(.page(main: o.isMain, isBig ? 34 : 32)).accessibilityLabel("\(b): \(o.title)").padding(.top, isBig ? 13 : 8) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .id(o).transition(.opacity).animation(.easeInOut(duration: 0.15), value: o)
    }
}

// MARK: Today

struct ReleasesTodayList: View {
    let snapshot: ReleasesSnapshot, rows: [ReleasesToday]
    let query: String, isBig: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReleasesHead(title: "Today", count: rows.isEmpty ? nil : query.isEmpty ? "\(rows.count)" : "\(rows.count) of \(snapshot.today.count)",
                         info: "Deploy pipelines, app updates and store uploads of today, as far back as the app has read them.", isBig: isBig)
            ReleasesScroll(isBig: isBig) {
                if rows.isEmpty { Text(none).font(StudioFont.system(isBig ? 13 : 12, 400)).foregroundStyle(IssuesInk.second).padding(.horizontal, 10).padding(.vertical, 4) }
                ForEach(rows) { ReleasesTodayRow(row: $0, isBig: isBig) }
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Today")
    }
    private var none: String {
        if !query.isEmpty, !snapshot.today.isEmpty { return "Nothing today matches \u{201C}\(query)\u{201D}" }
        if snapshot.runsSource == .reading || snapshot.appSource == .reading { return "Reading today's deploys" }
        if !snapshot.runsSource.hasData { return "Today's deploys are not read" }
        return "No deploys today"
    }
}

private struct ReleasesTodayRow: View {
    let row: ReleasesToday, isBig: Bool

    var body: some View {
        let line = HStack(spacing: isBig ? 11 : 9) {
            ReleasesMark(tone: row.tone, size: 16)
            Text(row.place).font(StudioFont.system(isBig ? 13 : 12, 500)).foregroundStyle(IssuesInk.title).fixedSize().frame(width: isBig ? 72 : 64, alignment: .leading)
            DKWords(row.what, else: row.what.contains(" commit ") ? [row.what.components(separatedBy: " commit ")[0]] : []).font(StudioFont.system(isBig ? 12.5 : 11.5, 400)).foregroundStyle(IssuesInk.line).frame(maxWidth: .infinity, alignment: .leading)
            Text(row.time).font(StudioFont.system(isBig ? 12 : 11, 400).monospacedDigit()).foregroundStyle(row.tone == .failed ? DK.red : IssuesInk.second).fixedSize()
        }
        .padding(.horizontal, 10).frame(height: isBig ? 34 : 29)
        Group {
            if let url = row.url { Button { SafeLink.open(url, for: row.link) } label: { line }.buttonStyle(PageRowStyle()).help("\(row.what)\nOpen this pipeline in the browser") } else { line }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(row.place), \(row.what), \(row.time)")
        .accessibilityAddTraits(row.url == nil ? [] : .isButton).accessibilityAction { if let url = row.url { SafeLink.open(url, for: row.link) } }
    }
}
