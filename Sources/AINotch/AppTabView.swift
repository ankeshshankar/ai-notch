import AppKit
import BoardCore
import NotchCore
import SwiftUI

enum AppTabColors {
    static let old = Color(red: 0x8E / 255, green: 0x9B / 255, blue: 0xB0 / 255)
    static let new = Color(red: 0x9B / 255, green: 0x8C / 255, blue: 0xFF / 255)
}

/// The App tab's sample data (the mockup's numbers), for previews only.
enum AppTabFixture {
    static func data() -> AppTabData {
        var d = AppTabData()
        var a = AppActive()
        a.dailyOld = 2138; a.dailyNew = 2; a.weeklyOld = 4106; a.weeklyNew = 2; a.monthlyOld = 6918; a.monthlyNew = 2
        a.monthly = 6920; a.previousMonthly = 6711
        d.active = a
        let base = [1209, 1414, 1474, 1428, 1358, 1492, 1473, 1500, 1520, 1480, 1540, 1510, 1560, 1530]
        d.daily = base.enumerated().map { DailyActive(day: String(format: "2026-11-%02d", $0.offset + 10), old: $0.element + 600, new: $0.offset > 11 ? $0.offset - 10 : 0) }
        d.lifecycle = Lifecycle(new: 182, returning: 3790, resurrected: 136, goneQuiet: 211)
        d.versions = [
            VersionUsage(platform: "iOS", version: "1.0.52", isNew: false, users: 1211, crashUsers: 4, crashes: 4),
            VersionUsage(platform: "iOS", version: "1.0.51", isNew: false, users: 1036, crashUsers: 5, crashes: 5),
            VersionUsage(platform: "Android", version: "1.0.46", isNew: false, users: 1022, crashUsers: 7, crashes: 7),
            VersionUsage(platform: "Android", version: "1.0.45", isNew: false, users: 824, crashUsers: 11, crashes: 11),
            VersionUsage(platform: "Android", version: "1.0.44", isNew: false, users: 6),
            VersionUsage(platform: "Android", version: "1.0.24", isNew: false, users: 5),
            VersionUsage(platform: "iOS", version: "2.0.0", isNew: true, users: 2),
        ]
        func curve(_ top: Double) -> [Double] { (0..<14).map { top * (1 - exp(-Double($0) / 3.2)) } }
        d.pickup = [PickupLine(platform: "iOS", version: "1.0.52", points: curve(0.62)), PickupLine(platform: "Android", version: "1.0.46", points: curve(0.45))]
        d.speed = [
            SpeedRow(metric: "Cold launch", p50: 0.29, p90: 0.31, count: 5, verdict: .good),
            SpeedRow(metric: "Warm launch", p50: 1.10, p90: 5.44, count: 22, verdict: .slowTail),
            SpeedRow(metric: "Time to interactive", p50: 4.41, p90: 6.98, count: 27, verdict: .slow),
            SpeedRow(metric: "Bundle load", p50: 0.92, p90: 1.44, count: 27, verdict: .good),
        ]
        d.routes = [RouteSpeed(route: "/orders", p90: 1.9), RouteSpeed(route: "/search", p90: 1.4)]
        d.flows = [FlowCount(label: "Invites opened", users: 543, count: 2184), FlowCount(label: "Bookings made", users: 163, count: 612),
                   FlowCount(label: "Support tickets", users: 419, count: 240)]
        d.newAppCrashPercent = 0
        d.liveUpdate = "a1b2c3 \u{00B7} 2 users \u{00B7} 9 launches"
        d.posthog = .ok; d.observe = .ok
        d.updatedAt = Date().timeIntervalSince1970 - 20
        return d
    }
}

/// The App tab: how the apps are doing, the old app and the new app side by side.
struct AppTabView: View {
    @ObservedObject var store: AppTabStore
    let now: Double

    private var d: AppTabData { store.data }

    var body: some View {
        let _ = BoardBench.bodies += 1
        VStack(alignment: .leading, spacing: 12) {
            tiles
            Proportional(weights: [1.35, 1, 1]) { activeCard; buildsCard; pickupCard }.frame(maxHeight: .infinity)
            Proportional(weights: [1.35, 1, 1]) { healthCard; speedCard; flowsCard }.frame(maxHeight: .infinity)
        }
    }

    // MARK: Tiles

    private var tiles: some View {
        let a = d.active
        let phNote = d.posthog == .needsKey ? "Sign in" : d.posthog.note
        return Proportional(weights: [1, 1, 1, 1, 1, 1], spacing: 12) {
            tile("Daily active", a.map { num($0.daily) }, phNote) { a in
                split(a.map { num($0.dailyOld) }, a.map { num($0.dailyNew) })
            }
            tile("Weekly active", a.map { num($0.weekly) }, phNote) { _ in split(a.map { num($0.weeklyOld) }, a.map { num($0.weeklyNew) }) }
            tile("Monthly active", a.map { num($0.monthly) }, phNote) { _ in
                if let t = a?.monthlyTrend {
                    Text("\(t >= 0 ? "\u{25B2}" : "\u{25BC}") \(String(format: "%.1f", abs(t)))% vs last month").font(.system(size: 10)).foregroundStyle(t >= 0 ? Palette.doneHue : Palette.failedHue)
                } else { Text(" ").font(.system(size: 10)) }
            }
            tile("Come back (DAU/MAU)", a?.comeBack.map { String(format: "%.0f%%", $0) }, phNote) { _ in
                Text("good for a utility app > 20%").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            crashTile
            latestTile
        }
        .frame(height: 96)
    }

    private func tile<Extra: View>(_ title: String, _ value: String?, _ note: String?, @ViewBuilder _ extra: (AppActive?) -> Extra) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased()).font(.system(size: 10, weight: .bold)).tracking(0.8).foregroundStyle(.secondary).lineLimit(1)
            if let value {
                Text(value).font(.system(size: 26, weight: .bold)).foregroundStyle(.white)
                extra(d.active)
            } else {
                Text(note ?? "No data").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            if value != nil { Spacer(minLength: 0) }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.055)))
    }

    private func split(_ old: String?, _ new: String?) -> some View {
        HStack(spacing: 8) {
            Text("old \(old ?? "-")").foregroundStyle(.secondary)
            Text("new \(new ?? "-")").foregroundStyle(AppTabColors.new)
        }.font(.system(size: 10))
    }

    /// Crash-free users: the old app from PostHog's fatal crash reports, the new app from EAS insights.
    private var crashTile: some View {
        let old = d.versions.filter { !$0.isNew }
        let users = old.map(\.users).reduce(0, +), crashed = old.map(\.crashUsers).reduce(0, +)
        let oldFree: Double? = users > 0 ? (1 - Double(crashed) / Double(users)) * 100 : nil
        let newFree = d.newAppCrashPercent.map { max(0, 100 - $0) }
        return VStack(alignment: .leading, spacing: 4) {
            Text("CRASH-FREE USERS").font(.system(size: 10, weight: .bold)).tracking(0.8).foregroundStyle(.secondary).lineLimit(1)
            if let oldFree {
                Text(String(format: "%.1f%%", oldFree)).font(.system(size: 26, weight: .bold)).foregroundStyle(oldFree >= 99 ? Palette.doneHue : Palette.waitingHue)
                HStack(spacing: 8) {
                    Text("old \(String(format: "%.1f", oldFree))").foregroundStyle(.secondary)
                    Text(newFree.map { "new \(String(format: "%.0f", $0))" } ?? "new -").foregroundStyle(AppTabColors.new)
                }.font(.system(size: 10))
            } else {
                Text(d.posthog == .needsKey ? "Sign in" : "No data").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.055)))
    }

    private var latestTile: some View {
        let ios = AppStats.onLatest(d.versions, platform: "iOS"), android = AppStats.onLatest(d.versions, platform: "Android")
        let values = [ios, android].compactMap { $0 }
        let overall = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        return VStack(alignment: .leading, spacing: 4) {
            Text("ON LATEST VERSION").font(.system(size: 10, weight: .bold)).tracking(0.8).foregroundStyle(.secondary).lineLimit(1)
            if let overall {
                Text(String(format: "%.0f%%", overall)).font(.system(size: 26, weight: .bold)).foregroundStyle(.white)
                Text("iOS \(ios.map { String(format: "%.0f%%", $0) } ?? "-") \u{00B7} Android \(android.map { String(format: "%.0f%%", $0) } ?? "-")")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            } else {
                Text(d.posthog == .needsKey ? "Sign in" : "No data").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.055)))
    }

    // MARK: Cards

    private func card<Content: View>(_ title: String, badge: String, hue: Color, note: String, info: String? = nil, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(badge).font(.system(size: 9, weight: .heavy)).foregroundStyle(hue)
                    .frame(minWidth: 20).padding(.horizontal, 3).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hue.opacity(0.18)))
                Text(title).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                if let info { InfoMark(text: info) }
                Spacer()
                Text(note).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
            content()
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.045)))
    }

    private func message(_ source: BoardSource, ready: Bool, key: String = "PostHog") -> String? {
        if ready { return nil }
        switch source {
        case .needsKey: return key == "PostHog" ? "Sign in with PostHog in Setup to see this." : "Add a \(key) key in Setup to see this."
        case .failed(let why): return "\(key): \(why)"
        case .loading, .idle: return "Reading\u{2026}"
        case .ok: return "No data in this range."
        }
    }

    private func hint(_ text: String) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(.secondary) }

    // Active users

    private var activeCard: some View {
        card("Active users", badge: "PH", hue: Palette.posthogHue, note: "daily \u{00B7} old app and new app",
             info: "People with any app activity per day. Old app and new app are told apart by the PostHog SDK that sent the events (posthog-flutter, posthog-react-native). The legend is the average per day: new, returning, resurrected (came back after a gap), and gone quiet.") {
            if let m = message(d.posthog, ready: d.daily.count > 1) { hint(m) } else {
                ActiveChart(points: d.daily).frame(maxWidth: .infinity, minHeight: 150, maxHeight: .infinity)
                if let l = d.lifecycle {
                    HStack(spacing: 14) {
                        legend(Palette.doneHue, "new \(Int(l.new.rounded()))")
                        legend(Palette.runningHue, "returning \(grouped(Int(l.returning.rounded())))")
                        legend(Palette.waitingHue, "resurrected \(Int(l.resurrected.rounded()))")
                        legend(Palette.failedHue, "gone quiet \(Int(l.goneQuiet.rounded()))")
                        Text("avg per day").font(.system(size: 10)).foregroundStyle(.secondary)
                    }.font(.system(size: 11))
                }
            }
        }
    }

    private func legend(_ hue: Color, _ text: String) -> some View {
        HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(hue).frame(width: 9, height: 9); Text(text).foregroundStyle(.white.opacity(0.85)) }
    }

    // Users by build

    private var buildsCard: some View {
        let sections = AppStats.buildSections(d.versions)
        return card("Users by build", badge: "V", hue: AppTabColors.new, note: "\(store.days)-day users",
                    info: "People per app version over the range. The newest version many people use is tagged latest; the long tail of old versions is one row.") {
            if let m = message(d.posthog, ready: !sections.isEmpty) { hint(m) } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(sections.indices, id: \.self) { i in
                        let s = sections[i]
                        Text(s.title.uppercased()).font(.system(size: 9, weight: .bold)).tracking(0.8).foregroundStyle(.secondary).padding(.top, i == 0 ? 0 : 4)
                        ForEach(s.rows.indices, id: \.self) { j in buildRow(s.rows[j], new: s.title.contains("new")) }
                    }
                }
            }
        }
    }

    private func buildRow(_ r: AppBuildRow, new: Bool) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Text(r.label).font(.system(size: 12, weight: .medium)).lineLimit(1)
                switch r.tag {
                case .latest: pill("latest", Palette.doneHue)
                case .old: pill("old", Palette.waitingHue)
                case .none: EmptyView()
                }
            }.frame(width: 150, alignment: .leading)
            bar(r.share, new ? AppTabColors.new : AppTabColors.old.opacity(r.tag == .latest ? 1 : 0.55))
            Text(new ? "\(r.users)" : "\(grouped(r.users)) \u{00B7} \(Int((r.share * 100).rounded()))%").font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: 84, alignment: .trailing)
        }
    }

    // Pickup

    private var pickupCard: some View {
        card("New build pickup", badge: "\u{2191}", hue: AppTabColors.new, note: "% of users on it, days since release",
             info: "Of a platform's users, the share on its newest version, counted from the first day that version was seen.") {
            if let m = message(d.posthog, ready: !d.pickup.isEmpty) { hint(m) } else {
                PickupChart(lines: d.pickup).frame(maxWidth: .infinity, minHeight: 150, maxHeight: .infinity)
                HStack(spacing: 14) {
                    ForEach(d.pickup.indices, id: \.self) { i in
                        let line = d.pickup[i]
                        legend(i == 0 ? AppTabColors.old : Palette.runningHue, "\(line.platform) \(line.version) \u{00B7} \(Int(((line.points.last ?? 0) * 100).rounded()))% by day \(line.points.count - 1)")
                    }
                }.font(.system(size: 11))
            }
            if let live = d.liveUpdate { Text("Live update (new app): \(live)").font(.system(size: 10)).foregroundStyle(.secondary) }
        }
    }

    // Health

    private var healthCard: some View {
        let rows = d.versions.filter { $0.users >= 1 }.sorted {
            if $0.isNew != $1.isNew { return !$0.isNew }
            if $0.platform != $1.platform { return $0.platform > $1.platform }
            return AppStats.newer($0.version, than: $1.version)
        }
        let old = rows.filter { !$0.isNew }.prefix(4), new = rows.filter(\.isNew)
        return card("Health by version", badge: "\u{2665}", hue: AppTabColors.new, note: "PostHog crash reports \u{00B7} EAS",
                    info: "Crash-free is the share of users with no fatal crash report (app_crash, severity critical) in the range. Non-fatal errors are not counted. The new app's crash rate comes from EAS update insights. API errors per version are not shown: backend logs carry no app version.") {
            if let m = message(d.posthog, ready: !rows.isEmpty) { hint(m) } else {
                VStack(spacing: 0) {
                    healthHeader
                    ForEach(Array(old.enumerated()), id: \.offset) { _, v in healthRow("\(v.version) \(v.platform)", free: v.crashFree, crashes: v.crashes, users: v.users, source: true) }
                    ForEach(Array(new.enumerated()), id: \.offset) { _, v in
                        healthRow("\(v.version) new", free: d.newAppCrashPercent.map { 100 - $0 }, crashes: nil, users: v.users, source: d.newAppCrashPercent != nil)
                    }
                }
            }
        }
    }

    private var healthHeader: some View {
        HStack {
            Text("VERSION").frame(maxWidth: .infinity, alignment: .leading)
            Text("CRASH-FREE").frame(width: 90, alignment: .trailing)
            Text("CRASHES").frame(width: 70, alignment: .trailing)
            Text("").frame(width: 70)
        }.font(.system(size: 9, weight: .bold)).tracking(0.8).foregroundStyle(.secondary).padding(.vertical, 4)
    }

    private func healthRow(_ label: String, free: Double?, crashes: Int?, users: Int, source: Bool) -> some View {
        let verdict = free.map { AppStats.health(crashFree: $0, users: users) } ?? .fewUsers
        return HStack {
            Text(label).font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
            Text(free.map { String(format: "%.1f%%", $0) } ?? "no source").font(.system(size: 12)).foregroundStyle(free == nil ? Color.secondary : Color.white).frame(width: 90, alignment: .trailing)
            Text(crashes.map { "\($0)" } ?? "-").font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 70, alignment: .trailing)
            Group {
                switch verdict {
                case .ok: pill("OK", Palette.doneHue)
                case .watch: pill("Watch", Palette.waitingHue)
                case .bad: pill("Bad", Palette.failedHue)
                case .fewUsers: pill("\(users) users", Color(white: 0.7))
                }
            }.frame(width: 70, alignment: .trailing)
        }.padding(.vertical, 5).overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
    }

    // Speed

    private var speedCard: some View {
        card("Speed \u{00B7} new app", badge: "\u{23F1}", hue: AppTabColors.new, note: "EAS observe \u{00B7} p50 / p90",
             info: "Launch and render times of the new app from EAS observe, platforms combined by event count. Good is within the limit at p90; slow tail means only the slowest tenth is over; slow means the median is over.") {
            if let m = message(d.observe, ready: !d.speed.isEmpty, key: "EAS") { hint(m) } else {
                VStack(spacing: 0) {
                    HStack {
                        Text("METRIC").frame(maxWidth: .infinity, alignment: .leading)
                        Text("P50").frame(width: 56, alignment: .trailing)
                        Text("P90").frame(width: 56, alignment: .trailing)
                        Text("").frame(width: 70)
                    }.font(.system(size: 9, weight: .bold)).tracking(0.8).foregroundStyle(.secondary).padding(.vertical, 4)
                    ForEach(d.speed.indices, id: \.self) { i in
                        let r = d.speed[i]
                        HStack {
                            Text(r.metric).font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
                            Text(String(format: "%.2f s", r.p50)).font(.system(size: 12)).frame(width: 56, alignment: .trailing)
                            Text(String(format: "%.2f s", r.p90)).font(.system(size: 12)).frame(width: 56, alignment: .trailing)
                            pill(r.verdict.rawValue, r.verdict == .good ? Palette.doneHue : r.verdict == .slowTail ? Palette.waitingHue : Palette.failedHue).frame(width: 70, alignment: .trailing)
                        }.padding(.vertical, 5).overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
                    }
                }
                if !d.routes.isEmpty {
                    Text("SLOWEST SCREENS").font(.system(size: 9, weight: .bold)).tracking(0.8).foregroundStyle(.secondary).padding(.top, 4)
                    let worst = max(d.routes.map(\.p90).max() ?? 1, 0.001)
                    ForEach(d.routes.indices, id: \.self) { i in
                        HStack(spacing: 8) {
                            Text(d.routes[i].route).font(.system(size: 12, weight: .medium)).lineLimit(1).frame(width: 150, alignment: .leading)
                            bar(d.routes[i].p90 / worst, i == 0 ? Palette.waitingHue : Palette.runningHue)
                            Text(String(format: "%.1f s", d.routes[i].p90)).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 50, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    // Key flows

    private var flowsCard: some View {
        card("Key flows", badge: "PH", hue: Palette.posthogHue, note: "\(store.days) days \u{00B7} both apps",
             info: "Actions counted from the PostHog events listed under app.flows in builds.json.") {
            if let m = message(d.posthog, ready: !d.flows.isEmpty) { hint(m) } else {
                let top = max(Double(d.flows.map(\.count).max() ?? 1), 1)
                Text("DAILY USE").font(.system(size: 9, weight: .bold)).tracking(0.8).foregroundStyle(.secondary)
                ForEach(d.flows.indices, id: \.self) { i in
                    HStack(spacing: 8) {
                        Text(d.flows[i].label).font(.system(size: 12, weight: .medium)).lineLimit(1).frame(width: 150, alignment: .leading)
                        bar(Double(d.flows[i].count) / top, Palette.doneHue)
                        Text("\(grouped(d.flows[i].count)) \u{00B7} \(grouped(d.flows[i].users)) people").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 120, alignment: .trailing)
                    }
                }
            }
        }
    }

    // MARK: Bits

    private func pill(_ text: String, _ hue: Color) -> some View {
        Text(text).font(.system(size: 9, weight: .semibold)).foregroundStyle(hue).lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(hue.opacity(0.16)))
    }

    private func bar(_ fraction: Double, _ hue: Color) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.08))
                RoundedRectangle(cornerRadius: 4).fill(hue).frame(width: max(3, g.size.width * min(1, max(0, fraction))))
            }
        }.frame(height: 10)
    }

    private func num(_ n: Int) -> String { grouped(n) }
    private func grouped(_ n: Int) -> String { NumberFormatter.localizedString(from: NSNumber(value: n), number: .decimal) }
}

/// Daily active users: the old app as an area, the new app as a line on the same scale. Static drawing.
struct ActiveChart: View {
    let points: [DailyActive]

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let peak = Double(max(points.map { $0.old + $0.new }.max() ?? 1, 1)) * 1.08
            let step = points.count > 1 ? w / CGFloat(points.count - 1) : w
            let y: (Int) -> CGFloat = { v in h - CGFloat(Double(v) / peak) * h }
            ZStack {
                ForEach(1..<4, id: \.self) { i in
                    Path { p in p.move(to: CGPoint(x: 0, y: h * CGFloat(i) / 4)); p.addLine(to: CGPoint(x: w, y: h * CGFloat(i) / 4)) }
                        .stroke(Color.white.opacity(0.06), lineWidth: 1)
                }
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h))
                    for (i, pt) in points.enumerated() { p.addLine(to: CGPoint(x: CGFloat(i) * step, y: y(pt.old))) }
                    p.addLine(to: CGPoint(x: CGFloat(points.count - 1) * step, y: h)); p.closeSubpath()
                }.fill(LinearGradient(colors: [AppTabColors.old.opacity(0.35), AppTabColors.old.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                Path { p in
                    for (i, pt) in points.enumerated() {
                        let point = CGPoint(x: CGFloat(i) * step, y: y(pt.old))
                        i == 0 ? p.move(to: point) : p.addLine(to: point)
                    }
                }.stroke(AppTabColors.old, style: StrokeStyle(lineWidth: 2.2, lineJoin: .round))
                Path { p in
                    for (i, pt) in points.enumerated() {
                        let point = CGPoint(x: CGFloat(i) * step, y: y(pt.new))
                        i == 0 ? p.move(to: point) : p.addLine(to: point)
                    }
                }.stroke(AppTabColors.new, style: StrokeStyle(lineWidth: 2.2, lineJoin: .round))
            }
        }
    }
}

/// Share of users on the newest version by day since it appeared, one line per platform.
struct PickupChart: View {
    let lines: [PickupLine]

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let peak = max(lines.flatMap(\.points).max() ?? 0.1, 0.1) * 1.1
            let span = max((lines.map { $0.points.count }.max() ?? 2) - 1, 1)
            ZStack {
                ForEach(1..<4, id: \.self) { i in
                    Path { p in p.move(to: CGPoint(x: 0, y: h * CGFloat(i) / 4)); p.addLine(to: CGPoint(x: w, y: h * CGFloat(i) / 4)) }
                        .stroke(Color.white.opacity(0.06), lineWidth: 1)
                }
                ForEach(lines.indices, id: \.self) { n in
                    Path { p in
                        for (i, v) in lines[n].points.enumerated() {
                            let point = CGPoint(x: w * CGFloat(i) / CGFloat(span), y: h - CGFloat(v / peak) * h)
                            i == 0 ? p.move(to: point) : p.addLine(to: point)
                        }
                    }.stroke(n == 0 ? AppTabColors.old : Palette.runningHue, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round, dash: n == 0 ? [] : [5, 4]))
                }
            }
        }
    }
}
