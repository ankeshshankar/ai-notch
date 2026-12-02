import SwiftUI

/// Prod > Overview: the verdict, then Alerts, Ship and App summaries. Production only.
/// Wide: three side by side. Medium: two, then App across. Narrow: one column.
struct ProdOverviewPane: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore

    var body: some View {
        DashFeedHost(model: model, board: board, prodPage: true, appTab: true) { feed in
            DashPage {
                VStack(alignment: .leading, spacing: 20) {
                    AdaptiveColumns(minWidth: 420, spacing: 40) {
                        HealthBlock(feed: feed)
                        VerdictBlock(feed: feed, board: board)
                    }
                    Divider()
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 36) {
                            AlertsSummary(feed: feed, chartHeight: 600).frame(minWidth: 500, idealWidth: 500, maxWidth: .infinity, alignment: .topLeading)
                            ShipSummary(feed: feed, extra: true).frame(minWidth: 500, idealWidth: 500, maxWidth: .infinity, alignment: .topLeading)
                            AppSummary(feed: feed, wide: false).frame(minWidth: 500, idealWidth: 500, maxWidth: .infinity, alignment: .topLeading)
                        }
                        VStack(alignment: .leading, spacing: 26) {
                            HStack(alignment: .top, spacing: 36) {
                                AlertsSummary(feed: feed, chartHeight: 320).frame(minWidth: 500, idealWidth: 500, maxWidth: .infinity, alignment: .topLeading)
                                ShipSummary(feed: feed).frame(minWidth: 500, idealWidth: 500, maxWidth: .infinity, alignment: .topLeading)
                            }
                            Divider()
                            AppSummary(feed: feed, wide: true)
                        }
                        VStack(alignment: .leading, spacing: 26) {
                            AlertsSummary(feed: feed, chartHeight: 200)
                            Divider()
                            ShipSummary(feed: feed)
                            Divider()
                            AppSummary(feed: feed, wide: false)
                        }
                    }
                }
            }
        }
    }
}
