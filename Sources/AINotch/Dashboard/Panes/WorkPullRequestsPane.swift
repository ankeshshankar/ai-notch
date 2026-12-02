import SwiftUI

/// Work > Pull requests: the PR list and the full review, in the dashboard (no separate window).
/// Every entry point lands here through `PRReviewWindowController.openPullRequest(id:)`.
struct WorkPullRequestsPane: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore
    @State private var review: PRReviewWindowModel?

    var body: some View {
        Group {
            if let review {
                PRReviewWindowView(model: review, store: review.store, list: review.list)
            } else {
                DashPlaceholder(title: "No pull requests", symbol: "arrow.triangle.pull",
                                detail: "Reviews start once the app has read your pull requests.")
            }
        }
        .onAppear { review = resolve(); review?.query = model.query }
        // The dashboard's own search box filters this list too.
        .onChange(of: model.query) { review?.query = model.query }
    }

    /// The live model once the app has its review store; a preview's fixtures under the dev flag.
    private func resolve() -> PRReviewWindowModel? {
        let controller = PRReviewWindowController.shared
        if let held = controller.model { return held }
        if let reviews = controller.reviews { return controller.ensureModel(reviews) }
        if let made = PRReviewDev.previewModel(CommandLine.arguments) { controller.adopt(made); return made }
        return nil
    }
}
