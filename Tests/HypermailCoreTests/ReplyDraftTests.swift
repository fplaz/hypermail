import Foundation
import Testing

@testable import HypermailCore

@Suite("Reply drafts")
struct ReplyDraftTests {
    @Test("Quoted display names may contain commas")
    func quotedNameWithComma() {
        #expect(
            ReplyDraft.addresses(in: #""Doe, Jane" <jane@example.com>, sam@example.com"#)
                == ["jane@example.com", "sam@example.com"])
        #expect(ReplyDraft.addresses(in: #""Jane \"JJ\" Doe, PhD" <jane@example.com>"#) == ["jane@example.com"])
    }

    @Test("Angle-bracket addresses lose their display names")
    func angleBracketAddresses() {
        #expect(
            ReplyDraft.addresses(in: "Jane Doe <jane@example.com>,Sam <sam@example.com>")
                == ["jane@example.com", "sam@example.com"])
        #expect(ReplyDraft.addresses(in: #""Team <ops>" <ops@example.com>"#) == ["ops@example.com"])
        #expect(ReplyDraft.addresses(in: "undisclosed-recipients:;, Jane Doe").isEmpty)
    }

    @Test("Plus addresses are percent-encoded in the mailto URL")
    func plusAddresses() {
        let draft = ReplyDraft(
            replyingTo: message(from: "Jane <jane+news@example.com>"), subject: "",
            all: false, ownAddress: nil)
        #expect(draft.to == ["jane+news@example.com"])
        #expect(draft.url?.absoluteString == "mailto:jane%2Bnews@example.com")
    }

    @Test("Reserved and non-ASCII subject characters survive the mailto URL")
    func subjectEncoding() throws {
        let draft = ReplyDraft(
            replyingTo: message(from: "jane@example.com"), subject: "Q&A? #1 — café",
            all: false, ownAddress: nil)
        let url = try #require(draft.url)
        #expect(
            url.absoluteString
                == "mailto:jane@example.com?subject=Re%3A%20Q%26A%3F%20%231%20%E2%80%94%20caf%C3%A9")
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.path == "jane@example.com")
        #expect(components.queryItems == [URLQueryItem(name: "subject", value: "Re: Q&A? #1 — café")])
        #expect(components.fragment == nil)
    }

    @Test(
        "Subjects already starting with Re: are not prefixed again",
        arguments: ["Re: Lunch", "re: Lunch", "RE: Lunch"])
    func noDoubledReplyPrefix(subject: String) {
        #expect(ReplyDraft.replySubject(subject) == subject)
    }

    @Test("Subjects get one Re: prefix and lose line breaks")
    func replySubject() {
        #expect(ReplyDraft.replySubject("Lunch") == "Re: Lunch")
        #expect(ReplyDraft.replySubject("  Lunch  ") == "Re: Lunch")
        #expect(ReplyDraft.replySubject("Lunch\non Friday") == "Re: Lunch on Friday")
        #expect(ReplyDraft.replySubject("Lunch\r\n on Friday") == "Re: Lunch on Friday")
        #expect(ReplyDraft.replySubject("Re:\nLunch") == "Re: Lunch")
        #expect(ReplyDraft.replySubject(" \n ").isEmpty)
    }

    @Test("An empty subject leaves the subject out of the URL")
    func emptySubject() {
        let draft = ReplyDraft(replyingTo: message(from: "jane@example.com"), subject: "", all: false, ownAddress: nil)
        #expect(draft.subject.isEmpty)
        #expect(draft.url?.absoluteString == "mailto:jane@example.com")
    }

    @Test("Replying to a message you sent goes to its recipients")
    func userSentMessageRepliesToRecipients() {
        let sent = message(from: "Me <ME@example.com>", to: "bob@example.com, Carol <carol@example.com>")
        let reply = ReplyDraft(replyingTo: sent, subject: "Plans", all: false, ownAddress: "me@example.com")
        #expect(reply.to == ["bob@example.com", "carol@example.com"])
        #expect(reply.cc.isEmpty)
        let replyAll = ReplyDraft(replyingTo: sent, subject: "Plans", all: true, ownAddress: "me@example.com")
        #expect(replyAll.to == ["bob@example.com", "carol@example.com"])
        #expect(replyAll.cc.isEmpty)
    }

    @Test("Replying to a message you sent leaves you out unless you were its only recipient")
    func userSentMessageExcludesSelf() {
        let toSelfAndBob = message(from: "me@example.com", to: "Me <Me@Example.com>, bob@example.com, BOB@example.com")
        #expect(
            ReplyDraft(replyingTo: toSelfAndBob, subject: "", all: true, ownAddress: "me@example.com").to
                == ["bob@example.com"])
        let note = message(from: "me@example.com", to: "me@example.com")
        #expect(
            ReplyDraft(replyingTo: note, subject: "", all: true, ownAddress: "me@example.com").to
                == ["me@example.com"])
    }

    @Test("Reply All drops duplicates and your own address, ignoring case")
    func replyAllDedupesAndExcludesSelf() {
        let received = message(
            from: "Alice <alice@example.com>",
            to: "ME@Example.com, bob@example.com, Alice@Example.com, \"Bob\" <BOB@example.com>, carol@example.com"
        )
        let replyAll = ReplyDraft(replyingTo: received, subject: "Hi", all: true, ownAddress: "me@example.com")
        #expect(replyAll.to == ["alice@example.com"])
        #expect(replyAll.cc == ["bob@example.com", "carol@example.com"])
        #expect(
            replyAll.url?.absoluteString
                == "mailto:alice@example.com?cc=bob@example.com,carol@example.com&subject=Re%3A%20Hi")
        let reply = ReplyDraft(replyingTo: received, subject: "Hi", all: false, ownAddress: "me@example.com")
        #expect(reply.cc.isEmpty)
    }

    @Test("An empty To header still replies to the sender")
    func emptyTo() {
        let received = message(from: "Alice <alice@example.com>", to: "")
        let replyAll = ReplyDraft(replyingTo: received, subject: "Hi", all: true, ownAddress: "me@example.com")
        #expect(replyAll.to == ["alice@example.com"])
        #expect(replyAll.cc.isEmpty)
        let ownNote = message(from: "me@example.com", to: "")
        #expect(
            ReplyDraft(replyingTo: ownNote, subject: "", all: true, ownAddress: "me@example.com").to
                == ["me@example.com"])
        let unknownSender = ReplyDraft(
            replyingTo: message(from: "Mailer Daemon", to: ""), subject: "Hi",
            all: true, ownAddress: nil)
        #expect(unknownSender.to.isEmpty)
        #expect(unknownSender.url?.absoluteString == "mailto:?subject=Re%3A%20Hi")
    }

    @Test("A message without a subject borrows the thread's latest subject")
    func threadSubjectFallback() {
        let first = message(id: "1", from: "alice@example.com", subject: "Plans", minutes: 0)
        let latest = message(id: "2", from: "alice@example.com", subject: "", minutes: 5)
        let thread = MailThread(id: "t", messages: [first, latest])
        #expect(ReplyDraft(replyingTo: latest, in: thread, all: false, ownAddress: nil).subject == "Re: Plans")
        #expect(
            ReplyDraft(
                replyingTo: first, in: MailThread(id: "u", messages: [latest]), all: false,
                ownAddress: nil
            ).subject == "Re: Plans")
        #expect(
            ReplyDraft(
                replyingTo: latest, in: MailThread(id: "v", messages: [latest]), all: false,
                ownAddress: nil
            ).subject.isEmpty)
    }

    private func message(
        id: String = "m", from sender: String, to recipient: String = "me@example.com",
        subject: String = "", minutes: Double = 0
    ) -> MailMessage {
        MailMessage(
            id: id, labels: ["INBOX"], sender: sender, recipient: recipient, subject: subject,
            date: Date(timeIntervalSince1970: 1_700_000_000 + minutes * 60))
    }
}
