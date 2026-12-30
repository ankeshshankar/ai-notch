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

/// Setup: the engine and the model each engine starts on when the pull request has none yet (the menu overrides it per review).
struct ReviewModelSetting: View {
    @State private var engine = ReviewEngine.of(UserDefaults.standard.string(forKey: ReviewEngine.defaultsKey))
    @State private var claude = ReviewModel.loadDefault()
    @State private var cursorModel = UserDefaults.standard.string(forKey: ReviewEngine.cursorModelKey) ?? ""
    @ObservedObject private var cursor = CursorMenuState.shared

    /// Rows of Setup's Reviews box.
    @ViewBuilder var body: some View {
        SetupRow("Reviewer", info: "Who reviews when a pull request has no review yet. The Review button's arrow picks another for one review; a re-review and a follow-up reuse the pull request's last one. Stored on this Mac only.") {
            Picker("Reviewer", selection: Binding(get: { engine }, set: { engine = $0; UserDefaults.standard.set($0.rawValue, forKey: ReviewEngine.defaultsKey) })) {
                ForEach(ReviewEngine.allCases) { Text($0.label).tag($0) }
            }
            .setupMenu()
        }
        .onAppear { cursor.load() }
        SetupRow("Claude's model", info: ReviewModel.explanation) {
            Picker("Claude's model", selection: Binding(get: { claude }, set: { claude = $0; ReviewModel.saveDefault($0) })) {
                ForEach(ReviewModel.allCases) { Text($0.label).tag($0) }
            }
            .setupMenu()
        }
        SetupRow("Cursor's model") {
            Picker("Cursor's model", selection: Binding(get: { selectedCursor }, set: { cursorModel = $0; UserDefaults.standard.set($0, forKey: ReviewEngine.cursorModelKey) })) {
                ForEach(cursor.visible) { Text($0.name).tag($0.id) }
                if !cursor.visible.contains(where: { $0.id == selectedCursor }) { Text(selectedCursor).tag(selectedCursor) }
            }
            .setupMenu()
        }
        SetupSwitch("Cursor models that may keep your code", info: "Cursor lists some models as NO ZDR (no zero data retention): the provider may keep what is sent. A review sends the code it reads, so these are hidden unless you turn this on.",
                    state: cursor.showNoZDR ? SetupState(text: "Shown", tone: .warn) : nil,
                    isOn: Binding(get: { cursor.showNoZDR }, set: { cursor.setShowNoZDR($0) }))
    }

    private var selectedCursor: String {
        CursorModels.defaultID(cursor.models, showNoZDR: cursor.showNoZDR, saved: cursorModel.isEmpty ? nil : cursorModel) ?? (cursorModel.isEmpty ? CursorModels.preferredDefault : cursorModel)
    }
}
