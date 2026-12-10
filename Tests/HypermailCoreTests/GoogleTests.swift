import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import HypermailCore

final class GoogleTests: XCTestCase {
    func testEnvironmentUsesDesktopClientIDAndOptionalSecret() throws {
        let id = "example.apps.googleusercontent.com"
        XCTAssertNil(try GoogleClient.fromEnvironment(["GOOGLE_CLOUD_PROJECT": "project-name"]))
        XCTAssertThrowsError(try GoogleClient.fromEnvironment(["HYPERMAIL_GOOGLE_CLIENT_ID": "project-name"]))

        let client = try XCTUnwrap(GoogleClient.fromEnvironment(["HYPERMAIL_GOOGLE_CLIENT_ID": id]))
        XCTAssertEqual(client.clientID, id)
        XCTAssertNil(client.clientSecret)
    }

    func testDotEnvReadsGoogleClientSettings() throws {
        let contents = """
        # Hypermail Google client
        HYPERMAIL_GOOGLE_CLIENT_ID = example.apps.googleusercontent.com # Desktop client
        HYPERMAIL_GOOGLE_CLIENT_SECRET='test#value=1' # Keep quoted characters
        UNRELATED_SETTING=something
        """
        let client = try XCTUnwrap(GoogleClient.fromDotEnv(contents))
        XCTAssertEqual(client.clientID, "example.apps.googleusercontent.com")
        XCTAssertEqual(client.clientSecret, "test#value=1")
        XCTAssertNil(try GoogleClient.fromDotEnv("# HYPERMAIL_GOOGLE_CLIENT_ID=example.apps.googleusercontent.com"))
        XCTAssertThrowsError(try GoogleClient.fromDotEnv("HYPERMAIL_GOOGLE_CLIENT_ID=\"unterminated"))
    }

    func testCallbackRequiresExactPathAndOneCorrectState() {
        XCTAssertEqual(OAuthCallback.parse(requestLine: "GET /oauth/callback?code=a%2Bb&state=ready HTTP/1.1",
                                           state: "ready"), .code("a+b"))
        XCTAssertEqual(OAuthCallback.parse(requestLine: "GET /oauth/callback?error=access_denied&state=ready HTTP/1.1",
                                           state: "ready"), .denied)
        for line in [
            "GET /oauth/callback?code=x&state=other HTTP/1.1",
            "GET /oauth/callback?code=x&state=ready&state=other HTTP/1.1",
            "GET /oauth/callback/extra?code=x&state=ready HTTP/1.1",
            "POST /oauth/callback?code=x&state=ready HTTP/1.1",
            "GET /oauth/callback?code=x&error=access_denied&state=ready HTTP/1.1"
        ] {
            XCTAssertNil(OAuthCallback.parse(requestLine: line, state: "ready"))
        }
    }

    func testExchangeUsesStateAndPKCEAndValidatesGoogleIdentity() async throws {
        let client = try XCTUnwrap(GoogleClient.fromEnvironment([
            "HYPERMAIL_GOOGLE_CLIENT_ID": "example.apps.googleusercontent.com",
            "HYPERMAIL_GOOGLE_CLIENT_SECRET": "test+value"
        ]))
        let redirect = try XCTUnwrap(URL(string: "http://127.0.0.1:8051/oauth/callback"))
        let expiry = Date().addingTimeInterval(3600).timeIntervalSince1970
        let claims = """
        {"iss":"https://accounts.google.com","aud":"example.apps.googleusercontent.com","sub":"stable-id","nonce":"one-time","exp":\(expiry)}
        """
        let signedClaims = Base64URL.encode(Data(claims.utf8))
        let transport = HTTPTransport { request in
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            XCTAssertEqual(request.url?.host, "oauth2.googleapis.com")
            XCTAssertTrue(body.contains("code_verifier=test-verifier"))
            XCTAssertTrue(body.contains("client_secret=test%2Bvalue"))
            let payload = """
            {"access_token":"test-token","refresh_token":"test-refresh","expires_in":3600,"id_token":"header.\(signedClaims).signature",
             "scope":"openid https://www.googleapis.com/auth/gmail.modify"}
            """
            return try Self.response(request, json: payload)
        }
        let oauth = GoogleOAuth(transport: transport)
        let authorize = oauth.authorizationURL(client: client, redirect: redirect, state: "test-state",
                                               nonce: "one-time", challenge: "test-challenge")
        let query = URLComponents(url: authorize, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(authorize.host, "accounts.google.com")
        XCTAssertEqual(query?.first { $0.name == "client_id" }?.value, client.clientID)
        XCTAssertNil(query?.first { $0.name == "client_secret" })
        XCTAssertEqual(query?.first { $0.name == "redirect_uri" }?.value, redirect.absoluteString)
        XCTAssertEqual(query?.first { $0.name == "scope" }?.value, "openid https://www.googleapis.com/auth/gmail.modify")
        XCTAssertEqual(query?.first { $0.name == "access_type" }?.value, "offline")
        XCTAssertEqual(query?.first { $0.name == "prompt" }?.value, "select_account consent")
        XCTAssertEqual(query?.first { $0.name == "state" }?.value, "test-state")
        XCTAssertEqual(query?.first { $0.name == "code_challenge_method" }?.value, "S256")
        let reconnect = oauth.authorizationURL(client: client, redirect: redirect, state: "test-state",
                                               nonce: "one-time", challenge: "test-challenge", loginHint: "me+mail@example.com")
        let reconnectQuery = URLComponents(url: reconnect, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(reconnectQuery?.first { $0.name == "prompt" }?.value, "consent")
        XCTAssertEqual(reconnectQuery?.first { $0.name == "login_hint" }?.value, "me+mail@example.com")
        let token = try await oauth.exchange(client: client, code: "once", redirect: redirect,
                                             verifier: "test-verifier", nonce: "one-time")
        XCTAssertEqual(token.subject, "stable-id")

        do {
            _ = try await oauth.exchange(client: client, code: "once", redirect: redirect,
                                         verifier: "test-verifier", nonce: "wrong-nonce")
            XCTFail("An ID token with the wrong nonce was accepted.")
        } catch OAuthError.badIdentity {
            // Expected.
        }
    }

    func testExchangeReportsMissingClientSecret() async throws {
        let client = try XCTUnwrap(GoogleClient.fromEnvironment([
            "HYPERMAIL_GOOGLE_CLIENT_ID": "example.apps.googleusercontent.com"
        ]))
        let redirect = try XCTUnwrap(URL(string: "http://127.0.0.1:8051/oauth/callback"))
        let oauth = GoogleOAuth(transport: HTTPTransport { request in
            try Self.response(request, json: #"{"error":"invalid_request","error_description":"client_secret is missing."}"#,
                              status: 400)
        })
        do {
            _ = try await oauth.exchange(client: client, code: "once", redirect: redirect,
                                         verifier: "test-verifier", nonce: "one-time")
            XCTFail("Sign-in succeeded without the client secret Google required.")
        } catch OAuthError.missingClientSecret {
            // Expected.
        }
    }

    func testExchangeRejectsConsentWithoutGmailModify() async throws {
        let client = try GoogleClient.installed(from: Data(#"{"installed":{"client_id":"example.apps.googleusercontent.com"}}"#.utf8))
        let redirect = try XCTUnwrap(URL(string: "http://127.0.0.1:8051/oauth/callback"))
        let oauth = GoogleOAuth(transport: HTTPTransport { request in
            try Self.response(request, json: """
            {"access_token":"test-token","expires_in":3600,
             "scope":"openid https://www.googleapis.com/auth/gmail.readonly"}
            """)
        })
        do {
            _ = try await oauth.exchange(client: client, code: "once", redirect: redirect,
                                         verifier: "test-verifier", nonce: "one-time")
            XCTFail("Sign-in succeeded without Gmail modify access.")
        } catch OAuthError.missingPermission {
            // Expected.
        }
    }

    func testGmailListsThreadMetadataAndUpdatesExactMessageIDs() async throws {
        let transport = HTTPTransport { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fake-token")
            switch request.url?.lastPathComponent {
            case "threads":
                let parameters = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
                XCTAssertTrue(parameters.contains(URLQueryItem(name: "labelIds", value: "INBOX")))
                return try Self.response(request, json: #"{"threads":[{"id":"conversation"}],"nextPageToken":"next"}"#)
            case "conversation":
                return try Self.response(request, json: Self.metadata)
            case "batchModify":
                let request = try XCTUnwrap(request.httpBody)
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request) as? [String: [String]])
                XCTAssertEqual(body["ids"], ["active"])
                XCTAssertEqual(body["removeLabelIds"], ["INBOX"])
                XCTAssertEqual(body["addLabelIds"], [])
                return (Data(), HTTPURLResponse(url: URL(string: "https://gmail.googleapis.com")!, statusCode: 204,
                                               httpVersion: nil, headerFields: nil)!)
            default:
                XCTFail("Unexpected API request")
                throw GmailError.invalidResponse
            }
        }
        let api = GmailAPI(transport: transport) { "fake-token" }
        let page = try await api.page(label: "INBOX")
        XCTAssertEqual(page.nextPage, "next")
        let thread = try XCTUnwrap(page.threads.first)
        XCTAssertEqual(thread.split, .other)
        XCTAssertEqual(thread.subject, "Split labels")
        try await api.apply(LabelBatch(thread.changes(for: .done)))
    }

    func testHistoryReadsEveryPageBeforeReturningCheckpoint() async throws {
        let transport = HTTPTransport { request in
            if request.url?.lastPathComponent == "history" {
                let parameters = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
                XCTAssertTrue(parameters.contains(URLQueryItem(name: "startHistoryId", value: "101")))
                if parameters.contains(URLQueryItem(name: "pageToken", value: "second")) {
                    return try Self.response(request, json: """
                    {"history":[{"messagesDeleted":[{"message":{"id":"deleted","threadId":"gone"}}]}],"historyId":"106"}
                    """)
                }
                return try Self.response(request, json: """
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
        XCTAssertEqual(delta.historyID, "106")
        XCTAssertEqual(delta.threads.map(\.id), ["conversation"])
        XCTAssertEqual(delta.missingIDs, ["gone"])
    }

    private static let metadata = """
    {"id":"conversation","messages":[
        {"id":"archived","labelIds":["IMPORTANT"],"internalDate":"100","payload":{"headers":[{"name":"Subject","value":"Split labels"}]}},
        {"id":"active","labelIds":["INBOX"],"internalDate":"200","payload":{"headers":[{"name":"Subject","value":"Split labels"}]}}
    ]}
    """

    private static func response(_ request: URLRequest, json: String, status: Int = 200) throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(request.url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        return (Data(json.utf8), response)
    }
}
