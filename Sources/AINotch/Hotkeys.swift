import AppKit
import Carbon.HIToolbox
import Combine
import NotchCore

/// Global keyboard shortcuts, through Carbon's hot keys (no Accessibility permission needed):
///
/// - ⌃⌥Space opens the notch, or closes it;
/// - ⌃⌥B opens the release board, or closes it;
/// - ⌃⌥J jumps to the session that needs you (waiting first, else the one that finished last);
/// - while a prompt waits: ⌃⌥Y answers the oldest with Allow once (Approve plan), ⌃⌥N with
///   Deny (Keep planning). These two are registered only then, so they are free otherwise;
/// - opened with ⌃⌥Space and until the pointer comes in: ← → go through what waits, Esc goes back and closes.
///   The notch never takes the keyboard, so these are borrowed for just that long.
///
/// Setup → Effects → Keyboard shortcuts turns them off.
@MainActor
final class Hotkeys {
    static let shared = Hotkeys()

    static let enabledKey = "hotkeys.enabled"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    enum Key: UInt32 { case toggle = 1, jump, allow, deny, board, back, on, shut }

    private var refs: [Key: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private var watch: AnyCancellable?
    private weak var controller: NotchController?
    private weak var store: SessionStore?

    func start(controller: NotchController, store: SessionStore) {
        self.controller = controller
        self.store = store
        installHandler()
        apply()
        watch = store.approvals.$pending
            .receive(on: RunLoop.main)
            .sink { [weak self] pending in MainActor.assumeIsolated { self?.setAnswerKeys(!pending.isEmpty) } }
    }

    /// After the Setup switch changes.
    func apply() {
        if Self.isEnabled {
            register(.toggle, keyCode: UInt32(kVK_Space))
            register(.jump, keyCode: UInt32(kVK_ANSI_J))
            register(.board, keyCode: UInt32(kVK_ANSI_B))
            setAnswerKeys(!(store?.approvals.pending.isEmpty ?? true))
        } else {
            for key in Array(refs.keys) { unregister(key) }
        }
    }

    private func setAnswerKeys(_ on: Bool) {
        if on && Self.isEnabled {
            register(.allow, keyCode: UInt32(kVK_ANSI_Y))
            register(.deny, keyCode: UInt32(kVK_ANSI_N))
        } else {
            unregister(.allow)
            unregister(.deny)
        }
    }

    /// The plain keys of a notch that was opened by key. Asked for with every tick, so it does nothing while nothing changes.
    func hold(arrows: Bool, escape: Bool) {
        guard handler != nil else { return }
        let isOn = Self.isEnabled
        for (key, code, wanted) in [(Key.back, kVK_LeftArrow, arrows), (.on, kVK_RightArrow, arrows), (.shut, kVK_Escape, escape)] where (refs[key] != nil) != (wanted && isOn) {
            if wanted && isOn { register(key, keyCode: UInt32(code), modifiers: 0) } else { unregister(key) }
        }
    }

    private func register(_ key: Key, keyCode: UInt32, modifiers: Int = controlKey | optionKey) {
        guard refs[key] == nil else { return }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x414E_4F54), id: key.rawValue) // "ANOT"
        let status = RegisterEventHotKey(keyCode, UInt32(modifiers), id, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref { refs[key] = ref }
    }

    private func unregister(_ key: Key) {
        guard let ref = refs.removeValue(forKey: key) else { return }
        UnregisterEventHotKey(ref)
    }

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == OSType(0x414E_4F54) else { return OSStatus(eventNotHandledErr) }
            let raw = id.id
            DispatchQueue.main.async { MainActor.assumeIsolated { Hotkeys.shared.fire(raw) } }
            return noErr
        }, 1, &spec, nil, &handler)
    }

    /// A key as if it was pressed, for a check in a preview, which never takes the real keys.
    func press(_ key: Key, controller: NotchController, store: SessionStore) {
        self.controller = controller
        self.store = store
        fire(key.rawValue)
    }

    private func fire(_ raw: UInt32) {
        guard let key = Key(rawValue: raw), let controller, let store else { return }
        switch key {
        case .toggle:
            controller.toggleFromKeyboard()
        case .jump:
            let target = store.sessions.first { $0.phase == .waiting }
                ?? store.sessions.filter { $0.phase == .idle && $0.finishedAt != nil }.max { ($0.finishedAt ?? 0) < ($1.finishedAt ?? 0) }
                ?? store.sessions.first
            if let target {
                controller.collapse()
                Jump.to(target)
            }
        case .back, .on: controller.turnByKey(key == .back ? -1 : 1)
        case .shut: controller.escape()
        case .board:
            ReleaseBoardController.shared.toggle()
        case .allow, .deny:
            let onPage = controller.isExpanded && controller.openPanel == nil, pager = controller.pager
            guard let target = AnswerKeys.target(onPage: onPage, shown: pager.pages.shown, pending: store.approvals.pending.map(\.request)) else { return }
            let answer = { controller.answer(target.id, key == .allow ? .allow : .deny) }
            if onPage { pager.tap("ask:\(target.id)", answer) } else { answer() }
        }
    }
}
