import SwiftUI
import ReviewCore

/// What the engine menu knows about Cursor: its models (the cached list, refreshed in the background), whether it can run
/// (installed, logged in, approval mode), and Setup's switch for models without zero data retention.
@MainActor
final class CursorMenuState: ObservableObject {
    static let shared = CursorMenuState()

    @Published var models: [CursorModel] = CursorModelCache.load()?.models ?? []
    /// Nil until checked.
    @Published var availability: CursorTool.Availability?
    @Published var showNoZDR = UserDefaults.standard.bool(forKey: ReviewEngine.showNoZDRKey)
    @Published var refreshing = false

    /// Checks the login and refreshes a stale list; cheap to call whenever the menu opens.
    func load() {
        showNoZDR = UserDefaults.standard.bool(forKey: ReviewEngine.showNoZDRKey)
        DispatchQueue.global(qos: .userInitiated).async {
            let found = CursorTool.availability()
            DispatchQueue.main.async { self.availability = found }
        }
        if CursorModelCache.load()?.isStale() ?? true { refresh() }
    }

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        CursorTool.refreshModels(force: true) { models in
            DispatchQueue.main.async { self.models = models; self.refreshing = false }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 45) { DispatchQueue.main.async { self.refreshing = false } }
    }

    func setShowNoZDR(_ on: Bool) {
        showNoZDR = on
        UserDefaults.standard.set(on, forKey: ReviewEngine.showNoZDRKey)
    }

    var visible: [CursorModel] { CursorModels.visible(models, showNoZDR: showNoZDR) }

    /// "Opus 5.5" or "Cursor · Opus 5 Thinking High".
    func label(_ pick: ReviewPick) -> String {
        pick.engine == .claude ? ReviewModel.of(id: pick.model).label : "Cursor · " + CursorModels.displayName(pick.model, in: models)
    }
}

/// The Review button as a split button: the main part starts the review on the pull request's engine and model, the chevron
/// opens a menu that starts it on another one (for this review only). The menu is drawn here, not by AppKit, so a preview can
/// snapshot it.
struct PRReviewSplitPill: View {
    var title: String
    var symbol: String?
    var pick: ReviewPick
    @Binding var menuOpen: Bool
    var help: String
    var action: () -> Void
    var onPick: (ReviewPick) -> Void
    @ObservedObject private var cursor = CursorMenuState.shared

    var body: some View {
        HStack(spacing: 0) {
            Button(action: { menuOpen = false; action() }) {
                HStack(spacing: 4) {
                    if let symbol { Image(systemName: symbol).font(Typo.micro(.bold)).decorative() }
                    Text(title + " · " + cursor.label(pick)).font(Typo.label(.medium)).lineLimit(1).fixedSize()
                }
                .padding(.leading, 10).padding(.trailing, 7).padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(help)
            .ax(title)
            Rectangle().fill(Palette.ink3.opacity(0.35)).frame(width: 1, height: 14)
            Button { menuOpen.toggle(); if menuOpen { cursor.load() } } label: {
                Image(systemName: "chevron.down").font(Typo.micro(.bold)).decorative()
                    .padding(.leading, 6).padding(.trailing, 9).padding(.vertical, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(ReviewModel.explanation)
            .ax("Review engine and model")
        }
        .foregroundStyle(Palette.ink2)
        .background(Capsule().fill(Palette.chip))
        .clipShape(Capsule())
        .overlay(alignment: .topLeading) {
            if menuOpen {
                PRReviewModelMenu(current: pick, state: cursor) { menuOpen = false; onPick($0) }
                    .offset(y: 30)
            }
        }
    }
}

struct PRReviewModelMenu: View {
    var current: ReviewPick
    @ObservedObject var state: CursorMenuState
    var onPick: (ReviewPick) -> Void
    @State private var more = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text("Review with").font(Typo.micro(.semibold)).foregroundStyle(Palette.ink3)
                InfoMark(text: ReviewModel.explanation + " Cursor runs the same review on the model you pick there, read only.")
            }
            .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 2)
            sectionTitle("Claude")
            ForEach(ReviewModel.allCases) { option in
                row(label: option.label, note: option.forcesSubagents ? "Lead and reviewers" : "Lead only", selected: current == ReviewPick(option), help: option.detail) {
                    onPick(ReviewPick(option))
                }
            }
            HStack(spacing: 6) {
                sectionTitle("Cursor")
                Spacer(minLength: 0)
                if state.availability == .ready {
                    Button { state.refresh() } label: {
                        Image(systemName: "arrow.clockwise").font(Typo.micro(.bold)).foregroundStyle(Palette.ink3).opacity(state.refreshing ? 0.4 : 1).decorative()
                    }
                    .buttonStyle(.plain).help("Reload the model list").ax("Reload Cursor models").padding(.trailing, 8)
                }
            }
            cursorSection
        }
        .padding(6)
        .frame(width: 260)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface))
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.ink3.opacity(0.35), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 5)
    }

    @ViewBuilder private var cursorSection: some View {
        if let reason = state.availability?.reason {
            Text(reason).font(Typo.micro()).foregroundStyle(Palette.ink3).padding(.horizontal, 8).padding(.vertical, 4)
                .help("Cursor reviews need cursor-agent installed and logged in, with its approval mode on Allowlist.")
        } else if state.models.isEmpty {
            Text(state.availability == nil || state.refreshing ? "Loading models…" : "No models listed").font(Typo.micro()).foregroundStyle(Palette.ink3)
                .padding(.horizontal, 8).padding(.vertical, 4)
        } else {
            let split = CursorModels.split(state.models, showNoZDR: state.showNoZDR)
            ForEach(split.top) { cursorRow($0) }
            if !split.more.isEmpty {
                Button { more.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: more ? "chevron.down" : "chevron.right").font(Typo.micro(.bold)).frame(width: 10).decorative()
                        Text("More…").font(Typo.label(.medium)).foregroundStyle(Palette.ink2)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle())
                }
                .buttonStyle(.plain).ax("More Cursor models")
                if more {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) { ForEach(split.more) { cursorRow($0) } }
                    }
                    .frame(maxHeight: 170)
                }
            }
        }
    }

    private func cursorRow(_ model: CursorModel) -> some View {
        row(label: model.name, note: model.zdr ? nil : "No ZDR", selected: current == ReviewPick(engine: .cursor, model: model.id),
            help: model.id + (model.zdr ? "" : ". Cursor lists this model without zero data retention.")) {
            onPick(ReviewPick(engine: .cursor, model: model.id))
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(Typo.micro(.semibold)).foregroundStyle(Palette.ink3).padding(.horizontal, 8).padding(.top, 4)
    }

    private func row(label: String, note: String?, selected: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(Typo.micro(.bold)).opacity(selected ? 1 : 0).decorative()
                Text(label).font(Typo.label(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer(minLength: 10)
                if let note { Text(note).font(Typo.micro()).foregroundStyle(Palette.ink3) }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .ax(label)
    }
}

/// Setup: the engine and the model each engine starts on when the pull request has none yet (the menu overrides it per review).
struct ReviewModelSetting: View {
    @State private var engine = ReviewEngine.of(UserDefaults.standard.string(forKey: ReviewEngine.defaultsKey))
    @State private var claude = ReviewModel.loadDefault()
    @State private var cursorModel = UserDefaults.standard.string(forKey: ReviewEngine.cursorModelKey) ?? ""
    @ObservedObject private var cursor = CursorMenuState.shared

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 8) {
                Text("Engine").font(Typo.micro()).foregroundStyle(Palette.ink3)
                Picker("", selection: Binding(get: { engine }, set: { engine = $0; UserDefaults.standard.set($0.rawValue, forKey: ReviewEngine.defaultsKey) })) {
                    ForEach(ReviewEngine.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).controlSize(.small).fixedSize()
            }
            HStack(spacing: 8) {
                Text("Claude").font(Typo.micro()).foregroundStyle(Palette.ink3)
                Picker("", selection: Binding(get: { claude }, set: { claude = $0; ReviewModel.saveDefault($0) })) {
                    ForEach(ReviewModel.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).controlSize(.small).fixedSize()
            }
            HStack(spacing: 8) {
                Text("Cursor").font(Typo.micro()).foregroundStyle(Palette.ink3)
                Picker("", selection: Binding(get: { selectedCursor }, set: { cursorModel = $0; UserDefaults.standard.set($0, forKey: ReviewEngine.cursorModelKey) })) {
                    ForEach(cursor.visible) { Text($0.name).tag($0.id) }
                    if !cursor.visible.contains(where: { $0.id == selectedCursor }) { Text(selectedCursor).tag(selectedCursor) }
                }
                .labelsHidden().pickerStyle(.menu).controlSize(.small).fixedSize()
            }
            HStack(spacing: 6) {
                Toggle("", isOn: Binding(get: { cursor.showNoZDR }, set: { cursor.setShowNoZDR($0) })).toggleStyle(.switch).controlSize(.mini).labelsHidden()
                Text("Show models without zero data retention").font(Typo.micro()).foregroundStyle(Palette.ink3)
                InfoMark(text: "Cursor lists some models as NO ZDR: the provider may keep what is sent. A review sends the code it reads, so these are hidden unless you turn this on.")
            }
            if cursor.showNoZDR {
                Text("These models may keep the code a review reads.").font(Typo.micro()).foregroundStyle(Palette.waiting)
            }
        }
        .onAppear { cursor.load() }
    }

    private var selectedCursor: String {
        CursorModels.defaultID(cursor.models, showNoZDR: cursor.showNoZDR, saved: cursorModel.isEmpty ? nil : cursorModel) ?? (cursorModel.isEmpty ? CursorModels.preferredDefault : cursorModel)
    }
}
