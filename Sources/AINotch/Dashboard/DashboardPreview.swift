import AppKit
import SwiftUI

/// The window's own pages for `--dashboard-render`: `window <out.png> [--pane name]` is the whole window on sample data.
@MainActor
enum DashboardPreview {
    /// A page in the window it lives in.
    private static func page(_ pane: DashPane, _ arguments: [String], _ view: some View) -> AnyView {
        AnyView(DashPicture(pane: pane, query: DashRender.option("--query", arguments) ?? "") { view })
    }

    static func register() {
        DashRender.pages["street-parts"] = { _ in AnyView(StreetPartsGallery()) }
        AgentsPicturePage.register(); BranchesPicturePage.register(); ReleasesPicturePage.register()
        DashRender.pages["today"] = today
        DashRender.pages["window"] = { arguments in
            let store = ReleaseBoardStore(fixture: true)
            let model = ReleaseBoardModel(board: store, sessions: nil, builds: nil, reviews: nil, prod: nil, fixture: true)
            let state = DashboardState()
            if let pane = DashRender.option("--pane", arguments).flatMap(DashPane.init(rawValue:)) { state.pane = pane }
            if let query = DashRender.option("--query", arguments) { model.query = query }
            state.visible = true
            return AnyView(DashboardRoot(model: model, board: store, state: state).environment(\.dkPicture, true))
        }
        // `production <out.png> [--state name] [--range 7d] [--query words] [--aimed m101] [--over 47|release|Servers]`: the Production page (Pages/ProductionFixture.swift).
        DashRender.pages["production"] = { arguments in
            let range = DashRender.option("--range", arguments).flatMap(DashRange.init(rawValue:)) ?? .day
            let state = ProductionFixture.state(DashRender.option("--state", arguments) ?? "healthy", range: range, query: DashRender.option("--query", arguments) ?? "")
            let board = ProductionBoard(state: state, range: .constant(range), actions: .init(), aimed: DashRender.option("--aimed", arguments), pointed: DashRender.option("--over", arguments).flatMap(ProductionSpot.init))
            return AnyView(DashPicture(pane: .production, counts: DashCounts(needsYou: 2, agents: 5, pullRequests: 3, alerts: state.count.open), query: state.query) { board })
        }
        // `checks <out.png> [--state name] [--query words]`: the All checks page (Pages/ChecksFixture.swift).
        DashRender.pages["checks"] = { arguments in
            page(.health, arguments, ChecksBoard(state: ChecksFixture.state(DashRender.option("--state", arguments) ?? "fine", query: DashRender.option("--query", arguments) ?? "")))
        }
        // `usage <out.png> [--state name] [--range 14d|30d|year] [--query words] [--over week|five|spending|3|chat:c1] [--measure tokens] [--more] [--real]`: the Usage page (Pages/UsagePageFixture.swift).
        DashRender.pages["usage"] = { arguments in
            let span = DashRender.option("--range", arguments).flatMap(UsageSpan.init(rawValue:)) ?? .fortnight, query = DashRender.option("--query", arguments) ?? "", measure = DashRender.option("--measure", arguments).flatMap(UsageMeasure.init(rawValue:)) ?? .cost
            if arguments.contains("--more") { return AnyView(UsageMoreCard(more: UsagePageFixture.state("many", span: span).more).background(DK.popover)) }
            UsagePageFixture.seat()
            let state = arguments.contains("--real") ? UsagePageCheck.real(span, measure) ?? .make(.init()) : UsagePageFixture.state(DashRender.option("--state", arguments) ?? "normal", span: span, query: query, measure: measure)
            let board = UsageBoard(state: state, span: .constant(span), pointed: DashRender.option("--over", arguments).flatMap(UsageSpot.init))
            return AnyView(DashPicture(pane: .usage, counts: DashCounts(needsYou: 2, agents: 5, pullRequests: 3), query: query, measure: measure) { board })
        }
        // `prs <out.png> [--state name] [--query words] [--over id]`: the Pull requests page (Pages/PullRequestsFixture.swift).
        DashRender.pages["prs"] = { arguments in
            page(.pullRequests, arguments, PullRequestsBoard(state: PullRequestsFixture.state(DashRender.option("--state", arguments) ?? "normal", query: DashRender.option("--query", arguments) ?? ""), actions: .init(), hovered: DashRender.option("--over", arguments)))
        }
        // `pull-request <out.png> [--state name]`: one pull request's page (Pages/PullRequestDetailFixture.swift).
        DashRender.pages["pull-request"] = { arguments in
            PullRequestDetailFixture.picture(DashRender.option("--state", arguments) ?? "failed")
        }
        // `issues <out.png> [--state name] [--query words] [--picked id] [--over id]`: the Issues page (Pages/IssuesFixture.swift).
        DashRender.pages["issues"] = { arguments in
            let state = IssuesFixture.state(DashRender.option("--state", arguments) ?? "normal", query: DashRender.option("--query", arguments) ?? "")
            return page(.linear, arguments, IssuesBoard(state: state, actions: .init(), chats: IssuesFixture.chats(state), picked: DashRender.option("--picked", arguments), over: DashRender.option("--over", arguments)))
        }
    }
}
