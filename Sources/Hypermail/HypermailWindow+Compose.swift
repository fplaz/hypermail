import SwiftUI

#if SWIFT_PACKAGE
import HypermailCore
#endif

/// The New Message pane, inline replies, sending, and confirming before a draft is closed or thrown away.
extension HypermailWindow {
    enum DiscardRequest: Hashable {
        /// Esc on a pane with content: save it as a draft, discard it, or keep editing.
        case closeMessage
        /// The pane's trash button.
        case message
        /// A reply's trash button.
        case reply(threadID: String)
        /// Discard Drafts, for these conversations.
        case drafts([String])

        var title: String {
            switch self {
            case .closeMessage: "Save this message as a draft?"
            case .message, .reply: "Discard this draft?"
            case .drafts(let ids): ids.count == 1 ? "Discard this draft?" : "Discard \(ids.count) drafts?"
            }
        }

        var detail: String {
            switch self {
            case .closeMessage: "You can finish it later from Drafts."
            case .message, .reply: "Your draft will be deleted."
            case .drafts(let ids): ids.count == 1 ? "The draft will be deleted." : "The drafts will be deleted."
            }
        }
    }

    /// The draft ⌘↩ sends: the one being edited, else the open pane, else this conversation's reply.
    var sendTarget: ComposeStore.Target? {
        switch focus == .palette ? focusBeforePalette : focus {
        case .compose?: return .message
        case .reply?: return .reply
        default: break
        }
        if let message = compose.message, message.mode != .minimized { return .message }
        if compose.reply(in: store.navigation.threadID) != nil { return .reply }
        return compose.message == nil ? nil : .message
    }

    /// True while a compose or reply field has focus, so mailbox commands don't act behind the draft.
    var isEditingDraft: Bool {
        switch focus {
        case .compose?, .reply?: true
        default: false
        }
    }

    var isConfirmingDiscard: Binding<Bool> {
        Binding(get: { discardRequest != nil }, set: { if !$0 { discardRequest = nil } })
    }

    /// The buttons of the dialog `discardRequest` shows.
    @ViewBuilder
    func discardButtons(_ request: DiscardRequest) -> some View {
        switch request {
        case .closeMessage:
            Button("Save Draft") { saveMessageDraft() }
            Button("Discard", role: .destructive) { discard(.message) }
            Button("Keep Editing", role: .cancel) { keepEditing(request) }
        case .message, .reply:
            Button("Discard", role: .destructive) { discard(request) }
            Button("Keep Editing", role: .cancel) { keepEditing(request) }
        case .drafts:
            Button("Discard", role: .destructive) { discard(request) }
            Button("Cancel", role: .cancel) { keepEditing(request) }
        }
    }

    @ViewBuilder
    var composeOverlay: some View {
        // Not `Binding($compose.message)`: that binding force-unwraps on every read and traps when the pane closes.
        if let draft = compose.message {
            // The pane sits between the toolbar (82 points with its top inset) and the status bar (37 points).
            let available = CGSize(width: windowSize.width, height: max(0, windowSize.height - 82 - 37))
            ComposePane(
                message: compose.binding(for: draft), saveStatus: compose.drafts.statuses[draft.key],
                available: available, focus: $focus, requestFocus: { pendingFocus = $0 },
                minimize: minimizeMessage, restore: restoreMessage, toggleExpanded: compose.toggleExpanded,
                close: closeMessageKeepingDraft, escape: closeMessage, discard: discardMessageRequest,
                send: { send(.message) }
            )
            .padding(.trailing, ComposePane.margin)
            .padding(.bottom, 37 + ComposePane.margin - 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .accessibilityHidden(palette != nil || showSettings)
        }
    }

    func newMessage() {
        let field = compose.openMessage()
        pendingFocus = .compose(field)
    }

    func reply(all: Bool) {
        guard let thread = store.currentThread, let message = replyMessage else { return }
        Task {
            await compose.startReply(to: message, in: thread, all: all)
            guard store.navigation.threadID == thread.id else { return }
            pendingFocus = .reply(.body)
        }
    }

    func send(_ target: ComposeStore.Target) {
        Task {
            switch target {
            case .message:
                await compose.sendMessage()
                if compose.message == nil, case .compose = focus { focusMailbox() }
            case .reply:
                guard let threadID = store.navigation.threadID else { return }
                let sentID = await compose.sendReply(in: threadID)
                if let sentID, store.navigation.threadID == threadID {
                    expandedMessages.insert(sentID)
                    activeMessage = sentID
                }
                if compose.reply(in: threadID) == nil, case .reply = focus { focusMailbox() }
            }
        }
    }

    func minimizeMessage() {
        compose.minimize()
        if case .compose = focus { focusMailbox() }
    }

    func restoreMessage() {
        compose.restore()
        pendingFocus = .compose(compose.message?.startField ?? .to)
    }

    /// The pane's X: closes the pane and keeps the draft, saving it now, with no question. An empty message closes
    /// without one (deleting a saved copy the user emptied).
    func closeMessageKeepingDraft() {
        guard discardRequest == nil, let message = compose.message, !message.isSending else { return }
        if message.isEmpty {
            compose.closeEmptyMessage()
        } else {
            compose.saveAndCloseMessage()
        }
        // A click on X can leave focus on nothing rather than on a compose field; either way the keyboard goes back
        // to the mailbox, or it stays dead until the window is clicked.
        switch focus {
        case .compose?, nil: focusMailbox()
        default: break
        }
    }

    /// Esc in the pane: an empty draft just closes, and one with content asks whether to save it.
    func closeMessage() {
        guard discardRequest == nil, let message = compose.message, !message.isSending else { return }
        if message.isEmpty {
            compose.closeEmptyMessage()
            if case .compose = focus { focusMailbox() }
        } else {
            discardRequest = .closeMessage
        }
    }

    /// The pane's trash button: an empty draft just closes, and one with content asks first.
    func discardMessageRequest() {
        guard discardRequest == nil, let message = compose.message, !message.isSending else { return }
        if message.isEmpty { discard(.message) } else { discardRequest = .message }
    }

    func saveMessageDraft() {
        discardRequest = nil
        compose.saveAndCloseMessage()
        if case .compose = focus { focusMailbox() }
    }

    /// Esc in the reply editor does what Esc does in a conversation: back to the list. The reply stays as a draft
    /// if it has text, and an empty one is dropped (see `ComposeStore.threadChanged`).
    func closeReply() {
        guard discardRequest == nil else { return }
        back()
        focusMailbox()
    }

    /// The reply's trash button: an empty reply goes at once, and one with text asks first.
    func discardReplyRequest() {
        guard discardRequest == nil, let threadID = store.navigation.threadID,
            let reply = compose.reply(in: threadID), !reply.isSending
        else { return }
        if reply.isEmpty {
            discard(.reply(threadID: threadID))
        } else {
            discardRequest = .reply(threadID: threadID)
        }
    }

    func discard(_ request: DiscardRequest) {
        discardRequest = nil
        switch request {
        case .closeMessage, .message:
            compose.discardMessage()
            if case .compose = focus { focusMailbox() }
        case .reply(let threadID):
            compose.discardReply(in: threadID)
            focusMailbox()
        case .drafts(let threadIDs):
            // Run from the palette while typing, the discarded editor may be the one focus returned to.
            if isEditingDraft { focusMailbox() }
            Task { await compose.discardDrafts(in: threadIDs) }
        }
    }

    func keepEditing(_ request: DiscardRequest) {
        discardRequest = nil
        switch request {
        case .closeMessage, .message: pendingFocus = .compose(.body)
        case .reply: pendingFocus = .reply(.body)
        case .drafts: break
        }
    }

    /// Gives the keyboard back to the mailbox after a draft field goes away.
    ///
    /// Setting `.content` in the same update that removes the focused text field leaves AppKit's first responder
    /// on nothing, so the mailbox stops getting key presses (R, Esc, arrows) until it's clicked. Clear the focus
    /// first, then restore it once the field is gone, so SwiftUI sees a real change and moves the responder.
    func focusMailbox() {
        focus = nil
        pendingFocus = .content
    }

    /// Moves focus once a newly shown field is in the window. Setting it in the same update can miss the field.
    func applyPendingFocus() async {
        guard let target = pendingFocus else { return }
        do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
        focus = target
        pendingFocus = nil
    }
}
