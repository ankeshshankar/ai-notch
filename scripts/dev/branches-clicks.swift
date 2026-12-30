import AppKit
import ApplicationServices
// Clicks through the Branches view in a dev copy of the whole dashboard, on made-up data, and checks each result in
// its accessibility tree. The copy runs under a name, a home and settings of its own ("NotchClicks"), stands behind
// every window, and takes its clicks from a pipe: the pointer is left alone. For a few seconds it must be the app in
// front (a line, the Answer card and the time line take no click in a window at the back): it waits until nobody has touched the Mac
// for 10 seconds, and gives the front back.
//   swiftc -O scripts/dev/branches-clicks.swift -o <tmp>/branches-clicks && <tmp>/branches-clicks .build/release/AINotch <tmp folder> [agents]
// Needs the accessibility permission for the terminal. Pictures of each step go to the folder.

setvbuf(stdout, nil, _IOLBF, 0)
let a = CommandLine.arguments
guard a.count > 2, AXIsProcessTrusted() else { print("usage: branches-clicks <AINotch> <folder> [agents]; needs the accessibility permission"); exit(2) }
let folder = URL(fileURLWithPath: a[2]).standardizedFileURL.path, count = a.count > 3 ? a[3] : "17", fm = FileManager.default
let binary = folder + "/NotchClicks", log = folder + "/out.log"
try? fm.createDirectory(atPath: folder + "/home", withIntermediateDirectories: true)
try? fm.removeItem(atPath: binary)
try! fm.copyItem(atPath: a[1], toPath: binary)
UserDefaults.standard.removePersistentDomain(forName: "NotchClicks")

var fails = 0, checks = 0
func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { fails += 1 }; print(ok ? "ok   \(what)" : "FAIL \(what)") }

// MARK: The dev copy

var copy = Process(), pipe = Pipe(), window = 0
func said() -> [String] { ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
func start() {
    fm.createFile(atPath: log, contents: nil)
    copy = Process(); pipe = Pipe()
    copy.executableURL = URL(fileURLWithPath: binary)
    copy.arguments = ["--release-board-preview", "--pane", "agents", "--theme", "light", "--branches", count, "--window-size", "1320x860"]
    var env = ProcessInfo.processInfo.environment
    env["CFFIXED_USER_HOME"] = folder + "/home"; env["CLAUDE_NOTCH_NO_KEYCHAIN"] = "1"
    for (k, v) in ["SESSIONS": "sessions", "SOCKET": "s.sock", "LEDGER": "ledger.json", "REVIEWS": "reviews", "REVIEW_LEDGER": "reviews.json", "PR_SEEN": "seen.json", "LESSONS": "lessons"] { env["CLAUDE_NOTCH_" + k] = folder + "/home/" + v }
    copy.environment = env
    copy.standardInput = pipe; copy.standardError = FileHandle(forWritingAtPath: log); copy.standardOutput = FileHandle.nullDevice
    let front = NSWorkspace.shared.frontmostApplication
    try! copy.run()
    for _ in 0..<60 { usleep(100_000); if let line = said().first(where: { $0.hasPrefix("board-window") }) { window = Int(line.split(separator: " ")[1]) ?? 0; break } }
    front?.activate()
    usleep(700_000)
}
func stop() { copy.terminate(); copy.waitUntilExit() }
func send(_ line: String, wait: UInt32 = 800_000) { pipe.fileHandleForWriting.write(Data((line + "\n").utf8)); usleep(wait) }
func inFront(_ act: () -> Void) {
    func front(_ pid: pid_t) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); p.arguments = ["-e", "tell application \"System Events\" to set frontmost of (first process whose unix id is \(pid)) to true"]; try? p.run(); p.waitUntilExit() }
    for _ in 0..<900 where CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!) < 10 { sleep(1) }
    let before = NSWorkspace.shared.frontmostApplication?.processIdentifier
    front(copy.processIdentifier); usleep(400_000); act()
    if let before { front(before) }
}
func shoot(_ name: String) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(window)", "\(folder)/\(name).png"]; try? p.run(); p.waitUntilExit() }

// MARK: Its accessibility tree

struct Part { var e: AXUIElement; var role = "", name = "", value = "", isOn = false, frame = CGRect.zero }
func tree() -> [Part] {
    func get(_ e: AXUIElement, _ k: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil }
    func text(_ e: AXUIElement, _ k: String) -> String { let v = get(e, k); return (v as? String) ?? (v as? NSNumber)?.stringValue ?? "" }
    var out: [Part] = []
    func walk(_ e: AXUIElement) {
        var p = Part(e: e); p.role = text(e, "AXRole")
        if p.role == "AXMenuBar" { return }
        p.value = text(e, "AXValue"); p.isOn = text(e, "AXSelected") == "1"
        p.name = [text(e, "AXDescription"), text(e, "AXTitle")].first { !$0.isEmpty } ?? (p.role == "AXStaticText" || p.role == "AXHeading" ? p.value : "")
        if p.name.isEmpty, let t = get(e, "AXTitleUIElement") { p.name = text(t as! AXUIElement, "AXValue") }
        if p.role == "AXSlider", let d = Optional(text(e, "AXValueDescription")), !d.isEmpty { p.value = d }
        if let v = get(e, "AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &p.frame.origin) }
        if let v = get(e, "AXSize") { AXValueGetValue(v as! AXValue, .cgSize, &p.frame.size) }
        out.append(p)
        for c in (get(e, "AXChildren") as? [AXUIElement]) ?? [] { walk(c) }
    }
    let app = AXUIElementCreateApplication(copy.processIdentifier); AXUIElementSetMessagingTimeout(app, 8)
    walk(app); return out
}
func button(_ name: String) -> Part? { tree().first { ["AXButton", "AXMenuButton", "AXRadioButton"].contains($0.role) && $0.name.hasPrefix(name) } }
func click(_ name: String) { guard let p = button(name) else { return expect(false, "there is a button \(name)") }; send("click \(p.frame.midX) \(p.frame.midY)") }
/// Opens the title's menu, takes a picture of the window with it, and chooses an item. The press returns only once the menu is closed.
func choose(_ item: String, in menu: String, picture: String? = nil) -> [Part] {
    guard let m = button(menu) else { expect(false, "there is a menu \(menu)"); return [] }
    var items: [Part] = []
    inFront {
        let e = m.e
        Thread.detachNewThread { AXUIElementPerformAction(e, "AXPress" as CFString) }
        usleep(900_000)
        items = tree().filter { $0.role == "AXMenuItem" && $0.frame.height > 0 }
        if let picture, let w = tree().first(where: { $0.role == "AXWindow" })?.frame {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-R\(Int(w.minX)),\(Int(w.minY)),\(Int(w.width)),\(Int(w.height))", "\(folder)/\(picture).png"]; try? p.run(); p.waitUntilExit()
        }
        if let i = items.first(where: { $0.name.hasPrefix(item) }) { AXUIElementPerformAction(i.e, "AXPress" as CFString) } else { expect(false, "the menu has \(item): \(items.map(\.name))"); AXUIElementPerformAction(e, "AXCancel" as CFString) }
        usleep(900_000)
    }
    return items
}
/// The side panel's agent: the heading above "Its task".
func panel() -> String? { let t = tree(); return t.first { $0.role == "AXButton" && $0.name == "Close" }.flatMap { c in t.first { $0.role == "AXHeading" && abs($0.frame.minY - c.frame.minY) < 12 && $0.frame.minX > c.frame.minX - 400 }?.name } }
func time() -> String { tree().first { $0.role == "AXSlider" && $0.name == "Time" }?.value ?? "" }

// MARK: The run

defer { stop() }
start()
expect(button("List")?.isOn == true && button("Replay") == nil, "it opens with the list")
click("Branches")
expect(button("Branches")?.isOn == true && button("Replay") != nil, "Branches shows the branches"); shoot("1-branches")
stop(); start()
expect(button("Branches")?.isOn == true && button("Replay") != nil, "after a restart it is still Branches")
click("List"); expect(button("Replay") == nil, "List goes back"); stop(); start()
expect(button("List")?.isOn == true, "after a restart it is still List"); click("Branches")

let names = ["Main chat", "Screen builder", "Design reader", "Docs reader", "Booking rules", "Rules reviewer", "API builder", "API tester", "Icon maker", "Test writer", "Phone checker", "Text size checker", "Payment builder", "Receipt maker", "Price checker", "Sheet reader", "Stage data", "Code reviewer"]
let states = ["Working", "Waiting", "Looks stuck", "Needs you", "Finished"]
func missing() -> [String] {
    let said = tree().filter { ["AXButton", "AXMenuButton"].contains($0.role) && $0.frame.minY > 250 }.map(\.name)
    return names.filter { n in !said.contains { l in states.contains { l.contains("\(n), \($0)") } } }
}
expect(missing().isEmpty, "each of the \(names.count) lines can be found by name and state \(missing())")

click("Code reviewer,"); expect(panel() == "Code reviewer", "a name opens its panel"); shoot("2-name")
click("Close"); expect(panel() == nil, "and closes")
inFront {
    if let p = button("Code reviewer,") { send("click \(p.frame.minX - 40) \(p.frame.midY)") }
    expect(panel() == "Code reviewer", "its line opens the same panel"); click("Close")
    click("Answer: Stage data")
    expect(tree().contains { $0.role == "AXPopover" } && button("Yes, add them") != nil, "Answer shows the question and its own answers"); shoot("4-answer")
    if let p = button("Show all finished") { send("click \(p.frame.minX - 300) \(p.frame.midY)", wait: 1_200_000) }
    expect(!tree().contains { $0.role == "AXPopover" }, "a click beside it closes it")
}
expect(!said().contains { $0.hasPrefix("action") }, "nothing was sent")
click("See why: Phone checker"); expect(panel() == "Phone checker" && tree().contains { $0.name == "Why it looks stuck" }, "See why opens the reason"); shoot("3-see-why"); click("Close")

click("1 looks stuck"); expect(button("1 looks stuck")?.isOn == true, "a count is chosen"); shoot("5-count")
click("1 looks stuck"); expect(button("1 looks stuck")?.isOn == false, "and let go")

click("Show all finished"); expect(button("Rules reviewer, Finished") != nil && missing().isEmpty, "Show all finished gives each its own line"); shoot("6-all")
click("Fold finished"); expect(button("Rules reviewer, Finished") == nil && button("Show all finished") != nil, "Fold finished folds them")
let whole = button("Price checker,")?.frame.minX
click("Show last 20 min"); expect(button("Show whole run") != nil && button("Design reader, Finished") == nil, "Show last 20 min leaves out what ended before"); shoot("7-near")
click("Show whole run"); expect(button("Show last 20 min") != nil && button("Design reader, Finished") != nil && button("Price checker,")?.frame.minX == whole, "Show whole run brings it back")

let now = time()
click("Replay"); let one = time(); usleep(2_000_000); let two = time()
expect(!now.isEmpty && button("Pause") != nil && one != now && two != one, "Replay runs from the start: \(now), then \(one), \(two)"); shoot("8-replay")
click("Pause"); let held = time(); usleep(1_000_000); expect(time() == held && button("Play") != nil, "Pause holds it at \(held)")
if let bar = tree().first(where: { $0.role == "AXSlider" && $0.name == "Time" })?.frame {
    inFront {
        send("drag \(bar.minX + bar.width * 0.3) \(bar.midY) \(bar.minX + bar.width * 0.6) \(bar.midY)")
        let there = time(); expect(there != held && button("Pause") == nil, "the time line follows a drag: \(there)"); shoot("9-drag")
        send("drag \(bar.minX + bar.width * 0.6) \(bar.midY) \(bar.minX + bar.width * 0.2) \(bar.midY)"); expect(time() != there, "and back: \(time())")
    }
} else { expect(false, "the time line is a slider named Time") }
click("Go to 4:07"); expect(button("Stage data, Needs you") != nil && button("Answer") == nil, "a mark goes to its moment, where nothing can be answered")
click("Back to live"); expect(time() == now && button("Answer: Stage data") != nil, "Back to live")
expect(tree().contains { $0.name.contains("Payment builder asked at 3:48") && $0.name.contains("Yes, change them") }, "an answered question can be found, with its answer")

// All chats together.
let chats = ["New booking flow", "Visitor list redesign", "Faster search", "Release notes"]
let items = choose("All chats at work", in: "Chat: New booking flow", picture: "10-menu")
expect(chats.allSatisfy { c in items.contains { $0.name.hasPrefix(c) } }, "the menu has every chat: \(items.map(\.name))")
func lanes() -> [String] { tree().filter { $0.role == "AXButton" && $0.frame.minY > 250 }.compactMap { p in chats.first { p.name.hasPrefix($0 + ",") } } }
expect(lanes() == chats && button("4 chats at work") != nil && button("Show all finished") == nil, "each chat has a lane, in their order: \(lanes())"); shoot("11-chats")
expect(button("1 needs you") != nil && button("2 look stuck") != nil && button("10 working") != nil && button("13 finished") != nil, "the counts are those of all chats")
expect(tree().contains { $0.name.contains("Payment builder asked at 3:48") }, "marks in a lane can be found")
click("2 look stuck"); expect(button("2 look stuck")?.isOn == true && button("See why: Phone checker") != nil, "a count is chosen among all chats"); shoot("12-chats-count"); click("2 look stuck")
click("See why: Picture checker"); expect(panel() == "Picture checker" && button("Back to all chats at work") != nil, "See why opens the chat on its agent"); shoot("13-opened")
click("Back to all chats at work"); expect(lanes() == chats && panel() == nil, "back to all chats")
click("Visitor list redesign,"); expect(button("Chat: Visitor list redesign") != nil && button("List builder, ") != nil && panel() == nil, "a lane's name opens it full size"); click("Back to all chats at work")
let live = time(); click("Replay"); usleep(1_500_000); let past = time()
expect(past != live && button("Pause") != nil && lanes() == chats && button("Answer") == nil, "all chats replay together, and nothing can be answered: \(past)"); shoot("14-chats-replay"); click("Back to live")
stop(); start(); expect(button("4 chats at work") != nil || button("Chat: New booking flow") != nil, "after a restart the view opens")
_ = choose("Faster search", in: button("4 chats at work") != nil ? "4 chats at work" : "Chat: "); expect(button("Chat: Faster search") != nil && button("Back to all") == nil, "the menu leads to one chat"); shoot("15-one")
expect(!said().contains { $0.hasPrefix("action") }, "in all of it no action was asked for")
stop(); UserDefaults.standard.removePersistentDomain(forName: "NotchClicks")
print("branches-clicks: \(checks - fails)/\(checks) passed"); exit(fails == 0 ? 0 : 1)
