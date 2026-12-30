import Foundation
import NotchCore

/// Whether a finished review is worth a notification and its sound. A pull request is reviewed again for each
/// new commit, and most of those runs say the same thing: they show in the notch and stay silent.
public enum ReviewNews {
    /// The result the pull request had before `record`: the newest finished one of any commit, an earlier run of the
    /// same commit included. Asked before `record` is saved as done. Reviews for me only are never told, so never count.
    public static func previous(to record: ReviewRecord, in ledger: ReviewLedger) -> ReviewRecord? {
        (Array(ledger.records.values) + Array((ledger.lastDone ?? [:]).values))
            .filter { $0.key == record.key && $0.phase == .done && $0.own != true }
            .max { ($0.finishedAt ?? 0) < ($1.finishedAt ?? 0) }
    }

    /// The first result is news; a later one when its verdict or its findings that must or should be fixed changed, or new
    /// replies came. Nits and unverified findings come and go with every run, so they are no change.
    public static func isNews(_ record: ReviewRecord, previous: ReviewRecord?, newReplies: Int) -> Bool {
        guard let previous else { return true }
        return newReplies > 0 || record.verdict != previous.verdict
            || record.findings?.blocking != previous.findings?.blocking || record.findings?.shouldFix != previous.findings?.shouldFix
    }

    /// Replies of others I have not seen that were written after `previous` finished.
    public static func newReplies(_ threads: [ReplyThread], seen: Set<Int>, since previous: ReviewRecord?) -> Int {
        let start = previous?.finishedAt ?? 0
        return threads.reduce(0) { $0 + $1.replies.filter { !$0.byMe && !seen.contains($0.id) && (ISODate.seconds($0.createdOn) ?? 0) > start }.count }
    }
}
