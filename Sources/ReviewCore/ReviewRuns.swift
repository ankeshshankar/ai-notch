import Foundation

// Runs are kept, cards follow the checked report. A review folder holds the latest run at its top level and each
// run (of the same head) in `runs/<n>/`; the cards are rebuilt from a new run's `comments.json` without losing what
// the reviewer did; a card whose finding the final check did not keep is marked "not checked". No AppKit, no network.

public enum ReviewRuns {
    /// What a run leaves in the folder: the contract's files and the headless run's output.
    public static let resultFiles = ["out.json", "report.md", "review.md", "comments.json", "gate.json", "drops.json", "ledger.json",
                                     "others.json", "followup.json", "followup-input.json", "followup.diff"]

    public static func runsURL(_ folder: URL) -> URL { folder.appendingPathComponent("runs", isDirectory: true) }

    /// The numbers of the saved runs, ascending.
    public static func numbers(_ folder: URL) -> [Int] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: runsURL(folder).path)) ?? []
        return names.compactMap(Int.init).sorted()
    }

    public static func hasResults(_ folder: URL) -> Bool {
        resultFiles.contains { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }

    /// Copies the folder's result files into `runs/<n>/` (n: the next number). Nil when there is nothing to keep.
    @discardableResult
    public static func snapshot(_ folder: URL) -> Int? {
        let fm = FileManager.default
        let present = resultFiles.filter { fm.fileExists(atPath: folder.appendingPathComponent($0).path) }
        guard !present.isEmpty else { return nil }
        let number = (numbers(folder).last ?? 0) + 1
        let target = runsURL(folder).appendingPathComponent(String(number), isDirectory: true)
        do { try fm.createDirectory(at: target, withIntermediateDirectories: true) } catch { return nil }
        for name in present { try? fm.copyItem(at: folder.appendingPathComponent(name), to: target.appendingPathComponent(name)) }
        return number
    }

    /// Whether the top level still equals the newest saved run (same `out.json`), so it is not saved twice.
    static func isSaved(_ folder: URL) -> Bool {
        guard let last = numbers(folder).last else { return false }
        let top = folder.appendingPathComponent("out.json"), kept = runsURL(folder).appendingPathComponent(String(last)).appendingPathComponent("out.json")
        guard let a = try? Data(contentsOf: top), let b = try? Data(contentsOf: kept) else { return false }
        return a == b
    }

    /// Before a new run in a folder that already holds one: the earlier result is saved (if it was not) and the top
    /// level is cleared, so a file of the old run is never read as the new run's. `chat.json`, `replies.json` stay.
    public static func begin(_ folder: URL) {
        // A Cursor run's stream and events belong to that run only: a later run must not read them as its own.
        // So do the pipeline facts of the run before.
        for name in [CursorRunner.streamFile, CursorRunner.eventsFile, "cursor-stream.err", ReviewCIFacts.fileName] { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
        guard hasResults(folder) else { return }
        if !isSaved(folder) { snapshot(folder) }
        for name in resultFiles { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
    }

    /// The reviewer reports of a run, `lens-<area>-<k>[b].md`: direct children of the review's own folder, regular files only
    /// (no folder, no link), named exactly as a reviewer names its report. `runs/<n>/` and everything else is left alone.
    public static func lensReports(in folder: URL) -> [URL] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted().filter { LensReportName.parse($0) != nil }.map { folder.appendingPathComponent($0) }.filter {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]))
                .map { $0.isRegularFile == true && $0.isSymbolicLink != true } ?? false
        }
    }

    /// Before a restart: the stopped run's result files are saved as `runs/<n>/`, then its reviewer reports are removed, so
    /// the new run counts its own reviewers only. Returns the number of reports removed.
    @discardableResult
    public static func clearForRestart(_ folder: URL) -> Int {
        if hasResults(folder), !isSaved(folder) { snapshot(folder) }
        let reports = lensReports(in: folder)
        for url in reports { try? FileManager.default.removeItem(at: url) }
        return reports.count
    }

    /// A saved run that reached a result: its report has a VERDICT line and its `out.json` (if any) is not an error.
    public static func isGood(_ run: URL) -> Bool {
        guard let report = try? String(contentsOf: run.appendingPathComponent("report.md"), encoding: .utf8), ReviewParse.parse(report) != nil else { return false }
        if let data = try? Data(contentsOf: run.appendingPathComponent("out.json")), !data.isEmpty {
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if object?["is_error"] as? Bool == true { return false }
        }
        return true
    }

    /// A run of a commit that already had a result ended without one (failed, cancelled): that run is kept as the
    /// next `runs/<n>/`, and the newest good run's files go back to the top level, so the report and the gate on
    /// screen are the good ones. Returns the run put back (nil: none was good, nothing changed at the top).
    @discardableResult
    public static func restoreLastGood(_ folder: URL) -> Int? {
        if hasResults(folder), !isSaved(folder) { snapshot(folder) }
        guard let good = numbers(folder).reversed().first(where: { isGood(runsURL(folder).appendingPathComponent(String($0))) }) else { return nil }
        let fm = FileManager.default
        let source = runsURL(folder).appendingPathComponent(String(good))
        for name in resultFiles {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
            if fm.fileExists(atPath: source.appendingPathComponent(name).path) {
                try? fm.copyItem(at: source.appendingPathComponent(name), to: folder.appendingPathComponent(name))
            }
        }
        return good
    }

    /// After a run finished: it is kept as the next `runs/<n>/` (the top level already holds it).
    @discardableResult
    public static func finish(_ folder: URL) -> Int? { snapshot(folder) }
}

/// "Not checked": a card names a finding (`F3`) that the checked report has no line for.
public enum CardCheck {
    /// The finding ids (`F1`, `F12`) written in `review.md`.
    public static func findingIDs(in report: String) -> Set<String> {
        var found = Set<String>()
        guard let regex = try? NSRegularExpression(pattern: #"\bF\d{1,3}\b"#) else { return found }
        let range = NSRange(report.startIndex..., in: report)
        for match in regex.matches(in: report, range: range) {
            if let r = Range(match.range, in: report) { found.insert(String(report[r])) }
        }
        return found
    }

    /// Marks the cards whose finding is missing from the report (switched off); a card with no finding id (an older
    /// review) or no report to check against is left as it is.
    public static func mark(_ cards: [SuggestedComment], report: String?) -> [SuggestedComment] {
        guard let report, !report.isEmpty else { return cards }
        let ids = findingIDs(in: report)
        return cards.map { card in
            var card = card
            if let finding = card.finding, !ids.contains(finding) {
                card.unchecked = true
                card.include = false
            } else { card.unchecked = nil }
            return card
        }
    }
}

public enum CardRebuild {
    /// The new run's cards, each keeping what the reviewer did to its match among the old cards (finding id first,
    /// then path and line). Posted cards stay as posted; a posted or hand-edited or chat-made card that the new run
    /// no longer has is kept at the end with a badge, so what is on Bitbucket never disappears from the window.
    public static func merge(old: [SuggestedComment], new: [SuggestedComment]) -> [SuggestedComment] {
        var remaining = old
        var result: [SuggestedComment] = []
        let hadCards = !old.isEmpty
        for fresh in new {
            var index = fresh.finding.flatMap { f in remaining.firstIndex { $0.finding == f } }
            if index == nil, let path = fresh.path, let line = fresh.line {
                index = remaining.firstIndex { $0.path == path && $0.line == line }
            }
            guard let i = index else {
                var card = fresh
                if hadCards { card.badge = "new" }
                result.append(card)
                continue
            }
            let prior = remaining.remove(at: i)
            var card = fresh
            card.id = prior.id
            if prior.isPosted {
                // What went to Bitbucket stays exactly as sent.
                var kept = prior
                kept.finding = fresh.finding ?? prior.finding
                kept.unchecked = fresh.unchecked
                result.append(kept)
                continue
            }
            if prior.bodyEdited == true { card.body = prior.body; card.bodyEdited = true; card.suggestion = prior.suggestion }
            if prior.includeTouched == true { card.include = prior.include; card.includeTouched = true }
            if card.unchecked == true { card.include = false }
            card.asSuggestion = prior.asSuggestion
            card.addTask = prior.addTask
            card.status = prior.status
            card.statusReason = prior.statusReason
            card.done = prior.done
            result.append(card)
        }
        // Ids stay unique.
        var seen = Set(result.map(\.id))
        for var card in remaining where card.isPosted || card.bodyEdited == true || card.id.hasPrefix("n-") {
            if !seen.insert(card.id).inserted { card.id += "-old" }
            card.badge = card.isPosted ? "not in latest run" : "kept"
            result.append(card)
        }
        return result
    }
}

/// A run the time limit stopped. `claude -p --output-format json` prints its one JSON result when it exits, so a run
/// that is stopped leaves `out.json` empty even when the skill already wrote its files; this keeps that state in the
/// folder in words the reader can trust: which output files were there, that the limit stopped it, and the wall time.
public struct StoppedRun: Equatable, Sendable {
    /// The files the final check writes, in the order they are written.
    public static let outputFiles = ["review.md", "gate.json", "comments.json", "drops.json", "ledger.json"]

    public var files: [String]
    public var elapsed: Double
    public var limit: Double

    public init(files: [String], elapsed: Double, limit: Double) {
        self.files = files
        self.elapsed = elapsed
        self.limit = limit
    }

    /// The output files that exist (non-empty) in the folder now.
    public static func present(in folder: URL) -> [String] {
        outputFiles.filter { name in
            let size = (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)[.size] as? Int) ?? 0
            return size > 0
        }
    }

    public var minutes: Int { Int((limit / 60).rounded()) }

    /// "stopped after 90 minutes (review.md, gate.json were written)".
    public var text: String {
        "stopped after \(minutes) minutes" + (files.isEmpty ? "" : " (\(files.joined(separator: ", ")) \(files.count == 1 ? "was" : "were") written first)")
    }

    /// What goes in `out.json` in place of nothing.
    public var json: Data {
        let object: [String: Any] = ["type": "result", "subtype": "stopped_by_limit", "is_error": true,
                                     "filesPresent": files, "elapsed_seconds": Int(elapsed.rounded()), "limit_seconds": Int(limit.rounded()),
                                     "note": "AI Notch stopped this run at its time limit; claude prints its result only when it exits, so this stands in for it."]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    /// Writes `json` into `out` when the run left it empty; a result claude did print is never replaced.
    public func record(in out: URL) {
        let size = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0
        if size == 0 { try? json.write(to: out, options: .atomic) }
    }
}
