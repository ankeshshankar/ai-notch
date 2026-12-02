import SwiftUI

/// Prod > Release. Production only.
struct ProdReleasePane: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore

    var body: some View {
        DashFeedHost(model: model, board: board, prodPage: false, appTab: false) { feed in
            DashPage { ReleaseBlock(feed: feed) }
        }
    }
}
