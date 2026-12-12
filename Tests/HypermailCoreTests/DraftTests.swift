import Foundation
import Testing

@testable import HypermailCore

@Suite("Drafts in threads")
struct DraftThreadTests {
    @Test("A reply draft doesn't count as the thread's latest message")
    func latestIgnoresDrafts() {
        let thread = MailThread(
            id: "t",
            messages: [
                message("first", labels: ["INBOX", "UNREAD"], date: 10),
                message("draft", labels: ["DRAFT"], date: 30),
                message("second", labels: ["INBOX"], date: 20)
            ])
        #expect(thread.latest?.id == "second")
        #expect(thread.summary?.id == "second")
        #expect(thread.conversation.map(\.id) == ["first", "second"])
        #expect(thread.draftMessages.map(\.id) == ["draft"])
        #expect(thread.hasDraft)
        #expect(!thread.isDraftOnly)
        #expect(thread.replyDraft?.id == "draft")
        #expect(thread.initialMessageID == "first")
        #expect(thread.listSender == "Sender")
        #expect(MailboxView.drafts.includes(thread))
        #expect(MailboxView.inbox(.other).includes(thread))
    }

    @Test("Drafts never make a thread unread")
    func unreadIgnoresDrafts() {
        let thread = MailThread(
            id: "t",
            messages: [message("read", labels: ["INBOX"], date: 10), message("draft", labels: ["DRAFT", "UNREAD"])])
        #expect(!thread.isUnread)
        #expect(thread.unreadCount == 0)
        #expect(thread.knownUnreadCount == 0)
        #expect(thread.initialMessageID == "read")
    }

    @Test("A draft-only thread is a new message: its row names the recipients")
    func draftOnlyThread() {
        let draft = MailMessage(
            id: "d", labels: ["DRAFT"], sender: "Sam <sam@example.com>",
            recipient: "Pia Flores <pia@example.com>, devon@example.com", subject: "Plans",
            date: Date(timeIntervalSince1970: 5), snippet: "Hello")
        let thread = MailThread(id: "t", messages: [draft])
        #expect(thread.isDraftOnly)
        #expect(thread.latest == nil)
        #expect(thread.summary?.id == "d")
        #expect(thread.replyDraft == nil)
        #expect(thread.initialMessageID == nil)
        #expect(thread.listSender == "Pia Flores, devon@example.com")
        #expect(thread.subject == "Plans")
        #expect(MailboxView.drafts.includes(thread))
        #expect(!MailboxView.sent.includes(thread))
        #expect(!MailboxView.done.includes(thread))

        let unaddressed = MailThread(id: "u", messages: [message("d", labels: ["DRAFT"])])
        #expect(unaddressed.listSender == "No recipients")
        #expect(!MailThread(id: "e", messages: []).isDraftOnly)
    }

    @Test("Triage never touches drafts")
    func triageSkipsDrafts() {
        let thread = MailThread(
            id: "t",
            messages: [
                message("received", labels: ["INBOX"], date: 10), message("draft", labels: ["DRAFT", "INBOX"], date: 20)
            ])
        #expect(thread.changes(for: .done).map(\.messageID) == ["received"])
        #expect(thread.changes(for: .toggleStar).map(\.messageID) == ["received"])
        #expect(thread.changes(for: .markUnread).map(\.messageID) == ["received"])
        let draftOnly = MailThread(id: "d", messages: [message("draft", labels: ["DRAFT"])])
        for action in [TriageAction.done, .notDone, .toggleUnread, .markUnread, .toggleStar] {
            #expect(draftOnly.changes(for: action).isEmpty)
        }
    }

    @Test("The subject comes from the conversation before a draft's edited subject")
    func subjectPrefersConversation() {
        let thread = MailThread(
            id: "t",
            messages: [
                MailMessage(id: "a", labels: [], sender: "A", subject: "Lunch", date: Date(timeIntervalSince1970: 1)),
                MailMessage(
                    id: "b", labels: ["DRAFT"], sender: "B", subject: "Re: Lunch?", date: Date(timeIntervalSince1970: 2)
                )
            ])
        #expect(thread.subject == "Lunch")
    }

    @Test("A reply draft finds the message it answers by Message-ID")
    func replyTarget() {
        let original = MailMessage(
            id: "m1", labels: ["INBOX"], sender: "A", subject: "Hi", date: Date(timeIntervalSince1970: 1),
            messageID: "<one@example.com>")
        let later = MailMessage(
            id: "m2", labels: ["INBOX"], sender: "B", subject: "Hi", date: Date(timeIntervalSince1970: 2),
            messageID: "<two@example.com>")
        let thread = MailThread(id: "t", messages: [original, later])
        #expect(thread.message(answeredBy: DraftContent(threadID: "t", inReplyTo: "one@example.com"))?.id == "m1")
        #expect(thread.message(answeredBy: DraftContent(threadID: "t", inReplyTo: "<two@example.com>"))?.id == "m2")
        #expect(thread.message(answeredBy: DraftContent(threadID: "t", inReplyTo: "<gone@example.com>")) == nil)
        #expect(thread.message(answeredBy: DraftContent(threadID: "t")) == nil)
    }

    private func message(_ id: String, labels: Set<String>, date: TimeInterval = 0) -> MailMessage {
        MailMessage(
            id: id, labels: labels, sender: "Sender", subject: "Subject", date: Date(timeIntervalSince1970: date))
    }
}

@Suite("Draft content")
struct DraftContentTests {
    @Test("A reply is blank without text; a new message only when every field is empty")
    func blankness() {
        #expect(DraftContent(to: "a@example.com", subject: "Re: Hi", threadID: "t").isBlank)
        #expect(!DraftContent(to: "a@example.com", body: " x ", threadID: "t").isBlank)
        #expect(DraftContent(to: " ", body: "\n").isBlank)
        #expect(!DraftContent(subject: "Plans").isBlank)
        #expect(!DraftContent(bcc: "a@example.com").isBlank)
        #expect(DraftContent(cc: "b@example.com", threadID: "t").isReplyAll)
        #expect(!DraftContent(cc: "  ", threadID: "t").isReplyAll)
    }

    @Test("A draft's message carries its fields, the DRAFT label, and its threading headers")
    func mirroredMessage() {
        let content = DraftContent(
            to: " Mara <mara@example.com> ", cc: "lena@example.com", subject: " Re: Plans ",
            body: "First line\n\nSecond   line", threadID: "t", inReplyTo: "<b@x>", references: ["<a@x>"])
        let message = content.message(id: "m", sender: "Sam <sam@example.com>", date: Date(timeIntervalSince1970: 9))
        #expect(message.labels == ["DRAFT"])
        #expect(message.isDraft)
        #expect(message.recipient == "Mara <mara@example.com>")
        #expect(message.cc == "lena@example.com")
        #expect(message.subject == "Re: Plans")
        #expect(message.snippet == "First line Second line")
        #expect(message.references == "<a@x> <b@x>")
        #expect(
            DraftContent(body: String(repeating: "a", count: 400)).message(id: "x", sender: "", date: .now)
                .snippet.count == 160)
    }

    @Test("A synced draft message reads back into editor content")
    func readBack() {
        let original = MailMessage(
            id: "o", labels: ["INBOX"], sender: "Mara <mara@example.com>", subject: "Plans",
            date: Date(timeIntervalSince1970: 1), messageID: "<o@x>")
        let content = DraftContent(
            to: "mara@example.com", cc: "lena@example.com", subject: "Re: Plans", body: "Sounds good",
            threadID: "t", inReplyTo: "<o@x>", references: ["<o@x>"])
        let draft = content.message(id: "d", sender: "Sam <sam@example.com>", date: Date(timeIntervalSince1970: 2))
        let thread = MailThread(id: "t", messages: [original, draft])
        let restored = DraftContent(draftMessage: draft, body: "Sounds good", in: thread)
        #expect(restored == content)
        #expect(thread.message(answeredBy: restored)?.id == "o")

        let standalone = DraftContent(to: "pia@example.com", subject: "Hi", body: "Hello")
        let standaloneMessage = standalone.message(id: "s", sender: "Sam", date: .now)
        let alone = MailThread(id: "own", messages: [standaloneMessage])
        let reread = DraftContent(draftMessage: standaloneMessage, body: nil, in: alone)
        #expect(reread.threadID == nil)
        #expect(reread.body == "Hello")
        #expect(reread.to == "pia@example.com")
    }

    @Test("A draft renders without recipients and leaves out entries that aren't addresses yet")
    func outgoingDraft() {
        let empty = DraftContent(subject: "Notes").outgoing(from: MailAddress(address: "sam@example.com"))
        #expect(empty.to.isEmpty)
        #expect(empty.rendered().contains("Subject: Notes"))

        let reply = DraftContent(
            to: "Mara <mara@example.com>, mar", bcc: "lena@example.com", subject: "Re: Hi", body: "Yes",
            threadID: "t", inReplyTo: "<o@x>", references: ["<o@x>"]
        ).outgoing(from: MailAddress(name: "Sam", address: "sam@example.com"))
        #expect(reply.to == [MailAddress(name: "Mara", address: "mara@example.com")])
        #expect(reply.bcc.map(\.address) == ["lena@example.com"])
        let rendered = reply.rendered()
        #expect(rendered.contains("In-Reply-To: <o@x>"))
        #expect(rendered.contains("References: <o@x>"))
    }
}

@Suite("Draft storage")
struct DraftStorageTests {
    @Test("The first save creates a draft and later saves update it with a new message")
    func createThenUpdate() async throws {
        let storage = LocalDraftStorage(prefix: "test") { _, _ in nil }
        let first = try await storage.save(DraftContent(subject: "One"), replacing: nil)
        let second = try await storage.save(DraftContent(subject: "Two"), replacing: first)
        #expect(second.draftID == first.draftID)
        #expect(second.threadID == first.threadID)
        #expect(second.messageID != first.messageID)
        #expect(first.draftID.hasPrefix("test-draft-"))
        #expect(try await storage.load(messageID: first.messageID) == nil)
        #expect(try await storage.load(messageID: second.messageID)?.content.subject == "Two")
    }

    @Test("A reply draft lives in its conversation; an unknown draft is created again")
    func replyThreadAndUnknownDraft() async throws {
        let storage = LocalDraftStorage { _, _ in nil }
        let reply = try await storage.save(DraftContent(body: "Hi", threadID: "conversation"), replacing: nil)
        #expect(reply.threadID == "conversation")
        let stale = DraftIdentity(draftID: "gone", messageID: "gone-message", threadID: "elsewhere")
        let recreated = try await storage.save(DraftContent(body: "Hi"), replacing: stale)
        #expect(recreated.draftID != "gone")
        #expect(recreated.threadID != "elsewhere")
    }

    @Test("Deleting removes a draft, and deleting it again succeeds")
    func delete() async throws {
        let seeded = StoredDraft(
            identity: DraftIdentity(draftID: "d", messageID: "m", threadID: "t"), content: DraftContent(body: "x"))
        let storage = LocalDraftStorage(drafts: [seeded]) { _, _ in nil }
        #expect(try await storage.load(messageID: "m") == seeded)
        try await storage.delete(seeded.identity)
        try await storage.delete(seeded.identity)
        #expect(try await storage.load(messageID: "m") == nil)
    }

    @Test("Sending delivers in the conversation and removes the draft only when delivery succeeds")
    func send() async throws {
        let log = DeliveryLog()
        let storage = LocalDraftStorage { message, threadID in
            try await log.record(message.subject, threadID: threadID)
        }
        let draft = try await storage.save(DraftContent(subject: "Re: Hi", threadID: "t"), replacing: nil)
        let message = try OutgoingMessage(
            from: MailAddress(address: "sam@example.com"), to: [MailAddress(address: "a@example.com")],
            subject: "Re: Hi", body: "Hello")

        await log.fail(true)
        await #expect(throws: GmailError.self) {
            try await storage.send(message, threadID: "t", draft: draft)
        }
        #expect(try await storage.load(messageID: draft.messageID) != nil)

        await log.fail(false)
        let sentID = try await storage.send(message, threadID: "t", draft: draft)
        #expect(sentID == "sent-1")
        #expect(await log.sent == ["Re: Hi in t"])
        #expect(try await storage.load(messageID: draft.messageID) == nil)
    }
}

@Suite("Draft save queue")
struct DraftSaveQueueTests {
    @Test("Saves run one at a time and coalesce to the latest content")
    func coalesces() {
        var queue = DraftSaveQueue<String>()
        #expect(queue.request("a") == "a")
        #expect(queue.isSaving)
        #expect(queue.request("ab") == nil)
        #expect(queue.request("abc") == nil)
        #expect(queue.latest == "abc")
        #expect(queue.finish(succeeded: true) == "abc")
        #expect(queue.saved == "a")
        #expect(queue.finish(succeeded: true) == nil)
        #expect(queue.saved == "abc")
        #expect(!queue.isSaving)
    }

    @Test("Unchanged content isn't saved again")
    func skipsUnchanged() {
        var queue = DraftSaveQueue(saved: "a")
        #expect(queue.request("a") == nil)
        #expect(queue.request("b") == "b")
        #expect(queue.request("b") == nil)
        #expect(queue.pending == nil)
        // Typing back to the content in flight cancels the waiting save.
        #expect(queue.request("bc") == nil)
        #expect(queue.request("b") == nil)
        #expect(queue.finish(succeeded: true) == nil)
    }

    @Test("A failed save is retried by the next request, and waiting content can be dropped")
    func failureAndDrop() {
        var queue = DraftSaveQueue<String>()
        #expect(queue.request("a") == "a")
        #expect(queue.finish(succeeded: false) == nil)
        #expect(queue.saved == nil)
        #expect(queue.request("a") == "a")
        #expect(queue.request("ab") == nil)
        queue.dropPending()
        #expect(queue.finish(succeeded: true) == nil)
        #expect(queue.latest == "a")
    }
}

private actor DeliveryLog {
    private(set) var sent: [String] = []
    private var failing = false

    func fail(_ value: Bool) { failing = value }

    func record(_ subject: String, threadID: String?) throws -> String {
        if failing { throw GmailError.http(503) }
        sent.append("\(subject) in \(threadID ?? "new thread")")
        return "sent-\(sent.count)"
    }
}
