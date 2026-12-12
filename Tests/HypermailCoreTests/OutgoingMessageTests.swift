import Foundation
import Testing

@testable import HypermailCore

@Suite("Outgoing messages")
struct OutgoingMessageTests {
    private let gmt = TimeZone(secondsFromGMT: 0) ?? .current
    private let sent = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("Headers are complete and every line ends in CRLF")
    func headersAndLineEndings() throws {
        let message = try OutgoingMessage(
            from: MailAddress(address: "me@example.com"),
            to: [MailAddress(name: "Jane Doe", address: "jane@example.com")],
            cc: [MailAddress(address: "bob@example.com")], bcc: [MailAddress(address: "hidden@example.com")],
            subject: "Plans", body: "Line one\nLine two\r\nLine three", date: sent)
        let rendered = message.rendered(timeZone: gmt)
        let parts = rendered.components(separatedBy: "\r\n\r\n")
        let headers = parts[0].components(separatedBy: "\r\n")
        #expect(
            headers == [
                "From: me@example.com",
                "To: Jane Doe <jane@example.com>",
                "Cc: bob@example.com",
                "Bcc: hidden@example.com",
                "Subject: Plans",
                "Date: Tue, 14 Nov 2023 22:13:20 +0000",
                "MIME-Version: 1.0",
                "Content-Type: text/plain; charset=utf-8",
                "Content-Transfer-Encoding: quoted-printable"
            ])
        #expect(parts.dropFirst().joined(separator: "\r\n\r\n") == "Line one\r\nLine two\r\nLine three")
        #expect(!rendered.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
        #expect(!rendered.replacingOccurrences(of: "\r\n", with: "").contains("\r"))
    }

    @Test("Non-ASCII subjects become encoded words that round-trip")
    func encodedWordSubject() throws {
        let short = try message(subject: "Café ☕ plans").rendered(timeZone: gmt)
        #expect(short.contains("Subject: =?UTF-8?B?Q2Fmw6kg4piVIHBsYW5z?=\r\n"))

        let long = String(repeating: "Résumé review für Jürgen 👩‍👩‍👧 ", count: 4)
        let rendered = try message(subject: long).rendered(timeZone: gmt)
        let subject = try #require(Self.header("Subject", in: rendered))
        let words = subject.split(separator: " ")
        #expect(words.count > 1)
        #expect(words.allSatisfy { $0.count <= 75 && $0.hasPrefix("=?UTF-8?B?") && $0.hasSuffix("?=") })
        let decoded = try words.map { word in
            let payload = word.dropFirst("=?UTF-8?B?".count).dropLast(2)
            return try #require(Data(base64Encoded: String(payload)).map { String(decoding: $0, as: UTF8.self) })
        }.joined()
        #expect(decoded == long.trimmingCharacters(in: .whitespaces))
    }

    @Test("Display names are quoted or encoded as needed")
    func displayNames() throws {
        let rendered = try OutgoingMessage(
            from: MailAddress(name: "José Núñez", address: "jose@example.com"),
            to: [
                MailAddress(name: "Doe, Jane", address: "jane@example.com"),
                MailAddress(name: #"Sam "S" Lee"#, address: "sam@example.com")
            ], subject: "Hi", body: "", date: sent
        ).rendered(timeZone: gmt)
        #expect(rendered.hasPrefix("From: =?UTF-8?B?Sm9zw6kgTsO6w7Fleg==?= <jose@example.com>\r\n"))
        #expect(rendered.contains(#"To: "Doe, Jane" <jane@example.com>, "Sam \"S\" Lee" <sam@example.com>"#))
    }

    @Test("Long address lists fold onto continuation lines")
    func foldedRecipients() throws {
        let recipients = (1...8).map { MailAddress(address: "person\($0)@example.com") }
        let rendered = try OutgoingMessage(
            from: MailAddress(address: "me@example.com"), to: recipients, subject: "Hi", body: "", date: sent
        ).rendered(timeZone: gmt)
        let to = try #require(Self.header("To", in: rendered))
        #expect(MailAddress.list(in: to).map(\.address) == recipients.map(\.address))
        let lines = rendered.components(separatedBy: "\r\n\r\n")[0].components(separatedBy: "\r\n")
        #expect(lines.allSatisfy { $0.count <= 78 })
        #expect(lines.contains { $0.hasPrefix(" person") })
    }

    @Test("Quoted-printable keeps lines short and encodes non-ASCII, =, and trailing spaces")
    func quotedPrintableBody() throws {
        let longLine = String(repeating: "abcdefghij", count: 20) + " é"
        let body = "café = coffee \nTabs\tstay\n\(longLine)\n\nend"
        let rendered = try message(body: body).rendered(timeZone: gmt)
        let encoded = rendered.components(separatedBy: "\r\n\r\n").dropFirst().joined(separator: "\r\n\r\n")
        #expect(encoded.hasPrefix("caf=C3=A9 =3D coffee=20\r\nTabs\tstay\r\n"))
        #expect(encoded.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 76 })
        #expect(encoded.contains("=\r\n"))
        #expect(encoded.utf8.allSatisfy { $0 < 0x80 })
        #expect(Self.decodeQuotedPrintable(encoded) == body.replacingOccurrences(of: "\n", with: "\r\n"))
    }

    @Test("Line breaks in header values can't inject headers")
    func headerInjection() throws {
        let rendered = try OutgoingMessage(
            from: MailAddress(name: "Me\r\nBcc: evil@example.com", address: "me@example.com"),
            to: [MailAddress(address: "jane@example.com")],
            subject: "Hello\r\nBcc: evil@example.com\nX-Evil: 1", body: "Hi",
            date: sent, inReplyTo: "<a@example.com>\r\nX-Evil: 2", references: ["<b@example.com>\nX-Evil: 3"]
        ).rendered(timeZone: gmt)
        let headers = rendered.components(separatedBy: "\r\n\r\n")[0].components(separatedBy: "\r\n")
        #expect(!headers.contains { $0.hasPrefix("Bcc:") || $0.hasPrefix("X-Evil") })
        #expect(headers.contains("Subject: Hello  Bcc: evil@example.com X-Evil: 1"))
        #expect(throws: ComposeError.invalidAddress("jane@example.com\r\nBcc: evil@example.com")) {
            try MailAddress.field("jane@example.com\r\nBcc: evil@example.com")
        }
    }

    @Test("Replies carry In-Reply-To and References")
    func threadingHeaders() throws {
        let rendered = try OutgoingMessage(
            from: MailAddress(address: "me@example.com"), to: [MailAddress(address: "jane@example.com")],
            subject: "Re: Plans", body: "Yes", date: sent, messageID: "new@example.com",
            inReplyTo: "<two@example.com>", references: ["<one@example.com>", "<two@example.com>"]
        ).rendered(timeZone: gmt)
        #expect(rendered.contains("\r\nMessage-ID: <new@example.com>\r\n"))
        #expect(rendered.contains("\r\nIn-Reply-To: <two@example.com>\r\n"))
        #expect(rendered.contains("\r\nReferences: <one@example.com> <two@example.com>\r\n"))
    }

    @Test("Raw output is base64url without padding and decodes to the message")
    func base64URLRaw() throws {
        let message = try message(subject: "??>>~~ ünïcode", body: "??>>~~ body ÿ")
        let raw = message.raw(timeZone: gmt)
        #expect(!raw.contains("+") && !raw.contains("/") && !raw.contains("="))
        let data = try #require(Base64URL.decode(raw))
        #expect(String(decoding: data, as: UTF8.self) == message.rendered(timeZone: gmt))
    }

    @Test("A message needs a sender and at least one recipient")
    func requiresAddresses() {
        #expect(throws: ComposeError.noRecipients) {
            try OutgoingMessage(from: MailAddress(address: "me@example.com"), to: [], subject: "", body: "")
        }
        #expect(throws: ComposeError.missingSender) {
            try OutgoingMessage(
                from: MailAddress(address: ""), to: [MailAddress(address: "a@example.com")], subject: "", body: "")
        }
    }

    @Test("Compose fields accept commas, semicolons, and display names")
    func composeFields() throws {
        let parsed = try MailAddress.field(#"Jane <jane@example.com>; "Doe, Bob" <bob@example.com>, sam@example.com,"#)
        #expect(
            parsed == [
                MailAddress(name: "Jane", address: "jane@example.com"),
                MailAddress(name: "Doe, Bob", address: "bob@example.com"),
                MailAddress(address: "sam@example.com")
            ])
        #expect(try MailAddress.field("  ").isEmpty)
        #expect(throws: ComposeError.invalidAddress("jane")) { try MailAddress.field("sam@example.com, jane") }
        #expect(throws: ComposeError.invalidAddress("@example.com")) { try MailAddress.field("@example.com") }
    }

    private func message(subject: String = "Hi", body: String = "Hello") throws -> OutgoingMessage {
        try OutgoingMessage(
            from: MailAddress(address: "me@example.com"), to: [MailAddress(address: "jane@example.com")],
            subject: subject, body: body, date: sent)
    }

    /// The value of a header, with folded continuation lines joined by a space.
    private static func header(_ name: String, in message: String) -> String? {
        let lines = message.components(separatedBy: "\r\n\r\n")[0].components(separatedBy: "\r\n")
        guard let start = lines.firstIndex(where: { $0.hasPrefix(name + ": ") }) else { return nil }
        var value = String(lines[start].dropFirst(name.count + 2))
        for line in lines[(start + 1)...] {
            guard line.hasPrefix(" ") else { break }
            value += line
        }
        return value
    }

    private static func decodeQuotedPrintable(_ value: String) -> String {
        let joined = value.replacingOccurrences(of: "=\r\n", with: "")
        var bytes: [UInt8] = []
        var index = joined.utf8.startIndex
        let utf8 = joined.utf8
        while index < utf8.endIndex {
            let byte = utf8[index]
            if byte == UInt8(ascii: "="),
                let end = utf8.index(index, offsetBy: 3, limitedBy: utf8.endIndex),
                let decoded = UInt8(String(decoding: utf8[utf8.index(after: index)..<end], as: UTF8.self), radix: 16)
            {
                bytes.append(decoded)
                index = end
            } else {
                bytes.append(byte)
                index = utf8.index(after: index)
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
