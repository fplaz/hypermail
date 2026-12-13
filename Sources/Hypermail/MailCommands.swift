import SwiftUI

#if SWIFT_PACKAGE
import HypermailCore
#endif

/// Commands the main window can run, shared by the key handler, the command palette, and the menu bar.
enum MailCommand: Hashable, CaseIterable {
    case search, goTo, palette, settings, newMessage
    case done, notDone, snooze, toggleRead, markUnreadAndReturn, star, label, goToLabel, undo
    case back, next, previous, expandAll, collapseAll
    case reply, replyAll, send, discardDrafts
    case refresh, signOut, exitSample
    case inbox(InboxSplit)

    static var allCases: [MailCommand] {
        [
            .search, .goTo, .palette, .settings, .newMessage, .done, .notDone, .snooze, .toggleRead,
            .markUnreadAndReturn,
            .star, .label, .goToLabel, .undo, .back, .next, .previous, .expandAll, .collapseAll, .reply, .replyAll,
            .send, .discardDrafts, .refresh, .signOut, .exitSample
        ] + InboxSplit.allCases.map(MailCommand.inbox)
    }
}

/// Published by the focused mailbox window so menu bar commands can reach its view state.
struct MailCommandHandler: Equatable {
    let enabled: Set<MailCommand>
    /// How many conversations Discard Drafts would act on, for its menu title.
    let draftCount: Int
    /// The split inbox on screen, so the menu can offer the neighbouring splits.
    let currentSplit: InboxSplit?
    let perform: @MainActor (MailCommand) -> Void

    func canPerform(_ command: MailCommand) -> Bool { enabled.contains(command) }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.enabled == rhs.enabled && lhs.draftCount == rhs.draftCount && lhs.currentSplit == rhs.currentSplit
    }
}

private struct MailCommandHandlerKey: FocusedValueKey {
    typealias Value = MailCommandHandler
}

extension FocusedValues {
    var mailCommands: MailCommandHandler? {
        get { self[MailCommandHandlerKey.self] }
        set { self[MailCommandHandlerKey.self] = newValue }
    }
}

/// Titles shared by the command palette and the Settings shortcut list.
enum CommandTitle {
    static let goTo = "Go to..."
    static let settings = "Settings"
    static let search = "Search"
    static let newMessage = "New message"
    static let done = "Mark as done / undone"
    static let undone = "Mark undone"
    static let snooze = "Snooze"
    static let unreadAndReturn = "Mark Unread and Return to Inbox"
    static let readStatus = "Mark read / unread"
    static let star = "Star / remove star"
    static let label = "Add or remove label"
    static let goToLabel = "Go to label"
    static let undo = "Undo"
    static let back = "Back to List"
    static let next = "Next Conversation"
    static let previous = "Previous Conversation"
    static let reply = "Reply"
    static let replyAll = "Reply All"
    static let send = "Send"
    static let closeMessage = "Close new message"
    static let closeReply = "Close reply (keeps draft)"
    static let discardDraft = "Discard draft"
    static let discardDrafts = "Discard drafts"
}
