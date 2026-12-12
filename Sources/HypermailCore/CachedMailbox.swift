import Foundation

/// The mailbox snapshot the app keeps in its encrypted cache.
///
/// Fields added after the first release are optional, so a cache an older version wrote still decodes.
public struct CachedMailbox: Codable, Sendable {
    public let account: String
    public let threads: [MailThread]
    public let bodies: [String: String]
    public let historyID: String?
    public let nextInboxPage: String?
    public let lastSync: Date?
    /// The Gmail drafts the account had, mapping each draft's current message to its draft ID. Nil in caches
    /// written before Hypermail kept Gmail drafts.
    public let drafts: [DraftIdentity]?

    public init(
        account: String, threads: [MailThread], bodies: [String: String], historyID: String?,
        nextInboxPage: String?, lastSync: Date?, drafts: [DraftIdentity]? = nil
    ) {
        self.account = account
        self.threads = threads
        self.bodies = bodies
        self.historyID = historyID
        self.nextInboxPage = nextInboxPage
        self.lastSync = lastSync
        self.drafts = drafts
    }
}
