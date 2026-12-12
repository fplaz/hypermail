import Foundation

public enum MailText {
    public static func decodeBody(_ value: String, contentType: String? = nil) -> String? {
        guard let data = Base64URL.decode(value) else { return nil }

        let charset = contentType?.split(separator: ";").dropFirst().first { parameter in
            parameter.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("charset=")
        }?.split(separator: "=", maxSplits: 1).last?
        .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'")))
        .lowercased()
        switch charset {
        case "iso-8859-1", "latin1": return String(data: data, encoding: .isoLatin1)
        case "windows-1252": return String(data: data, encoding: .windowsCP1252)
        case "utf-16": return String(data: data, encoding: .utf16)
        default: return String(decoding: data, as: UTF8.self)
        }
    }

    public static func plainText(fromHTML value: String) -> String {
        let withoutNonContent = value.replacingOccurrences(
            of: "(?is)<!--.*?-->|<(script|style|head|noscript|template)\\b[^>]*>.*?</\\1\\s*>",
            with: "", options: .regularExpression
        )
        let withLines = withoutNonContent.replacingOccurrences(
            of: "(?i)<br\\b[^>]*>|</(?:p|div|li|h[1-6]|tr|blockquote)\\s*>",
            with: "\n", options: .regularExpression
        )
        let withoutTags = withLines.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        return decodeEntities(withoutTags)
            .replacingOccurrences(of: "[\\t ]{2,}", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\n[\\t \\n]*\\n", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Plain text without a trailing quoted original: an "On … wrote:" line (which Gmail may wrap onto a second
    /// line) followed only by `>` lines and blank lines. Text without such a quote comes back with `\n` line
    /// endings and is otherwise unchanged.
    public static func removingQuotedReply(_ value: String) -> String {
        let text = value.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        var end = lines.count
        var quotes = false
        while end > 0, lines[end - 1].isEmpty || lines[end - 1].hasPrefix(">") {
            quotes = quotes || lines[end - 1].hasPrefix(">")
            end -= 1
        }
        guard quotes, end > 0, lines[end - 1].hasSuffix("wrote:") else { return text }
        var start = end - 1
        if !lines[start].hasPrefix("On "), start > 0 { start -= 1 }
        guard lines[start].hasPrefix("On ") else { return text }
        let kept = text.components(separatedBy: "\n").prefix(start).joined(separator: "\n")
        return kept.replacingOccurrences(of: "\\s+\\z", with: "", options: .regularExpression)
    }

    /// HTML without the quoted original Gmail adds to a reply: everything from its `gmail_quote` block on.
    public static func removingQuotedHTML(_ value: String) -> String {
        value.replacingOccurrences(
            of: #"(?is)<(?:div|blockquote)\b[^>]*\bclass\s*=\s*["'][^"']*\bgmail_quote\b.*\z"#, with: "",
            options: .regularExpression)
    }

    public static func decodeEntities(_ value: String) -> String {
        let named = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
            "ndash": "–", "mdash": "—", "hellip": "…", "lsquo": "‘", "rsquo": "’",
            "ldquo": "“", "rdquo": "”"
        ]
        // Unicode-scalar semantics match NSRegularExpression, so a combining mark after `;` can't hide an entity.
        let pattern = #/&(#(?:[xX][0-9a-fA-F]+|[0-9]+)|[A-Za-z]+);/#.matchingSemantics(.unicodeScalar)
        return value.replacing(pattern) { match in
            let name = String(match.output.1)
            var replacement = named[name]
            if name.hasPrefix("#") {
                let hexadecimal = name.dropFirst().first?.lowercased() == "x"
                let digits = name.dropFirst(hexadecimal ? 2 : 1)
                if let code = UInt32(digits, radix: hexadecimal ? 16 : 10), let scalar = UnicodeScalar(code) {
                    replacement = String(scalar)
                }
            }
            return replacement ?? String(match.output.0)
        }
    }
}
