import SwiftUI

/// Work > Usage: cost, tokens and AI-written lines, by tool, model, repo and day.
struct WorkUsagePane: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore

    var body: some View {
        DashFeedHost(model: model, board: board) { feed in
            DashPage { UsageBlock(feed: feed, standalone: true, breakdown: true, chartHeight: 220) }
        }
    }
}
