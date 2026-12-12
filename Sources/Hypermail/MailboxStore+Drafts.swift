import Foundation
import os

#if SWIFT_PACKAGE
import HypermailCore
#endif

/// Drafts in the local threads. A saved draft shows as a DRAFT-labelled message in its thread, as a Gmail sync
/// delivers it, so the Drafts view and the list's draft marker work the same for Gmail and the sample mailbox.
///
/// Gmail drafts reach the threads two ways: syncs deliver the DRAFT messages Gmail has (including drafts made on
/// the web or the phone), and `showDraft` mirrors each save from this Mac at once. Every save replaces the draft's
/// message, so `draftGuard` records each local change and the syncs pass what they fetched through it: a sync that
/// started before a save can't bring back the replaced message or drop the new one.
extension MailboxStore {
    /// The From header on drafts saved from this Mac.
    private var draftSender: String { isDemo ? SampleMailbox.owner : ownAddress ?? "" }

    /// The signed-in account's Gmail draft storage, made once per account. It reaches Gmail through `gmail`, so it
    /// keeps working across a reconnect.
    func gmailDraftStorage() -> GmailDraftStorage {
        if let gmailDrafts { return gmailDrafts }
        let storage = GmailDraftStorage(sender: MailAddress(address: ownAddress ?? "")) { [weak self] in
            guard let api = await self?.gmail else { throw GmailError.needsSignIn }
            return api
        }
        gmailDrafts = storage
        return storage
    }

    /// Rebuilds the map from Gmail draft messages to draft IDs from `drafts.list`.
    /// - Returns: The message IDs of every listed draft, or nil when listing failed or there's no Gmail account.
    func refreshDraftIndex() async -> Set<String>? {
        guard let storage = gmailDrafts else { return nil }
        do {
            return Set(try await storage.refreshIndex().map(\.messageID))
        } catch {
            Logger.sync.error("Couldn’t list Gmail drafts: \(error.logSummary, privacy: .public)")
            return nil
        }
    }

    /// Shows a saved draft in its thread, creating the thread for a new message, in place of the messages that
    /// showed the draft before this save.
    func showDraft(_ identity: DraftIdentity, content: DraftContent, replacing previousMessageIDs: Set<String>) {
        let message = content.message(id: identity.messageID, sender: draftSender, date: Date())
        draftGuard.saved(message, in: identity.threadID, replacing: previousMessageIDs)
        editLocalMail { threads, bodies in
            for id in previousMessageIDs { Self.remove(id, from: &threads, bodies: &bodies) }
            Self.remove(message.id, from: &threads, bodies: &bodies)
            var thread = threads[identity.threadID] ?? MailThread(id: identity.threadID, messages: [])
            thread.messages.append(message)
            threads[identity.threadID] = thread
            bodies[message.id] = content.body
        }
    }

    /// Takes a deleted or sent draft's message out of its thread, and the thread too if nothing else is in it.
    func removeDraftMessage(_ messageID: String) {
        draftGuard.removed(messageID)
        editLocalMail { threads, bodies in Self.remove(messageID, from: &threads, bodies: &bodies) }
    }

    /// Shows a message sent from the sample mailbox, which has no Gmail account to sync it from: in its
    /// conversation, in the thread its draft was saved in, or in a new thread.
    /// - Returns: The sent message's ID, or nil outside the sample mailbox.
    func showSampleSent(_ outgoing: OutgoingMessage, body: String, in threadID: String?) -> String? {
        guard isDemo else { return nil }
        let sent = SampleMailbox.sentMessage(
            to: outgoing.to.map(\.address), cc: outgoing.cc.map(\.address), subject: outgoing.subject, body: body)
        let id = threadID ?? "sample-sent-thread-\(UUID().uuidString)"
        editLocalMail { threads, bodies in
            var thread = threads[id] ?? MailThread(id: id, messages: [])
            thread.messages.append(sent)
            threads[id] = thread
            bodies[sent.id] = body
        }
        return sent.id
    }

    private static func remove(
        _ messageID: String, from threads: inout [String: MailThread], bodies: inout [String: String]
    ) {
        bodies[messageID] = nil
        guard let thread = threads.values.first(where: { $0.messages.contains { $0.id == messageID } }) else { return }
        var updated = thread
        updated.messages.removeAll { $0.id == messageID }
        threads[thread.id] = updated.messages.isEmpty ? nil : updated
    }
}
