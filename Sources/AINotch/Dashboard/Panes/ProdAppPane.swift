import SwiftUI

/// Prod > App. Production only.
struct ProdAppPane: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore

    var body: some View {
        DashFeedHost(model: model, board: board, prodPage: false, appTab: true) { feed in
            GeometryReader { proxy in DashPage { AppBlock(feed: feed, chartHeight: max(300, proxy.size.height - 400)) } }
        }
    }
}
