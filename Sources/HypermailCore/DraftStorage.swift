import Foundation

/// Where a saved draft lives in its storage.
public struct DraftIdentity: Hashable, Sendable, Codable {
    /// The storage's ID for the draft. It stays the same across updates (Gmail: the draft resource's `id`).
    public let draftID: String
    /// The message that holds the draft's current content. It matches the DRAFT-labelled `MailMessage` a sync puts
    /// in `threadID`. Gmail gives the draft a new message, with a new ID, on every update.
    public let messageID: String
    /// The thread the draft's message is in: the conversation, for a reply, or the draft's own thread, for a new
    /// message.
    public let threadID: String

    public init(draftID: String, messageID: String, threadID: String) {
        self.draftID = draftID
        self.messageID = messageID
        self.threadID = threadID
    }
}

/// A draft's identity and full content, as its storage returns it.
public struct StoredDraft: Hashable, Sendable {
    public let identity: DraftIdentity
    public let content: DraftContent

    public init(identity: DraftIdentity, content: DraftContent) {
        self.identity = identity
        self.content = content
    }
}

/// Saves, loads, deletes, and sends drafts for one signed-in mailbox (or the sample mailbox).
///
/// The app calls this from the main actor, one draft at a time: it never runs two saves of the same draft at once,
/// and it waits for a draft's save to finish before deleting or sending it. Saves of different drafts may overlap.
///
/// The storage only talks to its backend. The app mirrors every result into its local threads itself, as a
/// DRAFT-labelled `MailMessage` (`DraftContent.message(id:sender:date:)`) in `DraftIdentity.threadID`, so drafts show in
/// the Drafts view and the list right away. Once a later sync delivers the same message ID, the synced copy replaces
/// the mirrored one.
///
/// Implementations: `GmailDraftStorage` (a signed-in account's real Gmail drafts) and `LocalDraftStorage` (the
/// sample mailbox, in memory). `GmailDraftStorage` maps onto the `users.drafts` API:
/// - `save` with no `existing` draft: `drafts.create`. With one: `drafts.update` on `existing.draftID`, or
///   `drafts.create` when Gmail no longer has it (404: sent or deleted elsewhere). It sends `content.outgoing(from:)`
///   as `raw`, with `threadId` set for a reply, and returns the draft's `id`, its new `message.id`, and its
///   `message.threadId`. A new message's draft may land in a different thread after an update.
/// - `load`: maps `messageID` to a draft ID (rebuilding the map from `drafts.list` on a miss), then reads it with
///   `drafts.get`. A quoted original Gmail added on the web is left out of the body. Returns nil when there's no
///   such draft. The returned identity can carry a newer message ID than `messageID`, if the draft changed since.
/// - `delete`: `drafts.delete`. A 404 counts as success.
/// - `send` with a draft: `drafts.send` with the final message, so the draft is consumed; `messages.send` without
///   a draft, or when the draft is gone (404).
public protocol DraftStorage: Sendable {
    /// Creates a draft when `existing` is nil, and otherwise replaces that draft's content.
    /// - Returns: The draft's identity after the save. Its `messageID` may differ from `existing.messageID`.
    func save(_ content: DraftContent, replacing existing: DraftIdentity?) async throws -> DraftIdentity

    /// The draft whose current message is `messageID`, or nil when the storage has no such draft.
    func load(messageID: String) async throws -> StoredDraft?

    /// Deletes a draft. Deleting a draft that's already gone succeeds.
    func delete(_ draft: DraftIdentity) async throws

    /// Sends `message`, which replaces the draft's saved content (a reply's message adds the quoted original), and
    /// removes the draft. Without a draft, it sends `message` on its own. `threadID` keeps a reply in its
    /// conversation; it's nil for a new message.
    /// - Returns: The sent message's ID, or nil when the storage only simulates sending.
    func send(_ message: OutgoingMessage, threadID: String?, draft: DraftIdentity?) async throws -> String?
}

/// Drafts kept in memory, which deliver through `deliver` when sent.
///
/// Updates give the draft a new message ID, as Gmail does, so callers exercise the same paths as with Gmail.
public actor LocalDraftStorage: DraftStorage {
    public typealias Deliver = @Sendable (OutgoingMessage, _ threadID: String?) async throws -> String?

    private var drafts: [String: StoredDraft]
    private let prefix: String
    private let deliver: Deliver

    /// - Parameters:
    ///   - drafts: Drafts the storage starts with.
    ///   - prefix: Starts every ID the storage makes, to keep them apart from real ones.
    public init(drafts: [StoredDraft] = [], prefix: String = "local", deliver: @escaping Deliver) {
        self.drafts = Dictionary(drafts.map { ($0.identity.draftID, $0) }, uniquingKeysWith: { _, last in last })
        self.prefix = prefix
        self.deliver = deliver
    }

    public func save(_ content: DraftContent, replacing existing: DraftIdentity?) async throws -> DraftIdentity {
        let previous = existing.flatMap { drafts[$0.draftID]?.identity }
        let identity = DraftIdentity(
            draftID: previous?.draftID ?? makeID("draft"), messageID: makeID("draft-message"),
            threadID: previous?.threadID ?? content.threadID ?? makeID("draft-thread"))
        drafts[identity.draftID] = StoredDraft(identity: identity, content: content)
        return identity
    }

    public func load(messageID: String) async throws -> StoredDraft? {
        drafts.values.first { $0.identity.messageID == messageID }
    }

    public func delete(_ draft: DraftIdentity) async throws {
        drafts[draft.draftID] = nil
    }

    public func send(_ message: OutgoingMessage, threadID: String?, draft: DraftIdentity?) async throws -> String? {
        let sentID = try await deliver(message, threadID)
        if let draft { drafts[draft.draftID] = nil }
        return sentID
    }

    private func makeID(_ kind: String) -> String {
        "\(prefix)-\(kind)-\(UUID().uuidString.lowercased())"
    }
}

/// The saves of one draft: at most one at a time, and only the latest content once that one finishes.
///
/// Typing schedules many saves. While one runs, newer content waits here, and each newer edit replaces the waiting
/// one, so the storage sees the first and the latest content, never the edits in between. Content whose save failed
/// stays here as `unsaved` until a later save replaces it, so it's never lost while the app runs.
public struct DraftSaveQueue<Content: Equatable & Sendable>: Sendable {
    /// The content the storage last confirmed.
    public private(set) var saved: Content?
    /// The content being saved now.
    public private(set) var saving: Content?
    /// The newest content, waiting for the save in flight to finish.
    public private(set) var pending: Content?
    /// The newest content, when its save failed and nothing newer has been saved since.
    public private(set) var unsaved: Content?

    public init(saved: Content? = nil) {
        self.saved = saved
    }

    /// The newest content the queue knows: waiting, being saved, unsaved after a failure, or saved.
    public var latest: Content? { pending ?? saving ?? unsaved ?? saved }
    public var isSaving: Bool { saving != nil }

    /// Asks to save `content`.
    /// - Returns: `content` when its save should start now. Nil when it's already saved, or when it waits for the
    ///   save in flight.
    public mutating func request(_ content: Content) -> Content? {
        if let saving {
            pending = content == saving ? nil : content
            return nil
        }
        unsaved = nil
        guard content != saved else { return nil }
        saving = content
        return content
    }

    /// Ends the save in flight.
    /// - Returns: The content to save next, when newer content arrived during the save.
    public mutating func finish(succeeded: Bool) -> Content? {
        if succeeded {
            saved = saving
        } else if pending == nil {
            unsaved = saving
        }
        saving = nil
        guard let next = pending else { return nil }
        pending = nil
        return request(next)
    }

    /// Asks to save the content whose save failed again.
    /// - Returns: That content, when its save should start now.
    public mutating func retry() -> Content? {
        guard saving == nil, let unsaved else { return nil }
        return request(unsaved)
    }

    /// Forgets the waiting and unsaved content, for a draft that's being deleted or sent.
    public mutating func dropPending() {
        pending = nil
        unsaved = nil
    }
}
