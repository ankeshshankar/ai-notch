import SwiftUI

/// The files an opened house's chat changed, on its ground floor; when there are more than fit, all of them a click away.
struct StreetFiles: View {
    let files: AgentsFiles.Answer
    /// Where the chat works: paths are shown from there.
    let folder: String?
    let name: String, ink: StreetInk, isBig: Bool, width: Double, most: Int
    @State private var showsAll = false

    static func key(_ a: AgentsFiles.Answer) -> String {
        switch a {
        case .reading: "reading"
        case .failed: "failed"
        case .unknown: "unknown"
        case .known(let all): all.map { "\($0.path) \($0.added) \($0.removed)" }.joined(separator: "\n")
        }
    }
    static let about = "The files this chat and its helpers changed with their edit tools, and the lines those edits added and removed. Changes made by a command (a script, a formatter) are not in here."

    var body: some View {
        let size = isBig ? 11.5 : 10.5, line: CGFloat = isBig ? 17 : 15
        VStack(alignment: .leading, spacing: 0) {
            if case .known(let all) = files, !all.isEmpty {
                let shown = all.count <= most ? all[...] : all.prefix(max(1, most - 1))
                ForEach(shown) { f in row(f, size).frame(height: line) }
                if all.count > shown.count {
                    Button { showsAll = true } label: { Text("\(all.count - shown.count) more files").font(StudioFont.system(isBig ? 12.5 : 11.5, 550)).foregroundStyle(ink.need).frame(height: line).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("All \(all.count) changed files of \(name)")
                        .popover(isPresented: $showsAll, arrowEdge: .bottom) { list(all) }
                }
            } else { Text(words).font(StudioFont.system(isBig ? 12.5 : 11.5, 400)).foregroundStyle(ink.what).lineLimit(2).help(Self.about) }
        }
        .frame(width: width, alignment: .leading)
    }
    private func row(_ f: AgentsFiles.File, _ size: Double) -> some View {
        let plus = "+\(f.added)", minus = "\u{2212}\(f.removed)", letters = Int(width / (StreetCardWords.cell * size)) - plus.count - minus.count - 3
        return HStack(spacing: 9) {
            Text(verbatim: Self.short(f.path, folder, room: letters, isBig: isBig)).foregroundStyle(ink.command).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Text(verbatim: plus).foregroundStyle(ink.good).fixedSize()
            Text(verbatim: minus).foregroundStyle(ink.bad).fixedSize()
        }
        .font(StudioFont.mono(size)).help(f.path)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(f.name), \(f.added) lines added, \(f.removed) removed")
    }
    private var words: String {
        switch files {
        case .known: "No files changed yet"
        case .failed: "Its changed files could not be read"
        case .reading: "Reading its files"
        case .unknown: ""
        }
    }

    private func list(_ all: [AgentsFiles.File]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) { Text("\(all.count) files changed").font(.dk(.row)).foregroundStyle(DK.ink1); InfoMark(text: Self.about) }.padding(.bottom, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(all) { f in
                        HStack(spacing: 10) {
                            Text(verbatim: Self.short(f.path, folder, room: 52, isBig: true)).foregroundStyle(DK.ink1).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            if f.isNew { Text("New").font(.dk(.rowSub)).foregroundStyle(DK.ink3).fixedSize() }
                            Text(verbatim: "+\(f.added)").foregroundStyle(DK.green).fixedSize()
                            Text(verbatim: "\u{2212}\(f.removed)").foregroundStyle(DK.red).fixedSize()
                        }
                        .font(StudioFont.mono(11.5)).frame(height: 24).help(f.path).accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(height: min(320, CGFloat(all.count) * 24))
        }
        .padding(16).frame(width: 500)
    }

    /// From the chat's folder, without "src/"; leading folders go first when it is too long. In a small window the name only.
    static func short(_ path: String, _ folder: String?, room: Int, isBig: Bool) -> String {
        var p = path
        if let folder, !folder.isEmpty, p.hasPrefix(folder + "/") { p = String(p.dropFirst(folder.count + 1)) }
        else if p.hasPrefix("/") { p = p.split(separator: "/").suffix(3).joined(separator: "/") }
        if p.hasPrefix("src/") { p = String(p.dropFirst(4)) }
        var parts = p.split(separator: "/")
        guard isBig else { return String(parts.last ?? "") }
        while parts.count > 1, parts.joined(separator: "/").count > room { parts.removeFirst() }
        return parts.joined(separator: "/")
    }
}
