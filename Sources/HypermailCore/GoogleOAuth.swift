import Foundation
import os

public struct GoogleClient: Codable, Sendable {
    public let clientID: String
    public let clientSecret: String?

    private static let clientIDKey = "HYPERMAIL_GOOGLE_CLIENT_ID"
    private static let clientSecretKey = "HYPERMAIL_GOOGLE_CLIENT_SECRET"

    private enum CodingKeys: String, CodingKey {
        case clientID = "client_id"
        case clientSecret = "client_secret"
    }

    private init(clientID: String, clientSecret: String?) {
        self.clientID = clientID
        self.clientSecret = clientSecret
    }

    public static func fromEnvironment(_ environment: [String: String]) throws -> Self? {
        guard let id = environment[clientIDKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
            !id.isEmpty
        else { return nil }
        guard isClientID(id) else { throw OAuthError.invalidEnvironmentClient }
        let secret = environment[clientSecretKey]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self(clientID: id, clientSecret: secret == "" ? nil : secret)
    }

    public static func fromDotEnv(_ contents: String) throws -> Self? {
        var values: [String: String] = [:]
        for line in contents.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let key = parts.first?.trimmingCharacters(in: .whitespaces),
                key == clientIDKey || key == clientSecretKey
            else { continue }
            guard parts.count == 2 else { throw OAuthError.invalidClientConfiguration }
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            if let quote = value.first, quote == "\"" || quote == "'" {
                let quoted = value.dropFirst()
                guard let end = quoted.firstIndex(of: quote) else { throw OAuthError.invalidClientConfiguration }
                let rest = quoted[quoted.index(after: end)...].trimmingCharacters(in: .whitespaces)
                guard rest.isEmpty || rest.hasPrefix("#") else { throw OAuthError.invalidClientConfiguration }
                values[key] = String(quoted[..<end])
            } else {
                values[key] = String(value.prefix(while: { $0 != "#" }))
            }
        }
        return try fromEnvironment(values)
    }

    public static func installed(from data: Data) throws -> Self {
        struct Configuration: Decodable { let installed: GoogleClient }
        guard data.count <= 65_536,
            let client = try? JSONDecoder().decode(Configuration.self, from: data).installed,
            isClientID(client.clientID)
        else { throw OAuthError.invalidClientFile }
        return client
    }

    private static func isClientID(_ id: String) -> Bool {
        let suffix = ".apps.googleusercontent.com"
        return id.hasSuffix(suffix) && id.count > suffix.count && !id.contains(where: \.isWhitespace)
    }
}

public struct GoogleCredentials: Codable, Sendable {
    public let client: GoogleClient
    public let subject: String
    public let email: String
    public let refreshToken: String
    /// Name and photo. Nil for accounts saved before Hypermail asked for the profile scope, so older saved
    /// credentials still decode.
    public let profile: GoogleProfile?

    public init(
        client: GoogleClient, subject: String, email: String, refreshToken: String, profile: GoogleProfile? = nil
    ) {
        self.client = client
        self.subject = subject
        self.email = email
        self.refreshToken = refreshToken
        self.profile = profile
    }

    /// The same account with a newly fetched profile.
    public func with(profile: GoogleProfile) -> Self {
        Self(client: client, subject: subject, email: email, refreshToken: refreshToken, profile: profile)
    }
}

public enum OAuthError: LocalizedError {
    case invalidClient, invalidClientFile, invalidEnvironmentClient, invalidClientConfiguration, missingClientID,
        missingClientSecret
    case badIdentity, noRefreshToken, missingPermission, invalidResponse
    case cancelled, workspacePolicy, invalidGrant, browserUnavailable, callbackUnavailable, timedOut, wrongAccount

    public var errorDescription: String? {
        switch self {
        case .invalidClient: return "Check that your Google OAuth client is active and registered as a Desktop app."
        case .invalidClientFile: return "Choose the JSON file for a Google OAuth Desktop app client."
        case .invalidEnvironmentClient:
            return "Set HYPERMAIL_GOOGLE_CLIENT_ID to the client ID from your Google OAuth Desktop app."
        case .invalidClientConfiguration:
            return "Use NAME=value for each Google client setting in Hypermail’s .env file."
        case .missingClientID:
            return
                "Google client ID is missing. Set HYPERMAIL_GOOGLE_CLIENT_ID in ~/Library/Application Support/Hypermail/.env and try again."
        case .missingClientSecret:
            return
                "Google requires the secret for this OAuth client. Set HYPERMAIL_GOOGLE_CLIENT_SECRET for the same client ID and try again."
        case .badIdentity: return "Hypermail couldn’t confirm the identity returned by Google."
        case .noRefreshToken: return "Google didn’t return offline access. Try connecting again."
        case .missingPermission: return "Grant Gmail access in the Google consent screen and try again."
        case .invalidResponse: return "Google couldn’t complete sign-in. Try again."
        case .cancelled: return "Google sign-in was canceled."
        case .workspacePolicy: return "Your Workspace administrator restricts this app’s Gmail access."
        case .invalidGrant: return "Google access expired or was revoked. Reconnect your Gmail account."
        case .browserUnavailable: return "Hypermail couldn’t open your default browser."
        case .callbackUnavailable: return "Hypermail couldn’t receive the browser sign-in on this Mac."
        case .timedOut: return "Google sign-in timed out. Try connecting again."
        case .wrongAccount: return "Choose the Gmail account already signed in to Hypermail, or sign out first."
        }
    }
}

public enum OAuthCallback: Equatable, Sendable {
    case code(String)
    case denied
    case blocked
    case failed

    public static let path = "/oauth/callback"

    public static func parse(requestLine: String, state: String) -> Self? {
        let parts = requestLine.split(separator: " ")
        guard parts.count == 3, parts[0] == "GET", parts[2].hasPrefix("HTTP/1."),
            parts[1].hasPrefix(path),
            let url = URLComponents(string: "http://127.0.0.1" + parts[1]),
            url.path == path, url.fragment == nil
        else { return nil }

        let parameters = url.queryItems ?? []
        let states = parameters.filter { $0.name == "state" }
        guard states.count == 1, states.first?.value == state else { return nil }
        let codes = parameters.filter { $0.name == "code" }
        let errors = parameters.filter { $0.name == "error" }
        if codes.count == 1, errors.isEmpty, let code = codes.first?.value, !code.isEmpty {
            return .code(code)
        }
        guard errors.count == 1, codes.isEmpty else { return nil }
        switch errors[0].value {
        case "access_denied": return .denied
        case "admin_policy_enforced", "org_internal": return .blocked
        default: return .failed
        }
    }
}

public struct GoogleOAuth: Sendable {
    public static let gmailScope = "https://www.googleapis.com/auth/gmail.modify"
    /// Everything sign-in asks for: the OpenID identity, address, name and photo, and Gmail access.
    public static let scope = "openid email profile " + gmailScope
    let transport: HTTPTransport

    public init(transport: HTTPTransport = .ephemeral) { self.transport = transport }

    public func authorizationURL(
        client: GoogleClient, redirect: URL, state: String, nonce: String,
        challenge: String, loginHint: String? = nil
    ) -> URL {
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        let fields = [
            "client_id": client.clientID, "redirect_uri": redirect.absoluteString,
            "response_type": "code", "scope": Self.scope, "state": state, "nonce": nonce,
            "code_challenge_method": "S256", "code_challenge": challenge,
            "prompt": loginHint == nil ? "select_account consent" : "consent",
            "access_type": "offline"
        ]
        components.queryItems = fields.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        if let loginHint { components.queryItems?.append(URLQueryItem(name: "login_hint", value: loginHint)) }
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url!
    }

    public func exchange(
        client: GoogleClient, code: String, redirect: URL, verifier: String,
        nonce: String
    ) async throws -> (access: Access, refresh: String, subject: String, profile: GoogleProfile?) {
        let response = try await token(
            client: client,
            fields: [
                "code": code, "redirect_uri": redirect.absoluteString, "code_verifier": verifier,
                "grant_type": "authorization_code"
            ])
        if response.scope != nil, !response.access.scopes.contains(Self.gmailScope) {
            Logger.oauth.error("Token exchange succeeded without the Gmail scope")
            throw OAuthError.missingPermission
        }
        guard let refresh = response.refreshToken, !refresh.isEmpty else {
            Logger.oauth.error("Token exchange returned no refresh token")
            throw OAuthError.noRefreshToken
        }
        let identity = try identity(from: response.idToken, client: client, nonce: nonce)
        return (response.access, refresh, identity.subject, identity.profile)
    }

    public func refresh(_ credentials: GoogleCredentials) async throws -> Access {
        try await token(
            client: credentials.client,
            fields: [
                "refresh_token": credentials.refreshToken, "grant_type": "refresh_token"
            ]
        ).access
    }

    public func revoke(_ refreshToken: String) async throws {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
        request.timeoutInterval = 8
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.form(["token": refreshToken])
        let (_, response) = try await transport.send(request)
        guard response.statusCode == 200 else {
            Logger.oauth.error("Token revocation returned HTTP \(response.statusCode, privacy: .public)")
            throw OAuthError.invalidResponse
        }
    }

    public struct Access: Sendable {
        public let token: String
        public let expires: Date
        /// The scopes Google granted this token. Empty when the response didn't list them.
        public let scopes: Set<String>
    }

    private struct TokenResponse: Decodable {
        let accessToken: String
        let expiresIn: Double
        let scope: String?
        let refreshToken: String?
        let idToken: String?

        var access: Access {
            Access(
                token: accessToken, expires: Date().addingTimeInterval(expiresIn),
                scopes: Set((scope ?? "").split(separator: " ").map(String.init)))
        }
    }

    private func token(client: GoogleClient, fields: [String: String]) async throws -> TokenResponse {
        struct Failure: Decodable {
            let error: String
            let errorDescription: String?
        }

        var fields = fields
        fields["client_id"] = client.clientID
        fields["client_secret"] = client.clientSecret
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.form(fields)
        let (data, response) = try await transport.send(request)

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        if (200..<300).contains(response.statusCode),
            let token = try? decoder.decode(TokenResponse.self, from: data), !token.accessToken.isEmpty
        {
            return token
        }
        let failure = try? decoder.decode(Failure.self, from: data)
        let description = failure?.errorDescription?.lowercased() ?? ""
        // OAuth error codes are fixed strings from RFC 6749, so they're safe to log. Descriptions aren't logged.
        let code = failure?.error ?? "unreadable"
        Logger.oauth.error(
            "Token endpoint returned HTTP \(response.statusCode, privacy: .public): \(code, privacy: .public)")
        switch failure?.error {
        case "invalid_grant": throw OAuthError.invalidGrant
        case "invalid_client", "deleted_client": throw OAuthError.invalidClient
        case "admin_policy_enforced", "org_internal": throw OAuthError.workspacePolicy
        case "invalid_request" where description.contains("client_secret") && description.contains("missing"):
            throw OAuthError.missingClientSecret
        default: throw OAuthError.invalidResponse
        }
    }

    /// The validated account ID from the ID token, plus the name and photo when the profile scope was granted.
    private func identity(from token: String?, client: GoogleClient, nonce: String) throws -> (
        subject: String, profile: GoogleProfile?
    ) {
        struct Claims: Decodable {
            let iss: String
            let aud: String
            let azp: String?
            let sub: String
            let nonce: String
            let exp: Double
            let name: String?
            let picture: String?
        }

        // This token is received directly from Google's fixed TLS token endpoint, with redirects disabled.
        let segments = token?.split(separator: ".") ?? []
        guard segments.count == 3,
            let data = Base64URL.decode(String(segments[1])),
            let claims = try? JSONDecoder().decode(Claims.self, from: data),
            ["https://accounts.google.com", "accounts.google.com"].contains(claims.iss),
            claims.aud == client.clientID, claims.azp == nil || claims.azp == client.clientID,
            claims.nonce == nonce, claims.exp > Date().timeIntervalSince1970,
            !claims.sub.isEmpty, claims.sub.count <= 255
        else {
            Logger.oauth.error("Google returned an ID token that failed validation")
            throw OAuthError.badIdentity
        }
        let profile = GoogleProfile(name: claims.name, picture: claims.picture)
        return (claims.sub, profile.isEmpty ? nil : profile)
    }

    private static func form(_ fields: [String: String]) -> Data {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let form = fields.sorted { $0.key < $1.key }.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&")
        return Data(form.utf8)
    }
}

public actor GmailSession {
    private let credentials: GoogleCredentials
    private let oauth: GoogleOAuth
    private var access: GoogleOAuth.Access?
    private var refreshing: Task<GoogleOAuth.Access, Error>?

    public init(credentials: GoogleCredentials, access: GoogleOAuth.Access? = nil, oauth: GoogleOAuth = GoogleOAuth()) {
        self.credentials = credentials
        self.access = access
        self.oauth = oauth
    }

    public func token() async throws -> String { try await currentAccess().token }

    /// A valid access token and the scopes it carries, refreshed first if it's about to expire.
    public func currentAccess() async throws -> GoogleOAuth.Access {
        if let access, access.expires.timeIntervalSinceNow > 60 { return access }
        if let refreshing { return try await refreshing.value }
        let task = Task { [oauth, credentials] in try await oauth.refresh(credentials) }
        refreshing = task
        defer { refreshing = nil }
        do {
            let refreshed = try await task.value
            access = refreshed
            return refreshed
        } catch {
            // The token endpoint already logged its status. This also covers transport failures.
            Logger.oauth.error("Access token refresh failed: \(error.logSummary, privacy: .public)")
            throw error
        }
    }
}

public enum Base64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    public static func decode(_ value: String) -> Data? {
        var base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64)
    }
}
