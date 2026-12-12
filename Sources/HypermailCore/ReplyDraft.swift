import Foundation

/// A reply built from the fields Gmail metadata gives us (From, To, Subject) and opened as a `mailto:` URL.
public struct ReplyDraft: Hashable, Sendable {
    public let to: [String]
    public let cc: [String]
    public let subject: String

    public init(replyingTo message: MailMessage, subject: String, all: Bool, ownAddress: String?) {
        let own = ownAddress?.lowercased()
        let senders = Self.addresses(in: message.sender)
        let recipients = Self.addresses(in: message.recipient)
        let sentByMe = own.map { own in senders.contains { $0.lowercased() == own } } ?? false
        // Replying to your own message goes back to the people you wrote to, as Gmail does.
        let others = recipients.filter { $0.lowercased() != own }
        let primary = sentByMe && !recipients.isEmpty ? (others.isEmpty ? recipients : others) : senders
        var seen = Set<String>()
        to = primary.filter { seen.insert($0.lowercased()).inserted }
        if let own { seen.insert(own) }
        cc = all ? recipients.filter { seen.insert($0.lowercased()).inserted } : []
        self.subject = Self.replySubject(subject)
    }

    /// Replies to `message` in `thread`, borrowing the thread's latest subject when the message has none.
    public init(replyingTo message: MailMessage, in thread: MailThread, all: Bool, ownAddress: String?) {
        let subject =
            message.subject.isEmpty
            ? thread.messages.last(where: { !$0.subject.isEmpty })?.subject ?? ""
            : message.subject
        self.init(replyingTo: message, subject: subject, all: all, ownAddress: ownAddress)
    }

    /// A `mailto:` URL with every component percent-encoded, so `+`, `&`, `?`, `#`, and non-ASCII survive intact.
    public var url: URL? {
        let address = Self.unreserved.union(CharacterSet(charactersIn: "@"))
        func encode(_ list: [String]) -> String {
            list.compactMap { $0.addingPercentEncoding(withAllowedCharacters: address) }.joined(separator: ",")
        }
        var query: [String] = []
        if !cc.isEmpty { query.append("cc=" + encode(cc)) }
        if let subject = subject.addingPercentEncoding(withAllowedCharacters: Self.unreserved), !subject.isEmpty {
            query.append("subject=" + subject)
        }
        return URL(string: "mailto:" + encode(to) + (query.isEmpty ? "" : "?" + query.joined(separator: "&")))
    }

    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    static func replySubject(_ subject: String) -> String {
        // Each line break, with the whitespace around it (as in a folded header), becomes one space.
        let trimmed = subject.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !trimmed.isEmpty else { return "" }
        return trimmed.lowercased().hasPrefix("re:") ? trimmed : "Re: " + trimmed
    }

    /// Splits an address header such as `"Doe, Jane" <jane@example.com>, sam@example.com` into bare addresses.
    static func addresses(in header: String) -> [String] {
        var entries: [String] = []
        var current = ""
        var quoted = false
        var bracketed = false
        var escaped = false
        for character in header {
            if escaped {
                current.append(character)
                escaped = false
                continue
            }
            switch character {
            case "\\" where quoted: escaped = true
            case "\"": quoted.toggle()
            case "<" where !quoted: bracketed = true
            case ">" where !quoted: bracketed = false
            case "," where !quoted && !bracketed:
                entries.append(current)
                current = ""
                continue
            default: break
            }
            current.append(character)
        }
        entries.append(current)
        return entries.compactMap { entry in
            var address = Substring(entry)
            if let open = entry.lastIndex(of: "<"), let close = entry[open...].firstIndex(of: ">") {
                address = entry[entry.index(after: open)..<close]
            }
            let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.contains("@") && !trimmed.contains(where: \.isWhitespace) ? trimmed : nil
        }
    }
}
