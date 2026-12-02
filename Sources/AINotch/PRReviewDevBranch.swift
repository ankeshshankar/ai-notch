import Foundation
import ReviewCore

// Dev only: fixtures for the branch review screens (`--branch none|running|findings`), the clone and the
// picker answered from here, never from a real clone.
extension PRReviewDev {
    static let branchRepo = "acme/claude-notch"
    static let branchName = "feat/dictation"
    static let branchHead = "4c2d9aa1b2c3d4e5f6a7"

    private static let branchFiles = [
        "Sources/AINotch/Dictation/HoldGesture.swift", "Sources/AINotch/Dictation/Transcriber.swift", "Sources/AINotch/Dictation/DictationStore.swift",
        "Sources/AINotch/Dictation/EmptyState.swift", "Sources/AINotch/Dictation/PermissionFlow.swift", "Sources/AINotch/Dictation/SettingsToggle.swift",
        "Sources/AINotch/Dictation/Locale.swift", "Sources/AINotch/Dictation/Timer.swift", "Sources/AINotch/Hotkeys.swift", "Sources/AINotch/Setup/DictationPane.swift",
        "Sources/NotchCore/DictationState.swift", "Sources/NotchCore/Settings.swift", "Tests/AINotchTests/DictationTests.swift", "Tests/AINotchTests/HoldGestureTests.swift",
        "Sources/AINotch/Dictation/Waveform.swift", "Sources/AINotch/Dictation/Sounds.swift", "Sources/AINotch/Dictation/Punctuation.swift", "Sources/AINotch/Dictation/Vocabulary.swift",
        "Sources/AINotch/Dictation/Paste.swift", "Sources/AINotch/Dictation/Focus.swift", "Sources/AINotch/Dictation/Menu.swift", "Sources/AINotch/Dictation/Model.swift",
        "Sources/AINotch/Dictation/Errors.swift", "Docs/dictation.md",
    ]

    /// The branch's own changes and clone, for the preview.
    @MainActor static func branchInstall(_ mode: String) {
        let files = branchFiles.prefix(14).enumerated().map { index, path in
            PRChangedFile(path: path, change: index % 4 == 0 ? "added" : "modified", added: 120 - index * 6, removed: index % 4 == 0 ? 0 : 8 + index)
        }
        PRBranchGit.fixture = PRChanges(files: files, commits: [
            PRCommitLine(hash: "4c2d9aa", title: "dictation: cancel the hold timer on focus loss", when: "2 h ago"),
            PRCommitLine(hash: "b71e0c5", title: "dictation: empty state copy", when: "5 h ago"),
            PRCommitLine(hash: "9e1b4c7", title: "dictation: add Fn hold gesture and transcriber", when: "1 d ago"),
            PRCommitLine(hash: "02f6d3a", title: "dictation: permission prompt flow", when: "1 d ago"),
            PRCommitLine(hash: "d15a8be", title: "dictation: settings toggle", when: "2 d ago"),
        ])
        PRBranchGit.fixtureClone = branchHead
        PRBranchPickerModel.fixture = (repos: [branchRepo], branches: [.init(name: "main", head: "a0a0a0a0a0a0"), .init(name: branchName, head: branchHead), .init(name: "feat/widgets", head: "c3c3c3c3c3c3")], main: "main")
    }

    /// The branch's review in the ledger and its folder (none: no record, the screen is the draft).
    @MainActor static func branchLedger(_ mode: String, ledger: inout ReviewLedger) {
        guard mode != "none", let ref = PullRequestRef(fullName: branchRepo, id: ReviewBranch.pseudoID(repoKey: branchRepo, branch: branchName)) else { return }
        let now = Date().timeIntervalSince1970
        let folder = PRReviewStore.folder(ref, head: branchHead)
        try? FileManager.default.removeItem(at: folder)
        var record = ReviewRecord(key: ref.key, head: branchHead, phase: mode == "running" ? .reviewing : .done, auto: false, queuedAt: now - 900)
        record.own = true
        record.branch = branchName
        record.target = "main"
        if mode == "running" {
            record.startedAt = now - 252
            ReviewProgressFixture.writeFull(.halfDone, to: folder)
            // The file map names the branch's own files (the shared fixture's are generic).
            let rows = branchFiles.enumerated().map { index, path -> String in
                let chunk = index / 8 + 1
                let reviewers = ReviewProgressFixture.areas.filter { $0.1.contains(chunk) }.map { "\"\($0.0)\"" }.joined(separator: ",")
                return #"{"path":"\#(path)","added":10,"removed":2,"tags":[],"chunk":\#(chunk),"reviewers":[\#(reviewers)],"read":false,"findings":[]}"#
            }
            let json = #"{"head":"aaaa","base":"bbbb","files":[\#(rows.joined(separator: ","))],"generatedSkipped":[]}"#
            try? json.write(to: folder.appendingPathComponent("ledger.json"), atomically: true, encoding: .utf8)
        } else {
            record.verdict = .requestChanges
            record.findings = ReviewFindings(blocking: 1, shouldFix: 2, nits: 2)
            record.finishedAt = now - 600
            record.reportFile = "report.md"
            record.sessionID = "00000000-0000-4000-8000-000000000009"
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            func write(_ name: String, _ text: String) { try? Data(text.utf8).write(to: folder.appendingPathComponent(name)) }
            let report = "**For you.** The dictation flow works end to end. The hold-to-talk timer is not cancelled when the app loses focus, and the Hindi empty state is missing. Nothing is posted anywhere; this is a to-do list for the branch.\n"
            write("report.md", report)
            write("review.md", report)
            write("chat.json", """
            {"version":1,"sessionID":"","seeded":true,"cards":[
             {"id":"c1","severity":"blocking","path":"Sources/AINotch/Dictation/HoldGesture.swift","line":84,"title":"Hold timer survives focus loss","body":"The timer keeps running when the app loses focus, so dictation starts after the key is released. Cancel it on resign-active.","include":true,"suggestion":"timer?.invalidate()","finding":"F1"},
             {"id":"c2","severity":"should-fix","path":"Sources/AINotch/Dictation/EmptyState.swift","line":31,"title":"Hindi empty state is missing","body":"The empty state has English copy only. Add the Hindi string.","include":true,"finding":"F2"},
             {"id":"c3","severity":"should-fix","path":"Sources/AINotch/Dictation/PermissionFlow.swift","line":57,"title":"Denied microphone shows no way back","body":"After a denial the sheet has no button to open System Settings.","include":false,"done":true,"finding":"F3"},
             {"id":"c4","severity":"nit","path":"Sources/AINotch/Dictation/SettingsToggle.swift","line":3,"title":"Unused import","body":"AppKit is imported but not used.","include":false,"done":true,"finding":"F4"}],"messages":[],"followUps":[{"id":"f1","fromHead":"9e1b4c7aa0","toHead":"4c2d9aa1b2","commits":3,"at":0,"verdict":"REQUEST CHANGES","summary":"","fixed":2,"stillOpen":1,"unclear":0,"newCards":1}]}
            """)
        }
        ledger.set(record)
    }
}
