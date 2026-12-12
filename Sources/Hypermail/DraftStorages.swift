import Foundation
import os

#if SWIFT_PACKAGE
import HypermailCore
#endif

/// The draft storage for the open mailbox. `DraftSaver` makes one per mailbox session.
///
/// - A signed-in account stores real Gmail drafts (`GmailDraftStorage`), so drafts saved here show in Gmail on the
///   web and the phone, and theirs show here. `MailboxStore` owns that storage, because its syncs also rebuild the
///   storage's map from draft messages to draft IDs (on a full sync and when the Drafts view loads) and cache it.
///   How syncs and local saves stay consistent is described in `MailboxStore+Drafts` and `DraftSyncGuard`.
/// - The sample mailbox keeps drafts in memory (`LocalDraftStorage`), and sending only pretends.
enum DraftStorages {
    @MainActor
    static func make(for mailbox: MailboxStore) -> any DraftStorage {
        mailbox.isDemo ? sample() : mailbox.gmailDraftStorage()
    }

    /// The sample mailbox's drafts: kept in memory, starting with `SampleMailbox.drafts`. Sending only pretends;
    /// `ComposeStore` then shows the sent message in the sample threads.
    private static func sample() -> any DraftStorage {
        LocalDraftStorage(drafts: SampleMailbox.drafts, prefix: "sample") { _, threadID in
            let kind = threadID == nil ? "message" : "reply"
            Logger.compose.info("Simulating a \(kind, privacy: .public) send in the sample mailbox")
            try await Task.sleep(for: .milliseconds(450))
            return nil
        }
    }
}
