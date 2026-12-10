#if os(macOS)
import AppKit
import CryptoKit
import Foundation
import Network
#if SWIFT_PACKAGE
import HypermailCore
#endif

@MainActor
enum BrowserSignIn {
    static func connect(client: GoogleClient, existing: GoogleCredentials?) async throws
        -> (credentials: GoogleCredentials, access: GoogleOAuth.Access) {
        let verifier = random()
        let state = random()
        let nonce = random()
        let digest = SHA256.hash(data: Data(verifier.utf8))
        let challenge = Base64URL.encode(Data(digest))
        let oauth = GoogleOAuth()
        let listener = LoopbackListener()

        let (code, redirect) = try await listener.authorize(state: state) { redirect in
            let url = oauth.authorizationURL(client: client, redirect: redirect, state: state, nonce: nonce,
                                             challenge: challenge, loginHint: existing?.email)
            return NSWorkspace.shared.open(url)
        }
        let token = try await oauth.exchange(client: client, code: code, redirect: redirect,
                                             verifier: verifier, nonce: nonce)
        try Task.checkCancellation()
        if let existing, existing.subject != token.subject { throw OAuthError.wrongAccount }
        let probe = GmailAPI { token.access.token }
        let profile = try await probe.profile()
        try Task.checkCancellation()
        return (GoogleCredentials(client: client, subject: token.subject,
                                  email: profile.emailAddress, refreshToken: token.refresh), token.access)
    }

    private static func random() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return Base64URL.encode(Data(bytes))
    }
}

@MainActor
private final class LoopbackListener {
    private var listener: NWListener?
    private var continuation: CheckedContinuation<(String, URL), Error>?
    private var timeout: Task<Void, Never>?
    private var connections: [UUID: NWConnection] = [:]
    private var redirect: URL?
    private var accepted = false

    func authorize(state: String, open: @escaping (URL) -> Bool) async throws -> (String, URL) {
        let parameters = NWParameters.tcp
        let port: NWEndpoint.Port = 8051
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        let listener: NWListener
        do { listener = try NWListener(using: parameters) }
        catch { throw OAuthError.callbackUnavailable }
        self.listener = listener

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                if Task.isCancelled {
                    finish(.failure(CancellationError()))
                    return
                }

                listener.stateUpdateHandler = { [weak self] update in
                    Task { @MainActor in
                        guard let self, self.continuation != nil else { return }
                        switch update {
                        case .ready:
                            guard self.listener?.port == port,
                                  let redirect = URL(string: "http://127.0.0.1:\(port.rawValue)\(OAuthCallback.path)")
                            else {
                                self.finish(.failure(OAuthError.callbackUnavailable))
                                return
                            }
                            self.redirect = redirect
                            if !open(redirect) { self.finish(.failure(OAuthError.browserUnavailable)) }
                        case .failed, .waiting:
                            self.finish(.failure(OAuthError.callbackUnavailable))
                        default: break
                        }
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    Task { @MainActor in
                        guard let self else { connection.cancel(); return }
                        self.receive(connection, state: state)
                    }
                }
                listener.start(queue: .main)
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(180)) }
                    catch { return }
                    self?.finish(.failure(OAuthError.timedOut))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(.failure(CancellationError())) }
        }
    }

    private func receive(_ connection: NWConnection, state: String) {
        guard continuation != nil, let redirect, !accepted, connections.count < 8 else {
            connection.cancel()
            return
        }
        let id = UUID()
        connections[id] = connection
        connection.start(queue: .main)
        receive(connection, id: id, state: state, redirect: redirect, data: Data())
    }

    private func receive(_ connection: NWConnection, id: UUID, state: String, redirect: URL, data: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] bytes, _, isComplete, error in
            Task { @MainActor in
                guard let self, self.continuation != nil else { connection.cancel(); return }
                var request = data
                if let bytes { request.append(bytes) }
                if request.count <= 8192, let end = request.range(of: Data("\r\n\r\n".utf8)) {
                    let headers = String(decoding: request[..<end.lowerBound], as: UTF8.self)
                    let line = headers.components(separatedBy: "\r\n").first ?? ""
                    self.respond(to: OAuthCallback.parse(requestLine: line, state: state), connection: connection,
                                 id: id, redirect: redirect)
                } else if request.count >= 8192 || isComplete || error != nil {
                    self.connections.removeValue(forKey: id)
                    connection.cancel()
                } else {
                    self.receive(connection, id: id, state: state, redirect: redirect, data: request)
                }
            }
        }
    }

    private func respond(to callback: OAuthCallback?, connection: NWConnection, id: UUID, redirect: URL) {
        let result: Result<(String, URL), Error>?
        switch callback {
        case .code(let code): result = .success((code, redirect))
        case .denied: result = .failure(OAuthError.cancelled)
        case .blocked: result = .failure(OAuthError.workspacePolicy)
        case .failed: result = .failure(OAuthError.invalidResponse)
        case nil: result = nil
        }
        if accepted {
            connections.removeValue(forKey: id)
            connection.cancel()
            return
        }
        accepted = result != nil
        let status = result == nil ? "400 Bad Request" : "200 OK"
        let message = result == nil ? "Invalid Hypermail sign-in callback." : "Return to Hypermail to continue."
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\n"
            + "Cache-Control: no-store\r\nConnection: close\r\nContent-Length: \(message.utf8.count)\r\n\r\n" + message
        connection.send(content: Data(response.utf8), completion: .contentProcessed { [weak self] _ in
            Task { @MainActor in
                self?.connections.removeValue(forKey: id)
                connection.cancel()
                if let result { self?.finish(result) }
            }
        })
    }

    private func finish(_ result: Result<(String, URL), Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        timeout = nil
        listener?.cancel()
        listener = nil
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
        continuation.resume(with: result)
    }
}
#endif
