import SwiftUI

/// Prod > Alerts. Production only.
struct ProdAlertsPane: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore

    var body: some View {
        DashFeedHost(model: model, board: board, prodPage: true, appTab: false) { feed in
            DashPage { AlertsBlock(feed: feed) }
        }
    }
}
