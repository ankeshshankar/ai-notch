import AppKit
import ReviewCore
import SwiftUI

// Review a branch: the "none" screen (what is reviewed, commits, changed files from the clone), the clone line
// and Reveal clone on a branch review's header. The result of a branch review is for me only; nothing is posted.

// MARK: Entry point

/// Opens the branch review screen on Work > Pull requests (⌘⇧B, the list's "Review a branch").
@MainActor func startBranchReview() {
    guard let model = PRReviewWindowController.shared.model else { return }
    PRReviewWindowController.shared.show()
    model.overlay = .branch
}

// MARK: Reading the clone (read only)

/// What the local clone says about a branch: its commits ahead of the target, its own files, and whether it is clean.
enum PRBranchGit {
    /// A preview answers with this instead of reading a clone.
    nonisolated(unsafe) static var fixture: PRChanges?
    nonisolated(unsafe) static var fixtureClone: String?

    struct Clone: Equatable, Sendable { var head: String; var clean: Bool; var unpushed: Int }

    nonisolated private static func git(_ path: String, _ args: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", path, "-c", "core.quotepath=off"] + args
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Commits ahead of the target and the files the branch changes against it.
    static func changes(repoPath: String, branch: String, target: String) async -> PRChanges? {
        if let fixture { return fixture }
        guard ReviewBranch.isValid(branch), ReviewBranch.isValid(target) else { return nil }
        return await Task.detached { () -> PRChanges? in
            guard let log = git(repoPath, ["log", "--format=%h%x09%s%x09%cr", "--max-count=50", "\(target)..\(branch)", "--"]),
                  let numstat = git(repoPath, ["diff", "--numstat", "\(target)...\(branch)", "--"]) else { return nil }
            let commits = log.split(separator: "\n").compactMap { line -> PRCommitLine? in
                let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
                guard parts.count == 3 else { return nil }
                return PRCommitLine(hash: parts[0], title: parts[1], when: parts[2].replacingOccurrences(of: " ago", with: " ago"))
            }
            let files = numstat.split(separator: "\n").compactMap { line -> PRChangedFile? in
                let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
                guard parts.count == 3 else { return nil }
                let (added, removed) = (Int(parts[0]) ?? 0, Int(parts[1]) ?? 0)
                return PRChangedFile(path: parts[2], change: removed == 0 && added > 0 ? "added" : added == 0 && removed > 0 ? "deleted" : "modified", added: added, removed: removed)
            }
            return PRChanges(files: files, commits: commits)
        }.value
    }

    /// The clone's state: the branch head, whether the work tree is clean, and the commits not pushed yet.
    static func clone(repoPath: String, branch: String) async -> Clone? {
        if let text = fixtureClone { return Clone(head: String(text.prefix(7)), clean: true, unpushed: 2) }
        guard ReviewBranch.isValid(branch) else { return nil }
        return await Task.detached { () -> Clone? in
            guard let head = git(repoPath, ["rev-parse", "--short=7", branch])?.trimmingCharacters(in: .whitespacesAndNewlines), !head.isEmpty else { return nil }
            let clean = (git(repoPath, ["status", "--porcelain"]) ?? "x").isEmpty
            let unpushed = git(repoPath, ["rev-list", "--count", "origin/\(branch)..\(branch)"]).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
            return Clone(head: head, clean: clean, unpushed: unpushed)
        }.value
    }
}

// MARK: Picker data

extension PRBranchPickerModel {
    /// The clone's folder for the chosen repository, nil when none is known.
    var clonePath: String? {
        BitbucketConfig.loadRepos(scan: false).first { $0.key == repo }?.path.map { ($0 as NSString).expandingTildeInPath }
    }
}

// MARK: The none screen

struct PRReviewBranchDraft: View {
    @ObservedObject var model: PRReviewWindowModel
    @ObservedObject var store: PRReviewStore
    @StateObject private var picker = PRBranchPickerModel()
    @State private var changes: PRChanges?
    @State private var clone: PRBranchGit.Clone?
    @State private var pick = ReviewPick.loadDefault()
    @ObservedObject private var cursor = CursorMenuState.shared

    private var title: String { picker.branch?.name ?? "Review a branch" }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ContentUnavailableView {
                        Label("Branch not reviewed yet \u{00B7} for you only", systemImage: "circle.dashed")
                    } description: {
                        Text("Claude reads every changed file in the clone and writes a to-do list for you.")
                    } actions: {
                        startButton
                    }
                    .frame(height: 230)
                    whatIsReviewed
                    PRChangesView(changes: changes, source: "the clone")
                }
                .padding(.horizontal, 28).padding(.vertical, 20)
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("For you only \u{00B7} nothing is posted").foregroundStyle(.secondary)
                HStack {
                    TextField("No session to continue. Start a review first.", text: .constant("")).textFieldStyle(.roundedBorder).disabled(true)
                    Button("Send", systemImage: "arrow.up") {}.disabled(true)
                }
                Text("Chat is read only: it can reword comments but never posts.").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 28).padding(.vertical, 12)
        }
        .onAppear { cursor.load(); reload() }
        .onChange(of: picker.branch) { reload() }
        .onChange(of: picker.target) { reload() }
    }

    private func reload() {
        changes = nil
        clone = nil
        guard let branch = picker.branch, !picker.target.isEmpty, branch.name != picker.target else { return }
        let (name, target) = (branch.name, picker.target)
        let path = PRBranchGit.fixture != nil ? "" : (picker.clonePath ?? "")
        guard PRBranchGit.fixture != nil || !path.isEmpty else { return }
        Task { @MainActor in
            let found = await PRBranchGit.changes(repoPath: path, branch: name, target: target)
            let state = await PRBranchGit.clone(repoPath: path, branch: name)
            guard picker.branch?.name == name, picker.target == target else { return }
            changes = found
            clone = state
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).font(.title2.weight(.semibold)).lineLimit(1)
                Label("Not reviewed", systemImage: "circle.dashed").foregroundStyle(.secondary).font(.headline)
            }
            HStack(spacing: 10) {
                Text(verbatim: "\(picker.repo.split(separator: "/").last.map(String.init) ?? picker.repo) \u{00B7} branch").num()
                Text("For you only")
                if let branch = picker.branch {
                    Text("\(branch.name) \u{2192} \(picker.target)").font(.body.monospaced()).lineLimit(1).truncationMode(.middle)
                    Text(String(branch.head.prefix(7))).font(.body.monospaced())
                }
                if let changes {
                    Text("\(changes.commits.count) commits \u{00B7} \(changes.files.count) files \u{00B7} +\(changes.added) \u{2212}\(changes.removed)")
                }
            }
            .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            if let clone { cloneLine(clone) }
            HStack(spacing: 10) {
                Spacer(minLength: 8)
                if let path = picker.clonePath {
                    Button("Reveal clone", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }.buttonStyle(.link)
                }
                startButton
            }
            Text("Reads a local clone on this Mac. Nothing is posted anywhere.").font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 28).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }

    private func cloneLine(_ clone: PRBranchGit.Clone) -> some View {
        Label("Local clone is \(clone.clean ? "clean" : "not clean") at \(clone.head).\(clone.unpushed > 0 ? " \(clone.unpushed) commits are not pushed yet; the review covers them." : "")",
              systemImage: "externaldrive")
            .font(.subheadline).foregroundStyle(.secondary)
    }

    private var startButton: some View {
        PRReviewMenuButton(title: "Start review", symbol: "play.fill", pick: pick,
                           help: "Starts a read-only review of the branch for you only.",
                           action: { start(pick) }, onPick: { pick = $0; start($0) })
            .disabled(!picker.valid)
    }

    private func start(_ pick: ReviewPick) {
        self.pick = pick
        guard let branch = picker.branch, let ref = store.reviewBranch(repoKey: picker.repo, branch: branch.name, target: picker.target, head: branch.head, pick: pick) else { return }
        model.overlay = nil
        model.selected = ref.key
    }

    private var whatIsReviewed: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What is reviewed").font(.headline)
            if picker.repos.isEmpty {
                Text("No repository with a local clone is known yet (Setup, Pull requests).").foregroundStyle(.secondary)
            } else {
                Form {
                    Picker("Repository", selection: Binding(get: { picker.repo }, set: { picker.select($0) })) {
                        ForEach(picker.repos, id: \.self) { Text($0).tag($0) }
                    }
                    if picker.loading {
                        LabeledContent("Branch") { ProgressView().controlSize(.small) }
                    } else if picker.failed {
                        LabeledContent("Branch") { Label("Could not read the branches.", systemImage: "exclamationmark.triangle").foregroundStyle(.yellow) }
                    } else if picker.branches.isEmpty {
                        LabeledContent("Branch") { Text("No branches to review.").foregroundStyle(.secondary) }
                    } else {
                        Picker("Branch", selection: $picker.branch) {
                            ForEach(picker.branches, id: \.self) { Text($0.name).tag(Optional($0)) }
                        }
                        Picker("Against", selection: $picker.target) {
                            ForEach(picker.branches.map(\.name), id: \.self) { Text($0).tag($0) }
                        }
                    }
                    LabeledContent("Model") { Text(cursor.label(pick)) }
                }
                .formStyle(.columns)
                .frame(maxWidth: 420, alignment: .leading)
            }
        }
    }
}

// MARK: A running or finished branch review: clone line and Reveal clone

struct PRBranchCloneLine: View {
    var pr: PullRequest
    @State private var clone: PRBranchGit.Clone?

    var body: some View {
        Group {
            if let clone {
                Label("Local clone is \(clone.clean ? "clean" : "not clean") at \(clone.head).\(clone.unpushed > 0 ? " \(clone.unpushed) commits are not pushed yet; the review covers them." : "")",
                      systemImage: "externaldrive")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .background(Color.clear.task(id: pr.id) {
            guard let branch = pr.source ?? (PRBranchGit.fixtureClone != nil ? pr.title : nil) else { return }
            let path = PRBranchGit.fixtureClone != nil ? "" : (PRReviewStore.repoPath(pr.ref) ?? "")
            guard PRBranchGit.fixtureClone != nil || !path.isEmpty else { return }
            clone = await PRBranchGit.clone(repoPath: path, branch: branch)
        })
    }
}

enum PRBranchReveal {
    /// Shows the clone's folder in Finder.
    @MainActor static func reveal(_ pr: PullRequest) {
        guard let path = PRReviewStore.repoPath(pr.ref) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}
