import SwiftUI

#if SWIFT_PACKAGE
import HypermailCore
#endif

/// The New Message pane, inline replies, sending, and confirming before a draft is thrown away.
extension HypermailWindow {
    enum DiscardRequest: Hashable {
        case message
        case reply
        /// Starting a reply here would replace an unsent reply in another conversation.
        case replaceReply(all: Bool)

        var title: String {
            switch self {
            case .message: "Discard this message?"
            case .reply: "Discard this reply?"
            case .replaceReply: "Discard your unsent reply?"
            }
        }

        var detail: String {
            switch self {
            case .message, .reply: "Your draft will be lost."
            case .replaceReply: "You have an unsent reply in another conversation. Starting this reply discards it."
            }
        }

        var confirmTitle: String {
            switch self {
            case .message, .reply: "Discard"
            case .replaceReply: "Discard and Reply"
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
        if let reply = compose.reply, reply.threadID == store.navigation.threadID { return .reply }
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

    @ViewBuilder
    var composeOverlay: some View {
        // Not `Binding($compose.message)`: that binding force-unwraps on every read and traps when the pane closes.
        if let draft = compose.message {
            // The pane sits between the toolbar (82 points with its top inset) and the status bar (37 points).
            let available = CGSize(width: windowSize.width, height: max(0, windowSize.height - 82 - 37))
            ComposePane(
                message: compose.binding(for: draft), available: available, focus: $focus,
                requestFocus: { pendingFocus = $0 },
                minimize: minimizeMessage, restore: restoreMessage, toggleExpanded: compose.toggleExpanded,
                close: closeMessage, send: { send(.message) }
            )
            .padding(.leading, ComposePane.margin)
            .padding(.bottom, 37 + ComposePane.margin - 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .accessibilityHidden(palette != nil || showSettings)
        }
    }

    func newMessage() {
        let field = compose.openMessage()
        pendingFocus = .compose(field)
    }

    func reply(all: Bool) {
        guard let thread = store.currentThread, let message = replyMessage else { return }
        if compose.startReply(to: message, in: thread, all: all) {
            pendingFocus = .reply(.body)
        } else {
            discardRequest = .replaceReply(all: all)
        }
    }

    func send(_ target: ComposeStore.Target) {
        Task {
            switch target {
            case .message:
                await compose.sendMessage()
                if compose.message == nil, case .compose = focus { focusMailbox() }
            case .reply:
                let sentID = await compose.sendReply()
                if let sentID {
                    expandedMessages.insert(sentID)
                    activeMessage = sentID
                }
                if compose.reply == nil, case .reply = focus { focusMailbox() }
            }
        }
    }

    func minimizeMessage() {
        compose.minimize()
        if case .compose = focus { focusMailbox() }
    }

    func restoreMessage() {
        compose.restore()
        pendingFocus = .compose(compose.message?.to.isEmpty == false ? .body : .to)
    }

    func closeMessage() {
        guard discardRequest == nil, let message = compose.message, !message.isSending else { return }
        if message.isEmpty {
            discard(.message)
        } else {
            discardRequest = .message
        }
    }

    func cancelReply() {
        guard discardRequest == nil, let reply = compose.reply, !reply.isSending else { return }
        if reply.isEmpty {
            discard(.reply)
        } else {
            discardRequest = .reply
        }
    }

    func discard(_ request: DiscardRequest) {
        discardRequest = nil
        switch request {
        case .message:
            compose.discardMessage()
            if case .compose = focus { focusMailbox() }
        case .reply:
            compose.discardReply()
            focusMailbox()
        case .replaceReply(let all):
            compose.discardReply()
            reply(all: all)
        }
    }

    func keepEditing(_ request: DiscardRequest) {
        discardRequest = nil
        switch request {
        case .message: pendingFocus = .compose(.body)
        case .reply: pendingFocus = .reply(.body)
        case .replaceReply: focusMailbox()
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
