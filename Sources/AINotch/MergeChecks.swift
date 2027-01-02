import SwiftUI

/// Whether a pull request can merge, in its Branch panel: Bitbucket's own checks, read once when the panel opens.
struct MergeChecksLine: View {
    let pr: PullRequest
    weak var reviews: ReviewStore?
    @State private var found = Found.reading

    enum Found: Equatable { case reading, read(PRMergeability), unread }

    var body: some View {
        let (text, color) = Self.words(found)
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("Merge").foregroundStyle(PageInk.quiet).frame(width: 90, alignment: .leading)
            Text(text).foregroundStyle(color).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .font(.page(13)).accessibilityElement(children: .combine)
        .task(id: pr.id) {
            found = .reading
            let answer = await reviews?.mergeability(for: pr)
            if !Task.isCancelled { found = answer.map { .read($0) } ?? .unread }
        }
    }

    static func words(_ found: Found) -> (String, Color) {
        switch found {
        case .reading: ("Checking", PageInk.quiet)
        case .unread: ("Bitbucket did not say", PageInk.quiet)
        case .read(let m) where m.checks.isEmpty: ("No checks reported", PageInk.quiet)
        case .read(let m) where m.canMerge: ("Ready to merge", PageInk.row)
        case .read(let m) where m.blocking.isEmpty: ("Bitbucket is still working it out", PageInk.quiet)
        // "minimum_approvals": "minimum approvals".
        case .read(let m): ("Blocked by " + m.blocking.map { $0.name.replacing("_", with: " ") }.joined(separator: ", "), PageInk.need)
        }
    }
}
