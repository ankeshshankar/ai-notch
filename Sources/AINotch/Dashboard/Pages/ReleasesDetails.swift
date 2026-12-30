import BoardCore
import DashCore
import SwiftUI

/// What the page's own panels do not draw: the lists behind them, all the checks, the browser, and the roll back.
struct ReleasesMenu: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore
    @ObservedObject var state: DashboardState
    @State private var shown: ReleasesDetails.Part?

    var body: some View {
        Menu {
            Button("Builds and store uploads") { shown = .builds }
            Button("App updates") { shown = .updates }
            Button("Update or new build") { shown = .needs }
            Button("All checks") { state.pane = .health }
            Divider()
            Button("Read again") { state.refresh() }
            Menu("Open in") { ForEach(DashboardLinks.items) { item in Button(item.title) { DashboardLinks.open(item) } } }
            if ProductionUpdates.rollback(board.updates, channels: board.channelBranches) != nil {
                Divider()
                Button("Roll back the last update\u{2026}") { askProductionRollback(board) }
            }
        } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle(DK.ink2).frame(width: 26, height: 22).contentShape(Rectangle()) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Builds, updates, all checks").accessibilityLabel("More about releases")
            .popover(item: $shown, arrowEdge: .bottom) { part in ReleasesDetails(part: part, model: model, board: board, launch: model.launch, askRollback: { shown = nil; askProductionRollback(board) }) }
    }
}

/// The lists of the earlier Releases page.
struct ReleasesDetails: View {
    enum Part: String, Identifiable { case builds, updates, needs; var id: String { rawValue } }
    let part: Part
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore
    @ObservedObject var launch: LaunchStore
    var askRollback: () -> Void = {}
    private let width: CGFloat = 548

    var body: some View {
        let now = Date().timeIntervalSince1970
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                switch part {
                case .builds: gate; builds(now); uploads(now)
                case .updates: updates(now)
                case .needs: needs
                }
            }.padding(16)
        }.frame(width: width + 32, height: 500)
    }

    private func line(_ tone: DKTone, _ title: String, _ detail: String, _ time: String, url: URL? = nil, help: String = "") -> some View {
        let t = ceil(DKFit.width(time, 12, .regular)) + 1, d = min(230, ceil(DKFit.width(detail, 12, .regular)) + 1)
        return HStack(spacing: 10) {
            ReleasesMark(tone: tone)
            AgentsText(title, width - 14 - t - d - 34 - (url == nil ? 0 : 72), .row, .medium).fontWeight(.medium).foregroundStyle(DK.ink1)
            Spacer(minLength: 0)
            AgentsText(detail, d, .rowSub).foregroundStyle(DK.ink2)
            Text(time).font(.dk(.rowSub)).monospacedDigit().foregroundStyle(DK.ink3).fixedSize()
            if let url { DKRowButton("Open", of: title, width: 62) { SafeLink.open(url, for: .expo) } }
        }.frame(height: 36).dkRule().help(help).accessibilityElement(children: .contain)
    }
    private func none(_ text: String) -> some View { Text(text).font(.dk(.body)).foregroundStyle(DK.ink2).padding(.vertical, 6) }
    private func head(_ title: String, _ count: Int? = nil, top: CGFloat = 18) -> some View { DKHeading(title, count: count).padding(.top, top).padding(.bottom, 7) }

    @ViewBuilder private var gate: some View {
        head("Release checks", top: 0)
        if launch.gate.isEmpty { none(board.easUpdatesState.note ?? "Not read yet") }
        ForEach(Array(launch.gate.enumerated()), id: \.offset) { _, g in line(g.met == true ? .done : g.met == false ? .failed : .idle, g.text.replacingOccurrences(of: "iOS", with: "iPhone"), "", g.detail) }
    }

    @ViewBuilder private func builds(_ now: Double) -> some View {
        let all = board.easBuilds().sorted { $0.createdAt > $1.createdAt }
        head("Production builds", all.count)
        if all.isEmpty { none(board.easUpdatesState.note ?? "No build read") }
        ForEach(all.prefix(8)) { b in
            let why = b.state == .failed ? BuildsBoard.failureReason(code: b.errorCode, message: b.errorMessage) : nil
            line(b.state == .failed ? .failed : b.state == .succeeded ? .done : b.state == .canceled ? .idle : .working, "\(b.platform == "ios" ? "iPhone" : "Android") \(b.version ?? "")",
                 b.state == .failed ? why ?? "Failed" : b.state == .succeeded ? "Built" : b.state == .canceled ? "Stopped" : b.state == .queued ? "Waiting to build" : "Building, \(AgentsWords.length(now - b.createdAt))",
                 AgentsWords.ago(now - b.createdAt), url: b.url, help: why ?? "")
        }
    }

    @ViewBuilder private func uploads(_ now: Double) -> some View {
        let all = board.submissions.sorted { $0.createdAt > $1.createdAt }
        head("Store uploads", all.count)
        if all.isEmpty { none(board.submissionsRead ? "None sent yet" : "Not read") }
        ForEach(all.prefix(8)) { s in
            let status = s.status.uppercased()
            let word = switch status { case "FINISHED": "Sent to the store"; case "IN_PROGRESS": "Sending"; case "IN_QUEUE": "Waiting to send"; case "ERRORED": s.error ?? "The store refused it"; case "CANCELED": "Stopped"; default: s.status.replacingOccurrences(of: "_", with: " ").capitalized }
            line(status == "FINISHED" ? .done : status == "ERRORED" ? .failed : status == "CANCELED" ? .idle : .working, "\(s.platform.lowercased() == "ios" ? "iPhone" : "Android") \([s.version, s.buildNumber.map { "(\($0))" }].compactMap { $0 }.joined(separator: " "))", word, AgentsWords.ago(now - s.createdAt), help: word)
        }
    }

    @ViewBuilder private func updates(_ now: Double) -> some View {
        let channels = BuildsBoard.channels(updates: board.updates, channelBranches: board.channelBranches)
        let rollback = ProductionUpdates.rollback(board.updates, channels: board.channelBranches)
        if channels.isEmpty { head("App updates", top: 0); none(board.easUpdatesState.note ?? "No update read") }
        ForEach(Array(channels.enumerated()), id: \.element.id) { i, c in
            HStack(spacing: 6) {
                DKHeading(ReleasesPlace.named(c.channel)?.title ?? c.channel, count: c.updates.count)
                InfoMark(text: "Channel \(c.channel). " + BuildsBoard.runtimeWords(c.runtime))
                Spacer(minLength: 0)
                if c.channel == "production", rollback != nil { Button("Roll back\u{2026}", action: askRollback).buttonStyle(.dk(height: 26, size: 12)).help("Publish the update before the last one again. It asks first.") }
            }.padding(.top, i == 0 ? 0 : 18).padding(.bottom, 7)
            if c.updates.isEmpty { none("No updates yet") }
            ForEach(c.updates.prefix(6)) { u in
                line(.done, u.message.isEmpty ? "Update \(u.group.prefix(8))" : u.message, ReleasesWords.commit(u.commit) ?? "", AgentsWords.ago(now - u.createdAt), help: u.message)
            }
        }
    }

    @ViewBuilder private var needs: some View {
        let row = board.release.first { $0.kind == .app }
        head("In main, not in production", row?.ahead, top: 0)
        if let row, !row.changes.isEmpty {
            let needs = row.changes.map(BuildsBoard.need(of:))
            Text(BuildsBoard.summary(needs)).font(.dk(.rowSub)).foregroundStyle(DK.ink2).padding(.bottom, 8)
            ForEach(Array(row.changes.enumerated()), id: \.element.id) { i, c in
                if case .build(let why) = needs[i] { line(.idle, c.subject, "Needs a new build", c.sha, help: "\(c.subject)\n\(why)") } else { line(.idle, c.subject, "Update", c.sha, help: c.subject) }
            }
            if row.ahead > row.changes.count { none("And \(row.ahead - row.changes.count) older") }
        } else if let row, row.ahead == 0, row.note == nil { none("Production has everything in main") }
        else { none(row?.note ?? "Not read: needs the app's code and a production build") }
    }
}
