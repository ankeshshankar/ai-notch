import AppKit
import ReviewCore
import SwiftUI

// "Send this failure to an agent?" (approved pictures of 2026-12-25): the folder, the branch, the model and the exact text,
// before anything starts. "Use a separate copy" and "Use this folder anyway" only lead to that same question: "Start agent"
// is the one button that starts something.

enum FailureModel: String, CaseIterable, Identifiable {
    case opus = "claude-opus-5-6", sonnet = "claude-sonnet-5-6", fable = "claude-fable-5-2"
    var id: String { rawValue }
    var label: String { switch self { case .opus: "Opus 5.6"; case .sonnet: "Sonnet 5.6"; case .fable: "Fable 5.2" } }
}

struct FailureSheetState: Equatable {
    enum Step: Equatable { case ask, starting, failed(FailureStart.Problem) }
    struct Choice: Equatable, Identifiable { var path: String, branch: String?; var id: String { path } }
    struct Trouble: Equatable { var title: String, line: String, isBad = false }

    var step = Step.ask
    var branch: String
    /// Nil: being read, or none is known.
    var folder: AgentFolder?
    var reading = true
    /// The checkouts of this repository on this Mac.
    var choices: [Choice] = []
    /// The copy that could be made, and whether it was chosen.
    var copy: AgentCopy?, usesCopy = false
    var accepted = AgentFolder.Fit.ready
    var model = FailureModel.opus
    /// The folder changed between the look and the press.
    var changed = false

    var fit: AgentFolder.Fit? { folder?.fit(for: branch) }
    /// What stands between this folder and a start. Nil: the text can be shown.
    var trouble: Trouble? {
        guard !reading, !usesCopy else { return nil }
        let copied = copy != nil
        switch fit {
        case nil: return .init(title: "No folder is known for this repository", line: "Choose the folder you cloned it to.", isBad: true)
        case .ready?: return nil
        case .missing?: return .init(title: "This folder is not there any more", line: "It was moved, renamed or deleted.", isBad: true)
        case .otherRepository?: return .init(title: "This folder is not this repository", line: "Choose the folder you cloned it to.", isBad: true)
        case .otherBranch?: return .init(title: "The failure is on another branch", line: copied ? "A separate copy opens \(copy?.branch ?? branch) beside your folder." : "Open \(branch) in a folder, then choose that folder.")
        case .unsaved(let n)?:
            if accepted == fit { return nil }
            return .init(title: n == 1 ? "1 file has unsaved changes" : "\(n) files have unsaved changes", line: copied ? "A separate copy keeps the agent away from them." : "The agent would work among them.")
        case .older?:
            if accepted == fit { return nil }
            return .init(title: "This folder does not have the failed commit", line: copied ? "A separate copy opens it beside your folder." : "Pull the branch first, then try again.")
        }
    }
    /// The folder can be used as it is, if you say so.
    var canAccept: Bool { switch fit { case .unsaved?, .older?: true; default: false } }
    var canStart: Bool { step == .ask && !reading && folder != nil && trouble == nil }
    var place: String? { usesCopy ? copy?.path : folder?.path }
}

struct FailureSheetActions {
    var cancel: () -> Void = {}, start: () -> Void = {}, choose: () -> Void = {}, pick: (String) -> Void = { _ in }, model: (FailureModel) -> Void = { _ in }
    var useCopy: () -> Void = {}, accept: () -> Void = {}, again: () -> Void = {}, terminal: () -> Void = {}
}

// MARK: The model

@MainActor
final class FailureSheetModel: ObservableObject {
    @Published private(set) var state: FailureSheetState
    @Published var text: String { didSet { agents.drafts[draft] = text == written ? nil : text } }
    private let agents: FailureAgents
    private let pr: String, repoKey: String, commit: String?, draft: String, clone: String?
    private let close: () -> Void
    private var written: String
    private var turn = 0

    init(agents: FailureAgents, pr: String, repoKey: String, branch: String, commit: String?, brief: FailureBrief, clone: String?, close: @escaping () -> Void) {
        self.agents = agents; self.pr = pr; self.repoKey = repoKey; self.commit = commit; self.close = close
        self.clone = clone.map { ($0 as NSString).expandingTildeInPath }
        draft = pr + " " + (commit ?? "")
        written = brief.text { Redact.mask($0) }
        text = agents.drafts[pr + " " + (commit ?? "")] ?? written
        state = FailureSheetState(branch: branch)
    }

    /// The page read more of the log: the text follows, unless you changed it.
    func take(_ brief: FailureBrief) {
        let next = brief.text { Redact.mask($0) }
        guard state.step == .ask, next != written else { return }
        let isMine = text != written
        written = next
        if !isMine { text = next }
    }

    var actions: FailureSheetActions {
        FailureSheetActions(
            cancel: { [weak self] in if self?.state.step != .starting { self?.close() } },
            start: { [weak self] in Task { await self?.start() } },
            choose: { [weak self] in self?.choose() }, pick: { [weak self] path in Task { await self?.read(path) } },
            model: { [weak self] in self?.state.model = $0 },
            useCopy: { [weak self] in if self?.state.copy != nil { self?.state.usesCopy = true } },
            accept: { [weak self] in if let fit = self?.state.fit { self?.state.accepted = fit } },
            again: { [weak self] in self?.again() },
            terminal: { FailureLauncher.openTerminal() })
    }

    /// The folder with the branch open, else the clone the app knows.
    func load() async {
        guard let clone else { state.reading = false; return }
        let all = await FailureGit.checkouts(clone)
        state.choices = all.map { .init(path: $0.path, branch: $0.branch) }
        await read(all.first { $0.branch == state.branch }?.path ?? clone)
    }

    func read(_ path: String) async {
        turn += 1
        let mine = turn
        state.reading = true; state.usesCopy = false; state.accepted = .ready; state.copy = nil
        state.folder = AgentFolder(path: path)
        let folder = await FailureGit.folder(path, repoKey: repoKey, commit: commit)
        let copy = folder.exists && folder.isRepository ? await FailureGit.plan(path, branch: state.branch, commit: commit) : nil
        guard mine == turn else { return }
        if folder.exists, folder.isRepository, !state.choices.contains(where: { $0.path == path }) {
            state.choices.append(.init(path: path, branch: folder.branch))
        }
        state.folder = folder; state.copy = copy; state.reading = false
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.prompt = "Choose"; panel.message = "Choose the folder the agent works in"
        guard panel.runModalAboveNotch({ panel.runModal() }) == .OK, let path = panel.url?.path else { return }
        Task { await read(path) }
    }

    /// One press, one start: a second press finds the step already taken.
    func start() async {
        guard state.canStart, let folder = state.folder else { return }
        state.step = .starting; state.changed = false
        let order = FailureOrder(pr: pr, repoKey: repoKey, branch: state.branch, commit: commit, folder: folder.path, copy: state.usesCopy ? state.copy : nil, accepted: state.accepted, model: state.model.rawValue, text: text)
        switch await agents.start(order) {
        case .started, .busy: close()
        case .changed: state.step = .ask; await read(folder.path); state.changed = true
        case .failed(let why): state.step = .failed(why)
        }
    }

    /// Back to the question, with everything as it was.
    private func again() { state.step = .ask }
}

struct FailureSheetLive: View {
    @ObservedObject var model: FailureSheetModel
    var body: some View { FailureSheet(state: model.state, text: $model.text, actions: model.actions).task { await model.load() } }
}

// MARK: The view

struct FailureSheet: View {
    let state: FailureSheetState
    @Binding var text: String
    var actions = FailureSheetActions()
    @Environment(\.dkSmall) private var small
    @FocusState private var editing: Bool

    static let info = "The step, the failing tests and the error lines of this page. Anything that looks like a key or a password is masked. The agent works in a terminal window and asks for your permission as always; its questions also show in the notch."

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch state.step {
            case .failed(let why): failed(why)
            case .ask, .starting: ask
            }
        }
        .padding(.horizontal, 24).padding(.vertical, small ? 18 : 22).frame(width: 620)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
    }

    @ViewBuilder private var ask: some View {
        let trouble = state.trouble
        title("Send this failure to an agent?")
        if trouble == nil { Text("A new agent starts when you press Start agent.").font(.dk(.body)).foregroundStyle(DK.ink2).padding(.top, 4) }
        if state.changed { Text("The folder changed while this was open. This is how it is now.").font(.dk(.rowSub)).foregroundStyle(DK.amber).padding(.top, 6) }
        VStack(spacing: 0) {
            row("Folder") { folder; status }
            if trouble == nil {
                row("Branch") {
                    Text(state.usesCopy ? state.copy?.branch ?? state.branch : state.branch).font(.dk(.mono)).foregroundStyle(DK.ink1).lineLimit(1).truncationMode(.middle).textSelection(.enabled).layoutPriority(1)
                    if !state.reading { Text(branchNote).font(.dk(.rowSub)).foregroundStyle(DK.ink2).lineLimit(1) }
                }
                row("Model") {
                    Menu { ForEach(FailureModel.allCases) { m in Toggle(m.label, isOn: Binding(get: { state.model == m }, set: { _ in actions.model(m) })) } } label: { capsule { Text(state.model.label) } }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("Model: \(state.model.label)")
                }
            }
            Rectangle().fill(DK.hair).frame(height: 1).opacity(trouble == nil ? 1 : 0)
        }
        .padding(.top, small ? 12 : 16)
        .disabled(state.step == .starting)
        if let trouble {
            FailureBox(title: trouble.title, line: trouble.line, isBad: trouble.isBad).padding(.top, 6)
            if trouble.isBad { buttons { Button("Start agent") {}.buttonStyle(.dk).disabled(true); main("Choose a folder", actions.choose) } }
            else {
                buttons {
                    if state.canAccept { Button("Use this folder anyway", action: actions.accept).buttonStyle(.dk).help("Shows the text first. Nothing starts yet.") }
                    else if state.copy != nil { Button("Choose a folder", action: actions.choose).buttonStyle(.dk) }
                    if state.copy != nil { main("Use a separate copy", actions.useCopy).help("Shows the text first. The copy is made when you press Start agent.") }
                    else if !state.canAccept { main("Choose a folder", actions.choose) }
                }
            }
        } else {
            HStack(spacing: 8) {
                Text("What the agent gets").font(.dk(.heading)).foregroundStyle(DK.ink1).accessibilityAddTraits(.isHeader)
                InfoMark(text: Self.info)
                Spacer()
                Text("You can change this text").font(.dk(.rowSub)).foregroundStyle(DK.ink2)
            }
            .padding(.top, small ? 10 : 14)
            editor.padding(.top, 8).disabled(state.step == .starting)
            buttons {
                Button(action: HeldKey.once(actions.start)) {
                    HStack(spacing: 7) {
                        if state.step == .starting { DashSpinner(size: 12, color: .windowBackgroundColor) }
                        Text(state.step == .starting ? "Starting" : "Start agent")
                    }
                }
                .buttonStyle(.dkMain).keyboardShortcut(.defaultAction)
                .disabled(!state.canStart || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Opens a terminal window and starts the agent there")
            }
        }
    }

    @ViewBuilder private func failed(_ why: FailureStart.Problem) -> some View {
        title("The agent did not start")
        FailureBox(title: why.title, line: why.line, isBad: true).padding(.top, 14)
        Text(why.copy.map { "The separate copy \(Self.short($0)) was made and is used when you try again." } ?? "Nothing was changed in the folder.")
            .font(.dk(.body)).foregroundStyle(DK.ink2).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
        buttons(cancel: "Close") {
            if why.offersTerminal { Button("Open a terminal", action: actions.terminal).buttonStyle(.dk) }
            main("Try again", actions.again).help("Back to the question, with your text kept")
        }
    }

    // MARK: Parts

    private func title(_ text: String) -> some View { Text(text).font(.dk(.title)).foregroundStyle(DK.ink1).accessibilityAddTraits(.isHeader) }
    private func main(_ title: String, _ act: @escaping () -> Void) -> some View { Button(title, action: HeldKey.once(act)).buttonStyle(.dkMain).keyboardShortcut(.defaultAction) }

    private func buttons<B: View>(cancel: String = "Cancel", @ViewBuilder _ more: () -> B) -> some View {
        HStack(spacing: 8) {
            Spacer()
            Button(cancel, action: actions.cancel).buttonStyle(.dk).keyboardShortcut(.cancelAction).disabled(state.step == .starting)
            more()
        }
        .padding(.top, small ? 14 : 18)
    }

    private func row<C: View>(_ name: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 10) {
            Text(name).font(.dk(.body)).foregroundStyle(DK.ink2).frame(width: 80, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
        .frame(height: small ? 34 : 38)
        .dkRule()
        .accessibilityElement(children: .contain).accessibilityLabel(name)
    }

    private func capsule<C: View>(_ ink: Color = DK.ink1, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 8) {
            content()
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(DK.ink2).accessibilityHidden(true)
        }
        .font(.dk(.row)).foregroundStyle(ink).lineLimit(1)
        .padding(.horizontal, 10).frame(height: 28)
        .dkWell().contentShape(Rectangle())
    }

    private var isGone: Bool { state.fit == .missing || state.fit == .otherRepository }

    private var folder: some View {
        Menu {
            ForEach(state.choices) { c in
                Toggle(isOn: Binding(get: { !state.usesCopy && c.path == state.folder?.path }, set: { _ in actions.pick(c.path) })) { Text(Self.short(c.path) + (c.branch.map { "  (\($0))" } ?? "")) }
            }
            if !state.choices.isEmpty { Divider() }
            Button("Choose a folder\u{2026}", action: actions.choose)
        } label: {
            capsule(isGone && !state.usesCopy ? DK.red : DK.ink1) {
                Image(systemName: isGone ? "questionmark.folder" : "folder").font(.system(size: 12)).accessibilityHidden(true)
                Text(state.place.map(Self.short) ?? "No folder").truncationMode(.middle)
            }
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help(state.place ?? "").accessibilityLabel("Folder: \(state.place.map(Self.short) ?? "none")")
    }

    @ViewBuilder private var status: some View {
        if state.reading { DashSpinner(size: 12); Text("Checking").font(.dk(.body)).foregroundStyle(DK.ink2) }
        else if state.usesCopy { Text("a new copy, made at the start").font(.dk(.rowSub)).foregroundStyle(DK.ink2).lineLimit(1).fixedSize().help("A git worktree beside your folder. It starts without installed packages, and it stays there until you remove it.") }
        else {
            switch state.fit {
            case .ready?: Label("No unsaved changes", systemImage: "checkmark").labelStyle(FailureSign()).foregroundStyle(DK.green)
            case .unsaved(let n)? where state.trouble == nil: Label(n == 1 ? "1 unsaved file" : "\(n) unsaved files", systemImage: "exclamationmark.triangle.fill").labelStyle(FailureSign()).foregroundStyle(DK.amber)
            case .older? where state.trouble == nil: Label("Without the failed commit", systemImage: "exclamationmark.triangle.fill").labelStyle(FailureSign()).foregroundStyle(DK.amber)
            case .otherBranch?: Text(state.folder?.branch.map { "is on \($0)" } ?? "is on no branch").font(.dk(.body)).foregroundStyle(DK.ink2).lineLimit(1).truncationMode(.middle)
            default: EmptyView()
            }
        }
    }

    private var branchNote: String {
        guard state.usesCopy, let copy = state.copy else { return "already open in this folder" }
        return copy.isNewBranch ? "a new branch at the failed commit" : "opens in the copy"
    }

    private var editor: some View {
        let shape = RoundedRectangle(cornerRadius: DK.controlRadius, style: .continuous)
        return TextEditor(text: $text).font(.dk(.body)).foregroundStyle(DK.ink1).scrollContentBackground(.hidden).lineSpacing(3)
            .focused($editing)
            // Tab leaves the box, Escape closes the question; Return is a new line in it.
            .onKeyPress(.tab) { editing = false; return .handled }
            .onExitCommand { actions.cancel() }
            .padding(.horizontal, 8).padding(.vertical, 9)
            .frame(height: 226)
            .background(DK.raised, in: shape)
            .overlay(shape.strokeBorder(editing ? Color(nsColor: .keyboardFocusIndicatorColor) : DK.hair, lineWidth: editing ? 2 : 1))
            .accessibilityLabel("What the agent gets")
    }

    static func short(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }
}

private struct FailureSign: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.icon.font(.system(size: 10, weight: .semibold)).accessibilityHidden(true); configuration.title.font(.dk(.body)) }.lineLimit(1).fixedSize()
    }
}

/// What is in the way: red when nothing can start, amber when there is a safe way round.
struct FailureBox: View {
    let title: String, line: String, isBad: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: isBad ? "xmark.circle.fill" : "exclamationmark.triangle.fill").font(.system(size: 14)).foregroundStyle(isBad ? DK.red : DK.amber).frame(width: 18).padding(.top, 1).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.dk(.heading)).foregroundStyle(DK.ink1)
                Text(line).font(.dk(.body)).foregroundStyle(DK.ink2)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12).dkWell()
        .accessibilityElement(children: .combine)
    }
}
