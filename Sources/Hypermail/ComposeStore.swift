import Foundation
import Observation
import os

#if SWIFT_PACKAGE
import HypermailCore
#endif

/// A text field in the compose pane or the inline reply.
enum EditorField: Hashable {
    case to, cc, bcc, subject, body
}

/// The new-message pane and the inline reply: their drafts, and sending them through Gmail.
@MainActor
@Observable
final class ComposeStore {
    enum PaneMode: Hashable {
        case minimized, normal, expanded
    }

    enum Target: Hashable {
        case message, reply
    }

    struct Message: Equatable {
        let id = UUID()
        var to = ""
        var cc = ""
        var bcc = ""
        var subject = ""
        var body = ""
        var showsCopies = false
        var mode = PaneMode.normal
        var isSending = false
        var error: String?

        var isEmpty: Bool { [to, cc, bcc, subject, body].allSatisfy(\.isBlank) }
    }

    struct Reply: Equatable {
        let id = UUID()
        let threadID: String
        var messageID: String
        var all: Bool
        var to: String
        var cc: String
        var subject: String
        var inReplyTo: String?
        var references: [String]
        var body = ""
        var isSending = false
        var error: String?

        var isEmpty: Bool { body.isBlank }
    }

    var message: Message?
    var reply: Reply?
    /// Bumped when a reply opens or changes, so the reader scrolls it into view.
    private(set) var replyScrollRequest = 0

    @ObservationIgnored private let mailbox: MailboxStore

    init(mailbox: MailboxStore) {
        self.mailbox = mailbox
    }

    // MARK: New message

    /// Opens the pane, or restores the one already open. Returns the field that should take focus.
    func openMessage() -> EditorField {
        if message == nil { message = Message() }
        if message?.mode == .minimized { message?.mode = .normal }
        return message?.to.isBlank == false ? .body : .to
    }

    func minimize() { message?.mode = .minimized }
    func restore() { if message?.mode == .minimized { message?.mode = .normal } }
    func toggleExpanded() {
        // Read the mode before writing: `message?.mode = message?.mode …` reads `message` while it's being
        // modified, which Swift's exclusivity check traps on.
        guard let mode = message?.mode else { return }
        message?.mode = mode == .expanded ? .normal : .expanded
    }
    func discardMessage() { message = nil }

    /// Edits the pane's draft, but only while it's still draft `id`. A view that outlives its draft changes nothing.
    func updateMessage(_ id: UUID, _ change: (inout Message) -> Void) {
        guard var draft = message, draft.id == id else { return }
        change(&draft)
        if draft != message { message = draft }
    }

    // MARK: Reply

    /// Opens an inline reply to `original`, or updates the open one when switching between Reply and Reply All.
    /// Returns false, changing nothing, when an unsent reply in another conversation would be lost.
    func startReply(to original: MailMessage, in thread: MailThread, all: Bool, replacing: Bool = false) -> Bool {
        if let reply, reply.threadID != thread.id, !reply.isEmpty, !replacing { return false }
        var next: Reply
        if var current = reply, current.threadID == thread.id {
            // A reply with text stays attached to the message it answers.
            if current.isEmpty { current.messageID = original.id }
            current.all = all
            current.error = nil
            next = current
        } else {
            next = Reply(
                threadID: thread.id, messageID: original.id, all: all, to: "", cc: "", subject: "", inReplyTo: nil,
                references: [])
        }
        let target = thread.messages.first { $0.id == next.messageID } ?? original
        let draft = ReplyDraft(replyingTo: target, in: thread, all: all, ownAddress: mailbox.ownAddress)
        next.to = draft.to.joined(separator: ", ")
        next.cc = draft.cc.joined(separator: ", ")
        next.subject = draft.subject
        next.inReplyTo = draft.inReplyTo
        next.references = draft.references
        reply = next
        replyScrollRequest += 1
        return true
    }

    func discardReply() { reply = nil }

    /// Edits the inline reply, but only while it's still draft `id`. A view that outlives its draft changes nothing.
    func updateReply(_ id: UUID, _ change: (inout Reply) -> Void) {
        guard var draft = reply, draft.id == id else { return }
        change(&draft)
        if draft != reply { reply = draft }
    }

    /// Drops an empty reply once its conversation closes. A reply with text stays until it's sent or discarded.
    func threadChanged(to id: String?) {
        if let reply, reply.threadID != id, reply.isEmpty { self.reply = nil }
    }

    func reset() {
        message = nil
        reply = nil
    }

    func isSending(_ target: Target) -> Bool {
        switch target {
        case .message: message?.isSending == true
        case .reply: reply?.isSending == true
        }
    }

    // MARK: Sending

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
            _ = try await deliver(outgoing, threadID: nil, kind: "message")
            guard message?.id == draft.id else { return }
            message = nil
            finish()
        } catch {
            guard message?.id == draft.id else { return }
            message?.isSending = false
            message?.error = Self.describe(error)
        }
    }

    /// Sends the inline reply and returns the new message's ID, so the reader can expand it.
    func sendReply() async -> String? {
        guard let draft = reply, !draft.isSending else { return nil }
        let thread = mailbox.thread(draft.threadID)
        let original = thread?.messages.first { $0.id == draft.messageID }
        let body = original.map { ReplyDraft.body(draft.body, quoting: mailbox.bodies[$0.id], from: $0) } ?? draft.body
        let outgoing: OutgoingMessage
        do {
            outgoing = try OutgoingMessage(
                from: MailAddress(address: mailbox.ownAddress ?? ""), to: MailAddress.field(draft.to),
                cc: MailAddress.field(draft.cc), subject: draft.subject, body: body,
                inReplyTo: draft.inReplyTo, references: draft.references)
        } catch {
            reply?.error = Self.describe(error)
            return nil
        }
        reply?.isSending = true
        reply?.error = nil
        do {
            var sentID = try await deliver(outgoing, threadID: draft.threadID, kind: "reply")
            guard reply?.id == draft.id else { return sentID }
            reply = nil
            if mailbox.isDemo {
                let sent = SampleMailbox.sentMessage(
                    to: outgoing.to.map(\.address), cc: outgoing.cc.map(\.address), subject: outgoing.subject,
                    body: body)
                mailbox.appendSampleMessage(sent, body: body, to: draft.threadID)
                sentID = sent.id
            }
            finish()
            return sentID
        } catch {
            guard reply?.id == draft.id else { return nil }
            reply?.isSending = false
            reply?.error = Self.describe(error)
            return nil
        }
    }

    private func finish() {
        mailbox.post("Message sent.")
        guard !mailbox.isDemo else { return }
        Task { await mailbox.refresh() }
    }

    /// Sends through Gmail, or pretends to in the sample mailbox. Returns Gmail's ID for the sent message.
    private func deliver(_ outgoing: OutgoingMessage, threadID: String?, kind: String) async throws -> String? {
        let recipients = outgoing.to.count + outgoing.cc.count + outgoing.bcc.count
        if mailbox.isDemo {
            Logger.compose.info("Simulating a \(kind, privacy: .public) send in the sample mailbox")
            try await Task.sleep(for: .milliseconds(450))
            return nil
        }
        guard let api = mailbox.gmail else { throw GmailError.needsSignIn }
        let started = Date()
        Logger.compose.info("Sending a \(kind, privacy: .public) to \(recipients, privacy: .public) recipients")
        do {
            let sent = try await api.send(raw: outgoing.raw(), threadID: threadID)
            Logger.compose.info(
                """
                Sent a \(kind, privacy: .public) in \(-started.timeIntervalSinceNow, format: .fixed(precision: 2), privacy: .public)s: \
                message \(sent.id, privacy: .private)
                """)
            return sent.id
        } catch {
            Logger.compose.error("Sending a \(kind, privacy: .public) failed: \(error.logSummary, privacy: .public)")
            throw error
        }
    }

    private static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "Gmail couldn’t send this message. Try again."
    }
}

extension String {
    fileprivate var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
