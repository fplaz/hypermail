import Foundation
import Testing

@testable import HypermailCore

@Suite("Draft sync guard")
struct DraftSyncGuardTests {
    private static let original = message("original", labels: ["INBOX"], date: 1)

    private static func message(_ id: String, labels: Set<String> = ["DRAFT"], date: TimeInterval = 10) -> MailMessage {
        MailMessage(
            id: id, labels: labels, sender: "me@example.com", subject: "Hi", date: Date(timeIntervalSince1970: date))
    }

    private static func thread(_ ids: [String], id: String = "t") -> MailThread {
        MailThread(id: id, messages: [original] + ids.map { message($0) })
    }

    @Test("A sync that started before a save can't bring back the old draft or drop the new one")
    func staleSync() {
        var guardrail = DraftSyncGuard()
        let mark = guardrail.mark
        guardrail.saved(Self.message("new"), in: "t", replacing: ["old"])
        let result = guardrail.reconcile([Self.thread(["old"])], since: mark)
        #expect(result.first?.messages.map(\.id) == ["original", "new"])
        // Still protected for the next stale result, until a sync delivers it.
        #expect(guardrail.pendingThreadIDs == ["t"])
    }

    @Test("A sync that delivers the new draft confirms it")
    func confirmed() {
        var guardrail = DraftSyncGuard()
        guardrail.saved(Self.message("new"), in: "t", replacing: ["old"])
        let mark = guardrail.mark
        let result = guardrail.reconcile([Self.thread(["new"])], since: mark)
        #expect(result.first?.messages.map(\.id) == ["original", "new"])
        #expect(guardrail.pendingThreadIDs.isEmpty)
        // A replaced message stays filtered out even after confirmation.
        #expect(guardrail.reconcile([Self.thread(["old"])], since: mark).first?.messages.map(\.id) == ["original"])
    }

    @Test("A draft deleted or sent elsewhere after its save disappears on the next sync")
    func deletedElsewhere() {
        var guardrail = DraftSyncGuard()
        guardrail.saved(Self.message("new"), in: "t", replacing: [])
        let mark = guardrail.mark
        let result = guardrail.reconcile([Self.thread([])], since: mark)
        #expect(result.first?.messages.map(\.id) == ["original"])
        #expect(guardrail.pendingThreadIDs.isEmpty)
    }

    @Test("A thread left with only replaced drafts isn't returned, and a deleted draft stays deleted")
    func emptied() {
        var guardrail = DraftSyncGuard()
        let mark = guardrail.mark
        guardrail.removed("old")
        let draftOnly = MailThread(id: "d", messages: [Self.message("old")])
        #expect(guardrail.reconcile([draftOnly], since: mark).isEmpty)
        #expect(guardrail.isSuperseded("old"))
    }

    @Test("A missing thread stays while it holds a draft saved after the sync started")
    func missingThread() {
        var guardrail = DraftSyncGuard()
        let before = guardrail.mark
        guardrail.saved(Self.message("new"), in: "t", replacing: [])
        #expect(guardrail.keepsMissingThread("t", since: before))
        #expect(!guardrail.keepsMissingThread("t", since: guardrail.mark))
        #expect(!guardrail.keepsMissingThread("other", since: before))
    }

    @Test("A full drafts list drops drafts saved before it started that it doesn't list")
    func listed() {
        var guardrail = DraftSyncGuard()
        guardrail.saved(Self.message("kept"), in: "a", replacing: [])
        guardrail.saved(Self.message("gone"), in: "b", replacing: [])
        let mark = guardrail.mark
        guardrail.saved(Self.message("later"), in: "c", replacing: [])
        guardrail.confirmListed(["kept"], since: mark)
        #expect(guardrail.pendingThreadIDs == ["a", "c"])
    }
}

@Suite("Quoted originals in Gmail drafts")
struct QuotedReplyTests {
    @Test("Gmail's wrapped attribution and quote are removed")
    func wrapped() {
        let text =
            "Thanks!\r\n\r\nOn Mon, Jan 6, 2025 at 9:00 AM Alice <alice@example.com>\r\nwrote:\r\n\r\n> Hi\r\n>\r\n> More\r\n"
        #expect(MailText.removingQuotedReply(text) == "Thanks!")
    }

    @Test("Hypermail's own quote format is removed, and text without a quote is kept as written")
    func ownFormatAndPlain() {
        #expect(MailText.removingQuotedReply("Yes\n\nOn Jan 6, 2025, Alice wrote:\n> Hi") == "Yes")
        #expect(
            MailText.removingQuotedReply("Line one\r\n> not a quote block\r\nend\n")
                == "Line one\n> not a quote block\nend\n")
        #expect(MailText.removingQuotedReply("I wrote:\n> this") == "I wrote:\n> this")
        #expect(MailText.removingQuotedReply("") == "")
    }

    @Test("Gmail's HTML quote block is removed")
    func html() {
        let html =
            #"<div>Hi</div><br><div class="gmail_quote gmail_quote_container"><div class="gmail_attr">On wrote:</div><blockquote>x</blockquote></div>"#
        #expect(MailText.plainText(fromHTML: MailText.removingQuotedHTML(html)) == "Hi")
        #expect(MailText.removingQuotedHTML("<p>No quote</p>") == "<p>No quote</p>")
    }
}

@Suite("Mailbox cache")
struct CachedMailboxTests {
    @Test("A cache written before Gmail drafts decodes without a draft map, and the map round-trips")
    func draftMapIsOptional() throws {
        let old = #"{"account":"a","threads":[],"bodies":{},"historyID":"5","lastSync":null}"#
        let decoded = try JSONDecoder().decode(CachedMailbox.self, from: Data(old.utf8))
        #expect(decoded.drafts == nil)
        #expect(decoded.historyID == "5")

        let draft = DraftIdentity(draftID: "r", messageID: "m", threadID: "t")
        let cache = CachedMailbox(
            account: "a", threads: [], bodies: [:], historyID: nil, nextInboxPage: nil, lastSync: nil, drafts: [draft])
        let roundTrip = try JSONDecoder().decode(CachedMailbox.self, from: JSONEncoder().encode(cache))
        #expect(roundTrip.drafts == [draft])
    }
}

@Suite("Draft save queue failures")
struct DraftSaveQueueFailureTests {
    @Test("Content whose save failed is kept and can be retried")
    func keepsFailedContent() {
        var queue = DraftSaveQueue(saved: "a")
        #expect(queue.request("ab") == "ab")
        #expect(queue.finish(succeeded: false) == nil)
        #expect(queue.unsaved == "ab")
        #expect(queue.latest == "ab")
        #expect(queue.retry() == "ab")
        #expect(queue.unsaved == nil)
        #expect(queue.retry() == nil)
        #expect(queue.finish(succeeded: true) == nil)
        #expect(queue.saved == "ab")
    }

    @Test("A newer edit replaces the failed content, and typing back to the saved content clears it")
    func newerEdit() {
        var queue = DraftSaveQueue(saved: "a")
        _ = queue.request("ab")
        _ = queue.finish(succeeded: false)
        #expect(queue.request("a") == nil)
        #expect(queue.unsaved == nil)
        #expect(queue.latest == "a")
    }
}
