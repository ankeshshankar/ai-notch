import DashCore
import NotchCore
import SwiftUI

/// The steps of a request in words: their kind, and the list with every step and its time.
enum TodayStep {
    enum Kind: Equatable { case read, look, edit, check, command, web, send, agents }
    /// Told from the step's own words, which are this app's ("Running tests"). Nil where they do not say the kind.
    static func kind(_ phrase: String?) -> Kind? {
        guard let phrase else { return nil }
        switch phrase {
        case "Running tests", "Checking types", "Checking code style": return .check
        case "Running agents": return .agents
        case "Looking on the web", "Using the browser": return .web
        default: break
        }
        switch phrase.prefix(while: { $0 != " " }) {
        case "Reading": return .read
        case "Looking", "Searching", "Finding", "Inspecting", "Comparing", "Reviewing", "Listing", "Counting", "Exploring", "Examining", "Tracing", "Watching": return .look
        case "Changing", "Writing", "Editing", "Updating", "Adding", "Removing", "Creating", "Renaming", "Replacing": return .edit
        case "Checking", "Testing", "Verifying", "Confirming", "Measuring": return .check
        case "Running", "Building", "Compiling", "Installing", "Starting", "Rendering", "Generating": return .command
        case "Pushing", "Deploying", "Committing": return .send
        default: return nil
        }
    }

    struct Line: Equatable { var at: Double; var text: String; var seconds: Double; var isLive = false; var isWait = false; var isNamed = true }

    /// Steps and waits in order. Work without a name is one quiet line, however many steps it was.
    static func lines(_ r: DayRequest, now: Double) -> [Line] {
        let end = r.end ?? now
        var out = [Line]()
        let steps = r.steps.sorted { $0.start < $1.start }
        for (i, s) in steps.enumerated() {
            let stop = s.end ?? (i + 1 < steps.count ? steps[i + 1].start : end), live = r.end == nil && s.end == nil && i == steps.count - 1 && !r.waits.contains { $0.end == nil }
            if s.phrase == nil, let last = out.last, !last.isNamed { out[out.count - 1].seconds = stop - last.at; out[out.count - 1].isLive = live; continue }
            out.append(Line(at: s.start, text: s.phrase ?? "Work without a name", seconds: stop - s.start, isLive: live, isNamed: s.phrase != nil))
        }
        for w in r.waits { out.append(Line(at: w.start, text: w.end == nil ? "Waiting for you" : "Waited for you", seconds: (w.end ?? end) - w.start, isLive: w.end == nil, isWait: true)) }
        return out.sorted { ($0.at, $0.isWait ? 1 : 0) < ($1.at, $1.isWait ? 1 : 0) }
    }

    static func row(_ l: Line) -> some View {
        HStack(spacing: 0) {
            Text(TodayWords.clock(l.at)).font(.dk(.rowSub)).foregroundStyle(DK.ink3).frame(width: 66, alignment: .leading)
            DKWords(l.text).font(.dk(.rowSub)).fontWeight(l.isLive ? .medium : .regular).foregroundStyle(l.isWait ? DK.amber : l.isNamed ? DK.ink1 : DK.ink3).layoutPriority(1)
            Spacer(minLength: 8)
            Text(l.seconds < 60 ? "< 1 min" : TodayWords.length(l.seconds)).font(.dk(.rowSub)).fontWeight(l.isLive ? .medium : .regular).foregroundStyle(l.isLive ? DK.ink1 : DK.ink3).fixedSize()
        }.frame(height: 23).accessibilityElement(children: .combine)
    }
}
