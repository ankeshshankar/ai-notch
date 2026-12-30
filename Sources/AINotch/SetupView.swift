import SwiftUI

/// Setup's pages: each is about one thing. The window opens at one of them.
enum SetupPage: String, CaseIterable, Identifiable {
    case general, alerts, look, power
    case accounts, builds, pullRequests, production
    case machine, vpn, dictation

    var id: String { rawValue }

    /// The sidebar's three groups: the app, the services it reads, this Mac.
    static let groups: [[SetupPage]] = [[.general, .alerts, .look, .power], [.accounts, .builds, .pullRequests, .production], [.machine, .vpn, .dictation]]

    /// `--setup-preview --focus <name>`: a page's own name, or one of the words the flag had before the pages.
    init?(flag: String) {
        switch flag {
        case "prod": self = .production
        case "sounds": self = .alerts
        case "effects": self = .look
        default: self.init(rawValue: flag)
        }
    }

    var title: String {
        switch self {
        case .general: "General"
        case .alerts: "Alerts and sounds"
        case .look: "Look"
        case .power: "Power"
        case .accounts: "Accounts"
        case .builds: "Builds"
        case .pullRequests: "Pull requests"
        case .production: "Production"
        case .machine: "Machine"
        case .vpn: "VPN"
        case .dictation: "Dictation"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .alerts: "bell"
        case .look: "sparkles"
        case .power: "bolt"
        case .accounts: "person.crop.circle"
        case .builds: "hammer"
        case .pullRequests: "arrow.triangle.pull"
        case .production: "waveform.path.ecg"
        case .machine: "memorychip"
        case .vpn: "lock.shield"
        case .dictation: "mic"
        }
    }
}

/// The Setup window: pages at the left as in the dashboard, one page of boxes at the right, its buttons pinned below.
struct SetupView: View {
    @ObservedObject var model: SetupModel
    var close: () -> Void
    var confirmDisconnect: () -> Void

    static let sidebar: CGFloat = 196
    /// A page's boxes stay this wide at most, however wide the window is.
    private static let column: CGFloat = 640

    var body: some View {
        HStack(spacing: 0) {
            SetupSidebar(page: $model.page)
            VStack(spacing: 0) {
                Text(title).font(.dk(.page)).foregroundStyle(DK.ink1).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: Self.column, alignment: .leading).frame(height: DK.titleBar)
                    .padding(.horizontal, DK.pageSide(false))
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 20) { page }
                        .buttonStyle(.setup).toggleStyle(.setup)
                        .frame(maxWidth: Self.column)
                        .padding(.horizontal, DK.pageSide(false)).padding(.top, 4).padding(.bottom, 20)
                        .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .id(model.page)
                footer
            }
        }
        .frame(minWidth: SetupWindowController.minimum.width, maxWidth: .infinity, maxHeight: .infinity)
        .background(DK.window)
        .ignoresSafeArea()
    }

    private var title: String { model.page == .general && !model.requiredDone ? "Welcome to AI Notch" : model.page.title }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .general: SetupGeneral(model: model)
        case .alerts: SetupAlerts(model: model)
        case .look: SetupLook()
        case .power: SetupPower()
        case .accounts: SetupAccounts()
        case .builds: SetupBuilds(model: model)
        case .pullRequests: SetupPullRequests(model: model)
        case .production: SetupProduction(model: model)
        case .machine: SetupMachine(model: model)
        case .vpn: SetupVPN()
        case .dictation: SetupDictation()
        }
    }

    // MARK: The buttons

    /// Set Up or Done, always in view; what takes the hooks out, on General.
    private var footer: some View {
        HStack(spacing: 10) {
            if model.requiredDone {
                if model.page == .general {
                    Button("Disconnect…", action: confirmDisconnect).buttonStyle(.dk)
                    if !model.backups.isEmpty { InfoMark(text: "Backups: " + model.backups.joined(separator: ", ")) }
                }
                Spacer()
                Button("Done", action: close).buttonStyle(.dkMain).keyboardShortcut(.defaultAction)
            } else {
                let isBlocked = model.location.problem == nil && model.hookBlocked
                Button("Not now", action: close).buttonStyle(.dk)
                // Hooks already pointing at a blocked helper stall every event: offer to take them out.
                if isBlocked, model.connected { Button("Disconnect…", action: confirmDisconnect).buttonStyle(.dk) }
                Spacer()
                Button(!isBlocked ? "Set Up" : model.probing ? "Checking…" : "Check again", action: model.setUp).buttonStyle(.dkMain)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.location.problem != nil || model.probing)
            }
        }
        .padding(.horizontal, DK.pageSide(false)).padding(.vertical, 12)
        .dkRule()
    }
}

/// The pages' names, in the look of the dashboard's sidebar. The arrow keys move through them.
private struct SetupSidebar: View {
    @Binding var page: SetupPage
    @FocusState private var focused: Bool
    /// The ring shows once a key was used.
    @State private var hasRing = false
    @State private var over: SetupPage?

    var body: some View {
        let inset = DashShellSize.inset, pane = RoundedRectangle(cornerRadius: DK.controlRadius + inset, style: .continuous)
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(SetupPage.groups.enumerated()), id: \.offset) { i, group in
                if i > 0 { Rectangle().fill(DK.hair).frame(height: 1).padding(.horizontal, 7).padding(.vertical, 6) }
                ForEach(group) { row($0) }
            }
        }
        .focusable().focused($focused).focusEffectDisabled()
        .onMoveCommand { hasRing = true; move($0) }
        .onChange(of: focused) { hasRing = focused && NSApp.currentEvent?.type == .keyDown }
        .accessibilityElement(children: .contain).accessibilityLabel("Pages")
        .padding(inset).padding(.top, DK.titleBar - 2 * inset)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(DK.card, in: pane).overlay(pane.strokeBorder(DK.hair, lineWidth: 1).allowsHitTesting(false))
        .padding([.vertical, .leading], inset)
        .frame(width: SetupView.sidebar)
    }

    private func row(_ p: SetupPage) -> some View {
        let on = p == page, shape = RoundedRectangle(cornerRadius: DK.controlRadius, style: .continuous)
        return Button { page = p } label: {
            HStack(spacing: 8) {
                Image(systemName: p.symbol).font(.system(size: 13)).foregroundStyle(on ? DK.ink1 : DK.ink2).frame(width: 22)
                Text(p.title).font(.dk(.row)).foregroundStyle(on ? DK.ink1 : DK.ink2).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7).frame(height: 30)
            .background(on ? DK.hover : over == p ? DK.raised : .clear, in: shape)
            .overlay { if focused, hasRing, on { shape.strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3) } }
            .contentShape(shape)
        }
        .buttonStyle(.plain).focusable(false)
        .onHover { over = $0 ? p : over == p ? nil : over }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func move(_ d: MoveCommandDirection) {
        let all = SetupPage.groups.flatMap { $0 }
        guard let i = all.firstIndex(of: page) else { return }
        if d == .up, i > 0 { page = all[i - 1] }
        if d == .down, i + 1 < all.count { page = all[i + 1] }
    }
}

// MARK: What a page is made of

extension ContainerValues {
    /// This part belongs to the row above it: no line between them.
    @Entry var setupJoins = false
}

/// A box of rows that are about one thing, with a line between them.
struct SetupBox<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DK.panelRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.dk(.heading)).foregroundStyle(DK.ink1).padding(.leading, 2).accessibilityAddTraits(.isHeader) }
            VStack(spacing: 0) {
                Group(subviews: content) { parts in
                    ForEach(parts) { part in
                        if part.id != parts.first?.id, !part.containerValues.setupJoins { Rectangle().fill(DK.hair).frame(height: 1).padding(.leading, SetupRowSize.side) }
                        part
                    }
                }
            }
            .background(DK.card, in: shape).overlay(shape.strokeBorder(DK.hair, lineWidth: 1).allowsHitTesting(false))
        }
    }
}

enum SetupRowSize {
    static let side: CGFloat = 14
    static let height: CGFloat = 40
}

/// One setting: its name, what it does behind the ⓘ, and its control at the right.
struct SetupRow<Trailing: View>: View {
    let title: String
    var info: String?
    @ViewBuilder var trailing: Trailing

    init(_ title: String, info: String? = nil, @ViewBuilder trailing: () -> Trailing) { self.title = title; self.info = info; self.trailing = trailing() }

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.dk(.body)).foregroundStyle(DK.ink1).lineLimit(1).layoutPriority(1)
            if let info { InfoMark(text: info) }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, SetupRowSize.side).padding(.vertical, 7)
        .frame(minHeight: SetupRowSize.height)
    }
}

/// A setting that is on or off.
struct SetupSwitch: View {
    let title: String
    var info: String?
    var state: SetupState?
    @Binding var isOn: Bool

    init(_ title: String, info: String? = nil, state: SetupState? = nil, isOn: Binding<Bool>) { self.title = title; self.info = info; self.state = state; _isOn = isOn }

    var body: some View {
        SetupRow(title, info: info) {
            if let state { SetupBadge(state) }
            Toggle(title, isOn: $isOn)
        }
    }
}

/// How a thing stands, in a word or two and one colour.
struct SetupState {
    enum Tone { case good, off, warn, bad }
    var text: String
    var tone: Tone
    var help = ""
}

struct SetupBadge: View {
    let state: SetupState
    init(_ state: SetupState) { self.state = state }
    init(_ text: String, _ tone: SetupState.Tone, help: String = "") { state = SetupState(text: text, tone: tone, help: help) }

    var body: some View {
        HStack(spacing: 5) {
            switch state.tone {
            case .good: Image(systemName: "checkmark.circle.fill").foregroundStyle(DK.green).decorative()
            case .warn: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(DK.amber).decorative()
            case .bad: Image(systemName: "xmark.circle.fill").foregroundStyle(DK.red).decorative()
            case .off: EmptyView()
            }
            Text(state.text).foregroundStyle(state.tone == .off ? DK.ink3 : DK.ink2)
        }
        .font(.dk(.rowSub)).lineLimit(1).fixedSize().help(state.help)
    }
}

/// A quiet line of words: what a control has to say, or a line under a box's rows.
struct SetupNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.dk(.rowSub)).foregroundStyle(DK.ink3).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SetupRowSize.side).padding(.vertical, 10)
    }
}

/// What to do to set a thing up, under its row: steps in words, and what to copy.
struct SetupSteps<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .font(.dk(.rowSub)).foregroundStyle(DK.ink2).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SetupRowSize.side).padding(.bottom, 12)
            .containerValue(\.setupJoins, true)
    }
}

/// A command or a file to copy.
struct SetupCode: View {
    let text: String
    init(_ text: String) { self.text = text }
    @State private var isCopied = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(text).font(.system(size: 11, design: .monospaced)).foregroundStyle(DK.ink1).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 5)
            Button(isCopied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                isCopied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { isCopied = false }
            }
        }
        .padding(.leading, 10).padding([.vertical, .trailing], 6)
        .dkWell()
    }
}

/// Choices that are all of one kind, in two columns.
struct SetupChoices<Prefs>: View {
    let items: [(title: String, key: WritableKeyPath<Prefs, Bool>)]
    let prefs: Prefs
    let set: (Prefs) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 9) {
            ForEach(items, id: \.title) { item in
                Toggle(item.title, isOn: Binding(get: { prefs[keyPath: item.key] }, set: { var next = prefs; next[keyPath: item.key] = $0; set(next) }))
                    .toggleStyle(.checkbox).font(.dk(.body)).foregroundStyle(DK.ink1).lineLimit(1)
            }
        }
        .padding(.horizontal, SetupRowSize.side).padding(.vertical, 12)
    }
}

/// Something stands in the way: what, and what to do about it.
struct SetupNotice<Content: View>: View {
    let text: String
    let info: String
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DK.panelRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DK.amber).decorative()
                Text(text).font(.dk(.row)).foregroundStyle(DK.ink1)
                InfoMark(text: info)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SetupRowSize.side).padding(.vertical, 12)
        .background(DK.amber.opacity(0.12), in: shape).overlay(shape.strokeBorder(DK.amber.opacity(0.35), lineWidth: 1).allowsHitTesting(false))
    }
}

// MARK: Controls

extension ButtonStyle where Self == DashButtonStyle {
    /// A button in a row.
    static var setup: DashButtonStyle { .dk(height: 26, size: 12) }
}

/// A row's switch: the Mac's own, small, without its name (the row says it).
struct SetupSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch).controlSize(.small).labelsHidden().tint(DK.blue)
    }
}

extension ToggleStyle where Self == SetupSwitchStyle {
    static var setup: SetupSwitchStyle { SetupSwitchStyle() }
}

extension View {
    /// A row's menu of choices.
    func setupMenu() -> some View { labelsHidden().pickerStyle(.menu).controlSize(.small).fixedSize() }
    /// A row's text field.
    func setupField(_ width: CGFloat) -> some View { textFieldStyle(.roundedBorder).controlSize(.small).frame(width: width) }
}
