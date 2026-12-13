import SwiftUI

#if SWIFT_PACKAGE
import HypermailCore
#endif

@main
@MainActor
struct HypermailApp: App {
    @NSApplicationDelegateAdaptor(HypermailAppDelegate.self) private var appDelegate
    @State private var mailbox: MailboxStore
    @State private var compose: ComposeStore

    init() {
        let mailbox = MailboxStore(isSamplePreview: Bundle.main.bundleIdentifier == "com.hypermail.preview")
        _mailbox = State(initialValue: mailbox)
        _compose = State(initialValue: ComposeStore(mailbox: mailbox))
    }

    var body: some Scene {
        Window(mailbox.isSamplePreview ? "Hypermail Preview" : "Hypermail", id: "mailbox") {
            HypermailWindow(store: mailbox, compose: compose)
                .frame(minWidth: 680, minHeight: 520)
                .onAppear { appDelegate.compose = compose }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1000, height: 700)
        .commands { HypermailCommands() }
    }
}

/// Menu bar commands. Bare-letter shortcuts stay in the window's key handler so they never fire while typing.
@MainActor
private struct HypermailCommands: Commands {
    @FocusedValue(\.mailCommands) private var mail

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            item("Settings…", .settings, key: ",")
        }
        CommandGroup(replacing: .newItem) {
            item("New Message", .newMessage, key: "n")
        }
        CommandGroup(after: .undoRedo) {
            item("Undo Triage", .undo, key: "z", modifiers: [.command, .option])
        }
        CommandGroup(before: .toolbar) {
            item("Command Palette", .palette, key: "k")
            Divider()
            item("Expand All Replies", .expandAll)
            item("Collapse All Replies", .collapseAll)
            Divider()
        }
        CommandMenu("Go") {
            item("Back to List", .back, key: "[")
            item("Next Conversation", .next, key: .downArrow, modifiers: [.command, .option])
            item("Previous Conversation", .previous, key: .upArrow, modifiers: [.command, .option])
            Divider()
            ForEach(InboxSplit.allCases, id: \.self) { split in
                // ⌘1…⌘9, matching the badges the split tabs show while ⌘ is held.
                if let number = split.shortcutNumber, let key = String(number).first {
                    item("\(split.rawValue) Inbox", .inbox(split), key: KeyEquivalent(key))
                }
            }
            item("Previous Split Inbox", .inbox(adjacentSplit(by: -1)), key: .leftArrow, modifiers: [.command, .option])
            item("Next Split Inbox", .inbox(adjacentSplit(by: 1)), key: .rightArrow, modifiers: [.command, .option])
            Divider()
            item("Search Mail", .search, key: "f")
            item("Go to Mailbox…", .goTo, key: "g", modifiers: [.command, .shift])
            item("Go to Label…", .goToLabel)
        }
        CommandMenu("Mailbox") {
            item("Refresh Gmail", .refresh, key: "n", modifiers: [.command, .shift])
            Divider()
            if mail?.canPerform(.exitSample) == true {
                item("Exit Sample Inbox", .exitSample)
            } else {
                item("Sign Out…", .signOut)
            }
        }
        CommandMenu("Message") {
            item("Reply", .reply, key: "r")
            item("Reply All", .replyAll, key: "r", modifiers: [.command, .shift])
            item("Send", .send, key: .return)
            item((mail?.draftCount ?? 0) > 1 ? "Discard Drafts" : "Discard Draft", .discardDrafts)
            Divider()
            item("Mark Done", .done, key: "e")
            item("Mark Not Done", .notDone, key: "e", modifiers: [.command, .shift])
            item("Snooze…", .snooze, key: "h", modifiers: [.command, .shift])
            Divider()
            item("Toggle Read Status", .toggleRead, key: "u", modifiers: [.command, .shift])
            item("Mark Unread and Return to Inbox", .markUnreadAndReturn)
            item("Star / Remove Star", .star, key: "l", modifiers: [.command, .shift])
            item("Label…", .label)
        }
    }

    /// The split `offset` places from the one on screen, clamped to the ends. Outside the inbox, ⌥⌘← opens the
    /// first split and ⌥⌘→ the last.
    private func adjacentSplit(by offset: Int) -> InboxSplit {
        let splits = InboxSplit.allCases
        guard let current = mail?.currentSplit, let index = splits.firstIndex(of: current) else {
            return offset < 0 ? splits[0] : splits[splits.count - 1]
        }
        return splits[min(max(index + offset, 0), splits.count - 1)]
    }

    private func item(
        _ title: String, _ command: MailCommand, key: KeyEquivalent? = nil,
        modifiers: EventModifiers = .command
    ) -> some View {
        Button(title) { mail?.perform(command) }
            .keyboardShortcut(key.map { KeyboardShortcut($0, modifiers: modifiers) })
            .disabled(mail?.canPerform(command) != true)
    }
}

/// Gives unsaved drafts a moment to save before the app quits.
@MainActor
final class HypermailAppDelegate: NSObject, NSApplicationDelegate {
    weak var compose: ComposeStore?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let compose else { return .terminateNow }
        compose.saveOpenDrafts()
        guard compose.drafts.isBusy else { return .terminateNow }
        Task {
            // Best effort: quit once the saves finish, or after a few seconds if the network is slow.
            let deadline = ContinuousClock.now + .seconds(3)
            while compose.drafts.isBusy, ContinuousClock.now < deadline {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { break }
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
