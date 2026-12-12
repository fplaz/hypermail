import Foundation

/// Keeps a sync that started before a local draft change from undoing it.
///
/// Every Gmail draft save deletes the draft's message and creates a new one with a new ID. The app shows the new
/// message as soon as the save returns, but a sync (incremental, full, or a page load) that fetched the thread
/// before the save still holds the old message and not the new one. Merging that result as is would bring back the
/// old draft and drop the new one until the next sync.
///
/// The guard counts local draft changes. A sync reads `mark` when it starts, and passes it back with what it
/// fetched:
/// - Messages this Mac replaced or deleted are always removed from fetched threads. Gmail never reuses a message
///   ID, so any copy of one is stale.
/// - A message this Mac saved after `mark` is put back into its fetched thread when the thread doesn't have it yet.
/// - A message saved before `mark` and missing from its fetched thread was deleted or sent elsewhere, so the guard
///   stops protecting it.
/// - A message a sync delivers is confirmed, and the guard forgets it.
public struct DraftSyncGuard: Sendable {
    private struct Pending: Sendable {
        let message: MailMessage
        let threadID: String
        let revision: Int
    }

    private var revision = 0
    /// Draft messages saved from this Mac that no sync has delivered yet, by message ID.
    private var pending: [String: Pending] = [:]
    /// Draft messages this Mac replaced or deleted, with the revision that did it.
    private var superseded: [String: Int] = [:]
    /// Superseded IDs are tiny and only matter while a stale fetch might still return; keep the newest ones.
    private static let supersededLimit = 2_000

    public init() {}

    /// The point a sync starts from. Pass it to `reconcile` and the other methods with that sync's results.
    public var mark: Int { revision }

    /// Threads holding a draft saved from this Mac that no sync has delivered yet.
    public var pendingThreadIDs: Set<String> { Set(pending.values.map(\.threadID)) }

    /// Records a draft saved from this Mac: `message` in `threadID`, replacing the messages in `previous`.
    public mutating func saved(_ message: MailMessage, in threadID: String, replacing previous: Set<String>) {
        revision += 1
        for id in previous where id != message.id { supersede(id) }
        pending[message.id] = Pending(message: message, threadID: threadID, revision: revision)
    }

    /// Records a draft message this Mac deleted or sent.
    public mutating func removed(_ messageID: String) {
        revision += 1
        supersede(messageID)
    }

    /// Whether `messageID` is a draft this Mac replaced or deleted.
    public func isSuperseded(_ messageID: String) -> Bool { superseded[messageID] != nil }

    /// Threads a sync fetched, corrected for the local draft changes it can't have seen.
    ///
    /// A thread left with no messages is dropped from the result, so it doesn't replace the local copy.
    public mutating func reconcile(_ threads: [MailThread], since mark: Int) -> [MailThread] {
        let delivered = Set(threads.flatMap { $0.messages.map(\.id) })
        for id in pending.keys where delivered.contains(id) { pending[id] = nil }
        return threads.compactMap { thread in
            var messages = thread.messages.filter { superseded[$0.id] == nil }
            for draft in pending.values where draft.threadID == thread.id {
                if draft.revision > mark {
                    messages.append(draft.message)
                } else {
                    pending[draft.message.id] = nil
                }
            }
            guard !messages.isEmpty else { return nil }
            if messages == thread.messages { return thread }
            return MailThread(id: thread.id, messages: messages, gmailHistoryID: thread.gmailHistoryID)
        }
    }

    /// Whether a thread a sync reported missing has to stay, because a draft was saved into it after `mark`.
    public func keepsMissingThread(_ threadID: String, since mark: Int) -> Bool {
        pending.values.contains { $0.threadID == threadID && $0.revision > mark }
    }

    /// Applies a full `drafts.list` that started at `mark`: a draft saved before then that isn't listed was
    /// deleted or sent elsewhere, so it's no longer protected.
    public mutating func confirmListed(_ messageIDs: Set<String>, since mark: Int) {
        pending = pending.filter { id, draft in draft.revision > mark || messageIDs.contains(id) }
    }

    private mutating func supersede(_ id: String) {
        pending[id] = nil
        superseded[id] = revision
        guard superseded.count > Self.supersededLimit else { return }
        let oldest = superseded.sorted { $0.value < $1.value }.prefix(superseded.count - Self.supersededLimit)
        for (id, _) in oldest { superseded[id] = nil }
    }
}
