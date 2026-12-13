import Foundation

public enum InboxSplit: String, CaseIterable, Codable, Hashable, Sendable {
    case important = "Important"
    case other = "Other"

    /// The number that jumps to this split with ⌘: 1 for the first split, up to 9, then nil.
    public var shortcutNumber: Int? {
        guard let index = Self.allCases.firstIndex(of: self), index < 9 else { return nil }
        return index + 1
    }
}

public struct MailMessage: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var labels: Set<String>
    public let sender: String
    public let recipient: String
    public let subject: String
    public let date: Date
    public let snippet: String
    // Optional so caches written before these headers were synced still decode.
    public let cc: String?
    public let replyTo: String?
    public let messageID: String?
    public let references: String?

    public init(
        id: String, labels: Set<String>, sender: String, recipient: String = "",
        subject: String, date: Date, snippet: String = "", cc: String? = nil, replyTo: String? = nil,
        messageID: String? = nil, references: String? = nil
    ) {
        self.id = id
        self.labels = labels
        self.sender = sender
        self.recipient = recipient
        self.subject = subject
        self.date = date
        self.snippet = snippet
        self.cc = cc
        self.replyTo = replyTo
        self.messageID = messageID
        self.references = references
    }

    public var displaySender: String {
        let name =
            sender.split(separator: "<", maxSplits: 1, omittingEmptySubsequences: false)
            .first.map(String.init) ?? sender
        let trimmed = name.trimmingCharacters(
            in: CharacterSet.whitespacesAndNewlines.union(
                CharacterSet(charactersIn: "\"")
            ))
        return trimmed.isEmpty ? sender.trimmingCharacters(in: CharacterSet(charactersIn: "<>")) : trimmed
    }

    public var isUnread: Bool { labels.contains("UNREAD") }
    /// An unsent draft. The app shows it as an editor, never as a message in the conversation.
    public var isDraft: Bool { labels.contains("DRAFT") }
}

public struct MailThread: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var messages: [MailMessage]
    public let gmailHistoryID: String?
    private var manuallyUnreadMessageID: String?

    public init(id: String, messages: [MailMessage], gmailHistoryID: String? = nil) {
        self.id = id
        self.messages = messages.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }
        self.gmailHistoryID = gmailHistoryID
    }

    /// The messages that were sent or received, oldest first. Drafts are left out: the reader shows a draft as the
    /// reply editor, and it doesn't count toward the thread's latest message, unread state, or navigation.
    public var conversation: [MailMessage] { messages.filter { !$0.isDraft } }
    /// The thread's unsent drafts, oldest first.
    public var draftMessages: [MailMessage] { messages.filter(\.isDraft) }
    public var hasDraft: Bool { messages.contains(where: \.isDraft) }
    /// A thread holding only drafts: a new message that hasn't been sent yet, rather than a reply.
    public var isDraftOnly: Bool { !messages.isEmpty && messages.allSatisfy(\.isDraft) }
    /// The reply being drafted in this conversation, if any. Nil for a draft-only thread.
    public var replyDraft: MailMessage? { isDraftOnly ? nil : draftMessages.last }

    /// The latest sent or received message. Never a draft, so it's nil for a draft-only thread.
    public var latest: MailMessage? { messages.last { !$0.isDraft } }
    /// The message a list row describes: the latest sent or received message, or a draft-only thread's draft.
    public var summary: MailMessage? { latest ?? messages.last }
    /// Who a list row names: the latest sender, or the recipients of a draft-only thread.
    public var listSender: String {
        guard isDraftOnly else { return latest?.displaySender ?? "Unknown sender" }
        let names = MailAddress.list(in: summary?.recipient ?? "").map { $0.name.isEmpty ? $0.address : $0.name }
        return names.isEmpty ? "No recipients" : names.joined(separator: ", ")
    }
    public var subject: String {
        (conversation.last { !$0.subject.isEmpty } ?? messages.last { !$0.subject.isEmpty })?.subject
            ?? "(No subject)"
    }
    public var isUnread: Bool { conversation.contains(where: \.isUnread) }
    public var unreadCount: Int {
        conversation.reduce(into: 0) { count, message in
            if message.isUnread { count += 1 }
        }
    }
    public var knownUnreadCount: Int {
        conversation.reduce(into: 0) { count, message in
            if message.isUnread, message.id != manuallyUnreadMessageID { count += 1 }
        }
    }

    public func preservingManualUnread(from previous: Self?) -> Self {
        guard let id = previous?.manuallyUnreadMessageID,
            messages.contains(where: { $0.id == id && $0.isUnread })
        else { return self }
        var thread = self
        thread.manuallyUnreadMessageID = id
        return thread
    }

    public var initialMessageID: String? { conversation.last(where: \.isUnread)?.id ?? latest?.id }

    public var split: InboxSplit? {
        let inbox = messages.filter { $0.labels.contains("INBOX") }
        guard !inbox.isEmpty else { return nil }
        return inbox.contains { $0.labels.contains("IMPORTANT") } ? .important : .other
    }

    public func matches(_ query: String, bodies: [String: String]) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        let indexedText = messages.map {
            [$0.sender, $0.recipient, $0.cc ?? "", $0.subject, $0.snippet, bodies[$0.id] ?? ""]
                .joined(separator: "\n")
        }.joined(separator: "\n")
        return words.allSatisfy { indexedText.localizedStandardContains(String($0)) }
    }

    public func changes(for action: TriageAction) -> [LabelChange] {
        let eligible = messages.filter {
            $0.labels.isDisjoint(with: ["DRAFT", "TRASH", "SPAM"])
        }
        switch action {
        case .done:
            return eligible.filter { $0.labels.contains("INBOX") }.map {
                LabelChange(messageID: $0.id, label: "INBOX", add: false)
            }
        case .notDone:
            guard split == nil,
                let message = eligible.last(where: { !$0.labels.contains("SENT") }) ?? eligible.last
            else { return [] }
            return [LabelChange(messageID: message.id, label: "INBOX", add: true)]
        case .toggleUnread:
            if isUnread {
                return eligible.filter(\.isUnread).map {
                    LabelChange(
                        messageID: $0.id, label: "UNREAD", add: false,
                        isManualUnread: $0.id == manuallyUnreadMessageID)
                }
            }
            return changes(for: .markUnread)
        case .markUnread:
            guard !isUnread else { return [] }
            return eligible.suffix(1).map {
                LabelChange(messageID: $0.id, label: "UNREAD", add: true, isManualUnread: true)
            }
        case .toggleStar:
            let starred = eligible.filter { $0.labels.contains("STARRED") }
            if !starred.isEmpty {
                return starred.map { LabelChange(messageID: $0.id, label: "STARRED", add: false) }
            }
            return eligible.suffix(1).map { LabelChange(messageID: $0.id, label: "STARRED", add: true) }
        case .addLabel(let label):
            // Like Gmail, a label marks the whole conversation, so every message that lacks it gets it.
            return eligible.filter { !$0.labels.contains(label) }.map {
                LabelChange(messageID: $0.id, label: label, add: true)
            }
        case .removeLabel(let label):
            return eligible.filter { $0.labels.contains(label) }.map {
                LabelChange(messageID: $0.id, label: label, add: false)
            }
        }
    }

    public mutating func apply(_ changes: [LabelChange]) {
        let byID = Dictionary(grouping: changes, by: \.messageID)
        for index in messages.indices {
            for change in byID[messages[index].id] ?? [] {
                if change.add {
                    messages[index].labels.insert(change.label)
                } else {
                    messages[index].labels.remove(change.label)
                }
                if change.label == "UNREAD" {
                    if change.add, change.isManualUnread { manuallyUnreadMessageID = change.messageID }
                    if !change.add, manuallyUnreadMessageID == change.messageID { manuallyUnreadMessageID = nil }
                }
            }
        }
    }
}

public enum TriageAction: Hashable, Sendable {
    case done, notDone, toggleUnread, markUnread, toggleStar
    /// Adds or removes a Gmail label, by label ID.
    case addLabel(String)
    case removeLabel(String)
}

public enum SnoozePreset: CaseIterable, Hashable, Sendable {
    case tomorrow, inTwoDays, inThreeDays, nextWeek

    public func date(relativeTo now: Date, calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: now)
        let days: Int
        switch self {
        case .tomorrow: days = 1
        case .inTwoDays: days = 2
        case .inThreeDays: days = 3
        case .nextWeek:
            let weekday = calendar.component(.weekday, from: today)
            let daysUntilMonday = (2 - weekday + 7) % 7
            days = daysUntilMonday == 0 ? 7 : daysUntilMonday
        }
        guard let day = calendar.date(byAdding: .day, value: days, to: today) else { return nil }
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day)
    }
}

public struct LabelChange: Equatable, Sendable {
    public let messageID: String
    public let label: String
    public let add: Bool
    let isManualUnread: Bool

    public init(messageID: String, label: String, add: Bool, isManualUnread: Bool = false) {
        self.messageID = messageID
        self.label = label
        self.add = add
        self.isManualUnread = isManualUnread
    }

    public var inverse: Self { Self(messageID: messageID, label: label, add: !add, isManualUnread: isManualUnread) }
}

public struct LabelBatch: Equatable, Sendable {
    public let messageIDs: [String]
    public let label: String
    public let add: Bool

    public init(_ changes: [LabelChange]) {
        precondition(!changes.isEmpty)
        precondition(changes.allSatisfy { $0.label == changes[0].label && $0.add == changes[0].add })
        messageIDs = changes.map(\.messageID)
        label = changes[0].label
        add = changes[0].add
    }
}

public enum MailboxView: Hashable, Sendable {
    case inbox(InboxSplit)
    case search
    case done
    case allMail
    case sent
    case drafts
    case starred
    case spam
    case trash
    case label(id: String, name: String)

    public var title: String {
        switch self {
        case .inbox(let split): return split.rawValue
        case .search: return "Search"
        case .done: return "Done"
        case .allMail: return "All Mail"
        case .sent: return "Sent"
        case .drafts: return "Drafts"
        case .starred: return "Starred"
        case .spam: return "Spam"
        case .trash: return "Trash"
        case .label(_, let name): return name
        }
    }

    public var gmailLabel: String? {
        switch self {
        case .inbox: return "INBOX"
        case .sent: return "SENT"
        case .drafts: return "DRAFT"
        case .starred: return "STARRED"
        case .spam: return "SPAM"
        case .trash: return "TRASH"
        case .label(let id, _): return id
        default: return nil
        }
    }

    public func includes(_ thread: MailThread) -> Bool {
        switch self {
        case .inbox(let split): return thread.split == split
        case .done:
            return thread.split == nil
                && thread.messages.contains {
                    $0.labels.isDisjoint(with: ["DRAFT", "TRASH", "SPAM", "SENT"])
                }
        case .search, .allMail:
            return thread.messages.contains { $0.labels.isDisjoint(with: ["SPAM", "TRASH"]) }
        default:
            guard let gmailLabel else { return false }
            return thread.messages.contains { $0.labels.contains(gmailLabel) }
        }
    }
}

public struct MailboxNavigation: Sendable {
    public private(set) var view: MailboxView = .inbox(.important)
    public private(set) var lastInboxSplit: InboxSplit = .important
    public private(set) var threadID: String?
    private var selections: [MailboxView: String] = [:]
    private var anchors: [MailboxView: String] = [:]

    public init() {}
    public var selection: String? { selections[view] }
    public var anchor: String? { anchors[view] }

    public mutating func show(_ view: MailboxView) {
        self.view = view
        if case .inbox(let split) = view { lastInboxSplit = split }
        threadID = nil
    }

    public mutating func select(_ id: String?) { selections[view] = id }
    public mutating func scroll(to id: String?) { anchors[view] = id }

    public mutating func open(_ id: String) {
        select(id)
        threadID = id
    }

    public mutating func back() { threadID = nil }

    public mutating func advance(_ offset: Int, within ids: [String]) {
        guard !ids.isEmpty else { return }
        let index = selection.flatMap { ids.firstIndex(of: $0) }
        let next =
            index.map { max(0, min(ids.count - 1, $0 + offset)) }
            ?? (offset >= 0 ? 0 : ids.count - 1)
        if threadID == nil {
            select(ids[next])
        } else {
            open(ids[next])
        }
    }

    public mutating func reconcile(previous: [String], current: [String]) {
        if let threadID, !current.contains(threadID) { back() }
        if let selection, current.contains(selection) { return }
        let index = selection.flatMap { previous.firstIndex(of: $0) } ?? 0
        select(current.isEmpty ? nil : current[min(index, current.count - 1)])
    }
}
