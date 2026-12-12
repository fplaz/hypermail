import Foundation
import Observation

#if SWIFT_PACKAGE
import HypermailCore
#endif

/// A text field in the compose pane or the inline reply.
enum EditorField: Hashable {
    case to, cc, bcc, subject, body
}

/// The New Message pane and the inline replies: what they hold, and when their drafts are kept or thrown away.
/// `DraftSaver` saves the drafts; `ComposeStore+Sending` sends them.
@MainActor
@Observable
final class ComposeStore {
    enum PaneMode: Hashable {
        case minimized, normal, expanded
    }

    enum Target: Hashable {
        case message, reply
    }

    struct Message: Equatable {
        var id = UUID()
        var to = ""
        var cc = ""
        var bcc = ""
        var subject = ""
        var body = ""
        var showsCopies = false
        var mode = PaneMode.normal
        var isSending = false
        var error: String?

        var content: DraftContent { DraftContent(to: to, cc: cc, bcc: bcc, subject: subject, body: body) }
        var isEmpty: Bool { content.isBlank }
        var key: DraftKey { .message(id) }
        /// The field to focus when the pane opens.
        var startField: EditorField { to.isBlank ? .to : .body }
    }

    struct Reply: Equatable {
        let id = UUID()
        let threadID: String
        /// The message this reply answers, which it's shown under and quotes.
        var messageID: String
        var all: Bool
        var to: String
        var cc: String
        /// Kept from a stored draft. The inline reply has no Bcc field.
        var bcc = ""
        var subject: String
        var inReplyTo: String?
        var references: [String]
        var body = ""
        var isSending = false
        var error: String?

        var content: DraftContent {
            DraftContent(
                to: to, cc: cc, bcc: bcc, subject: subject, body: body, threadID: threadID, inReplyTo: inReplyTo,
                references: references)
        }
        var isEmpty: Bool { content.isBlank }
        var key: DraftKey { .reply(threadID: threadID) }
    }

    var message: Message?
    /// The inline replies, by conversation. Each conversation has at most one, and many can wait at once.
    var replies: [String: Reply] = [:]
    /// Bumped when a reply opens or changes, so the reader scrolls it into view.
    private(set) var replyScrollRequest = 0
    let drafts: DraftSaver

    @ObservationIgnored let mailbox: MailboxStore
    @ObservationIgnored private var restoring: [String: Task<Void, Never>] = [:]

    init(mailbox: MailboxStore) {
        self.mailbox = mailbox
        drafts = DraftSaver(mailbox: mailbox)
        drafts.isShown = { [weak self] key in self?.isShown(key) ?? false }
    }

    /// The reply in a conversation, if it has one.
    func reply(in threadID: String?) -> Reply? { threadID.flatMap { replies[$0] } }

    /// Conversations with a reply that has text, which may not be saved yet. The list marks them as drafts.
    var replyThreadIDs: Set<String> { Set(replies.values.filter { !$0.isEmpty }.map(\.threadID)) }

    private func isShown(_ key: DraftKey) -> Bool {
        switch key {
        case .message: message?.key == key && message?.mode != .minimized
        case .reply(let threadID): mailbox.navigation.threadID == threadID && replies[threadID] != nil
        }
    }

    // MARK: New message

    /// Opens the pane, or restores the one already open. Returns the field that should take focus.
    func openMessage() -> EditorField {
        if message == nil { message = Message() }
        if message?.mode == .minimized { message?.mode = .normal }
        return message?.startField ?? .to
    }

    func minimize() { message?.mode = .minimized }
    func restore() { if message?.mode == .minimized { message?.mode = .normal } }
    func toggleExpanded() {
        // Read the mode before writing: `message?.mode = message?.mode …` reads `message` while it's being
        // modified, which Swift's exclusivity check traps on.
        guard let mode = message?.mode else { return }
        message?.mode = mode == .expanded ? .normal : .expanded
    }

    /// Edits the pane's draft, but only while it's still draft `id`. A view that outlives its draft changes nothing.
    func updateMessage(_ id: UUID, _ change: (inout Message) -> Void) {
        guard var draft = message, draft.id == id else { return }
        let before = draft.content
        change(&draft)
        guard draft != message else { return }
        message = draft
        if draft.content != before { drafts.edited(draft.key, draft.content) }
    }

    /// Saves the pane's draft and closes the pane.
    func saveAndCloseMessage() {
        guard let message, !message.isSending else { return }
        self.message = nil
        drafts.flush(message.key, message.content)
    }

    /// Closes the pane and deletes its draft, including any copy already saved.
    func discardMessage() {
        guard let message else { return }
        self.message = nil
        Task { await drafts.discard(message.key) }
    }

    /// Closes an empty pane. A saved draft the user emptied is deleted; one that was empty when it opened stays.
    func closeEmptyMessage() {
        guard let message, message.isEmpty else { return }
        if drafts.isUnchanged(message.key, message.content) {
            self.message = nil
        } else {
            discardMessage()
        }
    }

    /// Opens a draft-only thread's draft in the pane. A different draft in the pane is saved first, or closed if
    /// it's empty. Returns the field that should take focus.
    func openDraft(_ thread: MailThread) async -> EditorField? {
        guard let draftMessage = thread.draftMessages.last else { return nil }
        let key = drafts.messageKey(inThread: thread.id, showing: draftMessage.id) ?? .message(UUID())
        guard !drafts.isDiscarding(key) else { return nil }
        if let message, message.key == key {
            restore()
            return message.startField
        }
        let draft: LoadedDraft
        if let latest = drafts.latestContent(key) {
            draft = LoadedDraft(identity: nil, content: latest)
        } else {
            draft = await drafts.load(draftMessage, in: thread)
        }
        guard mailbox.isMailboxOpen, case .message(let id) = key else { return nil }
        if let current = message, current.key != key {
            if current.isEmpty { closeEmptyMessage() } else { drafts.flush(current.key, current.content) }
        }
        let content = draft.content
        let opened = Message(
            id: id, to: content.to, cc: content.cc, bcc: content.bcc, subject: content.subject, body: content.body,
            showsCopies: !content.cc.isBlank || !content.bcc.isBlank)
        message = opened
        drafts.adopt(key, draft, threadID: thread.id, shownMessageID: draftMessage.id)
        return opened.startField
    }

    // MARK: Replies

    /// Opens an inline reply to `original`, or focuses the conversation's reply. On a reply with text, Reply All
    /// switches it to Reply All recipients and Reply leaves it as it is. An empty reply moves to `original`.
    func startReply(to original: MailMessage, in thread: MailThread, all: Bool) async {
        await restoreReply(in: thread)
        let thread = mailbox.thread(thread.id) ?? thread
        var next: Reply
        if let current = replies[thread.id], !current.isEmpty {
            guard all, !current.all else {
                replyScrollRequest += 1
                return
            }
            next = current
            next.all = true
        } else if var current = replies[thread.id] {
            current.messageID = original.id
            current.all = all
            next = current
        } else {
            next = Reply(
                threadID: thread.id, messageID: original.id, all: all, to: "", cc: "", subject: "", inReplyTo: nil,
                references: [])
        }
        let target = thread.conversation.first { $0.id == next.messageID } ?? original
        let addressing = ReplyDraft(replyingTo: target, in: thread, all: next.all, ownAddress: mailbox.ownAddress)
        next.to = addressing.to.joined(separator: ", ")
        next.cc = addressing.cc.joined(separator: ", ")
        next.subject = addressing.subject
        next.inReplyTo = addressing.inReplyTo
        next.references = addressing.references
        next.error = nil
        let before = replies[thread.id]?.content
        replies[thread.id] = next
        if next.content != before { drafts.edited(next.key, next.content) }
        replyScrollRequest += 1
    }

    /// Edits a reply, but only while it's still draft `draft.id`. A view that outlives its draft changes nothing.
    func updateReply(_ draft: Reply, _ change: (inout Reply) -> Void) {
        guard var current = replies[draft.threadID], current.id == draft.id else { return }
        let before = current.content
        change(&current)
        guard current != replies[draft.threadID] else { return }
        replies[draft.threadID] = current
        if current.content != before { drafts.edited(current.key, current.content) }
    }

    /// Removes a conversation's reply and deletes its draft, including any copy already saved.
    func discardReply(in threadID: String) {
        guard let reply = replies.removeValue(forKey: threadID) else { return }
        Task { await drafts.discard(reply.key) }
    }

    /// Shows a conversation's saved reply in its editor, unless it has one already. It doesn't take focus.
    func restoreReply(in thread: MailThread) async {
        if let task = restoring[thread.id] {
            await task.value
            return
        }
        guard replies[thread.id] == nil, let draftMessage = thread.replyDraft else { return }
        let task = Task { [weak self] in
            guard let self else { return }
            await restore(draftMessage, in: thread)
        }
        restoring[thread.id] = task
        await task.value
        restoring[thread.id] = nil
    }

    private func restore(_ draftMessage: MailMessage, in thread: MailThread) async {
        let key = DraftKey.reply(threadID: thread.id)
        let draft: LoadedDraft
        if let latest = drafts.latestContent(key) {
            draft = LoadedDraft(identity: nil, content: latest)
        } else {
            draft = await drafts.load(draftMessage, in: thread)
        }
        let current = mailbox.thread(thread.id) ?? thread
        guard replies[thread.id] == nil, mailbox.isMailboxOpen, !drafts.isDiscarding(key),
            let target = current.message(answeredBy: draft.content) ?? current.latest
        else { return }
        let content = draft.content
        replies[thread.id] = Reply(
            threadID: thread.id, messageID: target.id, all: content.isReplyAll, to: content.to, cc: content.cc,
            bcc: content.bcc, subject: content.subject, inReplyTo: content.inReplyTo, references: content.references,
            body: content.body)
        drafts.adopt(key, draft, threadID: thread.id, shownMessageID: draftMessage.id)
    }

    /// Called when the open conversation changes. The reply left behind is saved if it has text, or dropped if
    /// it's empty (deleting a saved copy the user emptied). The new conversation's saved reply comes back.
    func threadChanged(from old: String?, to new: String?) {
        if let old, old != new, let reply = replies[old], !reply.isSending {
            if !reply.isEmpty {
                drafts.flush(reply.key, reply.content)
            } else {
                replies[old] = nil
                if !drafts.isUnchanged(reply.key, reply.content) { Task { await drafts.discard(reply.key) } }
            }
        }
        if let new, let thread = mailbox.thread(new), !thread.isDraftOnly {
            Task { await restoreReply(in: thread) }
        }
    }

    // MARK: Drafts

    /// The conversations among `threadIDs` with a draft: a saved one, a reply with text, or the pane's draft.
    func threadsWithDrafts(_ threadIDs: [String]) -> [String] {
        let paneThread = message.flatMap { drafts.threadID(of: $0.key) }
        return threadIDs.filter { id in
            mailbox.thread(id)?.hasDraft == true || replies[id]?.isEmpty == false || paneThread == id
        }
    }

    /// Deletes every draft in these conversations, closing their editors.
    func discardDrafts(in threadIDs: [String]) async {
        for id in threadIDs {
            if let reply = replies.removeValue(forKey: id) { await drafts.discard(reply.key) }
            if let message, drafts.threadID(of: message.key) == id {
                self.message = nil
                await drafts.discard(message.key)
            }
            for draft in mailbox.thread(id)?.draftMessages ?? [] {
                await drafts.discardStored(messageID: draft.id)
            }
        }
        mailbox.post(threadIDs.count == 1 ? "Draft discarded." : "\(threadIDs.count) drafts discarded.")
    }

    /// Saves every draft with content now, as the window closes or the app quits, and retries failed saves.
    func saveOpenDrafts() {
        drafts.retryUnsaved()
        if let message, !message.isEmpty, !message.isSending { drafts.flush(message.key, message.content) }
        for reply in replies.values where !reply.isEmpty && !reply.isSending {
            drafts.flush(reply.key, reply.content)
        }
    }

    func reset() {
        message = nil
        replies.removeAll()
        for task in restoring.values { task.cancel() }
        restoring.removeAll()
        drafts.reset()
    }

    func isSending(_ target: Target) -> Bool {
        switch target {
        case .message: message?.isSending == true
        case .reply: reply(in: mailbox.navigation.threadID)?.isSending == true
        }
    }
}

extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
