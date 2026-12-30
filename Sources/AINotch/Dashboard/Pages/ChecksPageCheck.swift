import AppKit
import DashCore
import SwiftUI

// `AINotch --checks-page-check`: the All checks page on made-up readings: all fine, one failing, a look, not read, a
// sudden outage, few requests; that Production, Releases and Today say the same; and every state laid out at both sizes.
@MainActor
enum ChecksPageCheck {
    static func run() -> Int32 {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        typealias F = ChecksFixture
        func check(_ s: ChecksState, _ id: LaunchCheck.ID) -> LaunchCheck { s.rows.first { $0.check.id == id }!.check }
        func text(_ s: ChecksState) -> String { s.verdict.title + " " + s.verdict.detail + " " + s.rows.map { "\($0.check.name) \($0.check.value) \($0.check.limit)" }.joined(separator: " ") + s.changes.map(\.text).joined(separator: " ") }

        // All fine.
        let fine = F.state("fine")
        expect(fine.rows.count == 10 && fine.rows.allSatisfy { $0.check.hue == .ok } && fine.verdict.title == "All 10 checks are fine." && fine.verdict.detail == "Nothing to do.", "fine: \(fine.verdict.title) \(fine.verdict.detail)")
        expect(fine.first == nil && fine.changes.map(\.text) == ["New iPhone build: 1.2.0 (48)", "Sign-in is fine again"], "fine: nothing to open, and what changed: \(fine.changes.map(\.text))")
        expect(fine.delays.map(\.id) == ["Datadog", "PostHog", "Expo Observe"] && fine.delays.map(\.time) == ["1 min", "2 min", "5 min"], "how late an alert can be, for the checks on this page only")

        // One failing.
        let bad = F.state("failing"), since = DKSource.clock(bad.since)
        expect(bad.rows[0].check.id == .signIn && bad.rows[0].check.hue == .bad && bad.verdict.title == "Sign-in has a problem.", "failing: it stands first: \(bad.verdict.title)")
        expect(bad.verdict.detail == "The flag new-sign-in was turned on after \(since). The other 9 checks are fine.", "failing: the flag is a fact, not the cause: \(bad.verdict.detail)")
        expect(bad.first == bad.rows[0] && bad.first.map { $0.goes.words($0.check) } == "Open in PostHog", "failing: one button, to the same place as the row")
        expect(bad.rows[0].check.value.hasPrefix("24% get in") && bad.rows[0].check.limit.contains("a problem below 30%"), "failing: \(bad.rows[0].check.value), \(bad.rows[0].check.limit)")

        // A look: both limits, and the value between them.
        let look = F.state("look")
        expect(look.verdict.hue == .warn && look.verdict.title == "Release and slowest 5% need a look." && look.first?.check.id == .release, "look: \(look.verdict.title)")
        expect(check(look, .slowest).value == "640 ms or more" && check(look, .slowest).limit == "Needs a look above 300 ms, a problem above 1 s, last hour. Datadog", "look: \(check(look, .slowest).limit)")
        expect(check(look, .errors).limit == "Needs a look above 0.5%, a problem above 2%, last hour. Datadog", "the limits are launch.json's own: \(check(look, .errors).limit)")

        // Not read is never fine, and a missing key leads to Setup.
        let not = F.state("notread"), grey = not.rows.filter { $0.check.hue == .grey }
        expect(grey.count == 4 && grey.allSatisfy { $0.check.gap != nil && $0.check.value.hasPrefix("Not read") } && not.rows.prefix(4).map(\.check.hue) == [.grey, .grey, .grey, .grey], "not read: grey, above the fine ones")
        expect(not.verdict.hue == .grey && not.verdict.title == "No problem found, but 4 of 10 checks are not read." && not.first == nil, "not read: \(not.verdict.title)")
        expect(not.rows.first { $0.check.id == .signIn }?.goes == .setup && not.rows.first { $0.check.id == .appStart }?.goes != .setup, "not read: a missing key opens Setup, a source that did not answer its own page")
        let reading = F.state("reading")
        expect(reading.rows.allSatisfy { $0.check.hue == .grey } && reading.verdict.title == "Reading the checks." && reading.changes.isEmpty, "reading: \(reading.verdict.title)")
        let none = F.state("nolimits")
        expect(none.rows.isEmpty && none.verdict.hue == .grey && none.verdict.detail.contains("launch.json"), "without launch.json: \(none.verdict.detail)")

        // A sudden outage: above 2% over 15 minutes, below it over the hour.
        let sudden = F.state("sudden"), errors = check(sudden, .errors)
        expect(errors.hue == .bad && errors.value == "3.1% of requests failed" && errors.minutes == 15 && errors.limit.contains("last 15 minutes"), "sudden: \(errors.value), \(errors.limit)")
        let quiet = F.state("quiet")
        expect(check(quiet, .errors).hue == .grey && check(quiet, .errors).value == "Too few requests to judge", "a few requests raise nothing: \(check(quiet, .errors).value)")
        expect(check(quiet, .monitors).value.contains("2 have no data") && check(quiet, .monitors).value.hasPrefix("50 of 52"), "monitors without data are said and not called fine: \(check(quiet, .monitors).value)")

        // Every page reads the same result.
        for name in F.names where name != "nolimits" {
            let server = F.reading(name).checks.filter(\.id.isServer)
            var i = ProductionFixture.input("healthy"); i.server = server
            let page = ProductionState.make(i), hue = LaunchCheck.server(server)
            let expected: ProductionState.Health = hue == .bad ? .bad : hue == .warn ? .look : hue == .grey ? .unknown : .fine
            expect(page.health == expected, "\(name): Production says \(page.title) where the checks say \(hue)")
            for (id, f) in [(LaunchCheck.ID.errors, page.errors), (.slowest, page.reply)] {
                let c = server.first { $0.id == id }!
                expect(f.value == c.figure && f.minutes == (c.minutes ?? 60) && f.help.contains(c.limit), "\(name): the same figure, period and limits on both pages: \(f)")
            }
            let line = TodayProduction(source: .fresh, server: hue).line
            expect((line.text == "Production healthy") == (page.health == .fine) && (line.tone == .failed) == (page.health == .bad), "\(name): Today says \(line.text)")
        }

        // Words and search.
        for name in F.names { let t = text(F.state(name)); for w in ["p90", "p95", "TTI", "5xx", "Cold", "funnel", "Launch", "Act now", "\u{2014}"] { expect(!t.contains(w), "\(name): plain words, without \(w)") } }
        let found = F.state("failing", query: " sign ")
        expect(found.rows.map(\.check.id) == [.signIn] && found.total == 10 && found.verdict == bad.verdict && F.state("fine", query: "zzz").rows.isEmpty, "search narrows the rows, not the verdict")
        expect(DashPane.health.title == "All checks" && DashPane.health.tab == .releases, "its name and its tab")

        // Laid out.
        for size in [CGSize(width: 1232, height: 848), CGSize(width: 1032, height: 748), CGSize(width: 904, height: 568)] {
            for name in F.names {
                let edge = DK.pageSide(size.width < DK.smallWidth) / 2
                expect(!ProductionCheck.strayed(ChecksBoard(state: F.state(name)), size: size, at: [edge, size.width - edge]), "\(name) at \(Int(size.width)): nothing is drawn past the panels")
            }
        }
        print("all checks page: \(checks - failures)/\(checks) passed")
        return failures == 0 ? 0 : 1
    }
}
