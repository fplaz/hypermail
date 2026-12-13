import Foundation
import os

/// The signed-in account's display name and photo, from Google's OpenID `profile` scope.
///
/// Both fields are optional: accounts that signed in before Hypermail asked for the profile scope have
/// neither, and Google leaves out what the user hasn't set.
public struct GoogleProfile: Codable, Sendable, Hashable {
    public let name: String?
    public let picture: URL?

    private enum CodingKeys: String, CodingKey { case name, picture }

    /// Keeps only a non-empty name and an HTTPS picture URL, so nothing odd from Google is stored or loaded.
    public init(name: String?, picture: String?) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.name = trimmed.isEmpty ? nil : String(trimmed.prefix(200))
        if let picture, picture.count <= 2048, let url = URL(string: picture), url.scheme == "https",
            url.host?.isEmpty == false
        {
            self.picture = url
        } else {
            self.picture = nil
        }
    }

    public init(from decoder: Decoder) throws {
        // The picture is decoded as a string, so a malformed URL drops the photo instead of failing to decode
        // the saved account around it.
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try container.decodeIfPresent(String.self, forKey: .name),
            picture: try container.decodeIfPresent(String.self, forKey: .picture))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(picture?.absoluteString, forKey: .picture)
    }

    /// True when Google returned neither a name nor a photo.
    public var isEmpty: Bool { name == nil && picture == nil }
}

/// What the Account settings show about the signed-in account.
public struct MailAccount: Sendable, Hashable {
    public let email: String
    public let name: String?
    public let picture: URL?

    public init(email: String, name: String? = nil, picture: URL? = nil) {
        self.email = email
        self.name = name
        self.picture = picture
    }

    /// One or two letters for the placeholder avatar: the first and last words of the name, or the first
    /// letter of the address.
    public var initials: String {
        let words = (name ?? "").split(whereSeparator: \.isWhitespace).compactMap { word in
            word.first { $0.isLetter || $0.isNumber }
        }
        if let first = words.first {
            return String([first] + words.dropFirst().suffix(1)).uppercased()
        }
        return email.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "?"
    }

    /// The photo URL sized for `pixels` square pixels. Google photo URLs take a size option after `=`, like
    /// `=s96-c`; other URLs are returned as they are.
    public func picture(pixels: Int) -> URL? {
        guard let picture, var components = URLComponents(url: picture, resolvingAgainstBaseURL: false),
            components.host?.hasSuffix(".googleusercontent.com") == true, components.query == nil
        else { return picture }
        var path = components.path
        let option = "=s\(pixels)-c"
        if let equals = path.lastIndex(of: "="), !path[equals...].contains("/") {
            path.replaceSubrange(equals..., with: option)
        } else if path.hasPrefix("/a/") || path.hasPrefix("/a-/") {
            path += option
        } else {
            return picture
        }
        components.path = path
        return components.url ?? picture
    }
}

extension GoogleCredentials {
    public var account: MailAccount {
        MailAccount(email: email, name: profile?.name, picture: profile?.picture)
    }
}

extension GoogleOAuth.Access {
    /// True when this access token can read the OpenID profile (name and photo).
    public var grantsProfile: Bool {
        scopes.contains("profile") || scopes.contains("https://www.googleapis.com/auth/userinfo.profile")
    }
}

extension GoogleOAuth {
    /// Reads the account's OpenID profile from Google's userinfo endpoint.
    public func userInfo(accessToken: String) async throws -> (subject: String, profile: GoogleProfile) {
        struct Response: Decodable {
            let sub: String
            let name: String?
            let picture: String?
        }

        var request = URLRequest(url: URL(string: "https://openidconnect.googleapis.com/v1/userinfo")!)
        request.timeoutInterval = 15
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport.send(request)
        guard response.statusCode == 200 else {
            Logger.oauth.error("Userinfo returned HTTP \(response.statusCode, privacy: .public)")
            throw OAuthError.invalidResponse
        }
        guard let info = try? JSONDecoder().decode(Response.self, from: data), !info.sub.isEmpty else {
            Logger.oauth.error("Userinfo returned a response Hypermail couldn’t read")
            throw OAuthError.invalidResponse
        }
        return (info.sub, GoogleProfile(name: info.name, picture: info.picture))
    }
}
