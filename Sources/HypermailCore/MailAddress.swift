import Foundation

/// One mailbox from an address header or a compose field, such as `"Doe, Jane" <jane@example.com>`.
public struct MailAddress: Hashable, Sendable {
    public let name: String
    public let address: String

    public init(name: String = "", address: String) {
        self.name = name
        self.address = address
    }

    /// The valid mailboxes in a header such as `"Doe, Jane" <jane@example.com>, sam@example.com`.
    /// Entries without a usable address, like `undisclosed-recipients:;`, are skipped.
    public static func list(in header: String) -> [Self] {
        entries(in: header).compactMap(parse)
    }

    /// The mailboxes typed into a compose field. Commas or semicolons separate them.
    /// - Throws: `ComposeError.invalidAddress` for the first entry that isn't an address.
    public static func field(_ value: String) throws -> [Self] {
        try entries(in: value).compactMap { entry in
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            guard let mailbox = parse(trimmed) else { throw ComposeError.invalidAddress(trimmed) }
            return mailbox
        }
    }

    /// Splits a header at commas and semicolons that aren't inside quotes or angle brackets.
    static func entries(in header: String) -> [String] {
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
            case ",", ";":
                guard quoted || bracketed else {
                    entries.append(current)
                    current = ""
                    continue
                }
            default: break
            }
            current.append(character)
        }
        entries.append(current)
        return entries
    }

    private static func parse(_ entry: String) -> Self? {
        var address = Substring(entry)
        var name = Substring("")
        if let open = entry.lastIndex(of: "<"), let close = entry[open...].firstIndex(of: ">") {
            address = entry[entry.index(after: open)..<close]
            name = entry[..<open]
        }
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isAddress(trimmed) else { return nil }
        return Self(name: unquoted(name.trimmingCharacters(in: .whitespacesAndNewlines)), address: trimmed)
    }

    private static func isAddress(_ value: String) -> Bool {
        guard let at = value.lastIndex(of: "@"), at != value.startIndex, value.index(after: at) != value.endIndex
        else { return false }
        let forbidden = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
            .union(CharacterSet(charactersIn: "<>,;\"()[]\\"))
        return value.unicodeScalars.allSatisfy { !forbidden.contains($0) }
    }

    private static func unquoted(_ name: String) -> String {
        guard name.count >= 2, name.hasPrefix("\""), name.hasSuffix("\"") else { return name }
        var result = ""
        var escaped = false
        for character in name.dropFirst().dropLast() {
            if !escaped, character == "\\" {
                escaped = true
                continue
            }
            escaped = false
            result.append(character)
        }
        return result
    }
}

/// Problems with a message the user is about to send.
public enum ComposeError: LocalizedError, Equatable {
    case noRecipients
    case invalidAddress(String)
    case missingSender

    public var errorDescription: String? {
        switch self {
        case .noRecipients: return "Add at least one recipient."
        case .invalidAddress(let entry): return "“\(entry)” isn’t a valid email address."
        case .missingSender: return "Connect a Gmail account to send mail."
        }
    }
}
