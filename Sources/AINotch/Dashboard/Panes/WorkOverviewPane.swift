import SwiftUI

/// Work > Overview: agents, usage, this Mac, and the read-only Development row at the bottom.
/// Pull requests belong to Lane C: `PullRequestsSlot` marks where its summary goes.
struct WorkOverviewPane: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore

    var body: some View {
        DashFeedHost(model: model, board: board) { feed in
            DashPage {
                ViewThatFits(in: .horizontal) {
                    wide(feed).frame(minWidth: 1700)
                    medium(feed).frame(minWidth: 1000)
                    narrow(feed)
                }
            }
        }
    }

    private func wide(_ feed: DashFeed) -> some View {
        HStack(alignment: .top, spacing: 36) {
            PullRequestsSlot(feed: feed, compact: true).frame(minWidth: 380, idealWidth: 380, maxWidth: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 22) { AgentsBlock(feed: feed); FinishedBlock(feed: feed, n: 3); TokensChart(feed: feed, minH: 180, maxH: 1400) }
                .frame(minWidth: 380, idealWidth: 380, maxWidth: .infinity, alignment: .topLeading)
            UsageBlock(feed: feed, breakdown: true, chartHeight: 1400, linked: true).frame(minWidth: 380, idealWidth: 380, maxWidth: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 26) { MacRow(feed: feed, stacked: true); Divider(); DevArea(feed: feed, extra: true) }
                .frame(minWidth: 380, idealWidth: 380, maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func medium(_ feed: DashFeed) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            PullRequestsSlot(feed: feed)
            Divider()
            HStack(alignment: .top, spacing: 36) {
                VStack(alignment: .leading, spacing: 18) { AgentsBlock(feed: feed); FinishedBlock(feed: feed, n: 3) }.frame(minWidth: 400, maxWidth: .infinity, alignment: .topLeading)
                UsageBlock(feed: feed, breakdown: false, chartHeight: 190, linked: true).frame(minWidth: 400, maxWidth: .infinity, alignment: .topLeading)
            }
            Divider()
            MacRow(feed: feed)
            DevArea(feed: feed)
        }
    }

    private func narrow(_ feed: DashFeed) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            PullRequestsSlot(feed: feed)
            Divider()
            AgentsBlock(feed: feed); FinishedBlock(feed: feed, n: 2)
            Divider()
            UsageBlock(feed: feed, breakdown: false, chartHeight: 120, linked: true)
            Divider()
            MacRow(feed: feed, stacked: true)
            DevArea(feed: feed)
        }
    }
}

/// The pull request summary: the rows that need me first, from the PR lane's stores, in the PR list's words.
/// A row opens that pull request in Work > Pull requests.
struct PullRequestsSlot: View {
    let feed: DashFeed
    var compact = false
    @EnvironmentObject private var state: DashboardState
    private let shown = 6

    var body: some View {
        let rows = Array(feed.prs.rows.prefix(shown))
        DashBlock("Pull requests", detail: feed.prs.total == 0 ? nil : "ordered by what needs you \u{00B7} \(feed.prs.total) open") {
            Text("Needs me \u{00B7} \(feed.prs.needMe)").font(.callout).foregroundStyle(.secondary).num()
        } content: {
            if rows.isEmpty {
                Text("No open pull requests").foregroundStyle(.secondary)
            } else if compact {
                DashRows(items: rows) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        Button { open(r) } label: { Text(r.title).lineLimit(1) }.buttonStyle(.plain)
                        HStack(spacing: 10) { StatusLabel(r.whyStatus, r.why); Spacer(minLength: 0); Text(r.age).foregroundStyle(.secondary) }.font(.subheadline)
                    }
                }
            } else {
                Table(rows) {
                    TableColumn("Why") { r in StatusLabel(r.whyStatus, r.why) }.width(min: 150, ideal: 170)
                    TableColumn("Pull request") { r in
                        Button { open(r) } label: { HStack(spacing: 6) { Text(r.title); Text("\(r.repo) \(r.num)").font(.caption).foregroundStyle(.secondary) }.lineLimit(1) }
                            .buttonStyle(.plain)
                    }.width(min: 260, ideal: 340)
                    TableColumn("Target") { r in Text(r.target).font(.body.monospaced()).foregroundStyle(.secondary).lineLimit(1) }.width(min: 70, ideal: 90)
                    TableColumn("Pipeline") { r in StatusLabel(r.pipelineStatus, r.pipeline) }.width(min: 90, ideal: 120)
                    TableColumn("Age") { r in Text(r.age).foregroundStyle(.secondary).num() }.width(min: 44, ideal: 56)
                    TableColumn("Ticket") { r in Text(r.ticket).foregroundStyle(.secondary).monospacedDigit() }.width(min: 76, ideal: 90)
                }
                .tableStyle(.inset(alternatesRowBackgrounds: true))
                .frame(height: dashTableHeight(rows: rows.count))
            }
            if feed.prs.total > shown {
                PaneLink(title: "+\(feed.prs.total - shown) more in Pull requests", pane: .workPullRequests)
            } else {
                PaneLink(title: "Open Pull requests", pane: .workPullRequests)
            }
        }
    }

    private func open(_ r: DashPRRow) { PRReviewWindowController.shared.openPullRequest(id: r.id) }
}
