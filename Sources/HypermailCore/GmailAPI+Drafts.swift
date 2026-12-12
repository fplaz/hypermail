import Foundation

/// A page of `drafts.list`: each draft's ID with its current message and thread.
public struct GmailDraftPage: Sendable {
    public let drafts: [DraftIdentity]
    public let nextPage: String?
}

/// A draft read with `drafts.get` (`format=full`): the headers an editor needs and its readable body.
public struct GmailDraftDetail: Sendable, Equatable {
    public let identity: DraftIdentity
    public let to: String
    public let cc: String
    public let bcc: String
    public let subject: String
    public let inReplyTo: String?
    public let references: String?
    /// The body as plain text: the text/plain part, or the HTML part converted to text, with a quoted original
    /// Gmail added on the web removed.
    public let body: String
}

/// Gmail's `users.drafts` endpoints. Every draft is a DRAFT-labelled message, and every update replaces that
/// message with a new one, so callers keep track of drafts by `DraftIdentity.draftID`.
extension GmailAPI {
    /// `drafts.create`. Pass the conversation's thread ID for a reply, or nil for a new message.
    public func createDraft(raw: String, threadID: String?) async throws -> DraftIdentity {
        let body = try JSONEncoder().encode(DraftBody(id: nil, message: .init(raw: raw, threadId: threadID)))
        return try await decode(DraftResponse.self, path: ["drafts"], body: body).identity()
    }

    /// `drafts.update`, which replaces the draft's content and gives it a new message ID.
    /// - Throws: `GmailError.http(404)` when the draft no longer exists, for example after it was sent or deleted
    ///   elsewhere.
    public func updateDraft(id: String, raw: String, threadID: String?) async throws -> DraftIdentity {
        let body = try JSONEncoder().encode(DraftBody(id: id, message: .init(raw: raw, threadId: threadID)))
        return try await decode(DraftResponse.self, path: ["drafts", id], body: body, method: .put).identity()
    }

    /// `drafts.get` with `format=full`, parsed into the fields an editor shows.
    /// - Throws: `GmailError.http(404)` when there's no such draft.
    public func getDraft(id: String) async throws -> GmailDraftDetail {
        let response = try await decode(
            DraftResponse.self, path: ["drafts", id], query: [URLQueryItem(name: "format", value: "full")])
        let identity = try response.identity()
        let payload = response.message?.payload
        var body = ""
        if let part = payload?.displayPart {
            let text = try await text(of: part, in: identity.messageID)
            body =
                part.mimeType?.lowercased() == "text/html"
                ? MailText.plainText(fromHTML: MailText.removingQuotedHTML(text))
                : MailText.removingQuotedReply(text)
        }
        return GmailDraftDetail(
            identity: identity, to: payload?.header("To") ?? "", cc: payload?.header("Cc") ?? "",
            bcc: payload?.header("Bcc") ?? "", subject: payload?.header("Subject") ?? "",
            inReplyTo: payload?.header("In-Reply-To"), references: payload?.header("References"), body: body)
    }

    /// One page of `drafts.list`, up to 500 drafts. Pass the previous page's `nextPage` to continue.
    public func listDrafts(pageToken: String? = nil) async throws -> GmailDraftPage {
        struct Response: Decodable {
            let drafts: [DraftResponse]?
            let nextPageToken: String?
        }
        var query = [URLQueryItem(name: "maxResults", value: "500")]
        if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        let response = try await decode(Response.self, path: ["drafts"], query: query)
        return GmailDraftPage(
            drafts: (response.drafts ?? []).compactMap { try? $0.identity() }, nextPage: response.nextPageToken)
    }

    /// `drafts.delete`, which deletes the draft permanently. A draft that's already gone counts as deleted.
    public func deleteDraft(id: String) async throws {
        do {
            _ = try await request(path: ["drafts", id], method: .delete)
        } catch GmailError.http(404) {
            return
        }
    }

    /// `drafts.send`, which sends `raw` in place of the draft's saved content and removes the draft.
    /// - Throws: `GmailError.http(404)` when the draft no longer exists.
    public func sendDraft(id: String, raw: String, threadID: String?) async throws -> GmailSentMessage {
        let body = try JSONEncoder().encode(DraftBody(id: id, message: .init(raw: raw, threadId: threadID)))
        return try await decode(GmailSentMessage.self, path: ["drafts", "send"], body: body)
    }
}

/// The Draft resource a request sends. Nil fields are left out of the JSON.
private struct DraftBody: Encodable {
    struct Message: Encodable {
        let raw: String
        let threadId: String?
    }
    let id: String?
    let message: Message
}

/// The Draft resource Gmail returns. `drafts.list` fills in only the message's `id` and `threadId`.
private struct DraftResponse: Decodable {
    struct Message: Decodable {
        let id: String?
        let threadId: String?
        let payload: GmailPart?
    }
    let id: String
    let message: Message?

    func identity() throws -> DraftIdentity {
        guard let messageID = message?.id, let threadID = message?.threadId else { throw GmailError.invalidResponse }
        return DraftIdentity(draftID: id, messageID: messageID, threadID: threadID)
    }
}
