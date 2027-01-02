import AppKit
import Darwin
import Foundation
import NotchCore
import SwiftUI
import Vision

// `AINotch --approvals-selfcheck`: a prompt reaches the notch and a click answers it, on a socket of
// its own (never the installed app's). Covers the break of 2026-12-12: the socket file replaced
// under a running listener, so every hook was refused and no prompt ever showed. Checks that a
// second listener does not steal a live path, that a replaced file is noticed and listened on again,
// that a request from a hook appears as pending (the notch's "Needs you" card is built from
// exactly this list) and that Allow reaches the hook. No UI. Exits 1 on any failure.

enum ApprovalsSelfCheck {
    static func runIfAsked(_ arguments: [String]) {
        guard arguments.contains("--approvals-selfcheck") else { return }
        exit(MainActor.assumeIsolated { run() })
    }

    /// What one look at a picture gave: the words in it, or why they could not be read.
    enum Reading: Equatable {
        case words(String), failed(String)

        var line: String {
            switch self {
            case .words(let text): "text seen: \(text.isEmpty ? "none" : text.replacingOccurrences(of: "\n", with: " | "))"
            case .failed(let why): "the words could not be read: \(why)"
            }
        }

        func has(_ word: String) -> Bool { if case .words(let text) = self { text.contains(word) } else { false } }
    }

    /// The words on screen in `view`, read from its pixels (what you would see), lines joined by newlines.
    /// `.fast` needs no model: `.accurate` builds one on first use, which takes up to a minute on a busy Mac, and when
    /// that fails (e5rtError 13) every later read in the same process fails too.
    @MainActor static func visibleText(of view: NSView) -> Reading {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return .failed("no picture of the view") }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let image = rep.cgImage else { return .failed("the picture of the view is empty") }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        do { try VNImageRequestHandler(cgImage: image).perform([request]) } catch { return .failed("\(error)") }
        return .words((request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n"))
    }

    /// Reads until every word is there, or `seconds` have passed (and three reads, however long one took).
    @MainActor static func read(_ words: [String], within seconds: Double, pause: Double = 0.5, _ look: () -> Reading) -> Reading {
        let end = Date().addingTimeInterval(seconds)
        var reads = 0
        while true {
            let seen = look()
            reads += 1
            if words.allSatisfy(seen.has) || (reads >= 3 && Date() >= end) { return seen }
            RunLoop.current.run(until: Date().addingTimeInterval(pause))
        }
    }

    @MainActor static func run() -> Int32 {
        var failures = 0, checks = 0
        func expect(_ condition: Bool, _ what: String) {
            checks += 1
            if !condition { failures += 1; print("FAIL \(what)") } else { print("ok   \(what)") }
        }
        func spin(_ seconds: Double, until done: () -> Bool) {
            let end = Date().addingTimeInterval(seconds)
            while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        }
        // Reading the card: a cold start is read again, and a failure is named instead of looking like a missing button.
        var looks: [Reading] = [.failed("not ready"), .words(""), .words("Allow once\nDeny")]
        expect(read(["Allow once", "Deny"], within: 0, pause: 0) { looks.removeFirst() }.has("Deny") && looks.isEmpty, "a card that can't be read yet is read again")
        var reads = 0
        let gone = read(["Allow once", "Deny"], within: 0, pause: 0) { reads += 1; return .words("Allow once") }
        expect(reads == 3 && !gone.has("Deny") && gone.line == "text seen: Allow once", "a button that isn't there still fails, and says what was seen")
        let broken = read(["Deny"], within: 0, pause: 0) { .failed("no model") }
        expect(!broken.has("Deny") && broken.line == "the words could not be read: no model", "a failed recognition is named")
        let half = NSTextField(labelWithString: "Allow once")
        half.font = .systemFont(ofSize: 13, weight: .semibold); half.sizeToFit()
        let one = visibleText(of: half)
        expect(one.has("Allow once") && !one.has("Deny"), "a picture with one button has only that one (\(one.line))")

        let path = NSTemporaryDirectory() + "ai-notch-approvals-selfcheck-\(getpid()).sock"
        unlink(path)
        let center = ApprovalCenter(path: path)
        center.start()
        expect(ApprovalSocket.isAnswering(path), "the listener answers at its path")
        expect(ApprovalSocket.listen(at: path) == nil, "a second listener does not take a live path")
        expect(ApprovalSocket.isAnswering(path), "the first listener still answers after that")

        // The file replaced by a dead socket: refused until the app notices.
        unlink(path)
        let dead = ApprovalSocket.listen(at: path)
        if let dead { close(dead) }
        expect(!ApprovalSocket.isAnswering(path), "a replaced socket file refuses connections (the break)")
        center.heal()
        expect(ApprovalSocket.isAnswering(path), "the app listens again at its path")

        // A hook's request shows up as pending, and a click on Allow reaches the hook.
        var request = ApprovalRequest(id: "selfcheck-1", session: "t-selfcheck", agent: nil, agentType: nil, tool: "Bash", server: nil,
                                      detail: "ls", sessionRules: [], since: Date().timeIntervalSince1970)
        request.preview = nil
        guard let hook = ApprovalSocket.connect(to: path), ApprovalSocket.send(request, to: hook) else {
            print("FAIL the hook cannot reach the app")
            center.stop()
            return 1
        }
        spin(3) { !center.pending.isEmpty }
        expect(center.pending(for: "t-selfcheck").count == 1, "the request is pending for its session")
        // The card the opened notch draws for it carries a visible Allow control (a button with a size).
        if let item = center.pending.first {
            let card = NotchApprovalCard(center: center, item: item, chat: "t-selfcheck", more: 0, compact: ("project", "waiting 1 s"))
            let host = NSHostingView(rootView: AnyView(card.frame(width: 700).environment(\.colorScheme, .dark)))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 160), styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            spin(1) { false }
            host.layoutSubtreeIfNeeded()
            let seen = read(["Allow once", "Deny"], within: 20) { visibleText(of: host) }
            expect(seen.has("Allow once"), "the notch card shows a visible Allow control (\(seen.line))")
            expect(seen.has("Deny"), "and a Deny control")
            window.contentView = nil
        } else {
            expect(false, "a pending prompt exists to draw")
        }
        spin(ApprovalCenter.armDelay + 0.2) { false }
        center.answer("selfcheck-1", .allow)
        var got: ApprovalReply?
        var poller = pollfd(fd: hook, events: Int16(POLLIN), revents: 0)
        if poll(&poller, 1, 3000) > 0, let line = ApprovalSocket.readLine(from: hook) { got = try? JSONDecoder().decode(ApprovalReply.self, from: line) }
        expect(got?.decision == .allow && got?.id == "selfcheck-1", "Allow reaches the hook")
        expect(center.pending.isEmpty, "the prompt leaves the list once answered")
        close(hook)
        center.stop()
        expect(ApprovalSocket.inode(at: path) == nil, "stop removes its own socket file")
        print(failures == 0 ? "approvals self-check: all \(checks) passed" : "approvals self-check: \(failures) of \(checks) FAILED")
        return failures == 0 ? 0 : 1
    }
}
