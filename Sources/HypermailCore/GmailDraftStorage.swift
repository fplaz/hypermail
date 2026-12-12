import Foundation
import os

/// Drafts stored as real Gmail drafts, through the `users.drafts` API.
///
/// Gmail gives a draft a new message on every update, while the mailbox's threads only know message IDs. The
/// storage keeps a map from each draft's current message ID to its identity. Its own saves keep the map current,
/// `refreshIndex()` rebuilds it from `drafts.list`, and a lookup that misses rebuilds it once before giving up.
/// The app stores `knownDrafts` in its encrypted cache and hands them back through `remember(_:)` on launch.
public actor GmailDraftStorage: DraftStorage {
    public typealias Client = @Sendable () async throws -> GmailAPI

    private let sender: MailAddress
    private let client: Client
    /// Draft identities by their current message ID.
    private var index: [String: DraftIdentity] = [:]

    /// - Parameters:
    ///   - sender: The From address on saved drafts.
    ///   - client: The Gmail client to use for each call. It throws while the account needs reconnecting.
    public init(sender: MailAddress, client: @escaping Client) {
        self.sender = sender
        self.client = client
    }

    /// Every draft the storage knows, for the app's cache.
    public var knownDrafts: [DraftIdentity] { Array(index.values) }

    /// Adds drafts from an earlier session. Drafts the storage already knows keep their current entries.
    public func remember(_ drafts: [DraftIdentity]) {
        for draft in drafts where index[draft.messageID] == nil { index[draft.messageID] = draft }
    }

    /// Rebuilds the message-to-draft map from every page of `drafts.list`.
    /// - Returns: Every draft Gmail listed.
    @discardableResult
    public func refreshIndex() async throws -> [DraftIdentity] {
        let api = try await client()
        var drafts: [DraftIdentity] = []
        var next: String?
        repeat {
            let page = try await api.listDrafts(pageToken: next)
            drafts += page.drafts
            next = page.nextPage
        } while next != nil
        index = Dictionary(drafts.map { ($0.messageID, $0) }, uniquingKeysWith: { _, last in last })
        Logger.gmail.debug("Listed \(drafts.count, privacy: .public) Gmail drafts")
        return drafts
    }

    public func save(_ content: DraftContent, replacing existing: DraftIdentity?) async throws -> DraftIdentity {
        let api = try await client()
        let raw = content.outgoing(from: sender).raw()
        let identity: DraftIdentity
        do {
            if let existing {
                do {
                    identity = try await api.updateDraft(id: existing.draftID, raw: raw, threadID: content.threadID)
                } catch GmailError.http(404) {
                    // Sent or deleted elsewhere. The text is still being edited here, so keep it as a new draft.
                    Logger.gmail.notice("A draft was gone from Gmail; saving it as a new draft")
                    identity = try await api.createDraft(raw: raw, threadID: content.threadID)
                }
                forget(draftID: existing.draftID)
            } else {
                identity = try await api.createDraft(raw: raw, threadID: content.threadID)
            }
        } catch {
            Logger.gmail.error("Saving a Gmail draft failed: \(error.logSummary, privacy: .public)")
            throw error
        }
        index[identity.messageID] = identity
        return identity
    }

    public func load(messageID: String) async throws -> StoredDraft? {
        if index[messageID] == nil { try await refreshIndex() }
        guard let known = index[messageID] else { return nil }
        let detail: GmailDraftDetail
        do {
            detail = try await client().getDraft(id: known.draftID)
        } catch GmailError.http(404) {
            forget(draftID: known.draftID)
            return nil
        }
        index[messageID] = nil
        index[detail.identity.messageID] = detail.identity
        return StoredDraft(identity: detail.identity, content: DraftContent(detail))
    }

    public func delete(_ draft: DraftIdentity) async throws {
        do {
            try await client().deleteDraft(id: draft.draftID)
        } catch {
            Logger.gmail.error("Deleting a Gmail draft failed: \(error.logSummary, privacy: .public)")
            throw error
        }
        forget(draftID: draft.draftID)
    }

    public func send(_ message: OutgoingMessage, threadID: String?, draft: DraftIdentity?) async throws -> String? {
        let api = try await client()
        let kind = threadID == nil ? "message" : "reply"
        let recipients = message.to.count + message.cc.count + message.bcc.count
        let started = Date()
        Logger.gmail.info("Sending a \(kind, privacy: .public) to \(recipients, privacy: .public) recipients")
        let raw = message.raw()
        do {
            var sent: GmailSentMessage?
            if let draft {
                do {
                    sent = try await api.sendDraft(id: draft.draftID, raw: raw, threadID: threadID)
                } catch GmailError.http(404) {
                    // Deleted or sent elsewhere: send the message on its own rather than lose it.
                    Logger.gmail.notice("A draft was gone from Gmail; sending its message without it")
                }
                forget(draftID: draft.draftID)
            }
            let delivered: GmailSentMessage
            if let sent {
                delivered = sent
            } else {
                delivered = try await api.send(raw: raw, threadID: threadID)
            }
            Logger.gmail.info(
                """
                Sent a \(kind, privacy: .public) in \(-started.timeIntervalSinceNow, format: .fixed(precision: 2), privacy: .public)s: \
                message \(delivered.id, privacy: .private)
                """)
            return delivered.id
        } catch {
            Logger.gmail.error("Sending a \(kind, privacy: .public) failed: \(error.logSummary, privacy: .public)")
            throw error
        }
    }

    private func forget(draftID: String) {
        index = index.filter { $0.value.draftID != draftID }
    }
}

extension DraftContent {
    /// A Gmail draft's fields as editor content. A draft that answers a message (In-Reply-To or References) is a
    /// reply in its thread; any other draft is a new message, with no `threadID`.
    init(_ draft: GmailDraftDetail) {
        let inReplyTo = MIMEHeader.messageID(draft.inReplyTo)
        var references = MIMEHeader.messageIDs(in: MIMEHeader.clean(draft.references ?? ""))
        if let inReplyTo, !references.contains(inReplyTo) { references.append(inReplyTo) }
        self.init(
            to: draft.to, cc: draft.cc, bcc: draft.bcc, subject: draft.subject, body: draft.body,
            threadID: references.isEmpty ? nil : draft.identity.threadID, inReplyTo: inReplyTo ?? references.last,
            references: references)
    }
}
