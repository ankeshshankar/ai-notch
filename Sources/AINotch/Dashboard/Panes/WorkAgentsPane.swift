import SwiftUI

/// Work > Agents: who waits, the sessions, tokens and what finished. The pet sits in the header.
struct WorkAgentsPane: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore

    var body: some View {
        DashFeedHost(model: model, board: board) { feed in
            DashPage {
                VStack(alignment: .leading, spacing: 22) {
                    AgentsHeader(feed: feed)
                    Divider()
                    SessionsBlock(feed: feed)
                    AdaptiveColumns(minWidth: 420, spacing: 36) {
                        TokensChart(feed: feed, minH: 200, maxH: .infinity)
                        VStack(alignment: .leading, spacing: 26) {
                            FinishedBlock(feed: feed, n: 6)
                            DashBlock("Spend by tool", detail: "today") {
                                DashRows(items: feed.byTool) { s in HStack { Text(s.name); Spacer(); Text(dashMoney(s.cost)).monospacedDigit(); Text(s.pct.map { "\($0) %" } ?? "").foregroundStyle(.secondary).monospacedDigit().frame(width: 44, alignment: .trailing) } }
                            }
                        }
                    }
                }
            }
        }
    }
}
