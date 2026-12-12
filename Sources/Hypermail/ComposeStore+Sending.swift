import Foundation

#if SWIFT_PACKAGE
import HypermailCore
#endif

/// Sending the pane's message and the inline replies, through their drafts' storage.
extension ComposeStore {
    func sendMessage() async {
        guard let draft = message, !draft.isSending else { return }
        let outgoing: OutgoingMessage
        do {
            outgoing = try OutgoingMessage(
                from: MailAddress(address: mailbox.ownAddress ?? ""), to: MailAddress.field(draft.to),
                cc: MailAddress.field(draft.cc), bcc: MailAddress.field(draft.bcc),
                subject: draft.subject.trimmingCharacters(in: .whitespacesAndNewlines), body: draft.body)
        } catch {
            message?.error = Self.describe(error)
            return
        }
        message?.isSending = true
        message?.error = nil
        do {
            let sent = try await drafts.send(draft.key, outgoing, threadID: nil)
            _ = mailbox.showSampleSent(outgoing, body: draft.body, in: sent.draftThreadID)
            if message?.id == draft.id { message = nil }
            finish()
        } catch {
            guard message?.id == draft.id else { return }
            message?.isSending = false
            message?.error = Self.describe(error)
        }
    }

    /// Sends a conversation's reply and returns the new message's ID, so the reader can expand it.
    func sendReply(in threadID: String) async -> String? {
        guard let draft = replies[threadID], !draft.isSending else { return nil }
        let original = mailbox.thread(threadID)?.conversation.first { $0.id == draft.messageID }
        let body = original.map { ReplyDraft.body(draft.body, quoting: mailbox.bodies[$0.id], from: $0) } ?? draft.body
        let outgoing: OutgoingMessage
        do {
            outgoing = try OutgoingMessage(
                from: MailAddress(address: mailbox.ownAddress ?? ""), to: MailAddress.field(draft.to),
                cc: MailAddress.field(draft.cc), bcc: MailAddress.field(draft.bcc), subject: draft.subject,
                body: body, inReplyTo: draft.inReplyTo, references: draft.references)
        } catch {
            replies[threadID]?.error = Self.describe(error)
            return nil
        }
        replies[threadID]?.isSending = true
        replies[threadID]?.error = nil
        do {
            let sent = try await drafts.send(draft.key, outgoing, threadID: threadID)
            if replies[threadID]?.id == draft.id { replies[threadID] = nil }
            let shownID = mailbox.showSampleSent(outgoing, body: body, in: threadID)
            finish()
            return shownID ?? sent.id
        } catch {
            guard replies[threadID]?.id == draft.id else { return nil }
            replies[threadID]?.isSending = false
            replies[threadID]?.error = Self.describe(error)
            return nil
        }
    }

    private func finish() {
        mailbox.post("Message sent.")
        guard !mailbox.isDemo else { return }
        Task { await mailbox.refresh() }
    }

    private static func describe(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "Gmail couldn’t send this message. Try again."
    }
}
