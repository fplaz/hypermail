#if os(macOS)
import CryptoKit
import Foundation
import Security
#if SWIFT_PACKAGE
import HypermailCore
#endif

extension GoogleClient {
    static func configured() throws -> Self {
        if let client = try fromEnvironment(ProcessInfo.processInfo.environment)
            ?? fromLocalConfiguration()
            ?? fromEnvironment(Bundle.main.infoDictionary?.compactMapValues { $0 as? String } ?? [:]) {
            return client
        }
        if let data = try Keychain.load("google-client") {
            return try JSONDecoder().decode(Self.self, from: data)
        }
        throw OAuthError.missingClientID
    }

    private static func fromLocalConfiguration() throws -> Self? {
        let file = URL.applicationSupportDirectory
            .appendingPathComponent("Hypermail", isDirectory: true)
            .appendingPathComponent(".env", isDirectory: false)
        do {
            return try fromDotEnv(String(contentsOf: file, encoding: .utf8))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }
}

enum Keychain {
    struct Failure: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "macOS Keychain couldn’t complete the request (\(status))." }
    }

    static func load(_ account: String) throws -> Data? {
        var request = query(account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw Failure(status: status) }
        return data
    }

    static func save(_ data: Data, as account: String) throws {
        let request = query(account)
        let attributes = [kSecValueData as String: data]
        var item = request
        item[kSecValueData as String] = data
        let result = SecItemAdd(item as CFDictionary, nil)
        let status = result == errSecDuplicateItem
            ? SecItemUpdate(request as CFDictionary, attributes as CFDictionary) : result
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    static func remove(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }

    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.hypermail.personal",
            kSecAttrAccount as String: account
        ]
    }
}

struct CachedMailbox: Codable, Sendable {
    let account: String
    let threads: [MailThread]
    let bodies: [String: String]
    let historyID: String?
    let nextInboxPage: String?
    let lastSync: Date?
}

actor MailCache {
    private let keyName = "mail-cache"

    func load(account: String) throws -> CachedMailbox? {
        let file = try fileURL()
        guard FileManager.default.fileExists(atPath: file.path), let key = try Keychain.load(keyName) else { return nil }
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: file))
        let data = try AES.GCM.open(box, using: SymmetricKey(data: key))
        let cache = try JSONDecoder().decode(CachedMailbox.self, from: data)
        return cache.account == account ? cache : nil
    }

    func save(_ snapshot: CachedMailbox) throws {
        let key: SymmetricKey
        if let previous = try Keychain.load(keyName) {
            key = SymmetricKey(data: previous)
        } else {
            key = SymmetricKey(size: .bits256)
            try Keychain.save(key.withUnsafeBytes { Data($0) }, as: keyName)
        }

        let content = try JSONEncoder().encode(snapshot)
        guard let data = try AES.GCM.seal(content, using: key).combined else { throw CocoaError(.fileWriteUnknown) }
        let file = try fileURL()
        var folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        var properties = URLResourceValues()
        properties.isExcludedFromBackup = true
        try folder.setResourceValues(properties)
        try data.write(to: file, options: .atomic)
    }

    func clear() throws {
        let file = try fileURL()
        try Keychain.remove(keyName)
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    private func fileURL() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
            .appendingPathComponent("Hypermail", isDirectory: true)
            .appendingPathComponent("mailbox-v1.sealed", isDirectory: false)
    }
}
#endif
