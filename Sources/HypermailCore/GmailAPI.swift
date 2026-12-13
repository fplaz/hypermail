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

public enum GmailError: LocalizedError, Equatable {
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

public struct GmailLabel: Decodable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let type: String?

    public init(id: String, name: String, type: String? = "user") {
        self.id = id
        self.name = name
        self.type = type
    }
}

public struct GmailPage: Sendable {
    public let threads: [MailThread]
    public let nextPage: String?
}

public struct GmailSentMessage: Decodable, Sendable {
    public let id: String
    public let threadId: String?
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
            let raw = try await text(of: body, in: message.id)
            result[message.id] = body.mimeType?.lowercased() == "text/html" ? MailText.plainText(fromHTML: raw) : raw
        }
        return result
    }

    /// A text part's decoded content, fetched separately when Gmail left a large part out of the message.
    func text(of part: GmailPart, in messageID: String) async throws -> String {
        var data = part.body?.data
        if data == nil, let attachment = part.body?.attachmentId {
            let response = try await decode(
                GmailPartBody.self, path: ["messages", messageID, "attachments", attachment])
            data = response.data
        }
        return data.flatMap { MailText.decodeBody($0, contentType: part.header("Content-Type")) } ?? ""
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

    /// Sends an RFC 5322 message, base64url-encoded in `raw`. Pass the thread ID to keep a reply in its Gmail thread.
    public func send(raw: String, threadID: String? = nil) async throws -> GmailSentMessage {
        struct Body: Encodable {
            let raw: String
            let threadId: String?
        }
        let body = try JSONEncoder().encode(Body(raw: raw, threadId: threadID))
        return try await decode(GmailSentMessage.self, path: ["messages", "send"], body: body)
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

    /// Headers the mailbox needs to list messages and to address and thread replies.
    private static let metadataHeaders = [
        "From", "To", "Cc", "Subject", "Reply-To", "Message-ID", "Message-Id", "References"
    ]

    private func metadata(for ids: [String]) async throws -> [(id: String, thread: MailThread?)] {
        var results: [(String, MailThread?)] = []
        for start in stride(from: 0, to: ids.count, by: 6) {
            let end = min(start + 6, ids.count)
            let groupResults = try await withThrowingTaskGroup(of: (String, MailThread?).self) { group in
                for id in ids[start..<end] {
                    group.addTask {
                        let headers = Self.metadataHeaders.map { URLQueryItem(name: "metadataHeaders", value: $0) }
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

    /// The HTTP methods the Gmail endpoints use.
    enum Method: String {
        case get = "GET"
        case post = "POST"
        case put = "PUT"
        case delete = "DELETE"
    }

    func decode<Response: Decodable>(
        _ type: Response.Type, path: [String], query: [URLQueryItem] = [], body: Data? = nil, method: Method? = nil
    ) async throws -> Response {
        let bytes = try await request(path: path, query: query, body: body, method: method)
        do {
            return try JSONDecoder().decode(type, from: bytes)
        } catch {
            Logger.gmail.error("Couldn’t decode the Gmail \(path.first ?? "", privacy: .public) response")
            throw GmailError.invalidResponse
        }
    }

    /// Sends one request. `method` defaults to POST with a body and GET without one.
    func request(
        path: [String], query: [URLQueryItem] = [], body: Data? = nil, method: Method? = nil
    ) async throws -> Data {
        let endpoint = path.reduce(root) { $0.appendingPathComponent($1) }
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else { throw GmailError.invalidResponse }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + (try await token()), forHTTPHeaderField: "Authorization")
        request.httpMethod = (method ?? (body == nil ? .get : .post)).rawValue
        if let body {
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
