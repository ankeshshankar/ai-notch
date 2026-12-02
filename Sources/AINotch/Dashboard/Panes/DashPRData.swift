import Foundation
import ReviewCore
import SwiftUI

/// One pull request as the dashboard's other panes show it (Work > Overview, the sidebar badge, the
/// Release lens). The words come from the PR lane: `ReviewStateVocabulary` for the state, the
/// sidebar groups for "needs me", so every pane reads the same as the Pull requests list.
struct DashPRRow: Identifiable, Equatable {
    var id: String
    var why: String
    var whyStatus: DashStatus
    var title: String
    var repo: String
    var num: String
    var target: String
    var pipeline: String
    var pipelineStatus: DashStatus
    var age: String
    var ticket: String
    var state: String
    var stateStatus: DashStatus
    var needsMe: Bool
    var rank: Int
}

struct DashPRSummary: Equatable {
    var rows: [DashPRRow] = []
    var needMe: Int { rows.filter(\.needsMe).count }
    var total: Int { rows.count }
}

@MainActor
enum DashPRData {
    /// The open pull requests (mine and to review), ordered by what needs me.
    static func live(reviews: ReviewStore?, now: Double) -> DashPRSummary {
        guard let reviews else { return DashPRSummary() }
        let store = reviews.autoReview
        var rows = [DashPRRow]()
        func add(_ pr: PullRequest) {
            let stage = PRStage.of(key: pr.ref.key, head: pr.head, decision: pr.decision, isDraft: pr.isDraft, ledger: store.ledger)
            let group = SidebarGroup.of(stage: stage, unseenReplies: store.unseenReplies[pr.ref.key] ?? 0)
            let found = store.record(for: pr)
            let line = ReviewStateVocabulary.line(record: found?.record, outdated: found?.outdated ?? false, own: pr.role == .mine)
            var why: String, status: DashStatus, rank: Int, needs: Bool
            if pr.role == .mine {
                if pr.build?.state == .failed { (why, status, rank, needs) = ("My pipeline failing", .bad, 0, true) }
                else if pr.newComments > 0 { (why, status, rank, needs) = ("\(pr.newComments) comment\(pr.newComments == 1 ? "" : "s") waiting", .warn, 1, true) }
                else if pr.isDraft { (why, status, rank, needs) = ("Draft", .idle, 6, false) }
                else { (why, status, rank, needs) = ("Waiting on review", .idle, 5, false) }
            } else {
                switch group {
                case .needsYou: (why, status, rank, needs) = ("Review requested", .run, 2, true)
                case .reviewingNow: (why, status, rank, needs) = ("Reviewing", .run, 3, false)
                case .waitingOnAuthor: (why, status, rank, needs) = ("Waiting on author", .idle, 4, false)
                case .approvedByYou: (why, status, rank, needs) = ("Approved by you", .ok, 7, false)
                }
            }
            let pipeline: (String, DashStatus) = switch pr.build?.state {
            case .succeeded: ("Passed", .ok)
            case .failed: ("Failed", .bad)
            case .running, .queued, .paused: ("Running", .run)
            case .canceled: ("Cancelled", .idle)
            case nil: ("\u{2013}", .idle)
            }
            rows.append(.init(id: pr.id, why: why, whyStatus: status, title: pr.title, repo: pr.ref.repo, num: pr.ref.id > 0 ? "#\(pr.ref.id)" : "branch",
                              target: pr.destination ?? "main", pipeline: pipeline.0, pipelineStatus: pipeline.1, age: age(now - pr.updatedAt),
                              ticket: ticket(in: pr.title, pr.source), state: line.word, stateStatus: line.status, needsMe: needs, rank: rank))
        }
        (reviews.mine + reviews.toReview).forEach(add)
        rows.sort { ($0.rank, $0.id) < ($1.rank, $1.id) }
        return DashPRSummary(rows: rows)
    }

    static func age(_ seconds: Double) -> String {
        let s = max(0, seconds)
        if s < 3600 { return "\(max(1, Int(s / 60))) m" }
        if s < 86_400 { return "\(Int(s / 3600)) h" }
        return "\(Int(s / 86_400)) d"
    }

    static func ticket(in title: String, _ branch: String?) -> String {
        for text in [title, branch ?? ""] {
            if let range = text.range(of: "[A-Za-z]{2,6}-[0-9]{1,5}", options: .regularExpression) { return text[range].uppercased() }
        }
        return "\u{2013}"
    }

    /// The pull requests whose target is the release branch of an app repository: the Release lens block.
    static func intoRelease(_ summary: DashPRSummary, appRepos: Set<String>) -> [DashPRRow] {
        summary.rows.filter { appRepos.contains($0.repo) && ($0.target == "main" || $0.target == "master") }
    }

    /// The mockup's rows, for the preview fixture.
    nonisolated static func fixture() -> DashPRSummary {
        func r(_ id: String, _ why: String, _ ws: DashStatus, _ title: String, _ repo: String, _ num: String, _ target: String, _ pipe: String, _ ps: DashStatus, _ age: String, _ ticket: String, _ state: String, _ ss: DashStatus, _ needs: Bool, _ rank: Int) -> DashPRRow {
            .init(id: id, why: why, whyStatus: ws, title: title, repo: repo, num: num, target: target, pipeline: pipe, pipelineStatus: ps, age: age, ticket: ticket, state: state, stateStatus: ss, needsMe: needs, rank: rank)
        }
        return DashPRSummary(rows: [
            r("a/3521", "My pipeline failing", .bad, "Calendar: sync", "api-service", "#3,521", "main", "Tests failed", .bad, "2 d", "ENG-912", "Not reviewed", .idle, true, 0),
            r("a/71", "2 comments waiting", .warn, "Orders: add order flow", "web-app", "#71", "main", "Passed", .ok, "1 d", "ENG-935", "Ready to merge", .ok, true, 1),
            r("a/47", "Review requested", .run, "Billing: pay and cancel", "web-app", "#47", "main", "Failed", .bad, "5 h", "ENG-901", "Not reviewed", .idle, true, 2),
            r("a/39", "Review requested", .run, "Alerts: alert screen", "web-app", "#39", "main", "Passed", .ok, "3 h", "ENG-880", "Not reviewed", .idle, true, 2),
            r("a/69", "Waiting on author", .idle, "Search v2: results", "web-app", "#69", "main", "Passed", .ok, "6 d", "ENG-821", "Needs a look", .warn, false, 4),
            r("a/66", "Waiting on author", .idle, "Contacts v2: people", "web-app", "#66", "feat/contacts-v2", "Failed", .bad, "8 d", "ENG-871", "Not reviewed", .idle, false, 4),
            r("a/73", "Draft", .idle, "Orders: edit and remove", "web-app", "#73", "main", "Passed", .ok, "2 d", "ENG-938", "Draft", .idle, false, 6),
            r("a/62", "Approved by you", .ok, "Comments: comment sheet", "web-app", "#62", "main", "Passed", .ok, "4 d", "ENG-884", "Reviewed", .ok, false, 7),
            r("a/64", "Approved by you", .ok, "Booking: slot picker", "web-app", "#64", "main", "Passed", .ok, "5 d", "ENG-890", "Reviewed", .ok, false, 7),
            r("a/68", "Approved by you", .ok, "Profile: phone formatting", "web-app", "#68", "main", "Passed", .ok, "6 d", "ENG-915", "Reviewed", .ok, false, 7),
            r("a/74", "Approved by you", .ok, "Invites: contact picker v2", "web-app", "#74", "main", "Passed", .ok, "1 d", "ENG-944", "Reviewed", .ok, false, 7),
        ])
    }
}
