import AppKit
import SwiftUI
import NotchCore

/// The Board: Needs you, Working, In review, Ready to merge, four short sections one under the other (an empty one is a
/// single line). A session's card jumps to it, as its row does; a pull request's card opens it in the
/// browser. Idle sessions with no pull request sit in a collapsed footer. Read only.
struct BoardPanel: View {
    var board: Board
    @ObservedObject var links: SessionPRStore
    @ObservedObject var reviews: ReviewStore
    var title: (SessionState) -> String
    var controller: NotchController
    var now: Double
    @State private var showsIdle = false

    var body: some View {
        VStack(alignment: .leading, spacing: NotchSize.section) {
            if board.isEmpty {
                Text("Nothing open").font(Typo.subtitle()).foregroundStyle(Palette.ink3).padding(.vertical, 2)
            } else {
                ForEach(BoardColumn.allCases, id: \.self) { column in section(column) }
            }
            if !board.idle.isEmpty { idleFooter }
            if let status = reviews.status {
                // The board leans on the pull-request read: say when it is missing or failed.
                Text(status.isSetup ? "Pull requests · \(status.text)" : "Pull requests · \(status.text), last read \(reviews.updatedAt > 0 ? ago(Date().timeIntervalSince1970 - reviews.updatedAt) : "never")")
                    .font(Typo.body()).foregroundStyle(Palette.ink3).lineLimit(1)
            } else if reviews.updatedAt == 0 {
                Text("Reading pull requests…").font(Typo.body()).foregroundStyle(Palette.ink3)
            }
        }
    }

    private func section(_ column: BoardColumn) -> some View {
        let cards = board.cards(column)
        return VStack(alignment: .leading, spacing: 2) {
            PanelTitle(text: column.title, count: cards.count, info: column.about, color: cards.isEmpty ? Palette.ink3 : Palette.ink2)
            ForEach(cards) { card in cardView(card, in: column) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func cardView(_ card: BoardCard, in column: BoardColumn) -> some View {
        if let session = card.session {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    controller.collapse()
                    Jump.to(session)
                } label: {
                    cardLine(dot: AnyView(Circle().fill(dot(session)).frame(width: 6, height: 6)), title: title(session),
                             state: BoardModel.detail(session, now: now), stateColor: Palette.ink3)
                }
                .buttonStyle(RowButtonStyle())
                .help("Open the chat")
                .accessibilityHint("Opens the chat")
                if let pr = card.pr {
                    SessionPRLine(controller: controller, links: links, session: session, pr: pr).padding(.leading, NotchSize.words)
                }
            }
        } else if let pr = card.pr {
            Button {
                guard let url = pr.url else { return }
                controller.collapse()
                SafeLink.open(url, for: .bitbucket)
            } label: {
                cardLine(dot: AnyView(Image(systemName: "arrow.triangle.pull").font(Typo.body(.medium)).foregroundStyle(Palette.ink3).decorative()),
                         title: pr.title, state: PRLine.text(pr), stateColor: tone(pr))
            }
            .buttonStyle(RowButtonStyle())
            .help("\(pr.ref.repoKey) · \(pr.title). Opens the pull request in the browser.")
        }
    }

    /// A card's line: a mark, the name, and its state.
    private func cardLine(dot: AnyView, title: String, state: String, stateColor: Color) -> some View {
        HStack(spacing: 8) {
            dot.frame(width: NotchSize.mark)
            Text(title).font(Typo.title()).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.tail).layoutPriority(1)
            Spacer(minLength: 8)
            Text(state).font(Typo.subtitle()).foregroundStyle(stateColor).lineLimit(1).truncationMode(.tail)
        }
        .frame(height: 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func dot(_ session: SessionState) -> Color {
        switch session.phase {
        case .waiting: return Palette.waiting
        case .working: return Palette.running
        case .idle: return Palette.ink3
        }
    }

    private func tone(_ pr: PullRequest) -> Color {
        switch PRLine.tone(pr) {
        case .bad: return Palette.failed
        case .attention: return Palette.waiting
        case .good: return Palette.done
        case .quiet: return Palette.ink3
        }
    }

    /// Idle sessions with no pull request, one line until opened.
    private var idleFooter: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(Motion.reshape) { showsIdle.toggle() }
            } label: {
                MoreWords(text: "Idle · \(board.idle.count)", open: showsIdle)
            }
            .buttonStyle(.plain)
            .ax("Idle chats", value: showsIdle ? "shown" : "hidden")
            if showsIdle {
                ForEach(board.idle, id: \.id) { session in
                    Button {
                        controller.collapse()
                        Jump.to(session)
                    } label: {
                        PanelRow(key: "idle:" + session.id) {
                            HStack(spacing: 8) {
                                Text(title(session)).font(Typo.title()).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.tail)
                                Spacer(minLength: 8)
                                Text(BoardModel.detail(session, now: now)).font(Typo.subtitle()).foregroundStyle(Palette.ink3).lineLimit(1)
                            }
                            .frame(height: 28)
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, NotchSize.words)
                }
            }
        }
    }
}
