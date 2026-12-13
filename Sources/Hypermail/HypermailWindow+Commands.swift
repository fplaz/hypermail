import SwiftUI

#if SWIFT_PACKAGE
import HypermailCore
#endif

/// Command lists, command dispatch, navigation, and keyboard handling for the mailbox window.
extension HypermailWindow {
    private var mailboxes: [MailboxView] {
        [.inbox(.important), .inbox(.other), .done, .allMail, .sent, .drafts, .starred, .spam, .trash]
    }

    var destinations: [PaletteCommand] {
        let inbox = PaletteCommand("Inbox", icon: "tray") { go(to: .inbox(store.navigation.lastInboxSplit)) }
        let first: [MailboxView] = [.allMail, .done, .sent, .drafts]
        let remaining = mailboxes.filter { mailbox in
            if case .inbox = mailbox { return false }
            return !first.contains(mailbox)
        }
        return [inbox]
            + (first + remaining).map { mailbox in
                PaletteCommand(mailbox == .done ? "Marked as done" : mailbox.title, icon: "tray") { go(to: mailbox) }
            }
            + [PaletteCommand("Label", icon: "tag", key: "⇧L") { perform(.goToLabel) }]
    }

    /// Go to label (⇧L): every user label, opening its conversations.
    var labelDestinations: [PaletteCommand] {
        store.labels.map { label in
            PaletteCommand(label.name, icon: "tag") { go(to: .label(id: label.id, name: label.name)) }
        }
    }

    /// Add or remove label (L): every user label, checked when the conversations already have it.
    var labelChoices: [PaletteCommand] {
        store.labels.map { label in
            PaletteCommand(label.name, icon: "tag", checked: store.targetsHaveLabel(label.id)) {
                store.toggleLabel(label)
            }
        }
    }

    /// The "Create label" row the label palette adds for a name no label has yet.
    func createLabelChoice(for query: String) -> [PaletteCommand] {
        guard let name = GmailLabel.cleanName(query), GmailLabel.named(name, in: store.labels) == nil else {
            return []
        }
        return [
            PaletteCommand("Create label “\(name)”", icon: "plus") { Task { await store.createLabel(named: name) } }
        ]
    }

    private func paletteRows(_ palette: Palette) -> [PaletteCommand] {
        switch palette {
        case .commands: commands
        case .destinations: destinations
        case .applyLabel: labelChoices
        case .labels: labelDestinations
        }
    }

    var commands: [PaletteCommand] {
        let reading = store.currentThread != nil
        var items: [PaletteCommand] = []
        if sendTarget.map({ !compose.isSending($0) }) == true {
            items.append(PaletteCommand(CommandTitle.send, icon: "paperplane", key: "⌘↩") { perform(.send) })
        }
        items += [
            PaletteCommand(CommandTitle.search, icon: "magnifyingglass", key: "/") { perform(.search) },
            PaletteCommand(CommandTitle.goTo, icon: "arrow.turn.down.right", key: "G") { perform(.goTo) },
            PaletteCommand(CommandTitle.settings, icon: "gearshape", key: "T") { perform(.settings) },
            PaletteCommand(CommandTitle.newMessage, icon: "square.and.pencil", key: "C") { perform(.newMessage) }
        ]
        if store.canPerform(.done) {
            items.insert(
                PaletteCommand(CommandTitle.done, icon: "tray", key: reading ? "⌘E" : "E") { perform(.done) }, at: 0)
        }
        if store.canPerform(.notDone) {
            items.append(
                PaletteCommand(CommandTitle.undone, icon: "arrow.uturn.backward", key: "⇧E") { perform(.notDone) })
        }
        if store.snoozableThread != nil {
            items.append(PaletteCommand(CommandTitle.snooze, icon: "clock", key: "H") { perform(.snooze) })
        }
        if reading, store.canMarkUnreadAndReturn {
            items.append(
                PaletteCommand(CommandTitle.unreadAndReturn, icon: "envelope.badge", key: "U") {
                    perform(.markUnreadAndReturn)
                })
        } else if !reading, store.canPerform(.toggleUnread) {
            items.append(
                PaletteCommand(CommandTitle.readStatus, icon: "envelope.badge", key: "U") { perform(.toggleRead) })
        }
        if store.canPerform(.toggleStar) {
            items.append(PaletteCommand(CommandTitle.star, icon: "star", key: "S") { perform(.star) })
        }
        if store.canLabel {
            items.append(PaletteCommand(CommandTitle.label, icon: "tag", key: "L") { perform(.label) })
        }
        items.append(PaletteCommand(CommandTitle.goToLabel, icon: "tag", key: "⇧L") { perform(.goToLabel) })
        if store.canUndo {
            items.append(PaletteCommand(CommandTitle.undo, icon: "arrow.uturn.backward", key: "Z") { perform(.undo) })
        }
        if reading {
            items.append(
                PaletteCommand(CommandTitle.reply, icon: "arrowshape.turn.up.left", key: "R") { perform(.reply) })
            items.append(
                PaletteCommand(CommandTitle.replyAll, icon: "arrowshape.turn.up.left.2", key: "A") {
                    perform(.replyAll)
                })
            // Back, Next and Previous stay off the palette; Esc, N, P and the Go menu cover them.
        }
        let drafts = draftTargets.count
        if drafts > 0 {
            items.append(
                PaletteCommand(
                    drafts == 1 ? CommandTitle.discardDraft : CommandTitle.discardDrafts, icon: "trash", key: "D"
                ) {
                    perform(.discardDrafts)
                })
        }
        if store.credentials != nil {
            items.append(PaletteCommand("Refresh Gmail", icon: "arrow.clockwise", key: "⇧⌘N") { perform(.refresh) })
            if canPerform(.signOut) {
                items.append(
                    PaletteCommand("Sign Out…", icon: "person.crop.circle.badge.minus") {
                        perform(.signOut)
                    })
            }
        } else if canPerform(.exitSample) {
            items.append(PaletteCommand("Exit Sample Inbox", icon: "door.left.hand.open") { perform(.exitSample) })
        }
        return items
    }

    var commandHandler: MailCommandHandler {
        MailCommandHandler(
            enabled: Set(MailCommand.allCases.filter(canPerform)), draftCount: draftTargets.count,
            currentSplit: currentSplit
        ) { perform($0) }
    }

    /// The split inbox on screen, if the inbox list is showing.
    private var currentSplit: InboxSplit? {
        guard case .inbox(let split) = store.navigation.view else { return nil }
        return split
    }

    /// The message a reply answers: the active message in the open conversation, or its latest one.
    var replyMessage: MailMessage? {
        guard let thread = store.currentThread else { return nil }
        return thread.conversation.first { $0.id == activeMessage } ?? thread.latest
    }

    private func canPerform(_ command: MailCommand) -> Bool {
        guard !showSettings else { return false }
        if command == .settings {
            return palette == nil && snoozingThread == nil && !confirmSignOut && discardRequest == nil
        }
        guard store.isMailboxOpen else { return false }
        if command == .palette { return snoozingThread == nil && !confirmSignOut }
        guard palette == nil, snoozingThread == nil, !confirmSignOut, discardRequest == nil else { return false }
        // While typing a draft, only commands about drafts run. The rest would act on mail behind it.
        let draftCommands: Set<MailCommand> = [.newMessage, .reply, .replyAll, .send, .refresh]
        if isEditingDraft, !draftCommands.contains(command) { return false }
        switch command {
        case .search, .goTo, .palette, .settings, .newMessage, .next, .previous, .inbox: return true
        case .done: return store.canPerform(.done)
        case .notDone: return store.canPerform(.notDone)
        case .toggleRead: return store.canPerform(.toggleUnread)
        case .star: return store.canPerform(.toggleStar)
        case .label: return store.canLabel
        case .goToLabel: return true
        case .markUnreadAndReturn: return store.canMarkUnreadAndReturn
        case .snooze: return store.snoozableThread != nil
        case .undo: return store.canUndo
        case .back: return store.navigation.threadID != nil || store.navigation.view == .search
        case .expandAll, .collapseAll: return store.currentThread != nil
        case .reply, .replyAll: return replyMessage != nil
        case .send: return sendTarget.map { !compose.isSending($0) } ?? false
        case .discardDrafts: return !draftTargets.isEmpty
        case .refresh: return store.credentials != nil && !store.isSyncing
        case .signOut: return store.canSignOut
        case .exitSample: return store.canExitSample
        }
    }

    /// Shows the split badges once ⌘ has stayed down for a moment; a quick ⌘ shortcut cancels this first.
    func revealSplitShortcutsAfterDelay() async {
        guard commandKeyDown else { return }
        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        commandKeyHeld = commandKeyDown
    }

    /// True while ⌘ is held over the inbox list, so the split tabs show the ⌘-number that jumps to them.
    var showsSplitShortcuts: Bool {
        guard commandKeyHeld, appearsActive, store.currentThread == nil, case .inbox(let split) = store.navigation.view
        else { return false }
        let composing = compose.message.map { $0.mode != .minimized } ?? false
        return !composing && canPerform(.inbox(split))
    }

    private func perform(_ command: MailCommand) {
        switch command {
        case .search: go(to: .search)
        case .goTo: openPalette(.destinations)
        case .palette: togglePalette()
        case .settings:
            focusBeforeSettings = focus
            showSettings = true
        case .newMessage: newMessage()
        case .done: store.triage(.done)
        case .notDone: store.triage(.notDone)
        case .toggleRead: store.triage(.toggleUnread)
        case .markUnreadAndReturn: store.markUnreadAndReturn()
        case .star: store.triage(.toggleStar)
        case .label: openPalette(.applyLabel)
        case .goToLabel: openPalette(.labels)
        case .snooze: snoozingThread = store.snoozableThread
        case .undo: store.undo()
        case .back: back()
        case .next: store.advance(1)
        case .previous: store.advance(-1)
        case .expandAll: expandedMessages = Set(store.currentThread?.conversation.map(\.id) ?? [])
        case .collapseAll: expandedMessages.removeAll()
        case .reply, .replyAll: reply(all: command == .replyAll)
        case .send: if let target = sendTarget { send(target) }
        case .discardDrafts: discardTargetDrafts()
        case .refresh: Task { await store.refresh() }
        case .signOut: confirmSignOut = true
        case .exitSample: store.closeDemo()
        case .inbox(let split): go(to: .inbox(split))
        }
    }

    func go(to view: MailboxView) {
        if view == .search, store.navigation.view != .search {
            searchOrigin = (store.navigation.view, store.navigation.threadID)
        }
        store.show(view)
        focus = view == .search ? .search : .content
    }

    func back() {
        if store.navigation.threadID != nil {
            store.back()
            focus = .content
        } else if store.navigation.view == .search {
            go(to: searchOrigin.view)
            if let threadID = searchOrigin.threadID { store.open(threadID) }
        }
    }

    /// The command palette and Settings: one shared backdrop, and panels that grow in like a sheet.
    var modalLayer: some View {
        ZStack(alignment: .top) {
            if showSettings || (palette != nil && store.isMailboxOpen) {
                MailModalBackdrop(dismiss: showSettings ? closeSettings : closePalette)
                    .transition(.opacity)
            }
            if let palette, store.isMailboxOpen {
                // The stable container animates in and out; switching palettes swaps only its content.
                ZStack {
                    CommandPalette(
                        commands: paletteRows(palette),
                        kind: palette, availableHeight: windowSize.height - Self.paletteTop - 24,
                        extraRows: palette == .applyLabel ? createLabelChoice : { _ in [] },
                        dismiss: closePalette, focus: $focus
                    )
                    .id(palette)
                }
                .frame(width: 490)
                .padding(.top, Self.paletteTop)
                .transition(.mailModalPanel)
            }
            if showSettings {
                HypermailSettings(
                    store: store, isConfirmingSignOut: confirmSignOut, close: closeSettings,
                    signOut: { confirmSignOut = true },
                    exitSample: {
                        closeSettings()
                        perform(.exitSample)
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.mailModalPanel)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.mailModal, value: palette)
        .animation(.mailModal, value: showSettings)
    }

    /// Distance from the window's top edge to the command palette.
    private static let paletteTop: CGFloat = 106

    func closeSettings() {
        showSettings = false
        focus = focusBeforeSettings ?? .content
    }

    func togglePalette() {
        if palette == .commands { closePalette() } else { openPalette(.commands) }
    }

    private func openPalette(_ kind: Palette) {
        if palette == nil { focusBeforePalette = focus }
        palette = kind
        focus = .palette
    }

    func closePalette() {
        palette = nil
        focus = focusBeforePalette ?? .content
    }

    func handle(_ press: KeyPress) -> KeyPress.Result {
        if showSettings, press.key == .escape, press.phase == .down {
            closeSettings()
            return .handled
        }
        guard palette == nil, snoozingThread == nil, discardRequest == nil, !showSettings else { return .ignored }
        let typingModifier: EventModifiers = [.command, .option, .control]
        guard focus == .content, press.modifiers.isDisjoint(with: typingModifier) else { return .ignored }
        if press.key == .escape {
            // A held Esc that just closed a draft or a conversation shouldn't keep going back.
            guard press.phase == .down else { return .handled }
            if store.navigation.threadID != nil || store.navigation.view == .search {
                back()
                return .handled
            }
            if !store.selectedIDs.isEmpty {
                store.clearSelection()
                return .handled
            }
        }
        if press.key == .return, store.navigation.threadID == nil, let id = store.navigation.selection {
            openThread(id)
            return .handled
        }
        if press.key == .downArrow || press.key == .upArrow {
            let direction = press.key == .downArrow ? 1 : -1
            if store.navigation.threadID != nil {
                moveReply(direction)
            } else if press.modifiers.contains(.shift) {
                store.extendSelection(direction)
            } else {
                store.advance(direction)
            }
            return .handled
        }
        let key = press.characters.lowercased()
        let shift = press.modifiers.contains(.shift)
        if press.phase == .repeat, !["n", "p"].contains(key) { return .ignored }
        if press.key == .space, !shift {
            if let thread = store.currentThread {
                let id = thread.conversation.first { $0.id == activeMessage }?.id ?? thread.initialMessageID
                guard let id else { return .ignored }
                toggleMessage(id)
            } else {
                store.toggleSelection()
            }
            return .handled
        }
        let reading = store.currentThread != nil
        switch key {
        case "/": perform(.search)
        case "g": perform(.goTo)
        case "t": perform(.settings)
        case "n" where reading: perform(.next)
        case "p" where reading: perform(.previous)
        case "c" where !shift: perform(.newMessage)
        case "d": perform(.discardDrafts)
        case "e": perform(shift ? .notDone : .done)
        case "u": perform(reading ? .markUnreadAndReturn : .toggleRead)
        case "h": perform(.snooze)
        case "s": perform(.star)
        case "l": perform(shift ? .goToLabel : .label)
        case "z": perform(.undo)
        case "r" where reading: perform(.reply)
        case "a" where reading: perform(.replyAll)
        case "x" where reading: perform(allMessagesExpanded ? .collapseAll : .expandAll)
        default: return .ignored
        }
        return .handled
    }

    private func moveReply(_ direction: Int) {
        guard let id = store.moveMessage(direction, from: activeMessage) else { return }
        expandedMessages.insert(id)
        if activeMessage != id { replyScrollRequest += 1 }
        activeMessage = id
    }

    /// Whether every message in the open conversation is expanded, so X collapses them instead.
    private var allMessagesExpanded: Bool {
        guard let thread = store.currentThread else { return false }
        return thread.conversation.allSatisfy { expandedMessages.contains($0.id) }
    }

    func toggleMessage(_ id: String) {
        activeMessage = id
        if !expandedMessages.insert(id).inserted { expandedMessages.remove(id) }
    }
}
