import Foundation
import Testing

@testable import HypermailCore

@Suite("Gmail drafts API")
struct GmailDraftAPITests {
    @Test("Create posts the raw message, with the thread ID only for a reply")
    func create() async throws {
        let log = CallLog()
        let api = fakeGmail(log) { call in
            call.contains("threadId")
                ? (#"{"id":"r-1","message":{"id":"m-1","threadId":"conversation","labelIds":["DRAFT"]}}"#, 200)
                : (#"{"id":"r-2","message":{"id":"m-2","threadId":"own-thread"}}"#, 200)
        }
        let reply = try await api.createDraft(raw: "cmF3", threadID: "conversation")
        #expect(reply == DraftIdentity(draftID: "r-1", messageID: "m-1", threadID: "conversation"))
        let message = try await api.createDraft(raw: "bmV3", threadID: nil)
        #expect(message == DraftIdentity(draftID: "r-2", messageID: "m-2", threadID: "own-thread"))
        #expect(
            await log.calls == [
                #"POST drafts {"message":{"raw":"cmF3","threadId":"conversation"}}"#,
                #"POST drafts {"message":{"raw":"bmV3"}}"#
            ])
    }

    @Test("Update puts the whole draft and returns its new message ID")
    func update() async throws {
        let log = CallLog()
        let api = fakeGmail(log) { _ in (#"{"id":"r-1","message":{"id":"m-2","threadId":"conversation"}}"#, 200) }
        let updated = try await api.updateDraft(id: "r-1", raw: "cmF3", threadID: "conversation")
        #expect(updated.messageID == "m-2")
        #expect(await log.calls == [#"PUT drafts/r-1 {"id":"r-1","message":{"raw":"cmF3","threadId":"conversation"}}"#])
    }

    @Test("Update reports a draft that's gone as HTTP 404")
    func updateMissing() async throws {
        let api = fakeGmail(CallLog()) { _ in (#"{"error":{"code":404}}"#, 404) }
        await #expect(throws: GmailError.http(404)) {
            try await api.updateDraft(id: "gone", raw: "cmF3", threadID: nil)
        }
    }

    @Test("Get reads the headers and the text part of a multipart draft, without Gmail's quoted original")
    func getMultipart() async throws {
        let log = CallLog()
        let text =
            "Sounds good.\r\n\r\nOn Mon, Jan 6, 2025 at 9:00 AM Alice Example <alice@example.com>\r\nwrote:\r\n\r\n> Lunch?\r\n"
        let api = fakeGmail(log) { _ in
            (
                """
                {"id":"r-1","message":{"id":"m-1","threadId":"conversation","labelIds":["DRAFT"],"payload":{
                  "mimeType":"multipart/alternative","headers":[
                    {"name":"To","value":"Alice Example <alice@example.com>"},{"name":"Cc","value":"bob@example.com"},
                    {"name":"Bcc","value":"carol@example.com"},{"name":"Subject","value":"Re: Lunch"},
                    {"name":"In-Reply-To","value":"<one@example.com>"},{"name":"References","value":"<zero@example.com> <one@example.com>"},
                    {"name":"Message-ID","value":"<draft@example.com>"}],
                  "parts":[
                    {"mimeType":"text/plain","headers":[{"name":"Content-Type","value":"text/plain; charset=UTF-8"}],
                     "body":{"data":"\(Base64URL.encode(Data(text.utf8)))"}},
                    {"mimeType":"text/html","body":{"data":"\(Base64URL.encode(Data("<p>Sounds good.</p>".utf8)))"}}]}}}
                """, 200
            )
        }
        let draft = try await api.getDraft(id: "r-1")
        #expect(await log.calls == ["GET drafts/r-1?format=full"])
        #expect(draft.identity == DraftIdentity(draftID: "r-1", messageID: "m-1", threadID: "conversation"))
        #expect(draft.to == "Alice Example <alice@example.com>")
        #expect(draft.cc == "bob@example.com")
        #expect(draft.bcc == "carol@example.com")
        #expect(draft.subject == "Re: Lunch")
        #expect(draft.inReplyTo == "<one@example.com>")
        #expect(draft.references == "<zero@example.com> <one@example.com>")
        #expect(draft.body == "Sounds good.")
    }

    @Test("Get converts an HTML-only draft to text, and fetches a large part separately")
    func getHTMLAttachment() async throws {
        let log = CallLog()
        let html =
            #"<div dir="ltr">See you <b>then</b></div><div class="gmail_quote"><div>On Mon wrote:</div><blockquote>Old</blockquote></div>"#
        let api = fakeGmail(log) { call in
            if call.hasPrefix("GET messages/m-1/attachments/big") {
                return (#"{"data":"\#(Base64URL.encode(Data(html.utf8)))"}"#, 200)
            }
            return (
                #"{"id":"r-1","message":{"id":"m-1","threadId":"t","payload":{"mimeType":"text/html","body":{"attachmentId":"big"}}}}"#,
                200
            )
        }
        let draft = try await api.getDraft(id: "r-1")
        #expect(draft.body == "See you then")
        #expect(draft.to.isEmpty && draft.subject.isEmpty && draft.inReplyTo == nil)
        #expect(await log.calls == ["GET drafts/r-1?format=full", "GET messages/m-1/attachments/big"])
    }

    @Test("List asks for 500 drafts a page, follows the page token, and skips entries without a message")
    func list() async throws {
        let log = CallLog()
        let api = fakeGmail(log) { call in
            call.contains("pageToken")
                ? (#"{"drafts":[{"id":"r-3","message":{"id":"m-3","threadId":"t-3"}}],"resultSizeEstimate":1}"#, 200)
                : (
                    #"{"drafts":[{"id":"r-1","message":{"id":"m-1","threadId":"t-1"}},{"id":"r-2"}],"nextPageToken":"two"}"#,
                    200
                )
        }
        let first = try await api.listDrafts()
        #expect(first.drafts == [DraftIdentity(draftID: "r-1", messageID: "m-1", threadID: "t-1")])
        #expect(first.nextPage == "two")
        let second = try await api.listDrafts(pageToken: "two")
        #expect(second.drafts.map(\.draftID) == ["r-3"])
        #expect(second.nextPage == nil)
        let empty = try await fakeGmail(CallLog()) { _ in (#"{"resultSizeEstimate":0}"#, 200) }.listDrafts()
        #expect(empty.drafts.isEmpty)
        #expect(await log.calls == ["GET drafts?maxResults=500", "GET drafts?maxResults=500&pageToken=two"])
    }

    @Test("Delete sends DELETE, and a draft that's already gone counts as deleted")
    func delete() async throws {
        let log = CallLog()
        let api = fakeGmail(log) { call in call.hasSuffix("gone") ? ("{}", 404) : ("{}", 200) }
        try await api.deleteDraft(id: "r-1")
        try await api.deleteDraft(id: "gone")
        #expect(await log.calls == ["DELETE drafts/r-1", "DELETE drafts/gone"])
        let failing = fakeGmail(CallLog()) { _ in ("{}", 503) }
        await #expect(throws: GmailError.http(503)) { try await failing.deleteDraft(id: "r-1") }
    }

    @Test("Send posts the draft ID with the final message and returns the sent message")
    func send() async throws {
        let log = CallLog()
        let api = fakeGmail(log) { _ in (#"{"id":"sent","threadId":"conversation","labelIds":["SENT"]}"#, 200) }
        let sent = try await api.sendDraft(id: "r-1", raw: "ZmluYWw", threadID: "conversation")
        #expect(sent.id == "sent")
        #expect(sent.threadId == "conversation")
        #expect(
            await log.calls == [
                #"POST drafts/send {"id":"r-1","message":{"raw":"ZmluYWw","threadId":"conversation"}}"#
            ])
    }
}

@Suite("Gmail draft storage")
struct GmailDraftStorageTests {
    private static let sender = MailAddress(address: "me@example.com")

    @Test("Saving creates, then updates with the new message ID, and creates again when the draft is gone")
    func save() async throws {
        let log = CallLog()
        let storage = GmailDraftStorage(sender: Self.sender) {
            fakeGmail(log) { call in
                if call.hasPrefix("POST drafts ") {
                    #expect(call.contains(#""threadId":"conversation""#))
                    return (#"{"id":"r-1","message":{"id":"m-1","threadId":"conversation"}}"#, 200)
                }
                if call.hasPrefix("PUT drafts/r-1 ") {
                    return (#"{"id":"r-1","message":{"id":"m-2","threadId":"conversation"}}"#, 200)
                }
                return ("{}", 404)
            }
        }
        let content = DraftContent(to: "a@example.com", body: "Hi", threadID: "conversation")
        let first = try await storage.save(content, replacing: nil)
        #expect(first == DraftIdentity(draftID: "r-1", messageID: "m-1", threadID: "conversation"))
        let second = try await storage.save(content, replacing: first)
        #expect(second.messageID == "m-2")
        #expect(await storage.knownDrafts == [second])

        let stale = DraftIdentity(draftID: "gone", messageID: "old", threadID: "conversation")
        let recreated = try await storage.save(content, replacing: stale)
        #expect(recreated.draftID == "r-1")
        let endpoints = await log.calls.map { $0.split(separator: " ").prefix(2).joined(separator: " ") }
        #expect(endpoints == ["POST drafts", "PUT drafts/r-1", "PUT drafts/gone", "POST drafts"])
    }

    @Test("Loading finds the draft through drafts.list on a miss and reads it back as editor content")
    func load() async throws {
        let log = CallLog()
        let storage = GmailDraftStorage(sender: Self.sender) {
            fakeGmail(log) { call in
                switch call {
                case "GET drafts?maxResults=500":
                    return (
                        #"{"drafts":[{"id":"r-1","message":{"id":"m-1","threadId":"t-1"}}],"nextPageToken":"p"}"#, 200
                    )
                case "GET drafts?maxResults=500&pageToken=p":
                    return (#"{"drafts":[{"id":"r-2","message":{"id":"m-2","threadId":"t-2"}}]}"#, 200)
                case "GET drafts/r-2?format=full":
                    return (
                        #"{"id":"r-2","message":{"id":"m-2","threadId":"t-2","payload":{"mimeType":"text/plain","headers":[{"name":"To","value":"a@example.com"},{"name":"Subject","value":"Plans"}],"body":{"data":"\#(Base64URL.encode(Data("Hello\r\nthere".utf8)))"}}}}"#,
                        200
                    )
                default: return ("{}", 404)
                }
            }
        }
        let loaded = try #require(try await storage.load(messageID: "m-2"))
        #expect(loaded.identity == DraftIdentity(draftID: "r-2", messageID: "m-2", threadID: "t-2"))
        #expect(loaded.content == DraftContent(to: "a@example.com", subject: "Plans", body: "Hello\nthere"))
        // Known now, so no second listing.
        _ = try await storage.load(messageID: "m-2")
        #expect(await log.calls.filter { $0.hasPrefix("GET drafts?") }.count == 2)
        #expect(try await storage.load(messageID: "unknown") == nil)
    }

    @Test("A Gmail reply draft becomes reply content in its thread")
    func replyContent() {
        let detail = GmailDraftDetail(
            identity: DraftIdentity(draftID: "r", messageID: "m", threadID: "conversation"), to: "a@example.com",
            cc: "", bcc: "", subject: "Re: Hi", inReplyTo: "<two@example.com>", references: "<one@example.com>",
            body: "Yes")
        let content = DraftContent(detail)
        #expect(content.threadID == "conversation")
        #expect(content.inReplyTo == "<two@example.com>")
        #expect(content.references == ["<one@example.com>", "<two@example.com>"])
    }

    @Test("Deleting a draft that's gone succeeds")
    func delete() async throws {
        let log = CallLog()
        let storage = GmailDraftStorage(sender: Self.sender) { fakeGmail(log) { _ in ("{}", 404) } }
        try await storage.delete(DraftIdentity(draftID: "r-1", messageID: "m-1", threadID: "t"))
        #expect(await log.calls == ["DELETE drafts/r-1"])
    }

    @Test("Sending uses drafts.send for a draft, and messages.send without one or when the draft is gone")
    func send() async throws {
        let log = CallLog()
        let storage = GmailDraftStorage(sender: Self.sender) {
            fakeGmail(log) { call in
                if call.contains(#""id":"gone""#) { return ("{}", 404) }
                return (#"{"id":"sent","threadId":"conversation"}"#, 200)
            }
        }
        let message = try OutgoingMessage(
            from: Self.sender, to: [MailAddress(address: "a@example.com")], subject: "Re: Hi", body: "Hello")
        let draft = DraftIdentity(draftID: "r-1", messageID: "m-1", threadID: "conversation")
        #expect(try await storage.send(message, threadID: "conversation", draft: draft) == "sent")
        let gone = DraftIdentity(draftID: "gone", messageID: "m-2", threadID: "conversation")
        #expect(try await storage.send(message, threadID: "conversation", draft: gone) == "sent")
        #expect(try await storage.send(message, threadID: nil, draft: nil) == "sent")
        let endpoints = await log.calls.map { $0.split(separator: " ").prefix(2).joined(separator: " ") }
        #expect(endpoints == ["POST drafts/send", "POST drafts/send", "POST messages/send", "POST messages/send"])
    }
}

/// The calls a fake Gmail received, as "METHOD path?query {sorted JSON body}".
actor CallLog {
    private(set) var calls: [String] = []
    func record(_ call: String) { calls.append(call) }
}

/// A Gmail client whose transport answers with `respond`, keyed by the call as `CallLog` records it.
func fakeGmail(
    _ log: CallLog, respond: @escaping @Sendable (_ call: String) -> (json: String, status: Int)
) -> GmailAPI {
    let transport = HTTPTransport { request in
        let url = try #require(request.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fake-token")
        var call = (request.httpMethod ?? "GET") + " "
        call += components.path.replacingOccurrences(of: "/gmail/v1/users/me/", with: "")
        if let query = components.percentEncodedQuery { call += "?" + query }
        if let body = request.httpBody {
            let object = try JSONSerialization.jsonObject(with: body)
            let json = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            call += " " + String(decoding: json, as: UTF8.self)
        }
        await log.record(call)
        let (json, status) = respond(call)
        let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        return (Data(json.utf8), response)
    }
    return GmailAPI(transport: transport) { "fake-token" }
}
