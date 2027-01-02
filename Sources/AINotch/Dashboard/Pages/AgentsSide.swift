import SwiftUI

/// The picked chat: this request step by step, the earlier ones, the files it changed, how full its memory is.
struct AgentsSide: View {
    let row: AgentsRow
    let detail: AgentsDetail?
    let files: AgentsFiles.Answer
    let now: Double
    let actions: AgentsActions
    /// The page's one bright button is here while nothing above asks for you.
    var isMain = true
    var isBig = true
    @State private var allSteps = false
    @State private var allEarlier = false
    @State var showsChanges = false
    @State private var asksQuit = false
    @State var showsDetails = false
    let width: CGFloat
    /// The times' own column, with a clear space after the longest.
    private var clock: CGFloat { isBig ? 76 : 66 }
    private var stepsShown: Int { isBig ? 6 : 4 }
    private var size: CGFloat { isBig ? 13.5 : 12.5 }
    private var note: CGFloat { isBig ? 12.5 : 12 }
    private var row1: CGFloat { isBig ? 30 : 26 }
    private var key: CGFloat { isBig ? 34 : 30 }

    var body: some View {
        PageOpened(fade: 30) {
            HStack(spacing: 10) {
                StreetFace(id: row.id, act: row.tone == .failed ? .sad : row.tone == .done || row.tone == .idle ? .sleeps : .stands, size: isBig ? 34 : 28)
                VStack(alignment: .leading, spacing: isBig ? 2 : 1) {
                    AgentsText(row.name, width - (isBig ? 44 : 38) - 32, page: isBig ? 17 : 15, 600).foregroundStyle(PageInk.strong).accessibilityAddTraits(.isHeader)
                    AgentsText(detail?.line(row.place) ?? row.place, width - (isBig ? 44 : 38) - 32, page: note).foregroundStyle(PageInk.line)
                        .help([detail?.line(row.place) ?? row.place, row.agent, row.model].compactMap { $0 }.joined(separator: "\n"))
                }
                Spacer(minLength: 0)
                if row.controls.canAsk || actions.details != nil { controls }
            }.frame(height: isBig ? 40 : 34)
            if let asked { Text(asked).font(.page(note, 500)).foregroundStyle(row.controls.trouble ? PageInk.bad : PageInk.need).padding(.top, 6) }
        } known: {
            VStack(alignment: .leading, spacing: 0) {
                if let detail { day(detail) }
                changed
            }.padding(.top, isBig ? 14 : 9)
        } foot: {
            memory.padding(.top, isBig ? 10 : 6).padding(.bottom, isBig ? 12 : 8)
            HStack(spacing: 8) {
                Button("Open chat") { actions.open(row.id) }.buttonStyle(.page(main: isMain, key))
                    .disabled(!row.canOpen).help(row.canOpen ? "Brings its window to the front" : row.isRun ? "A program started it, so it has no window" : "The app this chat runs in is not known")
                Button("See changes") { showsChanges = true }.buttonStyle(.page(key))
                    .disabled(known.isEmpty).help(known.isEmpty ? changesNote ?? "" : "Each edit this chat made")
                    .popover(isPresented: $showsChanges, arrowEdge: .leading) { AgentsChanges(chat: row.name, files: known, transcript: row.transcript ?? "", lines: actions.lines) }
            }
        }
    }

    // MARK: Stop, pause, a note

    private var controls: some View {
        Menu {
            if actions.details != nil { Button("All details\u{2026}") { showsDetails = true } }
            if row.controls.canAsk {
                if actions.details != nil { Divider() }
                if row.controls.takesNote { Button(row.controls.hasNote ? "Change the note\u{2026}" : "Send a note\u{2026}") { actions.note(row.id) } }
                Button(row.controls.isPaused ? "Resume" : "Pause") { actions.pause(row.id) }
                if !row.controls.isStopping {
                    Divider()
                    if row.controls.quits { Button("Quit this agent\u{2026}", role: .destructive) { asksQuit = true } }
                    else { Button("Stop before its next step", role: .destructive) { actions.stop(row.id) } }
                }
            }
        } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle(PageInk.line).frame(width: 28, height: 28).contentShape(Rectangle()) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help(row.controls.canAsk ? "All details, pause, stop or send a note" : "All details").accessibilityLabel("Actions for \(row.name)")
            .popover(isPresented: $showsDetails, arrowEdge: .leading) { actions.details?(row.id) }
            .confirmationDialog("Quit \(row.name)?", isPresented: $asksQuit) { Button("Quit", role: .destructive) { actions.stop(row.id) } } message: { Text("Its process ends now. Work it has not saved is lost.") }
    }
    private var asked: String? {
        let c = row.controls
        return c.trouble ? AgentControls.troubleText : c.isStopping ? "Stops before its next step" : c.isPaused ? "Paused" : c.hasNote ? "A note waits for its next step" : nil
    }

    // MARK: The day

    @ViewBuilder private func day(_ d: AgentsDetail) -> some View {
        switch d.history {
        case .reading: DKSourceNote(.reading, what: "today's requests").padding(.bottom, 14)
        case .none: Text("Today's requests are not known for this chat.").font(.page(size)).foregroundStyle(PageInk.line).fixedSize(horizontal: false, vertical: true).padding(.bottom, 14)
        case .known:
            if let r = d.request {
                HStack(spacing: 7) {
                    Image(systemName: "bubble.left.fill").font(.system(size: 10)).foregroundStyle(PageInk.quiet).accessibilityHidden(true)
                    let total = AgentsWords.length((r.end ?? now) - r.start)
                    AgentsText(r.title, width - 17 - 14 - DKFit.width(total, size), page: size, 600).foregroundStyle(PageInk.strong).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Text(total).font(.page(size, 600)).foregroundStyle(PageInk.strong).fixedSize()
                }.padding(.bottom, isBig ? 6 : 3)
                let shown = allSteps ? d.steps[...] : d.steps.suffix(stepsShown)
                if d.steps.count > stepsShown { more(allSteps ? "Show the last \(stepsShown) steps" : "\(d.steps.count - stepsShown) earlier step\(d.steps.count - stepsShown == 1 ? "" : "s")", allSteps) { allSteps.toggle() } }
                ForEach(shown) { s in line(s.start, s.text, AgentsWords.length((s.end ?? now) - s.start), tone: s.tone, live: s.end == nil, height: row1) }
            }
            if !d.earlier.isEmpty {
                section("Earlier requests")
                let most = isBig ? 4 : 3, shown = allEarlier ? d.earlier[...] : d.earlier.prefix(most)
                ForEach(shown) { r in line(r.start, r.title, r.end.map { AgentsWords.length($0 - r.start) } ?? "Not known", tone: r.tone, live: false, height: row1) }
                if d.earlier.count > most { more(allEarlier ? "Show fewer" : "\(d.earlier.count - most) more", allEarlier) { allEarlier.toggle() } }
            }
        }
    }

    private func section(_ t: String) -> some View { Text(t).font(.page(size, 650)).foregroundStyle(PageInk.strong).accessibilityAddTraits(.isHeader).padding(.top, isBig ? 18 : 12).padding(.bottom, isBig ? 5 : 3) }

    private func line(_ at: Double, _ text: String, _ length: String, tone: DKTone, live: Bool, height: CGFloat) -> some View {
        let shown = tone == .failed ? "Failed, " + length : tone == .idle && text != "Waited for you" ? "Stopped, " + length : length
        let end = DKFit.width(shown, size, .semibold) + (live ? 17 : 0) + 8
        return HStack(spacing: 0) {
            Text(AgentsWords.clock(at)).font(.page(note)).foregroundStyle(PageInk.quiet).fixedSize().frame(width: clock, alignment: .leading)
            AgentsText(text, width - clock - end, page: size, live ? 600 : 400).foregroundStyle(live ? tone == .waiting ? PageInk.need : PageInk.strong : PageInk.row)
            Spacer(minLength: 0)
            if live { DKMark(tone, size: 11).padding(.trailing, 6) }
            Text(shown).font(.page(size, live ? 600 : 400)).foregroundStyle(tone == .failed ? PageInk.bad : live ? PageInk.strong : PageInk.line).fixedSize()
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(AgentsWords.clock(at)), \(text), \(shown)\(live ? ", going on" : "")").accessibilityAddTraits(.isStaticText)
    }

    private func more(_ text: String, _ open: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { HStack(spacing: 5) { Text(text); PageChevron(isOpen: open) }.font(.page(note)).foregroundStyle(PageInk.quiet).frame(maxWidth: .infinity, alignment: .leading).frame(height: 26).contentShape(Rectangle()) }
            .buttonStyle(.plain)
    }

    // MARK: Files

    private var known: [AgentsFiles.File] { if case .known(let f) = files { f } else { [] } }
    private var changesNote: String? {
        switch files {
        case .reading: "Reading the files it changed"
        case .failed: "Could not read this chat's record, so its changed files are not known."
        case .unknown: "Changed files are known for Claude Code chats only."
        case .known(let f): f.isEmpty ? "No files changed with its edit tools." : nil
        }
    }

    private var changed: some View {
        let list = known, shown = list.count <= 3 ? list[...] : list.prefix(2)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("Changed so far").font(.page(size, 650)).foregroundStyle(PageInk.strong).accessibilityAddTraits(.isHeader)
                InfoMark(text: "The files this chat and its helpers changed with their edit tools. Changes made by a command (a script, a formatter) are not in the list, so it has no line counts.")
            }.padding(.top, isBig ? 18 : 12).padding(.bottom, isBig ? 5 : 3)
            if files == .reading { DKSourceNote(.reading, what: "changed files") }
            else if let changesNote { Text(changesNote).font(.page(note)).foregroundStyle(PageInk.line).fixedSize(horizontal: false, vertical: true) }
            ForEach(shown) { f in
                HStack(spacing: 10) {
                    Text(AgentsWords.file(f.name, width: width - 50)).font(.page(size)).foregroundStyle(PageInk.row).lineLimit(1).minimumScaleFactor(0.6)
                    Spacer(minLength: 0)
                    if f.isNew { Text("New").font(.page(note)).foregroundStyle(PageInk.quiet).fixedSize() }
                }.frame(height: row1).help(f.path).accessibilityElement(children: .combine)
            }
            if list.count > shown.count { Text("\(list.count - shown.count) other files").font(.page(size)).foregroundStyle(PageInk.line).frame(height: row1).frame(maxWidth: .infinity, alignment: .leading) }
        }
    }

    private var memory: some View {
        HStack(spacing: 8) {
            Text("Chat memory").font(.page(size)).foregroundStyle(PageInk.line)
            Spacer(minLength: 0)
            if row.isCompacting { DKMark(.working, size: 11); Text("Making room").font(.page(size, 600)).foregroundStyle(PageInk.strong) }
            else if let m = row.memory {
                DKMeter(fraction: Double(m) / 100, tone: row.isTight ? .waiting : nil, label: "Chat memory used").frame(width: isBig ? 130 : 84).accessibilityHidden(true)
                Text("\(m)% full").font(.page(size, 600)).foregroundStyle(row.isTight ? PageInk.need : PageInk.strong).fixedSize()
            } else { Text("Not known").font(.page(size)).foregroundStyle(PageInk.quiet) }
        }.frame(height: 18)
    }
}

/// Every edit the chat made, file by file.
struct AgentsChanges: View {
    let chat: String
    let files: [AgentsFiles.File]
    let transcript: String
    let lines: (_ file: String, _ transcript: String) async -> [AgentsFiles.Line]
    @State var open: String?
    @State private var shown: [AgentsFiles.Line]?

    /// A file whose job is to hold secrets is named, never shown.
    static func isPrivate(_ path: String) -> Bool {
        let n = (path as NSString).lastPathComponent.lowercased()
        return n.hasPrefix(".env") || [".pem", ".key", ".p8", ".p12", ".keystore"].contains { n.hasSuffix($0) } || n.contains("credential") || n.contains("secret")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DKHeading("Changes by \(chat)", count: files.count).padding(.bottom, 8)
                ForEach(files) { f in
                    Button { open = open == f.path ? nil : f.path } label: {
                        HStack(spacing: 8) {
                            Image(systemName: open == f.path ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(DK.ink3).frame(width: 12).accessibilityHidden(true)
                            Text(AgentsWords.file(f.name, width: 330)).font(.dk(.row)).foregroundStyle(DK.ink1).lineLimit(1).minimumScaleFactor(0.6)
                            Spacer(minLength: 0)
                            Text([f.isNew ? "New" : nil, f.edits == 1 ? "1 edit" : "\(f.edits) edits", AgentsWords.clock(f.last)].compactMap { $0 }.joined(separator: ", ")).font(.dk(.rowSub)).foregroundStyle(DK.ink2).fixedSize()
                        }.frame(height: 34).contentShape(Rectangle())
                    }.buttonStyle(.plain).dkRule().help(f.path)
                    if open == f.path {
                        if Self.isPrivate(f.path) { Text("Not shown: this kind of file can hold secrets.").font(.dk(.rowSub)).foregroundStyle(DK.ink2).padding(.bottom, 10) }
                        else if let shown { if shown.isEmpty { Text("Its lines are not in the chat's record.").font(.dk(.rowSub)).foregroundStyle(DK.ink2).padding(.bottom, 10) } else { AgentsLines(lines: shown).padding(.bottom, 10) } }
                        else { DKSourceNote(.reading, what: "its changes").padding(.bottom, 10) }
                    }
                }
            }.padding(16)
        }
        .frame(width: 620, height: min(520, CGFloat(files.count) * 35 + 320))
        .task(id: open) { shown = nil; if let open, !Self.isPrivate(open) { let l = await lines(open, transcript); if !Task.isCancelled { shown = l } } }
    }
}
