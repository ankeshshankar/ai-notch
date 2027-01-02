import DashCore
import NotchCore
import SwiftUI

// The limits at the top of the Usage page, and the only place for them: a row of bands for every account (`LimitBars.swift`
// has their rules), and under them one quiet line with the accounts that have no numbers.

/// An account's row: its name, its longest limit, and its other limits beside it. When the page opens the bands stand there dark,
/// and their light runs in from the left, row after row.
struct UsageLimitRow: View {
    let line: LimitLine?
    let index: Int
    let grid: LimitGrid
    /// How wide the column of names is.
    let names: CGFloat
    let room: PageRoom
    /// The page is open: the light is in, or on its way.
    let isLit: Bool

    /// Without movement the rows are simply there after a short fade.
    private func run(_ bar: Int) -> Animation { Motion.reduce ? .pageTurn : .timingCurve(0.2, 0.75, 0.25, 1, duration: 0.8).delay(0.05 + Double(index) * 0.07 + Double(min(bar, 1)) * 0.10) }
    private var words: Animation { Motion.reduce ? .pageTurn : .easeOut(duration: 0.3).delay(0.22 + Double(index) * 0.07) }
    /// An old reading is dimmer.
    static func known(_ account: AccountRow) -> Double { account.isOld || account.trouble != nil ? 0.45 : 1 }

    var body: some View {
        let big = room.isBig, whole = CGFloat(grid.columns.last.map { $0.x + $0.width } ?? 0), height = CGFloat(grid.height), size = UsageBandWords.size(big), lit = isLit || Motion.reduce ? 1.0 : 0
        ZStack(alignment: .topLeading) {
            Color.clear
            if let line {
                ProductionName(line.account.fullName).font(.page(UsagePlace.nameSize(room), 600)).foregroundStyle(PageInk.strong).frame(width: max(names - room.pick(18, 12), 0), height: height, alignment: .leading).accessibilityHidden(true)
            }
            if let line, let main = line.main {
                let bars = [main] + line.others.prefix(LimitGrid.mostOthers), columns = grid.columns(beside: bars.count - 1)
                ForEach(Array(zip(bars, columns).enumerated()), id: \.element.0.id) { k, one in
                    let (bar, c) = one, words = line.spoken(bar)
                    UsageBand(isMain: k == 0, level: bar.limit.level, width: c.width, height: height, left: bar.limit.part, keep: k == 0 ? line.keep ?? 0 : bar.limit.part, run: lit, known: Self.known(line.account))
                        .animation(run(k), value: isLit).placed(names + c.x - UsageBand.air, -UsageBand.air)
                    UsageBandWords(line: line, bar: bar, width: c.width, height: height, isBig: big).equatable()
                        .opacity(lit).animation(self.words, value: isLit)
                        .accessibilityElement(children: .ignore).accessibilityLabel(words.label).accessibilityValue(words.value)
                        .placed(names + c.x, 0)
                }
            } else {
                // Being read for the first time, or nobody has a number: fog, and no claim. It is as long as the others' longest.
                // That no limit is known stands over it, in the page's first line; the fog does not say it again.
                UsageBand(isMain: true, level: .calm, width: line == nil ? whole : CGFloat(grid.columns[0].width), height: height, left: 0, keep: 0, known: 0).placed(names - UsageBand.air, -UsageBand.air).accessibilityHidden(true)
                if let line {
                    Text("Reading\u{2026}").font(.page(size)).foregroundStyle(PageInk.band).fixedSize().frame(height: height).placed(names + UsageBandWords.pad, 0)
                        .accessibilityLabel("\(line.account.fullName), being read")
                }
            }
        }
        .frame(width: names + whole, height: height, alignment: .topLeading)
        .opacity(Motion.reduce && !isLit ? 0 : 1)
        .animation(.pageTurn, value: line)
        .geometryGroup()
    }
}

/// What a band says: what is left, and when it starts again. Each of the two stands whole on one ground, on the light or beside it,
/// and never over the light's end. Before a word is cut, shorter ones are taken.
struct UsageBandWords: View, Equatable {
    let line: LimitLine, bar: LimitBar
    let width: CGFloat, height: CGFloat
    let isBig: Bool
    @Environment(\.colorScheme) private var scheme
    nonisolated static func == (a: Self, b: Self) -> Bool { a.line == b.line && a.bar == b.bar && a.width == b.width && a.height == b.height && a.isBig == b.isBig }

    /// The words that fit, where each of the two begins, and how wide they are.
    struct Fit: Equatable { var bold = "", rest = "", end = ""; var x: CGFloat = 0, mine: CGFloat = 0, endX: CGFloat = 0, theirs: CGFloat = 0 }
    static func size(_ isBig: Bool) -> CGFloat { isBig ? 12.5 : 11.5 }
    static let pad: CGFloat = 10, between: CGFloat = 14
    /// From a word to the end of the light it stands on, or stands beside.
    static let edge: CGFloat = 8

    /// What it could say, the longest first: from "88% left of the week" with "resets Wed 9:30 PM" down to the number alone.
    private static func all(_ line: LimitLine, _ bar: LimitBar) -> [Fit] {
        let l = bar.limit, a = line.account, clock = AccountRow.clock(l.reset), day = AccountRow.day(l.reset)
        var all: [Fit] = []
        guard bar.id != line.main?.id else {
            // How old it is, or what is wrong with the account, goes before when it resets and before what it is of.
            let age = [a.trouble?.lowercased(), a.asOf].compactMap { $0 }.joined(separator: ", "), short = a.asOf ?? a.trouble?.lowercased() ?? ""
            let rests = age.isEmpty ? [" " + l.of, ""] : [" " + l.of + " \u{00B7} " + age, " " + l.of + " \u{00B7} " + short, " \u{00B7} " + short]
            for rest in rests { for end in [l.reset, clock, day, AccountRow.clock(day)] where !end.isEmpty { all.append(Fit(bold: l.left, rest: rest, end: end)) } }
            return all + rests.map { Fit(bold: l.left, rest: $0) } + [Fit(bold: l.left), Fit(bold: l.left.replacing(" left", with: ""))]
        }
        // That it starts again together with the bar beside it is said there.
        let label = l.brief.replacing("of the ", with: "").replacing("of ", with: "").replacing("for ", with: ""), isTogether = line.main.map { main in l.resetsAt.flatMap { a in main.limit.resetsAt.map { abs(a - $0) < 60 } } ?? (l.reset == main.limit.reset) } ?? false
        if !isTogether, !l.reset.isEmpty { all = [(l.of, l.reset), (l.of, clock), (l.brief, clock), (l.brief, day), (l.brief, AccountRow.clock(day))].map { Fit(bold: l.left, rest: " " + $0.0, end: $0.1) } }
        let number = l.left.replacing(" left", with: "")
        // "58% left, 5 h" goes before "58% 5 hours", which does not say left.
        let hours = label.hasSuffix(" hours") ? [Fit(bold: l.left, rest: ", " + label.replacing(" hours", with: " h"))] : []
        return all + [Fit(bold: l.left, rest: " " + l.of), Fit(bold: l.left, rest: " " + l.brief)] + hours + [Fit(bold: number, rest: " " + label), Fit(bold: number)]
    }

    /// The first of them that has room. Plain ground goes before the stripes.
    static func fit(_ line: LimitLine, _ bar: LimitBar, width: CGFloat, isBig: Bool) -> Fit {
        let size = size(isBig), zones = zones(line, bar, width: width, isDay: false), plain = zones.filter { !$0.isStriped }
        let all = all(line, bar).map { f -> Fit in
            var f = f
            f.mine = DKFit.width(f.bold, size, .bold) + (f.rest.isEmpty ? 0 : DKFit.width(f.rest, size, .regular)) + 2
            f.theirs = f.end.isEmpty ? 0 : DKFit.width(f.end, size, .regular) + 2
            return f
        }
        // The number alone does not say which limit it is of: before that, the words may come nearer to the light's end.
        for (some, pad, edge) in [(all.dropLast(), Self.pad, Self.edge), (all.dropLast(), 7, 3), (all.suffix(1), 7, 3)] {
            for f in some { for ground in plain.count < zones.count ? [plain, zones] : [zones] { if let found = place(f, on: ground, width: width, pad: pad, edge: edge) { return found } } }
        }
        var last = all.last!
        last.x = max((width - last.mine) / 2, 0)
        return last
    }
    private static func place(_ f: Fit, on zones: [Zone], width: CGFloat, pad: CGFloat, edge: CGFloat) -> Fit? {
        func room(_ z: Zone) -> (from: CGFloat, to: CGFloat) { (z.from + (z.from < 1 ? pad : edge), z.to - (z.to > width - 1 ? pad : edge)) }
        guard let x = zones.map(room).first(where: { $0.to - $0.from >= f.mine })?.from else { return nil }
        var f = f
        f.x = x
        guard f.theirs > 0 else { return f }
        guard let end = zones.map(room).last(where: { $0.to - f.theirs >= max($0.from, x + f.mine + between) })?.to else { return nil }
        f.endX = end - f.theirs
        return f
    }

    /// A part of the band, and how light it is there: what stays lit, what the pace will use, and what is used.
    struct Zone: Equatable { var from: CGFloat, to: CGFloat, color: SIMD3<Double>, isStriped = false, isEmpty = false
        /// Which ink is read better on it. The middle is where both are as good.
        var isLight: Bool { color.x * 0.2126 + color.y * 0.7152 + color.z * 0.0722 > 0.18 }
    }
    static func zones(_ line: LimitLine, _ bar: LimitBar, width: CGFloat, isDay: Bool) -> [Zone] {
        let isMain = bar.id == line.main?.id, left = bar.limit.part, known = UsageLimitRow.known(line.account), end = width * left, stay = min(width * (isMain ? line.keep ?? left : left), end)
        let trough = UsageBand.trough(isDay: isDay), light = UsageBand.light(left, bar.limit.level, isMain: isMain, isDay: isDay)
        func seen(_ part: Double) -> SIMD3<Double> { PageLight.mix(trough, light, part * known) }
        return [Zone(from: 0, to: stay, color: seen(1)), Zone(from: stay, to: end, color: seen(UsageBandStripes.mean(isDay: isDay)), isStriped: true), Zone(from: end, to: width, color: trough, isEmpty: true)].filter { $0.to - $0.from > 0.5 }
    }

    var body: some View {
        let day = scheme == .light, f = Self.fit(line, bar, width: width, isBig: isBig), zones = Self.zones(line, bar, width: width, isDay: day)
        ZStack(alignment: .topLeading) {
            Color.clear
            piece(from: f.x, wide: f.mine, zones, day) { ink, rest in Text("\(Text(f.bold).font(.page(Self.size(isBig), 650)).foregroundStyle(ink))\(f.rest)").foregroundStyle(rest) }
            if f.theirs > 0 { piece(from: f.endX, wide: f.theirs, zones, day) { _, rest in Text(f.end).foregroundStyle(rest) } }
        }
        .frame(width: width, height: height)
    }
    /// Words in the ink of the ground they stand on. The stripes are fainter under them; by day the ink is dark enough for more.
    @ViewBuilder private func piece(from x: CGFloat, wide: CGFloat, _ zones: [Zone], _ day: Bool, _ text: (Color, Color) -> Text) -> some View {
        let zone = zones.last { $0.from <= x + wide / 2 } ?? zones[0], dark = Color(red: 0.06, green: 0.06, blue: 0.05)
        if zone.isStriped { calm(zone, from: x, to: x + wide, day).clipShape(RoundedRectangle(cornerRadius: 4)).opacity(day ? 0.3 : 0.7) }
        text(zone.isEmpty ? PageInk.strong : zone.isLight ? dark : .white, zone.isEmpty ? PageInk.band : zone.isLight ? dark.opacity(0.86) : .white.opacity(0.88))
            .font(.page(Self.size(isBig))).lineLimit(1).fixedSize().frame(height: height).placed(x, 0)
    }
    @ViewBuilder private func calm(_ zone: Zone, from: CGFloat, to: CGFloat, _ day: Bool) -> some View {
        let a = max(from - 12, zone.from), b = min(to + 12, zone.to)
        if b - a > 1 {
            let fade = 12 / (b - a)
            LinearGradient(colors: [DashLight.color(zone.color * (day ? 1 : 1.06)), DashLight.color(zone.color * (day ? 1 : 0.84))], startPoint: .top, endPoint: .bottom)
                .mask { LinearGradient(stops: [.init(color: a > zone.from ? .clear : .black, location: 0), .init(color: .black, location: min(fade, 0.5)), .init(color: .black, location: max(1 - fade, 0.5)), .init(color: b < zone.to ? .clear : .black, location: 1)], startPoint: .leading, endPoint: .trailing) }
                .frame(width: b - a, height: height).offset(x: a)
        }
    }
}

/// What the striped part of a band is, over the bands' right end. It is there only while one has such a part.
struct UsageStripesKey: View {
    let isBig: Bool
    @Environment(\.colorScheme) private var scheme
    static let words = "will be used by the reset at this pace"
    static func isNeeded(_ rows: [LimitLine]) -> Bool { rows.contains { ($0.main?.limit.part ?? 0) - ($0.keep ?? 1) > 0.004 } }
    var body: some View {
        let day = scheme == .light, light = UsageBand.light(1, .calm, isMain: true, isDay: day), trough = UsageBand.trough(isDay: day), part = UsageBandStripes.parts(isDay: day)
        HStack(spacing: 7) {
            ZStack {
                DashLight.color(PageLight.mix(trough, light, part.under))
                DashLight.color(PageLight.mix(trough, light, part.over)).mask(UsageBandStripes(width: 22, height: 10))
            }
            .frame(width: 22, height: 10).clipShape(RoundedRectangle(cornerRadius: 2.5))
            Text(Self.words).font(.page(isBig ? 12 : 11.5)).foregroundStyle(PageInk.label).fixedSize()
        }
        .frame(height: 16).accessibilityElement(children: .ignore).accessibilityLabel("Striped: " + Self.words)
    }
}

/// The accounts that have no numbers, and why, in one quiet line; Setup is where it is put right.
struct UsageLimitNote: View {
    let without: [AccountRow]
    /// Accounts with numbers that have no row of their own.
    let more: [LimitLine]
    let isBig: Bool

    var body: some View {
        let size: CGFloat = isBig ? 12.5 : 11.5, rest = more.isEmpty ? [] : ["\(more.count) more account\(more.count == 1 ? "" : "s")"], notes = without.isEmpty ? [""] : LimitLines.notes(without)
        let all = without.map(LimitLines.note) + more.compactMap { l in l.main.map { "\(l.account.fullName): \($0.limit.left) \($0.limit.of)" } }
        HStack(spacing: 6) {
            ViewThatFits(in: .horizontal) {
                ForEach(notes, id: \.self) { Text(([$0] + rest).filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")).lineLimit(1).fixedSize() }
            }
            .font(.page(size)).foregroundStyle(PageInk.label).help(all.joined(separator: "\n")).accessibilityLabel(all.joined(separator: ". "))
            PageLink("Setup", isBig: isBig, isInline: true) { SetupWindowController.shared.show(page: .accounts) }.fixedSize()
        }
        .frame(height: 20)
    }
}
