import Foundation
import Testing

@testable import HypermailCore

@Suite("Google account profile")
struct GoogleProfileTests {
    private static let client = #"{"client_id":"example.apps.googleusercontent.com"}"#

    @Test("Credentials saved before the profile scope still decode, without a profile")
    func legacyCredentialsDecode() throws {
        let saved = """
            {"client":\(Self.client),"subject":"stable-id","email":"me@example.com","refreshToken":"refresh"}
            """
        let credentials = try JSONDecoder().decode(GoogleCredentials.self, from: Data(saved.utf8))
        #expect(credentials.email == "me@example.com")
        #expect(credentials.profile == nil)
        #expect(credentials.account == MailAccount(email: "me@example.com"))
    }

    @Test("Credentials keep the profile through a save and load")
    func credentialsRoundTripProfile() throws {
        let saved = """
            {"client":\(Self.client),"subject":"stable-id","email":"me@example.com","refreshToken":"refresh"}
            """
        let legacy = try JSONDecoder().decode(GoogleCredentials.self, from: Data(saved.utf8))
        let updated = legacy.with(
            profile: GoogleProfile(name: "Ada Lovelace", picture: "https://lh3.googleusercontent.com/a/photo=s96-c"))
        let loaded = try JSONDecoder().decode(GoogleCredentials.self, from: JSONEncoder().encode(updated))
        #expect(loaded.subject == "stable-id")
        #expect(loaded.refreshToken == "refresh")
        #expect(loaded.profile?.name == "Ada Lovelace")
        #expect(loaded.account.picture?.absoluteString == "https://lh3.googleusercontent.com/a/photo=s96-c")
    }

    @Test("A malformed or insecure picture is dropped without failing the saved account")
    func unsafePictureIsDropped() throws {
        let saved = """
            {"client":\(Self.client),"subject":"stable-id","email":"me@example.com","refreshToken":"refresh",
             "profile":{"name":"  Ada  ","picture":"http://example.com/photo.png"}}
            """
        let credentials = try JSONDecoder().decode(GoogleCredentials.self, from: Data(saved.utf8))
        #expect(credentials.profile?.name == "Ada")
        #expect(credentials.profile?.picture == nil)
        #expect(GoogleProfile(name: " ", picture: "not a url").isEmpty)
    }

    @Test("Userinfo sends the access token and reads the name and photo")
    func userInfoReadsProfile() async throws {
        let oauth = GoogleOAuth(
            transport: HTTPTransport { request in
                #expect(request.url?.absoluteString == "https://openidconnect.googleapis.com/v1/userinfo")
                #expect(request.httpMethod == "GET")
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fake-token")
                return try Self.response(
                    request,
                    json: """
                        {"sub":"stable-id","name":"Ada Lovelace","given_name":"Ada","email":"me@example.com",
                         "picture":"https://lh3.googleusercontent.com/a/photo=s96-c"}
                        """)
            })
        let info = try await oauth.userInfo(accessToken: "fake-token")
        #expect(info.subject == "stable-id")
        #expect(info.profile.name == "Ada Lovelace")
        #expect(info.profile.picture?.host == "lh3.googleusercontent.com")
    }

    @Test("Userinfo without the profile scope returns an empty profile, and errors throw")
    func userInfoWithoutProfileScope() async throws {
        let bare = GoogleOAuth(transport: HTTPTransport { try Self.response($0, json: #"{"sub":"stable-id"}"#) })
        #expect(try await bare.userInfo(accessToken: "fake-token").profile.isEmpty)

        let denied = GoogleOAuth(
            transport: HTTPTransport { try Self.response($0, json: #"{"error":"insufficient_scope"}"#, status: 403) })
        await #expect(throws: OAuthError.invalidResponse) {
            try await denied.userInfo(accessToken: "fake-token")
        }
    }

    @Test("Sign-in without the profile scope keeps working, with no profile")
    func exchangeWithoutProfileScope() async throws {
        let client = try GoogleClient.installed(from: Data(#"{"installed":\#(Self.client)}"#.utf8))
        let redirect = try #require(URL(string: "http://127.0.0.1:8051/oauth/callback"))
        let expiry = Date().addingTimeInterval(3600).timeIntervalSince1970
        let claims = """
            {"iss":"accounts.google.com","aud":"example.apps.googleusercontent.com","sub":"stable-id","nonce":"n","exp":\(expiry)}
            """
        let idToken = "header.\(Base64URL.encode(Data(claims.utf8))).signature"
        let oauth = GoogleOAuth(
            transport: HTTPTransport { request in
                try Self.response(
                    request,
                    json: """
                        {"access_token":"token","refresh_token":"refresh","expires_in":3600,"id_token":"\(idToken)",
                         "scope":"openid https://www.googleapis.com/auth/gmail.modify"}
                        """)
            })
        let token = try await oauth.exchange(
            client: client, code: "once", redirect: redirect, verifier: "verifier", nonce: "n")
        #expect(token.subject == "stable-id")
        #expect(token.profile == nil)
        #expect(!token.access.grantsProfile)
        #expect(token.access.scopes.contains(GoogleOAuth.gmailScope))
    }

    @Test(
        "Initials come from the first and last name, or the address",
        arguments: [
            ("Ada Lovelace", "AL"), ("ada", "A"), ("Ada King Lovelace", "AL"), ("  ", "M"), (nil, "M")
        ] as [(String?, String)])
    func initials(name: String?, expected: String) {
        #expect(MailAccount(email: "me@example.com", name: name).initials == expected)
    }

    @Test("Google photo URLs are requested at the display size")
    func pictureSizing() throws {
        func sized(_ picture: String) -> String? {
            MailAccount(email: "me@example.com", picture: URL(string: picture)).picture(pixels: 112)?.absoluteString
        }
        #expect(
            sized("https://lh3.googleusercontent.com/a/ACg8oc=s96-c")
                == "https://lh3.googleusercontent.com/a/ACg8oc=s112-c")
        #expect(
            sized("https://lh3.googleusercontent.com/a/ACg8oc") == "https://lh3.googleusercontent.com/a/ACg8oc=s112-c")
        #expect(sized("https://example.com/photo.png") == "https://example.com/photo.png")
        #expect(MailAccount(email: "me@example.com").picture(pixels: 112) == nil)
    }

    private static func response(_ request: URLRequest, json: String, status: Int = 200) throws -> (
        Data, HTTPURLResponse
    ) {
        let url = try #require(request.url)
        let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        return (Data(json.utf8), response)
    }
}
