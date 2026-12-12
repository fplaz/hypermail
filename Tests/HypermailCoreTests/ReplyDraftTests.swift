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

    @Test("Plus addresses keep their tag")
    func plusAddresses() {
        let draft = ReplyDraft(
            replyingTo: message(from: "Jane <jane+news@example.com>"), subject: "",
            all: false, ownAddress: nil)
        #expect(draft.to == ["jane+news@example.com"])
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

    @Test("An empty subject stays empty")
    func emptySubject() {
        let draft = ReplyDraft(replyingTo: message(from: "jane@example.com"), subject: "", all: false, ownAddress: nil)
        #expect(draft.subject.isEmpty)
        #expect(draft.to == ["jane@example.com"])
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
        #expect(unknownSender.subject == "Re: Hi")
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

    @Test("Reply goes to Reply-To when the message has one")
    func replyToHeader() {
        let received = message(
            from: "Alice <alice@example.com>", to: "me@example.com, bob@example.com",
            replyTo: "List <list@example.com>")
        let reply = ReplyDraft(replyingTo: received, subject: "Hi", all: false, ownAddress: "me@example.com")
        #expect(reply.to == ["list@example.com"])
        #expect(reply.cc.isEmpty)
        let replyAll = ReplyDraft(replyingTo: received, subject: "Hi", all: true, ownAddress: "me@example.com")
        #expect(replyAll.to == ["list@example.com"])
        #expect(replyAll.cc == ["bob@example.com"])
    }

    @Test("Your own message still replies to its recipients, even with a Reply-To")
    func ownMessageIgnoresReplyTo() {
        let sent = message(
            from: "me@example.com", to: "bob@example.com", cc: "carol@example.com, Me <ME@example.com>",
            replyTo: "me@example.com")
        let replyAll = ReplyDraft(replyingTo: sent, subject: "", all: true, ownAddress: "me@example.com")
        #expect(replyAll.to == ["bob@example.com"])
        #expect(replyAll.cc == ["carol@example.com"])
    }

    @Test("Reply All adds the original To and Cc without self or duplicates")
    func replyAllIncludesCc() {
        let received = message(
            from: "Alice <alice@example.com>", to: "me@example.com, Bob <bob@example.com>",
            cc: "BOB@example.com, carol@example.com, ALICE@example.com, Me <Me@Example.com>")
        let replyAll = ReplyDraft(replyingTo: received, subject: "Hi", all: true, ownAddress: "me@example.com")
        #expect(replyAll.to == ["alice@example.com"])
        #expect(replyAll.cc == ["bob@example.com", "carol@example.com"])
    }

    @Test("Replies thread with In-Reply-To and References")
    func threadingHeaders() {
        let received = message(
            from: "alice@example.com", messageID: " <two@example.com> ",
            references: "<zero@example.com>\r\n <one@example.com>")
        let reply = ReplyDraft(replyingTo: received, subject: "Hi", all: false, ownAddress: nil)
        #expect(reply.inReplyTo == "<two@example.com>")
        #expect(reply.references == ["<zero@example.com>", "<one@example.com>", "<two@example.com>"])

        let first = ReplyDraft(
            replyingTo: message(from: "alice@example.com", messageID: "bare@example.com"), subject: "Hi",
            all: false, ownAddress: nil)
        #expect(first.inReplyTo == "<bare@example.com>")
        #expect(first.references == ["<bare@example.com>"])

        let unknown = ReplyDraft(
            replyingTo: message(from: "alice@example.com"), subject: "", all: false, ownAddress: nil)
        #expect(unknown.inReplyTo == nil)
        #expect(unknown.references.isEmpty)
    }

    @Test("The reply body quotes the original when it's loaded")
    func quotedBody() {
        let original = message(from: "Alice <alice@example.com>")
        let utc = TimeZone(secondsFromGMT: 0) ?? .current
        let body = ReplyDraft.body(
            "Sounds good.\n", quoting: "Lunch at noon?\n\nAlice\n", from: original,
            locale: Locale(identifier: "en_US_POSIX"), timeZone: utc)
        let lines = body.components(separatedBy: "\n")
        #expect(lines.first == "Sounds good.")
        #expect(lines[1].isEmpty)
        #expect(lines[2].hasPrefix("On ") && lines[2].hasSuffix(", Alice <alice@example.com> wrote:"))
        #expect(lines[2].contains("2023"))
        #expect(Array(lines.dropFirst(3)) == ["> Lunch at noon?", ">", "> Alice"])
        #expect(ReplyDraft.body("Thanks", quoting: nil, from: original) == "Thanks")
        #expect(ReplyDraft.body("Thanks", quoting: " \n", from: original) == "Thanks")
    }

    private func message(
        id: String = "m", from sender: String, to recipient: String = "me@example.com",
        subject: String = "", minutes: Double = 0, cc: String? = nil, replyTo: String? = nil,
        messageID: String? = nil, references: String? = nil
    ) -> MailMessage {
        MailMessage(
            id: id, labels: ["INBOX"], sender: sender, recipient: recipient, subject: subject,
            date: Date(timeIntervalSince1970: 1_700_000_000 + minutes * 60), cc: cc, replyTo: replyTo,
            messageID: messageID, references: references)
    }
}
