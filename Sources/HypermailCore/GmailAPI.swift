import Foundation
import os

private let coreLogSubsystem = Bundle.main.bundleIdentifier ?? "com.hypermail.personal"

// The app target declares its own loggers. Keep these names distinct from those,
// because Xcode compiles Core and the app into one module.
extension Logger {
    static let gmail = Logger(subsystem: coreLogSubsystem, category: "gmail")
    static let oauth = Logger(subsystem: coreLogSubsystem, category: "oauth")
}

extension Error {
    /// A short description that's safe to log publicly. It never includes URLs, IDs, or message content,
    /// which `localizedDescription` and `NSError` user info can carry.
    public var logSummary: String {
        switch self {
        case let error as GmailError: return "GmailError.\(error)"
        case let error as OAuthError: return "OAuthError.\(error)"
        case is CancellationError: return "CancellationError"
        default:
            let error = self as NSError
            return "\(error.domain) \(error.code)"
        }
    }
}

public struct HTTPTransport: Sendable {
    public let send: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    public init(send: @escaping @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)) {
        self.send = send
    }

    public static let ephemeral: Self = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 45
        let session = URLSession(configuration: configuration, delegate: RejectHTTPRedirects(), delegateQueue: nil)
        return Self { request in
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw GmailError.invalidResponse }
            return (data, http)
        }
    }()
}

private final class RejectHTTPRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

public enum GmailError: LocalizedError {
    case invalidResponse, needsSignIn, unavailableMailbox
    case http(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse: return "Gmail returned a response Hypermail couldn’t read."
        case .needsSignIn: return "Reconnect your Google account to continue."
        case .unavailableMailbox: return "This Google account doesn’t have an accessible Gmail mailbox."
        case .http(401): return "Your Gmail session expired. Reconnect your Google account."
        case .http(403): return "Gmail denied this request. Check account permissions or try again later."
        case .http(404): return "Gmail couldn’t find this item."
        case .http(429): return "Gmail is receiving too many requests. Try again shortly."
        case .http(let status) where status >= 500: return "Gmail is temporarily unavailable."
        case .http: return "Gmail couldn’t complete this request."
        }
    }
}

public struct GmailProfile: Decodable, Sendable {
    public let emailAddress: String
    public let historyId: String
}

public struct GmailLabel: Decodable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let type: String?
}

public struct GmailPage: Sendable {
    public let threads: [MailThread]
    public let nextPage: String?
}

public struct GmailDelta: Sendable {
    public let threads: [MailThread]
    public let missingIDs: Set<String>
    public let historyID: String
}

public struct GmailAPI: Sendable {
    private let token: @Sendable () async throws -> String
    private let transport: HTTPTransport
    private let root = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me")!

    public init(transport: HTTPTransport = .ephemeral, token: @escaping @Sendable () async throws -> String) {
        self.transport = transport
        self.token = token
    }

    public func profile() async throws -> GmailProfile {
        do {
            return try await decode(GmailProfile.self, path: ["profile"])
        } catch GmailError.http(400) {
            throw GmailError.unavailableMailbox
        } catch GmailError.http(404) {
            throw GmailError.unavailableMailbox
        }
    }

    public func labels() async throws -> [GmailLabel] {
        struct Response: Decodable { let labels: [GmailLabel]? }
        return try await decode(Response.self, path: ["labels"]).labels ?? []
    }

    public func page(label: String? = nil, query: String? = nil, after: String? = nil) async throws -> GmailPage {
        struct Entry: Decodable { let id: String }
        struct Response: Decodable {
            let threads: [Entry]?
            let nextPageToken: String?
        }

        var parameters = [URLQueryItem(name: "maxResults", value: "30")]
        if let after { parameters.append(URLQueryItem(name: "pageToken", value: after)) }
        if let label { parameters.append(URLQueryItem(name: "labelIds", value: label)) }
        if let query, !query.isEmpty { parameters.append(URLQueryItem(name: "q", value: query)) }
        if label == "SPAM" || label == "TRASH" {
            parameters.append(URLQueryItem(name: "includeSpamTrash", value: "true"))
        }

        let response = try await decode(Response.self, path: ["threads"], query: parameters)
        let ids = response.threads?.map(\.id) ?? []
        let threads = try await metadata(for: ids).compactMap { $0.thread }
        return GmailPage(threads: threads, nextPage: response.nextPageToken)
    }

    public func delta(since historyID: String) async throws -> GmailDelta {
        let ids = try await changedThreadIDs(since: historyID)
        let records = try await metadata(for: ids.threads.sorted())
        let missing = records.filter { $0.thread == nil }.map(\.id)
        return GmailDelta(
            threads: records.compactMap(\.thread), missingIDs: Set(missing), historyID: ids.history
        )
    }

    public func bodies(in id: String) async throws -> [String: String] {
        let response = try await decode(
            GmailThreadResponse.self, path: ["threads", id], query: [URLQueryItem(name: "format", value: "full")]
        )
        var result: [String: String] = [:]
        for message in response.messages ?? [] {
            guard let body = message.payload?.displayPart else {
                result[message.id] = ""
                continue
            }
            var data = body.body?.data
            if data == nil, let attachment = body.body?.attachmentId {
                let response = try await decode(
                    GmailPartBody.self, path: ["messages", message.id, "attachments", attachment])
                data = response.data
            }
            let raw = data.flatMap { MailText.decodeBody($0, contentType: body.header("Content-Type")) } ?? ""
            result[message.id] = body.mimeType?.lowercased() == "text/html" ? MailText.plainText(fromHTML: raw) : raw
        }
        return result
    }

    public func apply(_ batch: LabelBatch) async throws {
        struct Body: Encodable {
            let ids: [String]
            let addLabelIds: [String]
            let removeLabelIds: [String]
        }
        for start in stride(from: 0, to: batch.messageIDs.count, by: 1000) {
            let ids = Array(batch.messageIDs[start..<min(start + 1000, batch.messageIDs.count)])
            let body = Body(
                ids: ids, addLabelIds: batch.add ? [batch.label] : [], removeLabelIds: batch.add ? [] : [batch.label])
            _ = try await request(path: ["messages", "batchModify"], body: JSONEncoder().encode(body))
        }
    }

    private func changedThreadIDs(since historyID: String) async throws -> (threads: Set<String>, history: String) {
        struct MessageRef: Decodable { let threadId: String? }
        struct Change: Decodable { let message: MessageRef }
        struct Record: Decodable {
            let messages: [MessageRef]?
            let messagesAdded: [Change]?
            let messagesDeleted: [Change]?
            let labelsAdded: [Change]?
            let labelsRemoved: [Change]?

            var threads: [String] {
                let changes = [messagesAdded, messagesDeleted, labelsAdded, labelsRemoved]
                    .flatMap { $0 ?? [] }.map(\.message)
                return ((messages ?? []) + changes).compactMap(\.threadId)
            }
        }
        struct Page: Decodable {
            let history: [Record]?
            let nextPageToken: String?
            let historyId: String
        }

        var next: String?
        var latest = historyID
        var threads = Set<String>()
        repeat {
            var parameters = [
                URLQueryItem(name: "startHistoryId", value: historyID),
                URLQueryItem(name: "maxResults", value: "500")
            ]
            if let next { parameters.append(URLQueryItem(name: "pageToken", value: next)) }
            let page = try await decode(Page.self, path: ["history"], query: parameters)
            threads.formUnion((page.history ?? []).flatMap(\.threads))
            latest = page.historyId
            next = page.nextPageToken
        } while next != nil
        return (threads, latest)
    }

    private func metadata(for ids: [String]) async throws -> [(id: String, thread: MailThread?)] {
        var results: [(String, MailThread?)] = []
        for start in stride(from: 0, to: ids.count, by: 6) {
            let end = min(start + 6, ids.count)
            let groupResults = try await withThrowingTaskGroup(of: (String, MailThread?).self) { group in
                for id in ids[start..<end] {
                    group.addTask {
                        let headers = ["From", "To", "Subject"].map { URLQueryItem(name: "metadataHeaders", value: $0) }
                        let query = [URLQueryItem(name: "format", value: "metadata")] + headers
                        do {
                            let response = try await decode(
                                GmailThreadResponse.self, path: ["threads", id], query: query)
                            return (id, response.thread)
                        } catch GmailError.http(404) {
                            return (id, nil)
                        }
                    }
                }
                return try await group.reduce(into: []) { $0.append($1) }
            }
            results.append(contentsOf: groupResults)
        }
        return results
    }

    private func decode<Response: Decodable>(
        _ type: Response.Type, path: [String], query: [URLQueryItem] = []
    ) async throws -> Response {
        let bytes = try await request(path: path, query: query)
        do {
            return try JSONDecoder().decode(type, from: bytes)
        } catch {
            Logger.gmail.error("Couldn’t decode the Gmail \(path.first ?? "", privacy: .public) response")
            throw GmailError.invalidResponse
        }
    }

    private func request(path: [String], query: [URLQueryItem] = [], body: Data? = nil) async throws -> Data {
        let endpoint = path.reduce(root) { $0.appendingPathComponent($1) }
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else { throw GmailError.invalidResponse }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + (try await token()), forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await transport.send(request)
        let status = response.statusCode
        guard (200..<300).contains(status) else {
            // Only the endpoint kind is public. Later path segments are thread and message IDs.
            let endpoint = path.first ?? ""
            if status == 404 {
                // Expected for deleted threads and expired history, so keep it out of persisted logs.
                Logger.gmail.debug("Gmail \(endpoint, privacy: .public) returned HTTP 404")
            } else {
                Logger.gmail.error("Gmail \(endpoint, privacy: .public) returned HTTP \(status, privacy: .public)")
            }
            throw GmailError.http(status)
        }
        return data
    }
}

private struct GmailThreadResponse: Decodable {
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
                    snippet: MailText.decodeEntities($0.snippet ?? "")
                )
            }, gmailHistoryID: historyId)
    }
}

private struct GmailPartBody: Decodable {
    let data: String?
    let attachmentId: String?
}

private struct GmailPart: Decodable {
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
