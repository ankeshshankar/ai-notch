import SwiftUI

/// Memory's colour by its pressure.
enum MemoryLook {
    static func color(_ level: MachineStore.Level, known: Bool) -> Color {
        guard known else { return Palette.ink3 }
        switch level {
        case .normal: return Palette.done
        case .warning: return Palette.waiting
        case .critical: return Palette.failed
        }
    }
}

/// The Machine panel: the memory bar, a row per dev process with its footprint, state and
/// button, and "Close idle".
struct MachinePanel: View {
    @ObservedObject var machine: MachineStore
    @ObservedObject var feed: MachineFeed
    @ObservedObject private var lid = LidAwake.shared
    @ObservedObject private var effects = EffectsPrefs.shared

    var body: some View {
        let snapshot = feed.snapshot
        VStack(alignment: .leading, spacing: NotchSize.group) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    memoryWords
                    InfoMark(text: Self.about(machine.config))
                    Spacer(minLength: 8)
                    ForEach(machine.warnings, id: \.self) { warning in
                        Text(warning).font(Typo.subtitle(.medium)).foregroundStyle(warning == "Critical pressure" ? Palette.failed : Palette.waiting).fixedSize()
                    }
                    bulkButton
                }
                .frame(minHeight: 24)
                if let memory = machine.memory {
                    let total = Double(max(memory.totalTenths, 1))
                    // The compressed share is the lighter start of the used part.
                    NotchBar(part: Double(memory.usedTenths) / total, color: MemoryLook.color(machine.level, known: true), lead: Double(memory.compressedTenths) / total, height: 6)
                }
            }
            lidBlock
            if !snapshot.ok {
                Text("—").font(Typo.title()).foregroundStyle(Palette.ink3)
            } else if snapshot.rows.isEmpty {
                Text("No dev processes running").font(Typo.title()).foregroundStyle(Palette.ink2)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(snapshot.rows) { row in rowView(row) }
                }
            }
            if let note = machine.note {
                Text(note).font(Typo.subtitle()).foregroundStyle(Palette.ink2)
            }
        }
    }

    /// Stay awake with the lid closed: the switch, and what it is doing (or why not).
    private var lidBlock: some View {
        let helper = lid.helperState()
        let line = lid.status.line
        let tone: Color = {
            switch lid.status {
            case .active: return Palette.done
            case .armed: return Palette.ink2
            case .off(let reason):
                switch reason {
                case .batteryLow, .hot, .managedElsewhere, .helperFailed: return Palette.waiting
                default: return Palette.ink3
                }
            }
        }()
        return HStack(spacing: 8) {
            Image(systemName: lid.status == .active ? "laptopcomputer.and.arrow.down" : "laptopcomputer")
                .font(Typo.subtitle()).foregroundStyle(tone).frame(width: NotchSize.mark).decorative()
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("Stay awake with the lid closed").font(Typo.title()).foregroundStyle(Palette.ink)
                    InfoMark(text: Self.lidAbout)
                }
                Text(line).font(Typo.subtitle()).foregroundStyle(tone).lineLimit(1)
                    .animation(Motion.ease(0.15), value: line)
            }
            Spacer(minLength: 6)
            Toggle("Stay awake with the lid closed", isOn: $effects.lidAwake)
                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                .disabled(helper != .ok)
                .ax("Stay awake with the lid closed", value: effects.lidAwake ? "on" : "off", hint: line)
        }
    }

    static let lidAbout = "Keeps the Mac awake with the lid closed, only while an agent or a build works and for 2 minutes after. On battery it stops at \(LidAwakePlan.lowBattery)% charge, or when the Mac runs hot. Needs AI Notch's helper (Setup). The Mac gets warm shut in a bag: do not carry it like that."

    @ViewBuilder private var memoryWords: some View {
        if let memory = machine.memory {
            HStack(spacing: 0) {
                Text("\(MachineStore.gigabytes(tenths: memory.usedTenths)) of \(MachineStore.gigabytes(tenths: memory.totalTenths)) used")
                    .font(Typo.title(.medium, digits: true)).foregroundStyle(Palette.ink)
                Text(" · \(MachineStore.gigabytes(tenths: memory.compressedTenths)) compressed · pressure \(Self.pressureName(memory.pressure))")
                    .font(Typo.subtitle(digits: true)).foregroundStyle(Palette.ink3)
            }
            .lineLimit(1)
        } else {
            Text("Memory —").font(Typo.title()).foregroundStyle(Palette.ink3)
        }
    }

    private func rowView(_ row: MachineRow) -> some View {
        HStack(spacing: 8) {
            Image(systemName: row.kind.icon).font(Typo.subtitle()).foregroundStyle(Palette.ink2).frame(width: NotchSize.mark).decorative()
            Text(row.title).font(Typo.title()).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Text(MachineStore.size(row.footprintMB)).font(Typo.subtitle(digits: true)).foregroundStyle(Palette.ink2)
                .frame(width: 60, alignment: .trailing)
            Text(MachineStore.stateText(row.state)).font(Typo.subtitle()).lineLimit(1)
                .foregroundStyle(row.state == .inUse ? Palette.done : row.state.isIdle ? Palette.waiting : Palette.ink3)
                .frame(width: 74, alignment: .leading)
            actionButton(row).frame(minWidth: 78, alignment: .trailing)
        }
        .frame(height: 28)
        .help("pid \(row.pid) · \(row.processCount == 1 ? "1 process" : "\(row.processCount) processes") · \(Int(row.cpuLastMinute * 100))% CPU over the last minute")
    }

    @ViewBuilder private func actionButton(_ row: MachineRow) -> some View {
        if !row.canClose {
            if row.kind.action != .none, let why = row.whyNot {
                Text("—").font(Typo.subtitle()).foregroundStyle(Palette.ink3).help(why)
            } else {
                Color.clear.frame(width: 1, height: 1)
            }
        } else {
            let action = machine.actions[row.id]
            let urgent = action == .confirm || action == .confirmForce || action == .forceQuit
            PanelButton(label(row, action), urgent: urgent) { machine.tap(row) }
            .disabled(action == .closing)
            .help(help(row, action))
            .ax("\(label(row, action)) \(row.title)")
        }
    }

    private func label(_ row: MachineRow, _ action: MachineStore.RowAction?) -> String {
        switch action {
        case .confirm?: return row.kind.action == .shutDown ? "Confirm shut down" : "Confirm close"
        case .closing?: return row.kind.action == .shutDown ? "Shutting down…" : "Closing…"
        case .forceQuit?: return "Force quit"
        case .confirmForce?: return "Confirm force quit"
        case .failed?: return "Not closed"
        case nil: return row.kind.action == .shutDown ? "Shut down" : "Close"
        }
    }

    private func help(_ row: MachineRow, _ action: MachineStore.RowAction?) -> String {
        switch action {
        case .forceQuit?, .confirmForce?: return "Still running 5 s after SIGTERM. Force quit sends SIGKILL after a second click."
        case .failed(let why)?: return why
        default:
            if row.kind == .simulator { return "xcrun simctl shutdown for this device; never a signal." }
            if row.kind == .emulator { return "adb emu kill, SIGTERM if that fails." }
            return row.state.isIdle ? "SIGTERM; Force quit is offered if it is still running 5 s later." : "Not idle: a second click confirms. SIGTERM, then Force quit if needed."
        }
    }

    @ViewBuilder private var bulkButton: some View {
        let rows = machine.idleRows
        if !rows.isEmpty {
            let total = rows.reduce(0) { $0 + $1.footprintMB }
            PanelButton(machine.bulkArmed ? "Confirm close \(rows.count)" : "Close idle · \(rows.count) · \(MachineStore.size(total))", urgent: machine.bulkArmed) { machine.tapBulk() }
            .help("Closes idle Metro, Jest and Gradle/Kotlin daemons that used under 5% CPU in the last minute. Never the emulator or the Simulator. A second click confirms.")
            .ax(machine.bulkArmed ? "Confirm closing idle processes" : "Close idle processes", value: "\(rows.count)")
        }
    }

    static func pressureName(_ pressure: MachineMemory.Pressure) -> String {
        switch pressure {
        case .normal: return "normal"
        case .warning: return "warning"
        case .critical: return "critical"
        }
    }

    static func about(_ config: MachineConfig) -> String {
        "Dev processes on this Mac and what they hold in memory (their physical footprint, children included). Free is the free, inactive and speculative memory, as vm_stat counts it; amber under \(config.warnBelowMB) MB or at the kernel's warning pressure, red under 2 GB or at critical. Idle: Metro with no client for \(config.idleMinutes) min at under 1% CPU (adb reverse counts as a client), Jest --watch quiet \(config.idleMinutes) min, Gradle and Kotlin daemons quiet 10 min, anything whose parent is gone at once. make verify and turbo are never idle. Close sends SIGTERM, Force quit (after 5 s, a second click) SIGKILL; the emulator closes with adb emu kill, the Simulator with simctl shutdown. Editors, terminals, shells, Claude Code, Codex and their tools are never touched. Scans every 10 s, every 2 s while this panel is open."
    }
}
