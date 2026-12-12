import Foundation

// The Gmail API's JSON for threads, messages, and MIME parts, shared by `GmailAPI` and its drafts extension.

struct GmailThreadResponse: Decodable {
    let id: String
    let historyId: String?
    let messages: [Message]?

    struct Message: Decodable {
        let id: String
        let labelIds: [String]?
        let internalDate: String?
        let snippet: String?
        let payload: GmailPart?
    }

    var thread: MailThread? {
        guard let messages, !messages.isEmpty else { return nil }
        return MailThread(
            id: id,
            messages: messages.map {
                MailMessage(
                    id: $0.id, labels: Set($0.labelIds ?? []),
                    sender: $0.payload?.header("From") ?? "Unknown sender",
                    recipient: $0.payload?.header("To") ?? "",
                    subject: $0.payload?.header("Subject") ?? "",
                    date: Date(timeIntervalSince1970: (Double($0.internalDate ?? "") ?? 0) / 1000),
                    snippet: MailText.decodeEntities($0.snippet ?? ""),
                    cc: $0.payload?.header("Cc"), replyTo: $0.payload?.header("Reply-To"),
                    messageID: $0.payload?.header("Message-ID"), references: $0.payload?.header("References")
                )
            }, gmailHistoryID: historyId)
    }
}

struct GmailPartBody: Decodable {
    let data: String?
    let attachmentId: String?
}

struct GmailPart: Decodable {
    struct Header: Decodable {
        let name: String
        let value: String
    }
    let mimeType: String?
    let filename: String?
    let headers: [Header]?
    let body: GmailPartBody?
    let parts: [GmailPart]?

    func header(_ name: String) -> String? {
        headers?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    var displayPart: GmailPart? {
        let candidates = readableParts
        return candidates.first { $0.mimeType?.lowercased() == "text/plain" } ?? candidates.first
    }

    private var readableParts: [GmailPart] {
        guard filename?.isEmpty != false,
            header("Content-Disposition")?.lowercased().hasPrefix("attachment") != true
        else { return [] }
        if mimeType?.lowercased() == "message/rfc822" { return [] }
        if ["text/plain", "text/html"].contains(mimeType?.lowercased() ?? ""),
            body?.data != nil || body?.attachmentId != nil
        {
            return [self]
        }
        return (parts ?? []).flatMap(\.readableParts)
    }
}
