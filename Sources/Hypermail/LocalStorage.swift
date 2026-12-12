import CryptoKit
import Foundation
import Security
import os

#if SWIFT_PACKAGE
import HypermailCore
#endif

private let appLogSubsystem = Bundle.main.bundleIdentifier ?? "com.hypermail.personal"

// Core declares `gmail` and `oauth`. Keep these names distinct from those,
// because Xcode compiles Core and the app into one module.
extension Logger {
    static let auth = Logger(subsystem: appLogSubsystem, category: "auth")
    static let sync = Logger(subsystem: appLogSubsystem, category: "sync")
    static let cache = Logger(subsystem: appLogSubsystem, category: "cache")
    static let keychain = Logger(subsystem: appLogSubsystem, category: "keychain")
    static let compose = Logger(subsystem: appLogSubsystem, category: "compose")
}

extension GoogleClient {
    static func configured() throws -> Self {
        if let client = try fromEnvironment(ProcessInfo.processInfo.environment)
            ?? fromLocalConfiguration()
            ?? fromEnvironment(Bundle.main.infoDictionary?.compactMapValues { $0 as? String } ?? [:])
        {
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

/// Generic-password items in the login (file-based) keychain.
///
/// Items stay in the login keychain on purpose. `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` only
/// works in the data protection keychain, which needs an application identifier from a provisioning
/// profile. Hypermail is ad-hoc signed (`CODE_SIGN_IDENTITY = "-"`, no team, no entitlements), so every
/// data protection keychain call fails with `errSecMissingEntitlement` (-34018). The login keychain accepts
/// `kSecAttrAccessible` but doesn't store it, so it isn't set here. Login keychain items never sync to
/// iCloud. `kSecAttrSynchronizable` is set to false so that's explicit and queries can't match a synced item.
enum Keychain {
    struct Failure: LocalizedError, CustomNSError {
        let status: OSStatus
        var errorDescription: String? { "macOS Keychain couldn’t complete the request (\(status))." }
        var errorCode: Int { Int(status) }
    }

    static func load(_ account: String) throws -> Data? {
        var request = query(account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw failure("read", account, status) }
        return data
    }

    static func save(_ data: Data, as account: String) throws {
        let request = query(account)
        let attributes = [kSecValueData as String: data]
        var item = request
        item[kSecValueData as String] = data
        let result = SecItemAdd(item as CFDictionary, nil)
        let status =
            result == errSecDuplicateItem
            ? SecItemUpdate(request as CFDictionary, attributes as CFDictionary) : result
        guard status == errSecSuccess else { throw failure("save", account, status) }
    }

    static func remove(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failure("remove", account, status) }
    }

    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.hypermail.personal",
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false
        ]
    }

    private static func failure(_ operation: String, _ account: String, _ status: OSStatus) -> Failure {
        // Snooze items are named "snoozes:<Google account ID>". Only the part before the colon is public.
        let kind = account.split(separator: ":", maxSplits: 1).first.map(String.init) ?? ""
        Logger.keychain.error(
            "Keychain \(operation, privacy: .public) of \(kind, privacy: .public) failed: OSStatus \(status, privacy: .public)"
        )
        return Failure(status: status)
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
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        guard let key = try Keychain.load(keyName) else {
            Logger.cache.notice("Cache file exists without its Keychain key. Ignoring it.")
            return nil
        }
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: file))
        let data = try AES.GCM.open(box, using: SymmetricKey(data: key))
        let cache = try JSONDecoder().decode(CachedMailbox.self, from: data)
        guard cache.account == account else {
            Logger.cache.info("Cache belongs to a different account. Ignoring it.")
            return nil
        }
        return cache
    }

    func save(_ snapshot: CachedMailbox) throws {
        let key: SymmetricKey
        if let previous = try Keychain.load(keyName) {
            key = SymmetricKey(data: previous)
        } else {
            key = SymmetricKey(size: .bits256)
            try Keychain.save(key.withUnsafeBytes { Data($0) }, as: keyName)
            Logger.cache.info("Created a new cache key")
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
        Logger.cache.debug(
            """
            Saved cache: \(snapshot.threads.count, privacy: .public) threads, \
            \(snapshot.bodies.count, privacy: .public) bodies, \(data.count, privacy: .public) bytes
            """)
    }

    func clear() throws {
        let file = try fileURL()
        try Keychain.remove(keyName)
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
        Logger.cache.info("Cleared the local cache")
    }

    private func fileURL() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        .appendingPathComponent("Hypermail", isDirectory: true)
        .appendingPathComponent("mailbox-v1.sealed", isDirectory: false)
    }
}
