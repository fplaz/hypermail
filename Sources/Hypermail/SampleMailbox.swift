import Foundation

#if SWIFT_PACKAGE
import HypermailCore
#endif

enum SampleMailbox {
    private struct Letter {
        let sender: String
        let subject: String
        let text: String
        let inbox: Bool
        let important: Bool
        let unread: Bool
    }

    private static let letters = [
        Letter(
            sender: "Mara Chen <mara@example.com>", subject: "Studio walk-through on Thursday",
            text:
                "Hi Sam,\n\nI booked the upstairs studio for Thursday at 10. Let’s use the first half hour to walk through the new layout and decide which pieces to move into the front room.\n\nI’ll bring a printed floor plan. If there’s anything you want me to measure beforehand, send it my way.\n\nMara",
            inbox: true, important: true, unread: true),
        Letter(
            sender: "Noah Ortiz <noah@example.com>", subject: "Revised workshop outline",
            text:
                "I moved the hands-on exercise earlier in the agenda and left more time for questions at the end. Could you take a look at the timing before I send it to the group?",
            inbox: true, important: true, unread: true),
        Letter(
            sender: "Lena Park <lena@example.com>", subject: "Notes from our Tuesday call",
            text:
                "Thanks for the call. We settled on the smaller print run and the warm white stock. I’ll send a proof on Friday. Let me know if I missed anything.",
            inbox: true, important: true, unread: false),
        Letter(
            sender: "Devon Ross <devon@example.com>", subject: "Which train should I book?",
            text:
                "The 8:14 and 9:03 both get us there before noon. I’m leaning toward the later one so we have time for breakfast.",
            inbox: true, important: true, unread: false),
        Letter(
            sender: "Pia Flores <pia@example.com>", subject: "A quick favor for next week",
            text:
                "Would you have twenty minutes to look over my introduction next week? I’m trying to tighten it before the reading.",
            inbox: true, important: true, unread: false),
        Letter(
            sender: "Field Notes <dispatch@example.com>", subject: "The December reading list",
            text:
                "This month we’re reading about small gardens, public libraries, and furniture that gets better with age. There are six picks in this edition.",
            inbox: true, important: false, unread: true),
        Letter(
            sender: "Northline Market <orders@example.com>", subject: "Your order is ready for pickup",
            text: "Your coffee and paper filters are ready at the front counter. We’ll hold them until Sunday evening.",
            inbox: true, important: false, unread: true),
        Letter(
            sender: "Transit Bulletin <transit@example.com>", subject: "Weekend service changes",
            text:
                "The northbound platform will be closed on Saturday morning. Replacement buses depart from the east entrance every fifteen minutes.",
            inbox: true, important: false, unread: false),
        Letter(
            sender: "Owen Reed <owen@example.com>", subject: "Photos from the coast",
            text:
                "I finally sorted through the photos. The late afternoon ones turned out well, especially the set from the lighthouse.",
            inbox: true, important: false, unread: false),
        Letter(
            sender: "Mara Chen <mara@example.com>", subject: "Confirmed for last Friday",
            text: "The room is confirmed and the projector is reserved. See you there!",
            inbox: false, important: true, unread: false)
    ]

    /// The sample account's user labels, and the conversations (by letter index) that start with each.
    static let labels = [
        GmailLabel(id: "Label_sample_receipts", name: "Receipts"),
        GmailLabel(id: "Label_sample_travel", name: "Travel"),
        GmailLabel(id: "Label_sample_workshop", name: "Workshop")
    ]
    private static let labelled: [Int: Set<String>] = [
        1: ["Label_sample_workshop"], 3: ["Label_sample_travel"], 6: ["Label_sample_receipts"],
        7: ["Label_sample_travel"]
    ]

    /// The sample account's own address, so replies and Reply All leave it out as they do for a real account.
    static let ownAddress = "sam@example.com"
    /// The sample account's name, shown in Account settings.
    static let ownName = "Sam"
    /// The From header on mail the sample account sends or drafts.
    static let owner = "Sam <sam@example.com>"

    /// A message the sample account "sent", shown locally because there's no Gmail account to sync it from.
    static func sentMessage(to: [String], cc: [String], subject: String, body: String) -> MailMessage {
        let snippet = body.split(whereSeparator: \.isNewline).prefix(3).joined(separator: " ")
        return MailMessage(
            id: "sample-sent-\(UUID().uuidString)", labels: ["SENT"], sender: owner,
            recipient: to.joined(separator: ", "), subject: subject, date: Date(),
            snippet: String(snippet.prefix(160)), cc: cc.isEmpty ? nil : cc.joined(separator: ", "))
    }

    private static let now = Date()
    private static let followUp = "Thursday morning works for me. I’ll confirm which room we can use."

    /// Message-ID headers, so reply drafts can find the message they answer as they do in Gmail.
    private static func header(_ id: String) -> String { "<\(id)@example.com>" }

    private static let conversations: [MailThread] = letters.enumerated().map { index, letter in
        let date = now.addingTimeInterval(-Double(index + 1) * 1720)
        var labels = Set<String>()
        if letter.inbox { labels.insert("INBOX") }
        if letter.important { labels.insert("IMPORTANT") }
        if letter.unread { labels.insert("UNREAD") }
        labels.formUnion(labelled[index] ?? [])
        let latest = MailMessage(
            id: "sample-message-\(index)", labels: labels, sender: letter.sender,
            recipient: "sam@example.com", subject: letter.subject, date: date,
            snippet: letter.text.split(whereSeparator: \.isNewline).joined(separator: " "),
            messageID: header("sample-message-\(index)"))
        var messages = [latest]
        if index == 0 {
            messages.insert(
                MailMessage(
                    id: "sample-follow-up", labels: labels, sender: letter.sender,
                    recipient: "sam@example.com", subject: letter.subject,
                    date: date.addingTimeInterval(-3_600), snippet: followUp,
                    messageID: header("sample-follow-up"), references: header("sample-first")), at: 0)
            messages.insert(
                MailMessage(
                    id: "sample-first", labels: ["SENT"], sender: owner,
                    recipient: "mara@example.com", subject: letter.subject,
                    date: date.addingTimeInterval(-86_400),
                    snippet: "Could we look at the floor plan together this week?",
                    messageID: header("sample-first")), at: 0)
        }
        return MailThread(id: "sample-thread-\(index)", messages: messages)
    }

    /// The drafts the sample mailbox starts with: a new message to Pia, and a reply in Devon's conversation.
    /// `LocalDraftStorage` holds their content, and `threads` shows them as DRAFT messages, as a Gmail sync would.
    static let drafts: [StoredDraft] = [
        StoredDraft(
            identity: DraftIdentity(
                draftID: "sample-draft-0", messageID: "sample-draft-message-0", threadID: "sample-draft-thread-0"),
            content: DraftContent(
                to: "Pia Flores <pia@example.com>", subject: "Notes on your introduction",
                body:
                    "Hi Pia,\n\nI read the introduction twice. The opening story works well. I’d cut the second paragraph and move the dates to the end.\n\n"
            )),
        StoredDraft(
            identity: DraftIdentity(
                draftID: "sample-draft-1", messageID: "sample-draft-message-1", threadID: "sample-thread-3"),
            content: DraftContent(
                to: "devon@example.com", subject: "Re: Which train should I book?",
                body: "The 9:03 sounds right. Breakfast first, then", threadID: "sample-thread-3",
                inReplyTo: header("sample-message-3"), references: [header("sample-message-3")]))
    ]

    static let threads: [MailThread] = {
        var threads = conversations
        for (offset, draft) in drafts.enumerated() {
            let message = draft.content.message(
                id: draft.identity.messageID, sender: owner, date: now.addingTimeInterval(-Double(offset + 1) * 600))
            if let index = threads.firstIndex(where: { $0.id == draft.identity.threadID }) {
                threads[index].messages.append(message)
            } else {
                threads.append(MailThread(id: draft.identity.threadID, messages: [message]))
            }
        }
        return threads
    }()

    static var bodies: [String: String] {
        var values = Dictionary(
            uniqueKeysWithValues: letters.enumerated().map { ("sample-message-\($0.offset)", $0.element.text) })
        values["sample-first"] =
            "Hi Mara,\n\nCould we look at the floor plan together this week? Thursday morning would be ideal.\n\nSam"
        values["sample-follow-up"] = followUp
        for draft in drafts { values[draft.identity.messageID] = draft.content.body }
        return values
    }
}
