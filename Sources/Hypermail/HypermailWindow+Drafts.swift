import SwiftUI

#if SWIFT_PACKAGE
import HypermailCore
#endif

/// Opening drafts from the list, and the Discard Drafts command.
extension HypermailWindow {
    /// The conversations Discard Drafts acts on: the open conversation, else the selected rows, else the focused
    /// row. The same targets as the other mailbox commands, narrowed to those with a draft.
    var draftTargets: [String] {
        let candidates: [String]
        if let threadID = store.navigation.threadID {
            candidates = [threadID]
        } else if !store.selectedIDs.isEmpty {
            candidates = store.visibleThreads.map(\.id).filter(store.selectedIDs.contains)
        } else {
            candidates = store.navigation.selection.map { [$0] } ?? []
        }
        return compose.threadsWithDrafts(candidates)
    }

    /// Discard Drafts (D): deletes the drafts in `draftTargets` straight away, without asking.
    func discardTargetDrafts() {
        let targets = draftTargets
        guard !targets.isEmpty else { return }
        // Run from the palette while typing, the discarded editor may be the one focus returned to.
        if isEditingDraft { focusMailbox() }
        Task { await compose.discardDrafts(in: targets) }
    }

    /// Opens a row: a conversation in the reader, or a new message's draft in the pane.
    func openThread(_ id: String) {
        if let thread = store.thread(id), thread.isDraftOnly {
            store.select(id)
            openDraft(thread)
        } else {
            store.open(id)
            focus = .content
        }
    }

    /// Opens a draft-only thread in the New Message pane, filled in, with the cursor in it.
    func openDraft(_ thread: MailThread) {
        Task {
            guard let field = await compose.openDraft(thread) else { return }
            pendingFocus = .compose(field)
        }
    }

    /// Keeps the reader off draft-only threads, which next and previous can still reach: they open in the pane.
    /// - Returns: True when the thread was a draft and the list is back in place.
    func redirectDraftThread() -> Bool {
        guard let thread = store.currentThread, thread.isDraftOnly else { return false }
        store.back()
        openDraft(thread)
        return true
    }
}
