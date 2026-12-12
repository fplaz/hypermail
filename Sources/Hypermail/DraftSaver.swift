import Foundation
import Observation
import os

#if SWIFT_PACKAGE
import HypermailCore
#endif

/// The editor a draft belongs to: a conversation's inline reply, or a New Message pane.
enum DraftKey: Hashable {
    case reply(threadID: String)
    case message(UUID)
}

/// What an editor's footer says about the draft's last save.
enum DraftSaveStatus: Equatable {
    case saving
    case saved
    case failed(String)
}

/// A stored draft read back for an editor.
struct LoadedDraft {
    /// Nil when the storage didn't know the draft and its content was read back from its message.
    let identity: DraftIdentity?
    let content: DraftContent
}

/// Saves drafts to their storage, and shows each save in the mailbox's threads.
///
/// `edited` saves once typing pauses; `flush` saves at once, for when the user leaves the editor. A draft never has
/// two saves running: while one runs, newer content waits, and only the latest is saved after it (`DraftSaveQueue`).
/// The first save creates the draft, and later ones update it through the identity the storage returned. Deleting
/// or sending a draft waits for its save to finish first, so it acts on the draft's final identity.
///
/// A failed save never loses text: the content stays in the queue (`DraftSaveQueue.unsaved`) and the editor. The
/// next edit or the next time the user leaves the editor saves it again. A closed editor has neither, so its save
/// is retried on a timer, backing off to every few minutes, and once more when the app quits.
///
/// A draft changed elsewhere (Gmail on the web, the phone) while its editor is open here isn't reloaded into the
/// editor: what the user typed here is never replaced. The next save from here overwrites the other change (last
/// save wins), and a draft deleted or sent elsewhere is saved again as a new draft.
@MainActor
@Observable
final class DraftSaver {
    private(set) var statuses: [DraftKey: DraftSaveStatus] = [:]

    /// Whether `key`'s editor is on screen. A failed save for a closed editor shows in the status bar instead.
    @ObservationIgnored var isShown: (DraftKey) -> Bool = { _ in false }
    @ObservationIgnored private let mailbox: MailboxStore
    @ObservationIgnored private var slots: [DraftKey: Slot] = [:]
    /// Drafts being deleted, which mustn't reopen from the message that still shows them.
    @ObservationIgnored private var discarding = Set<DraftKey>()
    @ObservationIgnored private var storage: (any DraftStorage)?
    @ObservationIgnored private var session = UUID()

    private static let typingPause = Duration.seconds(2)

    private struct Slot {
        var queue = DraftSaveQueue<DraftContent>()
        var identity: DraftIdentity?
        /// The thread the stored draft is in, known before the first save for a draft that was opened.
        var threadID: String?
        /// The DRAFT message that shows this draft in the mailbox's threads.
        var shownMessageID: String?
        /// The synced DRAFT message an editor opened when its storage couldn't be read (offline, say). The first
        /// save, delete, or send looks the draft up by it, so it acts on that draft instead of making another.
        var unresolvedMessageID: String?
        var failures = 0
        var debounce: Task<Void, Never>?
        var worker: Task<Void, Never>?
        var retry: Task<Void, Never>?
    }

    private struct SaveOutcome {
        let identity: DraftIdentity
        /// The stored draft this save replaced, when there was one.
        let replaced: DraftIdentity?
    }

    init(mailbox: MailboxStore) {
        self.mailbox = mailbox
    }

    /// True while a draft waits for a pause in typing or is being saved.
    var isBusy: Bool { slots.values.contains { $0.debounce != nil || $0.worker != nil } }

    private var currentStorage: any DraftStorage {
        if let storage { return storage }
        let made = DraftStorages.make(for: mailbox)
        storage = made
        return made
    }

    // MARK: Drafts the editors open

    /// The full draft behind a DRAFT message: from its storage, or else read back from the message and its body.
    func load(_ draftMessage: MailMessage, in thread: MailThread) async -> LoadedDraft {
        do {
            if let stored = try await currentStorage.load(messageID: draftMessage.id) {
                // The local thread decides reply or new message, as the editors do: a stored draft only has its
                // headers to go by.
                var content = stored.content
                content.threadID = thread.isDraftOnly ? nil : thread.id
                return LoadedDraft(identity: stored.identity, content: content)
            }
        } catch {
            Logger.compose.error("Loading a draft failed: \(error.logSummary, privacy: .public)")
        }
        await mailbox.loadBodies(for: thread.id)
        let body = mailbox.bodies[draftMessage.id]
        return LoadedDraft(identity: nil, content: DraftContent(draftMessage: draftMessage, body: body, in: thread))
    }

    /// Tracks a stored draft an editor opened, so its saves update that draft rather than create another.
    func adopt(_ key: DraftKey, _ draft: LoadedDraft, threadID: String, shownMessageID: String) {
        var slot = slots[key] ?? Slot()
        if slot.identity == nil { slot.identity = draft.identity }
        if slot.identity == nil { slot.unresolvedMessageID = slot.unresolvedMessageID ?? shownMessageID }
        if slot.queue.latest == nil { slot.queue = DraftSaveQueue(saved: draft.content) }
        slot.threadID = slot.threadID ?? threadID
        slot.shownMessageID = slot.shownMessageID ?? shownMessageID
        slots[key] = slot
    }

    /// The newest content of `key`, which can be newer than what its storage holds yet.
    func latestContent(_ key: DraftKey) -> DraftContent? { slots[key]?.queue.latest }

    /// Whether `content` is what `key` last saved, or opened with: nothing the user changed.
    func isUnchanged(_ key: DraftKey, _ content: DraftContent) -> Bool { slots[key]?.queue.latest == content }

    /// The thread `key`'s stored draft is in, once it's saved or was opened from one.
    func threadID(of key: DraftKey) -> String? { slots[key].flatMap { $0.identity?.threadID ?? $0.threadID } }

    /// The New Message draft stored in `threadID`, or shown by `messageID`, if this session knows it.
    func messageKey(inThread threadID: String, showing messageID: String) -> DraftKey? {
        slots.first { key, slot in
            guard case .message = key else { return false }
            return (slot.identity?.threadID ?? slot.threadID) == threadID || slot.shownMessageID == messageID
        }?.key
    }

    // MARK: Saving

    /// Saves `content` once typing pauses. Blank content isn't saved: leaving the editor decides what happens to it.
    func edited(_ key: DraftKey, _ content: DraftContent) {
        slots[key]?.debounce?.cancel()
        slots[key]?.debounce = nil
        guard !content.isBlank else { return }
        if slots[key] == nil { slots[key] = Slot() }
        slots[key]?.debounce = Task { [weak self] in
            do { try await Task.sleep(for: Self.typingPause) } catch { return }
            self?.flush(key, content)
        }
    }

    /// Saves `content` now, unless it's blank or already saved.
    func flush(_ key: DraftKey, _ content: DraftContent) {
        guard !content.isBlank else {
            slots[key]?.debounce?.cancel()
            slots[key]?.debounce = nil
            return
        }
        var slot = slots[key] ?? Slot()
        slot.debounce?.cancel()
        slot.debounce = nil
        slot.retry?.cancel()
        slot.retry = nil
        let next = slot.queue.request(content)
        slots[key] = slot
        if let next { start(key, next) }
    }

    private func start(_ key: DraftKey, _ content: DraftContent) {
        let storage = currentStorage
        let session = session
        let existing = slots[key]?.identity
        let unresolved = existing == nil ? slots[key]?.unresolvedMessageID : nil
        statuses[key] = .saving
        slots[key]?.worker = Task { [weak self] in
            let result: Result<SaveOutcome, any Error>
            do {
                var target = existing
                if let unresolved { target = try await storage.load(messageID: unresolved)?.identity }
                let identity = try await storage.save(content, replacing: target)
                result = .success(SaveOutcome(identity: identity, replaced: target))
            } catch {
                result = .failure(error)
            }
            self?.finish(key, content, result, session: session)
        }
    }

    private func finish(
        _ key: DraftKey, _ content: DraftContent, _ result: Result<SaveOutcome, any Error>, session: UUID
    ) {
        guard session == self.session, var slot = slots[key] else { return }
        let succeeded: Bool
        switch result {
        case .success(let outcome):
            // Gmail deleted the replaced draft's message; the editor may also have opened an older one.
            let replaced = Set([slot.shownMessageID, outcome.replaced?.messageID].compactMap { $0 })
            mailbox.showDraft(outcome.identity, content: content, replacing: replaced)
            slot.identity = outcome.identity
            slot.shownMessageID = outcome.identity.messageID
            slot.unresolvedMessageID = nil
            slot.failures = 0
            statuses[key] = .saved
            succeeded = true
            Logger.compose.debug("Saved a draft")
        case .failure(let error):
            let detail = Self.describe(error)
            statuses[key] = .failed(detail)
            succeeded = false
            Logger.compose.error("Saving a draft failed: \(error.logSummary, privacy: .public)")
            if !isShown(key), slot.failures == 0 { mailbox.post("Couldn’t save a draft. \(detail)") }
            slot.failures += 1
        }
        slot.worker = nil
        let next = slot.queue.finish(succeeded: succeeded)
        slots[key] = slot
        if let next {
            start(key, next)
        } else if !succeeded, !isShown(key) {
            scheduleRetry(key)
        }
    }

    /// Saves a closed editor's failed draft again later, since no edit or leaving the editor will.
    private func scheduleRetry(_ key: DraftKey) {
        guard let failures = slots[key]?.failures else { return }
        let delay = Duration.seconds(min(300, 15 << min(failures, 5)))
        slots[key]?.retry?.cancel()
        slots[key]?.retry = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            self?.retryUnsaved(key)
        }
    }

    private func retryUnsaved(_ key: DraftKey) {
        slots[key]?.retry = nil
        guard let next = slots[key]?.queue.retry() else { return }
        start(key, next)
    }

    /// Saves every draft whose last save failed again now, as the app quits.
    func retryUnsaved() {
        for key in slots.keys { retryUnsaved(key) }
    }

    /// Waits for `key`'s save in flight, and for any save queued behind it.
    private func settle(_ key: DraftKey) async {
        while let worker = slots[key]?.worker { await worker.value }
    }

    // MARK: Deleting and sending

    /// Deletes the draft from its storage and the mailbox. Edits waiting to be saved are dropped.
    func discard(_ key: DraftKey) async {
        slots[key]?.debounce?.cancel()
        slots[key]?.debounce = nil
        slots[key]?.queue.dropPending()
        let session = session
        discarding.insert(key)
        defer { if session == self.session { discarding.remove(key) } }
        await settle(key)
        guard session == self.session else { return }
        statuses[key] = nil
        guard let slot = slots.removeValue(forKey: key) else { return }
        slot.retry?.cancel()
        if slot.identity == nil, let unresolved = slot.unresolvedMessageID {
            await discardStored(messageID: unresolved)
            return
        }
        await delete(slot.identity, shownMessageID: slot.shownMessageID)
    }

    /// Whether `key` is being deleted.
    func isDiscarding(_ key: DraftKey) -> Bool { discarding.contains(key) }

    /// Deletes a stored draft found by the DRAFT message that shows it, whether or not an editor opened it.
    func discardStored(messageID: String) async {
        if let key = slots.first(where: { $0.value.shownMessageID == messageID })?.key {
            await discard(key)
            return
        }
        let session = session
        let stored: StoredDraft?
        do {
            stored = try await currentStorage.load(messageID: messageID)
        } catch {
            guard session == self.session else { return }
            Logger.compose.error("Finding a draft to discard failed: \(error.logSummary, privacy: .public)")
            mailbox.post("Couldn’t discard a draft. \(Self.describe(error))")
            return
        }
        guard session == self.session else { return }
        await delete(stored?.identity, shownMessageID: messageID)
    }

    private func delete(_ identity: DraftIdentity?, shownMessageID: String?) async {
        let session = session
        if let identity {
            do {
                try await currentStorage.delete(identity)
            } catch {
                guard session == self.session else { return }
                Logger.compose.error("Discarding a draft failed: \(error.logSummary, privacy: .public)")
                mailbox.post("Couldn’t discard a draft. \(Self.describe(error))")
                return
            }
        }
        guard session == self.session else { return }
        for id in Set([shownMessageID, identity?.messageID].compactMap({ $0 })) { mailbox.removeDraftMessage(id) }
    }

    /// Sends `message` in place of the draft's saved content, then takes the draft out of the mailbox.
    /// - Returns: The sent message's ID (nil when simulated), and the thread the draft was saved in.
    func send(
        _ key: DraftKey, _ message: OutgoingMessage, threadID: String?
    ) async throws -> (id: String?, draftThreadID: String?) {
        slots[key]?.debounce?.cancel()
        slots[key]?.debounce = nil
        slots[key]?.retry?.cancel()
        slots[key]?.retry = nil
        slots[key]?.queue.dropPending()
        let session = session
        await settle(key)
        guard session == self.session else { throw CancellationError() }
        let slot = slots[key]
        var draft = slot?.identity
        if draft == nil, let unresolved = slot?.unresolvedMessageID {
            // Without the stored draft the message still goes out, but the draft stays behind in Gmail.
            do {
                draft = try await currentStorage.load(messageID: unresolved)?.identity
            } catch {
                Logger.compose.error("Finding a draft to send failed: \(error.logSummary, privacy: .public)")
            }
        }
        let sentID = try await currentStorage.send(message, threadID: threadID, draft: draft)
        guard session == self.session else { return (sentID, nil) }
        slots[key] = nil
        statuses[key] = nil
        for id in Set([slot?.shownMessageID, draft?.messageID].compactMap({ $0 })) { mailbox.removeDraftMessage(id) }
        return (sentID, slot.flatMap { $0.identity?.threadID ?? $0.threadID })
    }

    /// Forgets every draft, for a mailbox that closed. Saves still running finish without changing anything.
    func reset() {
        for slot in slots.values {
            slot.debounce?.cancel()
            slot.retry?.cancel()
        }
        slots.removeAll()
        discarding.removeAll()
        statuses.removeAll()
        storage = nil
        session = UUID()
    }

    private static func describe(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "Try again in a moment."
    }
}
