import AppKit
import ReviewCore
import SwiftUI

// The compact pull request picker (⌘K) and the keyboard-shortcut sheet (⌘/), and the plain functions the
// dashboard's menu calls. Branch review screens live in PRReviewBranch.swift.

// MARK: Entry points

/// Opens the shortcut sheet on Work > Pull requests (Help > Review shortcuts, ⌘/).
@MainActor func showReviewShortcuts() {
    guard let model = PRReviewWindowController.shared.model else { return }
    PRReviewWindowController.shared.show()
    model.showKeys = true
}

/// Opens the compact picker on Work > Pull requests (⌘K).
@MainActor func showCompactPicker() {
    guard let model = PRReviewWindowController.shared.model else { return }
    PRReviewWindowController.shared.show()
    model.showPicker = true
}

// MARK: Compact picker

struct PRReviewPicker: View {
    @ObservedObject var model: PRReviewWindowModel
    @ObservedObject var store: PRReviewStore
    @ObservedObject var list: PRListSource
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var choice: String?
    @FocusState private var focused: Bool

    private func line(_ pr: PullRequest) -> ReviewStateLine {
        let found = store.record(for: pr)
        return ReviewStateVocabulary.line(record: found?.record, outdated: found?.outdated ?? false, own: pr.role == .mine)
    }

    /// Needs you first, then the rest: the list's own groups in order, pinned ones first.
    private var rows: [PullRequest] {
        let pinned = Set((list.prs + list.mine).map(\.id).filter { model.memory.isPinned($0) })
        let ordered = PRListGroup.build(prs: list.prs, mine: list.mine, branches: list.branches, pinned: pinned, state: { line($0).kind }).flatMap(\.rows)
        let needle = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return ordered }
        return ordered.filter { pr in
            let tag = pr.ref.id > 0 ? "\(pr.ref.repo) #\(pr.ref.id)" : "\(pr.ref.repo) \(pr.source ?? "")"
            return (tag + " " + pr.title + " " + pr.author.name).lowercased().contains(needle)
        }
    }

    private func move(_ delta: Int) {
        let ids = rows.map(\.id)
        choice = ReviewKeys.move(current: choice, ids: ids, by: delta)
    }

    private func open() {
        guard let id = choice ?? rows.first?.id else { return }
        model.showPicker = false
        model.select(id)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Switch pull request\u{2026}", text: $text)
                    .textFieldStyle(.plain).font(.title3).focused($focused)
                    .onSubmit { open() }
                Text("\(rows.count) listed").foregroundStyle(.secondary).font(.callout)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            ScrollViewReader { proxy in
                List(selection: $choice) {
                    ForEach(rows) { pr in
                        row(pr).tag(pr.id)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { choice = pr.id; open() }
                    }
                }
                .listStyle(.plain)
                .onChange(of: choice) { if let choice { proxy.scrollTo(choice) } }
            }
            .overlay { if rows.isEmpty { ContentUnavailableView.search(text: text) } }
            Divider()
            HStack(spacing: 14) {
                Text("\u{2191}\u{2193} choose")
                Text("\u{21A9} open")
                Text("P pin")
                Text("Esc close")
                Spacer()
                Text("Needs you first, then the rest")
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
        .frame(width: 660, height: min(440, CGFloat(rows.count) * 40 + 110))
        .onAppear { focused = true; choice = model.current?.id }
        .onChange(of: text) { choice = rows.first?.id }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.escape) { model.showPicker = false; return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "pP"), phases: .down) { press in
            guard text.isEmpty, press.modifiers.isEmpty, let id = choice,
                  !list.branches.contains(where: { $0.id == id }) else { return .ignored }
            model.togglePin(id)
            return .handled
        }
        .ax("Switch pull request")
    }

    private func row(_ pr: PullRequest) -> some View {
        let state = line(pr)
        return HStack(spacing: 10) {
            Group {
                if state.status == .run { DashSpinner(size: 12) } else {
                    Image(systemName: state.symbol).symbolRenderingMode(.hierarchical)
                        .foregroundStyle(state.status == .idle ? Color.secondary : state.status.color)
                }
            }
            .frame(width: 18)
            Text(verbatim: pr.ref.id > 0 ? "\(pr.ref.repo) #\(pr.ref.id)" : "\(pr.ref.repo) \u{00B7} branch")
                .foregroundStyle(.secondary).num().frame(width: 190, alignment: .leading).lineLimit(1)
            Text(pr.title).lineLimit(1)
            Spacer(minLength: 8)
            if model.memory.isPinned(pr.id) { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary) }
            Text(state.detail.map { "\(state.word) \u{00B7} \($0)" } ?? state.word).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.vertical, 2)
    }
}

// MARK: Shortcut sheet

struct PRReviewShortcuts: View {
    @ObservedObject var model: PRReviewWindowModel
    @Environment(\.dismiss) private var dismiss

    private struct Row: Identifiable { var id: String { what }; var what: String; var keys: String }
    private static let groups: [(String, [Row])] = [
        ("Review", [
            Row(what: "Move between comment cards", keys: "\u{2191} \u{2193}"),
            Row(what: "Add the focused card", keys: "A"),
            Row(what: "Skip the focused card", keys: "S"),
            Row(what: "Post the added comments (asks first)", keys: "\u{2318}\u{21A9}"),
            Row(what: "Re-review (a follow-up when there are new commits)", keys: "\u{2318}R"),
            Row(what: "Focus the chat box", keys: "\u{2318}L"),
            Row(what: "Own pull request or branch: copy the line that points at the fix list", keys: "\u{2318}\u{21E7}C"),
        ]),
        ("Pull request list", [
            Row(what: "Switch pull request (compact picker)", keys: "\u{2318}K"),
            Row(what: "Search the pull requests", keys: "\u{2318}F"),
            Row(what: "In the search box: open the first match", keys: "\u{21A9}"),
            Row(what: "Clear the search and go back to the list", keys: "Esc"),
            Row(what: "Pin or unpin the selected pull request", keys: "P"),
            Row(what: "Refresh the pull request lists", keys: "\u{2318}\u{21E7}R"),
            Row(what: "Review a branch", keys: "\u{2318}\u{21E7}B"),
        ]),
        ("Dashboard", [
            Row(what: "Refresh all sources (on every pane but Pull requests)", keys: "\u{2318}R"),
            Row(what: "Show this list (also Help \u{203A} Review shortcuts)", keys: "\u{2318}/"),
        ]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Keyboard shortcuts").font(.title3.weight(.semibold))
            Text("Plain keys work only when no text field has focus. Anything that writes to Bitbucket still asks first.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Self.groups, id: \.0) { group in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(group.0).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 4)
                        ForEach(Array(group.1.enumerated()), id: \.offset) { index, row in
                            HStack {
                                Text(row.what)
                                Spacer(minLength: 12)
                                Text(row.keys).font(.body.monospaced()).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(index % 2 == 0 ? Color.primary.opacity(0.06) : Color.clear, in: .rect(cornerRadius: 5))
                        }
                    }
                }
            }
            HStack {
                Label("Help \u{203A} Review shortcuts opens this list", systemImage: "questionmark.circle").foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 740)
    }
}

// MARK: Hidden shortcut buttons

extension PRReviewWindowView {
    /// ⌘K, ⌘/ and ⌘⇧B work wherever the focus is.
    var extraShortcuts: some View {
        ZStack {
            Button("Switch pull request") { model.showPicker = true }.keyboardShortcut("k", modifiers: .command)
            Button("Review shortcuts") { model.showKeys = true }.keyboardShortcut("/", modifiers: .command)
            Button("Review a branch") { startBranchReview() }.keyboardShortcut("b", modifiers: [.command, .shift])
        }
        .opacity(0).frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
    }
}
