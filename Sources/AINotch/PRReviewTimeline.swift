import AppKit
import ReviewCore
import SwiftUI

// The review's conversation: Claude's review as the first message, the suggested comment cards,
// then the exchange, with a composer at the bottom and "Post N comments" above it.

// MARK: Markdown

/// Markdown for the chat: headings, lists, code blocks, rules and inline marks (bold, italic,
/// code, links). Anything else shows as text.
struct PRMarkdownView: View {
    var text: String
    var font: Font = .body

    private enum Block: Identifiable {
        case paragraph(String), heading(String, Int), bullet(String, Int, String), code(String), rule
        var id: String {
            switch self {
            case .paragraph(let t): return "p" + t
            case .heading(let t, _): return "h" + t
            case .bullet(let t, let i, let m): return "b\(i)\(m)" + t
            case .code(let t): return "c" + t
            case .rule: return "r"
            }
        }
    }

    private var blocks: [(Int, Block)] { parse(text).enumerated().map { ($0.offset, $0.element) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(blocks, id: \.0) { _, block in
                switch block {
                case .paragraph(let t): inline(t)
                case .heading(let t, let level): inline(t).font(level <= 1 ? .title3.weight(.semibold) : .headline)
                case .bullet(let t, let indent, let marker):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(marker).font(font).foregroundStyle(Color.secondary)
                        inline(t)
                    }
                    .padding(.leading, CGFloat(indent) * 14)
                case .code(let t):
                    Text(t).font(.body.monospaced()).foregroundStyle(.primary)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                case .rule: Divider()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inline(_ source: String) -> some View {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let attributed = (try? AttributedString(markdown: source, options: options)) ?? AttributedString(source)
        return Text(attributed).font(font).foregroundStyle(.primary)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }

    private func parse(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var code: [String]?
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
        }
        for raw in text.components(separatedBy: "\n") {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if code != nil {
                if trimmed.hasPrefix("```") { blocks.append(.code(code!.joined(separator: "\n"))); code = nil } else { code?.append(raw) }
                continue
            }
            if trimmed.hasPrefix("```") { flush(); code = []; continue }
            if trimmed.isEmpty { flush(); continue }
            if trimmed == "---" || trimmed == "***" { flush(); blocks.append(.rule); continue }
            if let hashes = trimmed.prefix(while: { $0 == "#" }) as Substring?, !hashes.isEmpty, hashes.count <= 6, trimmed.dropFirst(hashes.count).first == " " {
                flush(); blocks.append(.heading(String(trimmed.dropFirst(hashes.count + 1)), hashes.count)); continue
            }
            let indent = raw.prefix(while: { $0 == " " }).count / 2
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                flush(); blocks.append(.bullet(String(trimmed.dropFirst(2)), indent, "•")); continue
            }
            if let range = trimmed.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) {
                flush(); blocks.append(.bullet(String(trimmed[range.upperBound...]), indent, String(trimmed[..<range.upperBound]).trimmingCharacters(in: .whitespaces))); continue
            }
            paragraph.append(trimmed)
        }
        if let code { blocks.append(.code(code.joined(separator: "\n"))) }
        flush()
        return blocks
    }
}

