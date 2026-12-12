import Foundation

/// A draft as the editors hold it: what the user typed, plus the headers that keep a reply in its conversation.
///
/// Recipients are the raw text of the To, Cc, and Bcc fields, so a half-typed address survives saving and
/// reopening. The body is only what the user wrote: a reply's quoted original is added when it's sent, never saved
/// into the draft, so reopening a draft doesn't quote the original twice.
public struct DraftContent: Hashable, Sendable, Codable {
    public var to: String
    public var cc: String
    public var bcc: String
    public var subject: String
    public var body: String
    /// The conversation a reply belongs to. Nil for a new message, even once it's saved into a thread of its own.
    public var threadID: String?
    /// The Message-ID header of the message a reply answers.
    public var inReplyTo: String?
    /// The References header of a reply, ending with `inReplyTo`.
    public var references: [String]

    public init(
        to: String = "", cc: String = "", bcc: String = "", subject: String = "", body: String = "",
        threadID: String? = nil, inReplyTo: String? = nil, references: [String] = []
    ) {
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.subject = subject
        self.body = body
        self.threadID = threadID
        self.inReplyTo = inReplyTo
        self.references = references
    }

    /// Reads a draft back from the DRAFT-labelled message a sync delivered. This is the fallback for when the
    /// storage can't supply the full content: message metadata carries no Bcc or In-Reply-To header, so Bcc comes
    /// back empty and the reply target comes from the last References entry. Without a loaded body, the snippet
    /// stands in for it.
    public init(draftMessage message: MailMessage, body: String?, in thread: MailThread) {
        let references = MIMEHeader.messageIDs(in: MIMEHeader.clean(message.references ?? ""))
        self.init(
            to: message.recipient, cc: message.cc ?? "", subject: message.subject, body: body ?? message.snippet,
            threadID: thread.isDraftOnly ? nil : thread.id, inReplyTo: references.last, references: references)
    }

    public var isReply: Bool { threadID != nil }

    /// True when there's nothing worth keeping: a reply without text, or a new message with every field empty.
    /// A reply's recipients and subject are filled in for the user, so they don't count.
    public var isBlank: Bool {
        if isReply { return body.isBlankText }
        return [to, cc, bcc, subject, body].allSatisfy(\.isBlankText)
    }

    /// A reply that copies people, which the reply editor shows as Reply All.
    public var isReplyAll: Bool { !cc.isBlankText }

    /// The DRAFT-labelled message that stands for this draft in its thread, the way a Gmail sync delivers it.
    public func message(id: String, sender: String, date: Date) -> MailMessage {
        var headerReferences = references
        if let inReplyTo, !headerReferences.contains(inReplyTo) { headerReferences.append(inReplyTo) }
        let snippet = body.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return MailMessage(
            id: id, labels: ["DRAFT"], sender: sender, recipient: to.trimmingCharacters(in: .whitespacesAndNewlines),
            subject: subject.trimmingCharacters(in: .whitespacesAndNewlines), date: date,
            snippet: String(snippet.prefix(160)), cc: cc.isBlankText ? nil : cc,
            references: headerReferences.isEmpty ? nil : headerReferences.joined(separator: " "))
    }

    /// The message to store as the draft, for storage that keeps drafts as RFC 5322 messages (as Gmail does).
    ///
    /// Unlike a message being sent, a draft may have no recipients. Entries that aren't addresses yet are left out
    /// of the headers, so storage that only keeps headers loses them; the open editor still has the typed text.
    public func outgoing(from sender: MailAddress, date: Date = Date()) -> OutgoingMessage {
        OutgoingMessage(
            draftFrom: sender, to: MailAddress.list(in: to), cc: MailAddress.list(in: cc),
            bcc: MailAddress.list(in: bcc), subject: subject.trimmingCharacters(in: .whitespacesAndNewlines),
            body: body, date: date, inReplyTo: inReplyTo, references: references)
    }
}

extension MailThread {
    /// The message a reply draft answers, matched by its In-Reply-To header. Nil when it isn't in the conversation.
    public func message(answeredBy draft: DraftContent) -> MailMessage? {
        guard let target = MIMEHeader.messageID(draft.inReplyTo) else { return nil }
        return conversation.last { MIMEHeader.messageID($0.messageID) == target }
    }
}

extension OutgoingMessage {
    /// A draft's message, which unlike a sent one may have no recipients yet.
    fileprivate init(
        draftFrom from: MailAddress, to: [MailAddress], cc: [MailAddress], bcc: [MailAddress], subject: String,
        body: String, date: Date, inReplyTo: String?, references: [String]
    ) {
        self.from = from
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.subject = subject
        self.body = body
        self.date = date
        self.messageID = nil
        self.inReplyTo = inReplyTo
        self.references = references
    }
}

extension String {
    fileprivate var isBlankText: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
