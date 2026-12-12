import Foundation

/// The recipients, subject, and threading headers for a reply, built from the original message's headers.
public struct ReplyDraft: Hashable, Sendable {
    public let to: [String]
    public let cc: [String]
    public let subject: String
    /// The original Message-ID, for the reply's In-Reply-To header.
    public let inReplyTo: String?
    /// The original References followed by its Message-ID, for the reply's References header.
    public let references: [String]

    public init(replyingTo message: MailMessage, subject: String, all: Bool, ownAddress: String?) {
        let own = ownAddress?.lowercased()
        let senders = Self.addresses(in: message.sender)
        let recipients = Self.addresses(in: message.recipient)
        let copied = Self.addresses(in: message.cc ?? "")
        let sentByMe = own.map { own in senders.contains { $0.lowercased() == own } } ?? false
        let primary: [String]
        if sentByMe, !recipients.isEmpty {
            // Replying to your own message goes back to the people you wrote to, as Gmail does.
            let others = recipients.filter { $0.lowercased() != own }
            primary = others.isEmpty ? recipients : others
        } else {
            let replyTo = Self.addresses(in: message.replyTo ?? "")
            primary = replyTo.isEmpty ? senders : replyTo
        }
        var seen = Set<String>()
        to = primary.filter { seen.insert($0.lowercased()).inserted }
        if let own { seen.insert(own) }
        let others = sentByMe ? copied : recipients + copied
        cc = all ? others.filter { seen.insert($0.lowercased()).inserted } : []
        self.subject = Self.replySubject(subject)

        let messageID = MIMEHeader.messageID(message.messageID)
        inReplyTo = messageID
        var references = MIMEHeader.messageIDs(in: MIMEHeader.clean(message.references ?? ""))
        if let messageID, !references.contains(messageID) { references.append(messageID) }
        self.references = references
    }

    /// Replies to `message` in `thread`, borrowing the thread's latest subject when the message has none.
    public init(replyingTo message: MailMessage, in thread: MailThread, all: Bool, ownAddress: String?) {
        let subject =
            message.subject.isEmpty
            ? thread.conversation.last(where: { !$0.subject.isEmpty })?.subject ?? ""
            : message.subject
        self.init(replyingTo: message, subject: subject, all: all, ownAddress: ownAddress)
    }

    /// The reply text followed by the quoted original, or just the reply when the original body isn't loaded.
    public static func body(
        _ text: String, quoting original: String?, from message: MailMessage,
        locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        let reply = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let quoted = (original ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !quoted.isEmpty else { return reply }
        var style = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale)
        style.timeZone = timeZone
        let sender = message.sender.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = quoted.components(separatedBy: .newlines).map { line in
            line.isEmpty ? ">" : "> " + line
        }
        return reply + "\n\nOn \(message.date.formatted(style)), \(sender) wrote:\n" + lines.joined(separator: "\n")
    }

    static func replySubject(_ subject: String) -> String {
        // Each line break, with the whitespace around it (as in a folded header), becomes one space.
        let trimmed = subject.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !trimmed.isEmpty else { return "" }
        return trimmed.lowercased().hasPrefix("re:") ? trimmed : "Re: " + trimmed
    }

    /// The bare addresses in an address header, without display names.
    static func addresses(in header: String) -> [String] {
        MailAddress.list(in: header).map(\.address)
    }
}
