import Foundation

/// A plain-text email rendered as an RFC 5322 message with a single MIME part, ready for Gmail's `raw` field.
public struct OutgoingMessage: Hashable, Sendable {
    public var from: MailAddress
    public var to: [MailAddress]
    public var cc: [MailAddress]
    public var bcc: [MailAddress]
    public var subject: String
    public var body: String
    public var date: Date
    /// Leave this out and Gmail assigns one.
    public var messageID: String?
    public var inReplyTo: String?
    public var references: [String]

    public init(
        from: MailAddress, to: [MailAddress], cc: [MailAddress] = [], bcc: [MailAddress] = [],
        subject: String, body: String, date: Date = Date(), messageID: String? = nil,
        inReplyTo: String? = nil, references: [String] = []
    ) throws {
        guard !from.address.isEmpty else { throw ComposeError.missingSender }
        guard !(to + cc + bcc).isEmpty else { throw ComposeError.noRecipients }
        self.from = from
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.subject = subject
        self.body = body
        self.date = date
        self.messageID = messageID
        self.inReplyTo = inReplyTo
        self.references = references
    }

    /// The full message with CRLF line endings.
    public func rendered(timeZone: TimeZone = .current) -> String {
        var headers = [MIMEHeader.line("From", MIMEHeader.address(from))]
        for (name, list) in [("To", to), ("Cc", cc), ("Bcc", bcc)] where !list.isEmpty {
            headers.append(MIMEHeader.list(name, list.map(MIMEHeader.address)))
        }
        headers.append(MIMEHeader.line("Subject", MIMEHeader.text(subject)))
        headers.append(MIMEHeader.line("Date", MIMEHeader.date(date, timeZone: timeZone)))
        if let messageID = MIMEHeader.messageID(messageID) { headers.append(MIMEHeader.line("Message-ID", messageID)) }
        if let inReplyTo = MIMEHeader.messageID(inReplyTo) { headers.append(MIMEHeader.line("In-Reply-To", inReplyTo)) }
        let references = references.compactMap(MIMEHeader.messageID)
        if !references.isEmpty { headers.append(MIMEHeader.list("References", references, separator: "")) }
        headers += [
            "MIME-Version: 1.0",
            "Content-Type: text/plain; charset=utf-8",
            "Content-Transfer-Encoding: quoted-printable"
        ]
        return headers.joined(separator: "\r\n") + "\r\n\r\n" + QuotedPrintable.encode(body)
    }

    /// The rendered message, base64url-encoded for the Gmail API.
    public func raw(timeZone: TimeZone = .current) -> String {
        Base64URL.encode(Data(rendered(timeZone: timeZone).utf8))
    }
}

enum MIMEHeader {
    /// Replaces line breaks and other control characters, so a value can't start a new header.
    static func clean(_ value: String) -> String {
        // C0 and C1 controls plus Unicode line separators. Format characters such as emoji joiners stay.
        var scalars = String.UnicodeScalarView()
        for scalar in value.unicodeScalars {
            let isControl = scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value)
            scalars.append(isControl || CharacterSet.newlines.contains(scalar) ? " " : scalar)
        }
        return String(scalars).trimmingCharacters(in: .whitespaces)
    }

    static func line(_ name: String, _ value: String) -> String { name + ": " + value }

    /// A header whose items are folded onto continuation lines once a line passes 76 characters.
    static func list(_ name: String, _ items: [String], separator: String = ",") -> String {
        var lines: [String] = []
        var current = name + ":"
        for (index, item) in items.enumerated() {
            let piece = item + (index < items.count - 1 ? separator : "")
            if current.count + 1 + piece.count > 76, current != name + ":" {
                lines.append(current)
                current = ""
            }
            current += " " + piece
        }
        lines.append(current)
        return lines.joined(separator: "\r\n")
    }

    static func address(_ mailbox: MailAddress) -> String {
        let address = clean(mailbox.address).filter { !$0.isWhitespace && $0 != "<" && $0 != ">" }
        let name = clean(mailbox.name)
        guard !name.isEmpty else { return address }
        return phrase(name) + " <" + address + ">"
    }

    /// A display name as an atom, a quoted string, or RFC 2047 encoded words when it isn't ASCII.
    static func phrase(_ name: String) -> String {
        guard isPlainASCII(name) else { return encodedWords(name, separator: " ") }
        let specials = CharacterSet(charactersIn: "()<>[]:;@\\,.\"")
        guard name.unicodeScalars.contains(where: specials.contains) else { return name }
        let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"" + escaped + "\""
    }

    /// Unstructured text such as a subject, encoded when it isn't plain ASCII.
    static func text(_ value: String) -> String {
        let cleaned = clean(value)
        guard isPlainASCII(cleaned), !cleaned.contains("=?"), cleaned.count <= 900 else {
            return encodedWords(cleaned, separator: "\r\n ")
        }
        return cleaned
    }

    static func messageID(_ value: String?) -> String? {
        messageIDs(in: clean(value ?? "")).first
    }

    /// The `<id>` tokens in a Message-ID or References header. A bare ID without brackets gets them added.
    static func messageIDs(in header: String) -> [String] {
        let tokens = header.matches(of: #/<[^<>\s]+>/#).map { String($0.output) }
        if !tokens.isEmpty { return tokens }
        let bare = header.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bare.isEmpty, !bare.contains(where: { $0.isWhitespace || $0 == "<" || $0 == ">" }) else { return [] }
        return ["<" + bare + ">"]
    }

    static func date(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return formatter.string(from: date)
    }

    private static func isPlainASCII(_ value: String) -> Bool {
        value.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value < 0x7F }
    }

    /// RFC 2047 `B` encoded words. Each word stays within 75 characters and never splits a character.
    private static func encodedWords(_ value: String, separator: String) -> String {
        var chunks: [String] = []
        var current = ""
        for character in value {
            if !current.isEmpty, current.utf8.count + character.utf8.count > 45 {
                chunks.append(current)
                current = ""
            }
            current.append(character)
        }
        if !current.isEmpty || chunks.isEmpty { chunks.append(current) }
        return chunks.map { "=?UTF-8?B?" + Data($0.utf8).base64EncodedString() + "?=" }.joined(separator: separator)
    }
}

/// Quoted-printable body encoding (RFC 2045). Lines end in CRLF and stay within 76 characters.
enum QuotedPrintable {
    static func encode(_ text: String) -> String {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return normalized.split(separator: "\n", omittingEmptySubsequences: false)
            .map { encodeLine(Array($0.utf8)) }
            .joined(separator: "\r\n")
    }

    private static func encodeLine(_ bytes: [UInt8]) -> String {
        var lines: [String] = []
        var current = ""
        for (index, byte) in bytes.enumerated() {
            let isLast = index == bytes.count - 1
            let literal =
                (byte >= 33 && byte <= 126 && byte != UInt8(ascii: "="))
                || ((byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t")) && !isLast)
            let token = literal ? String(UnicodeScalar(byte)) : String(format: "=%02X", byte)
            // Leave room for the soft line break's trailing "=".
            if current.utf8.count + token.utf8.count > 75 {
                lines.append(current + "=")
                current = ""
            }
            current += token
        }
        lines.append(current)
        return lines.joined(separator: "\r\n")
    }
}
