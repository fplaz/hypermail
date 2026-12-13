import Foundation
import Testing

@testable import HypermailCore

@Suite("Google OAuth and Gmail API")
struct GoogleTests {
    @Test("Environment uses the desktop client ID and an optional secret")
    func environmentUsesDesktopClientIDAndOptionalSecret() throws {
        let id = "example.apps.googleusercontent.com"
        #expect(try GoogleClient.fromEnvironment(["GOOGLE_CLOUD_PROJECT": "project-name"]) == nil)
        #expect(throws: (any Error).self) {
            try GoogleClient.fromEnvironment(["HYPERMAIL_GOOGLE_CLIENT_ID": "project-name"])
        }

        let client = try #require(try GoogleClient.fromEnvironment(["HYPERMAIL_GOOGLE_CLIENT_ID": id]))
        #expect(client.clientID == id)
        #expect(client.clientSecret == nil)
    }

    @Test(".env file supplies the Google client settings")
    func dotEnvReadsGoogleClientSettings() throws {
        let contents = """
            # Hypermail Google client
            HYPERMAIL_GOOGLE_CLIENT_ID = example.apps.googleusercontent.com # Desktop client
            HYPERMAIL_GOOGLE_CLIENT_SECRET='test#value=1' # Keep quoted characters
            UNRELATED_SETTING=something
            """
        let client = try #require(try GoogleClient.fromDotEnv(contents))
        #expect(client.clientID == "example.apps.googleusercontent.com")
        #expect(client.clientSecret == "test#value=1")
        #expect(try GoogleClient.fromDotEnv("# HYPERMAIL_GOOGLE_CLIENT_ID=example.apps.googleusercontent.com") == nil)
        #expect(throws: (any Error).self) {
            try GoogleClient.fromDotEnv("HYPERMAIL_GOOGLE_CLIENT_ID=\"unterminated")
        }
    }

    @Test("OAuth callback accepts the exact path with the matching state")
    func callbackAcceptsExactPathAndCorrectState() {
        #expect(
            OAuthCallback.parse(
                requestLine: "GET /oauth/callback?code=a%2Bb&state=ready HTTP/1.1",
                state: "ready") == .code("a+b"))
        #expect(
            OAuthCallback.parse(
                requestLine: "GET /oauth/callback?error=access_denied&state=ready HTTP/1.1",
                state: "ready") == .denied)
    }

    @Test(
        "OAuth callback rejects a wrong path, method, or state",
        arguments: [
            "GET /oauth/callback?code=x&state=other HTTP/1.1",
            "GET /oauth/callback?code=x&state=ready&state=other HTTP/1.1",
            "GET /oauth/callback/extra?code=x&state=ready HTTP/1.1",
            "POST /oauth/callback?code=x&state=ready HTTP/1.1",
            "GET /oauth/callback?code=x&error=access_denied&state=ready HTTP/1.1"
        ])
    func callbackRejectsMalformedRequest(line: String) {
        #expect(OAuthCallback.parse(requestLine: line, state: "ready") == nil)
    }

    @Test("Token exchange uses state and PKCE and validates the Google identity")
    func exchangeUsesStateAndPKCEAndValidatesGoogleIdentity() async throws {
        let client = try #require(
            try GoogleClient.fromEnvironment([
                "HYPERMAIL_GOOGLE_CLIENT_ID": "example.apps.googleusercontent.com",
                "HYPERMAIL_GOOGLE_CLIENT_SECRET": "test+value"
            ]))
        let redirect = try #require(URL(string: "http://127.0.0.1:8051/oauth/callback"))
        let expiry = Date().addingTimeInterval(3600).timeIntervalSince1970
        let claims = """
            {"iss":"https://accounts.google.com","aud":"example.apps.googleusercontent.com","sub":"stable-id","nonce":"one-time","exp":\(expiry),
             "name":"Ada Lovelace","picture":"https://lh3.googleusercontent.com/a/photo=s96-c"}
            """
        let signedClaims = Base64URL.encode(Data(claims.utf8))
        let transport = HTTPTransport { request in
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            #expect(request.url?.host == "oauth2.googleapis.com")
            #expect(body.contains("code_verifier=test-verifier"))
            #expect(body.contains("client_secret=test%2Bvalue"))
            let payload = """
                {"access_token":"test-token","refresh_token":"test-refresh","expires_in":3600,"id_token":"header.\(signedClaims).signature",
                 "scope":"openid https://www.googleapis.com/auth/userinfo.profile https://www.googleapis.com/auth/gmail.modify"}
                """
            return try Self.response(request, json: payload)
        }
        let oauth = GoogleOAuth(transport: transport)
        let authorize = oauth.authorizationURL(
            client: client, redirect: redirect, state: "test-state",
            nonce: "one-time", challenge: "test-challenge")
        let query = URLComponents(url: authorize, resolvingAgainstBaseURL: false)?.queryItems
        #expect(authorize.host == "accounts.google.com")
        #expect(query?.first { $0.name == "client_id" }?.value == client.clientID)
        #expect(query?.first { $0.name == "client_secret" } == nil)
        #expect(query?.first { $0.name == "redirect_uri" }?.value == redirect.absoluteString)
        #expect(
            query?.first { $0.name == "scope" }?.value
                == "openid email profile https://www.googleapis.com/auth/gmail.modify")
        #expect(query?.first { $0.name == "access_type" }?.value == "offline")
        #expect(query?.first { $0.name == "prompt" }?.value == "select_account consent")
        #expect(query?.first { $0.name == "state" }?.value == "test-state")
        #expect(query?.first { $0.name == "code_challenge_method" }?.value == "S256")
        let reconnect = oauth.authorizationURL(
            client: client, redirect: redirect, state: "test-state",
            nonce: "one-time", challenge: "test-challenge", loginHint: "me+mail@example.com")
        let reconnectQuery = URLComponents(url: reconnect, resolvingAgainstBaseURL: false)?.queryItems
        #expect(reconnectQuery?.first { $0.name == "prompt" }?.value == "consent")
        #expect(reconnectQuery?.first { $0.name == "login_hint" }?.value == "me+mail@example.com")
        let token = try await oauth.exchange(
            client: client, code: "once", redirect: redirect,
            verifier: "test-verifier", nonce: "one-time")
        #expect(token.subject == "stable-id")
        #expect(token.profile?.name == "Ada Lovelace")
        #expect(token.profile?.picture?.absoluteString == "https://lh3.googleusercontent.com/a/photo=s96-c")
        #expect(token.access.grantsProfile)

        await #expect(throws: OAuthError.badIdentity, "An ID token with the wrong nonce was accepted.") {
            try await oauth.exchange(
                client: client, code: "once", redirect: redirect,
                verifier: "test-verifier", nonce: "wrong-nonce")
        }
    }

    @Test("Token exchange reports a missing client secret")
    func exchangeReportsMissingClientSecret() async throws {
        let client = try #require(
            try GoogleClient.fromEnvironment([
                "HYPERMAIL_GOOGLE_CLIENT_ID": "example.apps.googleusercontent.com"
            ]))
        let redirect = try #require(URL(string: "http://127.0.0.1:8051/oauth/callback"))
        let oauth = GoogleOAuth(
            transport: HTTPTransport { request in
                try Self.response(
                    request, json: #"{"error":"invalid_request","error_description":"client_secret is missing."}"#,
                    status: 400)
            })
        await #expect(
            throws: OAuthError.missingClientSecret, "Sign-in succeeded without the client secret Google required."
        ) {
            try await oauth.exchange(
                client: client, code: "once", redirect: redirect,
                verifier: "test-verifier", nonce: "one-time")
        }
    }

    @Test("Token exchange rejects consent without Gmail modify access")
    func exchangeRejectsConsentWithoutGmailModify() async throws {
        let client = try GoogleClient.installed(
            from: Data(#"{"installed":{"client_id":"example.apps.googleusercontent.com"}}"#.utf8))
        let redirect = try #require(URL(string: "http://127.0.0.1:8051/oauth/callback"))
        let oauth = GoogleOAuth(
            transport: HTTPTransport { request in
                try Self.response(
                    request,
                    json: """
                        {"access_token":"test-token","expires_in":3600,
                         "scope":"openid https://www.googleapis.com/auth/gmail.readonly"}
                        """)
            })
        await #expect(throws: OAuthError.missingPermission, "Sign-in succeeded without Gmail modify access.") {
            try await oauth.exchange(
                client: client, code: "once", redirect: redirect,
                verifier: "test-verifier", nonce: "one-time")
        }
    }

    @Test("Gmail lists thread metadata and updates exact message IDs")
    func gmailListsThreadMetadataAndUpdatesExactMessageIDs() async throws {
        let transport = HTTPTransport { request in
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fake-token")
            switch request.url?.lastPathComponent {
            case "threads":
                let url = try #require(request.url)
                let parameters = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
                #expect(parameters.contains(URLQueryItem(name: "labelIds", value: "INBOX")))
                return try Self.response(request, json: #"{"threads":[{"id":"conversation"}],"nextPageToken":"next"}"#)
            case "conversation":
                return try Self.response(request, json: Self.metadata)
            case "batchModify":
                let request = try #require(request.httpBody)
                let body = try #require(JSONSerialization.jsonObject(with: request) as? [String: [String]])
                #expect(body["ids"] == ["active"])
                #expect(body["removeLabelIds"] == ["INBOX"])
                #expect(body["addLabelIds"] == [])
                let url = try #require(URL(string: "https://gmail.googleapis.com"))
                let response = try #require(
                    HTTPURLResponse(url: url, statusCode: 204, httpVersion: nil, headerFields: nil))
                return (Data(), response)
            default:
                Issue.record("Unexpected API request")
                throw GmailError.invalidResponse
            }
        }
        let api = GmailAPI(transport: transport) { "fake-token" }
        let page = try await api.page(label: "INBOX")
        #expect(page.nextPage == "next")
        let thread = try #require(page.threads.first)
        #expect(thread.split == .other)
        #expect(thread.subject == "Split labels")
        try await api.apply(LabelBatch(thread.changes(for: .done)))
    }

    @Test("History reads every page before returning the checkpoint")
    func historyReadsEveryPageBeforeReturningCheckpoint() async throws {
        let transport = HTTPTransport { request in
            if request.url?.lastPathComponent == "history" {
                let url = try #require(request.url)
                let parameters = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
                #expect(parameters.contains(URLQueryItem(name: "startHistoryId", value: "101")))
                if parameters.contains(URLQueryItem(name: "pageToken", value: "second")) {
                    return try Self.response(
                        request,
                        json: """
                            {"history":[{"messagesDeleted":[{"message":{"id":"deleted","threadId":"gone"}}]}],"historyId":"106"}
                            """)
                }
                return try Self.response(
                    request,
                    json: """
                        {"history":[{"labelsAdded":[{"message":{"id":"active","threadId":"conversation"},"labelIds":["INBOX"]}]}],
                         "nextPageToken":"second","historyId":"104"}
                        """)
            }
            if request.url?.lastPathComponent == "gone" {
                return try Self.response(request, json: "{}", status: 404)
            }
            return try Self.response(request, json: Self.metadata)
        }
        let delta = try await GmailAPI(transport: transport) { "fake-token" }.delta(since: "101")
        #expect(delta.historyID == "106")
        #expect(delta.threads.map(\.id) == ["conversation"])
        #expect(delta.missingIDs == ["gone"])
    }

    @Test("Send posts the raw message and thread ID to messages/send")
    func sendPostsRawMessageAndThreadID() async throws {
        let transport = HTTPTransport { request in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.absoluteString == "https://gmail.googleapis.com/gmail/v1/users/me/messages/send")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fake-token")
            let data = try #require(request.httpBody)
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: String])
            if body["raw"] == "cmF3" {
                #expect(body == ["raw": "cmF3", "threadId": "conversation"])
                return try Self.response(request, json: #"{"id":"sent","threadId":"conversation","labelIds":["SENT"]}"#)
            }
            #expect(body == ["raw": "bmV3"])
            return try Self.response(request, json: #"{"id":"fresh","threadId":"fresh-thread"}"#)
        }
        let api = GmailAPI(transport: transport) { "fake-token" }
        let reply = try await api.send(raw: "cmF3", threadID: "conversation")
        #expect(reply.id == "sent")
        #expect(reply.threadId == "conversation")
        let message = try await api.send(raw: "bmV3")
        #expect(message.id == "fresh")
    }

    @Test("Metadata sync requests and keeps the reply headers")
    func metadataKeepsReplyHeaders() async throws {
        let transport = HTTPTransport { request in
            if request.url?.lastPathComponent == "threads" {
                return try Self.response(request, json: #"{"threads":[{"id":"conversation"}]}"#)
            }
            let url = try #require(request.url)
            let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            let headers = items.filter { $0.name == "metadataHeaders" }.compactMap(\.value)
            #expect(
                Set(headers).isSuperset(of: ["From", "To", "Cc", "Subject", "Reply-To", "Message-ID", "References"]))
            return try Self.response(
                request,
                json: """
                    {"id":"conversation","messages":[{"id":"m","labelIds":["INBOX"],"internalDate":"100","payload":{"headers":[
                        {"name":"From","value":"Alice <alice@example.com>"},
                        {"name":"Cc","value":"bob@example.com"},
                        {"name":"Reply-To","value":"list@example.com"},
                        {"name":"Message-Id","value":"<two@example.com>"},
                        {"name":"References","value":"<one@example.com>"}
                    ]}}]}
                    """)
        }
        let page = try await GmailAPI(transport: transport) { "fake-token" }.page(label: "INBOX")
        let message = try #require(page.threads.first?.messages.first)
        #expect(message.cc == "bob@example.com")
        #expect(message.replyTo == "list@example.com")
        #expect(message.messageID == "<two@example.com>")
        #expect(message.references == "<one@example.com>")
    }

    private static let metadata = """
        {"id":"conversation","messages":[
            {"id":"archived","labelIds":["IMPORTANT"],"internalDate":"100","payload":{"headers":[{"name":"Subject","value":"Split labels"}]}},
            {"id":"active","labelIds":["INBOX"],"internalDate":"200","payload":{"headers":[{"name":"Subject","value":"Split labels"}]}}
        ]}
        """

    private static func response(_ request: URLRequest, json: String, status: Int = 200) throws -> (
        Data, HTTPURLResponse
    ) {
        let url = try #require(request.url)
        let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        return (Data(json.utf8), response)
    }
}
