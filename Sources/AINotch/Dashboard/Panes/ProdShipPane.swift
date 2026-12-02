import SwiftUI

/// Prod > Ship. Production only.
struct ProdShipPane: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore

    var body: some View {
        DashFeedHost(model: model, board: board, prodPage: true, appTab: false) { feed in
            DashPage { ShipBlock(feed: feed, board: board) }
        }
    }
}
