import AppKit
import Foundation
import Observation
import os

#if SWIFT_PACKAGE
import HypermailCore
#endif

@MainActor
@Observable
final class MailboxStore {
    let isSamplePreview: Bool
    private(set) var credentials: GoogleCredentials?
    private(set) var isDemo = false
    private(set) var isConnecting = false
    private(set) var isSigningOut = false
    private(set) var isSyncing = false
    private(set) var isLoadingPage = false
    private(set) var isSearching = false
    private(set) var isApplying = false
    private(set) var needsReconnect = false
    private(set) var lastSync: Date?
    private(set) var notice: String?
    private(set) var syncNotice: String?
    private(set) var undoTitle: String?
    private(set) var bodyFailure: String?
    private(set) var labels: [GmailLabel] = []
    private(set) var navigation = MailboxNavigation()
    private(set) var selectedIDs = Set<String>()
    private(set) var keyboardScrollID: String?
    private(set) var scrollRequest = 0
    private(set) var query = ""
    private(set) var bodies: [String: String] = [:]

    @ObservationIgnored private let cache = MailCache()
    @ObservationIgnored private var api: GmailAPI?
    @ObservationIgnored private var session: GmailSession?
    @ObservationIgnored private var authTask: Task<Void, Never>?
    @ObservationIgnored private var cacheTask: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var started = false
    @ObservationIgnored private var undoTimer: Task<Void, Never>?
    @ObservationIgnored private var snoozeTimer: Task<Void, Never>?
    @ObservationIgnored private var undoOperation: Operation?
    @ObservationIgnored private var historyID: String?
    @ObservationIgnored private var deletedIDs = Set<String>()
    /// Keeps syncs that started before a local draft save from undoing it. See `MailboxStore+Drafts`.
    @ObservationIgnored var draftGuard = DraftSyncGuard()
    /// The signed-in account's Gmail drafts, made by `gmailDraftStorage()`.
    @ObservationIgnored var gmailDrafts: GmailDraftStorage?

    private var threads: [String: MailThread] = [:]
    private var snoozedUntil: [String: Date] = [:]
    private var inboxNextPage: String?
    private var remoteIDs: [MailboxView: Set<String>] = [:]
    private var pages: [MailboxView: String] = [:]
    private var loadedViews = Set<MailboxView>()

    init(isSamplePreview: Bool = false) {
        self.isSamplePreview = isSamplePreview
    }

    private struct Operation {
        let title: String
        let changes: [String: [LabelChange]]
    }

    var isMailboxOpen: Bool { credentials != nil || isDemo }
    var currentThread: MailThread? { navigation.threadID.flatMap { threads[$0] } }
    var canLoadMore: Bool {
        guard api != nil else { return false }
        if case .inbox = navigation.view { return inboxNextPage != nil }
        return pages[navigation.view] != nil
    }

    var visibleThreads: [MailThread] { list(navigation.view) }
    func thread(_ id: String) -> MailThread? { threads[id] }
    /// The Gmail client for sending mail, or nil in the sample mailbox and while signed out.
    var gmail: GmailAPI? { needsReconnect ? nil : api }
    var ownAddress: String? { credentials?.email ?? (isDemo ? SampleMailbox.ownAddress : nil) }
    /// The account Settings shows: the signed-in Google account, or the sample account.
    var account: MailAccount? {
        if let credentials { return credentials.account }
        return isDemo ? MailAccount(email: SampleMailbox.ownAddress, name: SampleMailbox.ownName) : nil
    }
    /// Signed in, but without the name and photo, which needs a fresh sign-in for older accounts.
    var isMissingProfile: Bool { credentials != nil && credentials?.profile == nil }
    var canSignOut: Bool { credentials != nil && !isConnecting && !isApplying }
    /// The sample inbox opened from the welcome screen can close; the dev preview always shows sample mail.
    var canExitSample: Bool { credentials == nil && isDemo && !isSamplePreview }
    var canUndo: Bool { undoTitle != nil && !isApplying }

    func count(in split: InboxSplit) -> Int {
        threads.values.filter { $0.split == split && snoozedUntil[$0.id] == nil }.count
    }

    func start() async {
        guard !started else { return }
        started = true
        if isSamplePreview {
            openDemo()
            return
        }
        do {
            if let data = try Keychain.load("google-account") {
                let saved = try JSONDecoder().decode(GoogleCredentials.self, from: data)
                Logger.auth.info("Opening saved account \(saved.email, privacy: .private)")
                try await activate(saved)
            }
        } catch {
            report(error, fallback: "Hypermail couldn’t open your saved account.", log: .auth)
        }
    }

    func poll() async {
        guard !isSamplePreview else { return }
        var delay = 0
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(delay == 0 ? (NSApp.isActive ? 15 : 60) : delay)) } catch { return }
            await refresh()
            delay = syncNotice != nil ? min(max(30, delay * 2), 120) : 0
        }
    }

    func signInWithGoogle() {
        guard !isSamplePreview, !isMailboxOpen, !isConnecting, !isSigningOut else { return }
        do {
            connect(try GoogleClient.configured())
        } catch {
            report(error, fallback: "Hypermail couldn’t load its Google sign-in configuration.", log: .auth)
        }
    }

    func reconnect() {
        guard let credentials else { return }
        connect(credentials.client)
    }

    func cancelSignIn() { authTask?.cancel() }

    private func connect(_ client: GoogleClient) {
        guard !isConnecting, !isSigningOut else { return }
        isConnecting = true
        notice = nil
        let kind = credentials == nil ? "new account" : "reconnect"
        Logger.auth.info("Sign-in started (\(kind, privacy: .public))")
        authTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isConnecting = false
                self.authTask = nil
            }
            do {
                let signedIn = try await BrowserSignIn.connect(client: client, existing: credentials)
                try Task.checkCancellation()
                try Keychain.save(JSONEncoder().encode(signedIn.credentials), as: "google-account")
                Logger.auth.info("Signed in as \(signedIn.credentials.email, privacy: .private)")
                NSApp.activate()
                try await activate(signedIn.credentials, access: signedIn.access)
            } catch is CancellationError {
                Logger.auth.info("Sign-in canceled")
                notice = "Sign-in canceled."
            } catch OAuthError.invalidGrant where credentials == nil {
                Logger.auth.error("Sign-in failed: the authorization code expired or was already used")
                notice = "Google sign-in expired. Try signing in again."
            } catch {
                report(error, fallback: "Google sign-in couldn’t finish. Try again.", log: .auth)
            }
        }
    }

    func signOut() async {
        guard let credentials, canSignOut else { return }
        Logger.auth.info("Signing out \(credentials.email, privacy: .private)")
        do {
            try Keychain.remove("google-account")
        } catch {
            report(error, fallback: "Hypermail couldn’t remove the account from Keychain.", log: .keychain)
            return
        }
        resetMailbox()
        self.credentials = nil
        api = nil
        session = nil
        isSigningOut = true
        defer { isSigningOut = false }
        do { try Keychain.remove(snoozeKey(for: credentials)) } catch {
            report(error, fallback: "Hypermail couldn’t remove its local snoozes.", log: .keychain)
        }
        do { try await cache.clear() } catch {
            report(error, fallback: "Hypermail couldn’t remove its local mailbox cache.", log: .cache)
        }
        do { try await GoogleOAuth().revoke(credentials.refreshToken) } catch {
            Logger.auth.error(
                "Couldn’t revoke Google access while signing out: \(error.logSummary, privacy: .public)")
            notice = [notice, "Remove Hypermail’s access in your Google Account settings to finish revoking access."]
                .compactMap { $0 }.joined(separator: " ")
        }
    }

    func openDemo() {
        guard !isConnecting, !isSigningOut, credentials == nil else { return }
        resetMailbox()
        isDemo = true
        threads = Dictionary(uniqueKeysWithValues: SampleMailbox.threads.map { ($0.id, $0) })
        bodies = SampleMailbox.bodies
        labels = SampleMailbox.labels
        selectNearest(previous: [])
    }

    func closeDemo() {
        guard isDemo, !isSamplePreview else { return }
        resetMailbox()
        isDemo = false
    }

    private func activate(_ credentials: GoogleCredentials, access: GoogleOAuth.Access? = nil) async throws {
        let accountChanged = self.credentials?.subject != credentials.subject
        if accountChanged || isDemo { resetMailbox() }
        let signIn = generation
        isDemo = false
        self.credentials = credentials
        needsReconnect = false
        let session = GmailSession(credentials: credentials, access: access)
        self.session = session
        api = GmailAPI { try await session.token() }
        let drafts = gmailDraftStorage()

        if accountChanged {
            do {
                if let data = try Keychain.load(snoozeKey(for: credentials)) {
                    let now = Date()
                    snoozedUntil = try JSONDecoder().decode([String: Date].self, from: data).filter { $0.value > now }
                    scheduleSnoozeWake()
                }
            } catch {
                report(error, fallback: "Hypermail couldn’t read its local snoozes.", log: .keychain)
            }
            do {
                if let saved = try await cache.load(account: credentials.subject), generation == signIn {
                    Logger.cache.info(
                        """
                        Loaded cache: \(saved.threads.count, privacy: .public) threads, \
                        \(saved.bodies.count, privacy: .public) bodies
                        """)
                    threads = Dictionary(uniqueKeysWithValues: saved.threads.map { ($0.id, $0) })
                    bodies = saved.bodies
                    await drafts.remember(saved.drafts ?? [])
                    // Caches from before reply headers were synced have no Message-IDs. Dropping the
                    // checkpoint runs one full sync, which refetches them so replies thread correctly.
                    let hasReplyHeaders = saved.threads.contains { $0.messages.contains { $0.messageID != nil } }
                    historyID = hasReplyHeaders ? saved.historyID : nil
                    inboxNextPage = saved.nextInboxPage
                    lastSync = saved.lastSync
                    selectNearest(previous: [])
                }
            } catch {
                report(
                    error, fallback: "The local cache couldn’t be read. Hypermail will reload your Gmail inbox.",
                    log: .cache)
            }
        }
        guard generation == signIn else { return }
        await refresh()
        Task { await loadMissingProfile(generation: signIn) }
        if let api {
            let fetched: [GmailLabel]
            do { fetched = try await api.labels() } catch {
                Logger.sync.error("Couldn’t load Gmail labels: \(error.logSummary, privacy: .public)")
                return
            }
            guard generation == signIn else { return }
            labels = GmailLabel.sorted(fetched)
        }
    }

    /// Fetches the name and photo for an account saved without them, if its token grants the profile scope.
    /// Accounts that signed in before Hypermail asked for that scope keep working without them until they
    /// sign in again.
    private func loadMissingProfile(generation signIn: UUID) async {
        guard generation == signIn, let session, credentials?.profile == nil, !needsReconnect else { return }
        do {
            let access = try await session.currentAccess()
            guard access.grantsProfile else { return }
            let info = try await GoogleOAuth().userInfo(accessToken: access.token)
            guard generation == signIn, let current = credentials, current.profile == nil,
                info.subject == current.subject, !info.profile.isEmpty
            else { return }
            let updated = current.with(profile: info.profile)
            try Keychain.save(JSONEncoder().encode(updated), as: "google-account")
            credentials = updated
            Logger.auth.info("Saved the Google profile for \(updated.email, privacy: .private)")
        } catch {
            Logger.auth.notice("Couldn’t load the Google profile: \(error.logSummary, privacy: .public)")
        }
    }

    func refresh() async {
        guard let api, !isSyncing, !isApplying, !isLoadingPage, !needsReconnect else { return }
        isSyncing = true
        let account = generation
        let state = revision
        let draftMark = draftGuard.mark
        let started = Date()
        defer { if account == generation { isSyncing = false } }
        do {
            if let historyID {
                Logger.sync.debug("Incremental sync started")
                do {
                    let delta = try await api.delta(since: historyID)
                    guard generation == account, revision == state else { return }
                    Logger.sync.info(
                        """
                        Incremental sync finished in \(-started.timeIntervalSinceNow, format: .fixed(precision: 2), privacy: .public)s: \
                        \(delta.threads.count, privacy: .public) changed, \(delta.missingIDs.count, privacy: .public) removed
                        """)
                    let previous = visibleThreads.map(\.id)
                    let missing = delta.missingIDs.filter { !draftGuard.keepsMissingThread($0, since: draftMark) }
                    for id in missing {
                        if let removed = threads.removeValue(forKey: id) {
                            for message in removed.messages { bodies.removeValue(forKey: message.id) }
                        }
                    }
                    deletedIDs.formUnion(missing)
                    merge(draftGuard.reconcile(delta.threads, since: draftMark))
                    self.historyID = delta.historyID
                    finishRefresh(previous: previous)
                    return
                } catch GmailError.http(404) {
                    // History has expired. A new snapshot replaces the cached Inbox membership.
                    Logger.sync.notice("Gmail history expired. Running a full sync.")
                }
            } else {
                Logger.sync.debug("Full sync started")
            }
            let profile = try await api.profile()
            let initial = try await api.page(label: "INBOX")
            let listedDrafts = await refreshDraftIndex()
            guard generation == account, revision == state else { return }
            Logger.sync.info(
                """
                Full sync finished in \(-started.timeIntervalSinceNow, format: .fixed(precision: 2), privacy: .public)s: \
                \(initial.threads.count, privacy: .public) inbox threads
                """)
            let previous = visibleThreads.map(\.id)
            if let listedDrafts { draftGuard.confirmListed(listedDrafts, since: draftMark) }
            var synced = Dictionary(
                uniqueKeysWithValues: draftGuard.reconcile(initial.threads, since: draftMark).map { thread in
                    (thread.id, thread.preservingManualUnread(from: threads[thread.id]))
                })
            // Drafts saved here that no sync has confirmed yet stay, even outside the Inbox.
            for id in draftGuard.pendingThreadIDs where synced[id] == nil { synced[id] = threads[id] }
            threads = synced
            let liveMessageIDs = Set(threads.values.flatMap { $0.messages.map(\.id) })
            bodies = bodies.filter { liveMessageIDs.contains($0.key) }
            inboxNextPage = initial.nextPage
            historyID = profile.historyId
            remoteIDs.removeAll()
            pages.removeAll()
            loadedViews.removeAll()
            finishRefresh(previous: previous)
            if case .inbox = navigation.view { return }
            await loadCurrentView()
        } catch {
            guard generation == account else { return }
            Logger.sync.error(
                """
                Sync failed after \(-started.timeIntervalSinceNow, format: .fixed(precision: 2), privacy: .public)s: \
                \(error.logSummary, privacy: .public)
                """)
            if !markReconnectIfNeeded(error) {
                syncNotice =
                    (error as? LocalizedError)?.errorDescription
                    ?? "Gmail couldn’t refresh. Try again when you’re online."
            }
        }
    }

    private func finishRefresh(previous: [String]) {
        selectNearest(previous: previous)
        syncNotice = nil
        lastSync = Date()
        saveCache()
    }

    func show(_ view: MailboxView) {
        guard navigation.view != view || navigation.threadID != nil else { return }
        navigation.show(view)
        selectedIDs.removeAll()
        selectNearest(previous: [])
    }

    func setQuery(_ value: String) {
        guard query != value else { return }
        query = value
        remoteIDs[.search] = nil
        pages[.search] = nil
        loadedViews.remove(.search)
        navigation.select(nil)
        navigation.scroll(to: nil)
        selectedIDs.removeAll()
        selectNearest(previous: [])
    }

    func loadCurrentView() async {
        let view = navigation.view
        guard api != nil, !loadedViews.contains(view), !needsReconnect else { return }
        if case .inbox = view { return }
        if view == .search {
            guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
        }
        await fetchPage(view, next: false)
    }

    func more() async {
        guard canLoadMore else { return }
        await fetchPage(navigation.view, next: true)
    }

    private func fetchPage(_ view: MailboxView, next: Bool) async {
        guard let api, !isApplying else { return }
        if next, isLoadingPage { return }
        let capturedQuery = query
        let account = generation
        let state = revision
        let draftMark = draftGuard.mark
        let requestID = UUID()
        let isSearch = view == .search
        if isSearch {
            searchRequest = requestID
            isSearching = true
        }
        if next { isLoadingPage = true }
        defer {
            if generation == account {
                if next { isLoadingPage = false }
                if isSearch, searchRequest == requestID { isSearching = false }
            }
        }

        let gmailQuery: String?
        switch view {
        case .done: gmailQuery = "-in:inbox -in:spam -in:trash -in:drafts"
        case .search: gmailQuery = capturedQuery
        default: gmailQuery = nil
        }
        let pageToken: String?
        if case .inbox = view { pageToken = inboxNextPage } else { pageToken = pages[view] }

        // The Drafts view also rebuilds the map from Gmail draft messages to draft IDs.
        async let listedDrafts = view == .drafts && !next ? refreshDraftIndex() : nil
        do {
            let page = try await api.page(label: view.gmailLabel, query: gmailQuery, after: next ? pageToken : nil)
            let listed = await listedDrafts
            guard generation == account, revision == state, !Task.isCancelled,
                !isSearch || (query == capturedQuery && searchRequest == requestID)
            else { return }
            let previous = visibleThreads.map(\.id)
            if let listed { draftGuard.confirmListed(listed, since: draftMark) }
            merge(draftGuard.reconcile(page.threads, since: draftMark))
            if case .inbox = view {
                inboxNextPage = page.nextPage
            } else {
                if !next { remoteIDs[view] = [] }
                remoteIDs[view, default: []].formUnion(page.threads.map(\.id))
                pages[view] = page.nextPage
                loadedViews.insert(view)
            }
            selectNearest(previous: previous)
            saveCache()
        } catch {
            guard generation == account, !Task.isCancelled, !isSearch || searchRequest == requestID else { return }
            report(error, fallback: "Gmail couldn’t load this page. Try again.", log: .sync)
        }
    }

    @ObservationIgnored private var searchRequest: UUID?

    func select(_ id: String) { navigation.select(id) }

    func open(_ id: String) {
        guard threads[id] != nil else { return }
        navigation.open(id)
        bodyFailure = nil
    }

    func back() { navigation.back() }
    func recordScroll(_ id: String?) {
        if navigation.threadID == nil, let id { navigation.scroll(to: id) }
    }

    func advance(_ direction: Int) {
        let previous = navigation.selection
        navigation.advance(direction, within: visibleThreads.map(\.id))
        if navigation.threadID == nil, previous != navigation.selection {
            requestScroll(to: navigation.selection)
        }
    }

    func moveMessage(_ direction: Int, from current: String?) -> String? {
        guard let messageIDs = currentThread?.conversation.map(\.id), !messageIDs.isEmpty else { return nil }
        let index = current.flatMap { messageIDs.firstIndex(of: $0) } ?? messageIDs.count - 1
        return messageIDs[max(0, min(messageIDs.count - 1, index + direction))]
    }

    func toggleSelection() {
        guard let id = navigation.selection else { return }
        if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
    }

    func extendSelection(_ offset: Int) {
        if let previous = navigation.selection { selectedIDs.insert(previous) }
        advance(offset)
        if let id = navigation.selection { selectedIDs.insert(id) }
    }

    func clearSelection() { selectedIDs.removeAll() }

    var snoozableThread: MailThread? {
        guard targets.count == 1, let id = targets.first, let thread = threads[id],
            thread.split != nil, snoozedUntil[id] == nil
        else { return nil }
        return thread
    }

    func snooze(_ id: String, until date: Date) {
        guard date > Date(), threads[id]?.split != nil, snoozedUntil[id] == nil else { return }
        var updated = snoozedUntil
        updated[id] = date
        do {
            if let credentials {
                try Keychain.save(JSONEncoder().encode(updated), as: snoozeKey(for: credentials))
            }
        } catch {
            report(error, fallback: "Hypermail couldn’t save the snooze.", log: .keychain)
            return
        }
        let previous = visibleThreads.map(\.id)
        snoozedUntil = updated
        if navigation.threadID == id { navigation.back() }
        selectNearest(previous: previous)
        notice = "Snoozed until \(date.formatted(date: .abbreviated, time: .shortened))."
        scheduleSnoozeWake()
    }

    private func snoozeKey(for credentials: GoogleCredentials) -> String {
        "snoozes:\(credentials.subject)"
    }

    private func scheduleSnoozeWake() {
        snoozeTimer?.cancel()
        guard let next = snoozedUntil.values.min() else { return }
        snoozeTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, min(60, next.timeIntervalSinceNow)))) } catch { return }
            guard let self else { return }
            let now = Date()
            let remaining = snoozedUntil.filter { $0.value > now }
            if remaining.count != snoozedUntil.count {
                let previous = visibleThreads.map(\.id)
                snoozedUntil = remaining
                selectNearest(previous: previous)
            }
            scheduleSnoozeWake()
        }
    }

    func loadBodies(for id: String) async {
        guard let api, let thread = threads[id], thread.messages.contains(where: { bodies[$0.id] == nil }) else {
            return
        }
        let account = generation
        bodyFailure = nil
        do {
            let loaded = try await api.bodies(in: id)
            guard generation == account, !Task.isCancelled else { return }
            for (messageID, body) in loaded { bodies[messageID] = body }
            saveCache()
        } catch {
            guard generation == account, navigation.threadID == id, !Task.isCancelled else { return }
            Logger.sync.error("Couldn’t load thread \(id, privacy: .private): \(error.logSummary, privacy: .public)")
            if markReconnectIfNeeded(error) { return }
            bodyFailure = "Gmail couldn’t load this conversation."
        }
    }

    /// Whether `action` would change any of `ids`, or of the conversations the command acts on by default.
    func canPerform(_ action: TriageAction, on ids: [String]? = nil) -> Bool {
        guard !isApplying, !needsReconnect else { return false }
        return (ids ?? targets).contains { !(threads[$0]?.changes(for: action).isEmpty ?? true) }
    }

    var canMarkUnreadAndReturn: Bool {
        guard let thread = currentThread, !isApplying else { return false }
        return thread.isUnread || canPerform(.markUnread)
    }

    func markUnreadAndReturn() {
        guard canMarkUnreadAndReturn, let thread = currentThread else { return }
        if !thread.isUnread { triage(.markUnread) }
        if case .inbox = navigation.view { back() } else { show(.inbox(thread.split ?? .important)) }
    }

    func triage(_ action: TriageAction, on ids: [String]? = nil) {
        guard canPerform(action, on: ids) else { return }
        let title: String
        switch action {
        case .done: title = "Marked Done"
        case .notDone: title = "Moved to inbox"
        case .toggleUnread: title = "Read status updated"
        case .markUnread: title = "Marked unread"
        case .toggleStar: title = "Star updated"
        case .addLabel(let id): title = "Labeled “\(labelName(id))”"
        case .removeLabel(let id): title = "Removed “\(labelName(id))”"
        }
        let changes = (ids ?? targets).compactMap { id -> (String, [LabelChange])? in
            guard let edits = threads[id]?.changes(for: action), !edits.isEmpty else { return nil }
            return (id, edits)
        }
        apply(Operation(title: title, changes: Dictionary(uniqueKeysWithValues: changes)), isUndo: false)
    }

    // MARK: Labels

    /// Whether the label command (L) has a conversation to act on.
    var canLabel: Bool {
        guard !isApplying, !needsReconnect else { return false }
        return targets.contains { threads[$0]?.canTakeLabels == true }
    }

    /// Whether every conversation the label command acts on already has `label`, so choosing it removes it.
    func targetsHaveLabel(_ label: String) -> Bool {
        let labelable = targets.compactMap { threads[$0] }.filter(\.canTakeLabels)
        return !labelable.isEmpty && labelable.allSatisfy { $0.hasLabel(label) }
    }

    /// Adds `label` to the conversations the command acts on, or removes it if they all have it already.
    func toggleLabel(_ label: GmailLabel) {
        triage(targetsHaveLabel(label.id) ? .removeLabel(label.id) : .addLabel(label.id))
    }

    /// Creates a label called `name` and adds it to the conversations the command acts on. If a label with that
    /// name already exists, in Hypermail or in Gmail, it uses that one instead.
    func createLabel(named name: String) async {
        guard let name = GmailLabel.cleanName(name) else { return }
        let ids = targets
        if let existing = GmailLabel.named(name, in: labels) {
            triage(.addLabel(existing.id), on: ids)
            return
        }
        let account = generation
        let label: GmailLabel
        if let api {
            do {
                label = try await api.createLabel(named: name)
            } catch GmailError.http(409) {
                // Gmail already has a label by that name, maybe made on another device. Use it.
                do {
                    let fetched = try await api.labels()
                    guard account == generation else { return }
                    labels = GmailLabel.sorted(fetched)
                    guard let match = GmailLabel.named(name, in: fetched) else { throw GmailError.http(409) }
                    label = match
                } catch {
                    guard account == generation else { return }
                    report(error, fallback: "Gmail couldn’t create that label.", log: .sync)
                    return
                }
            } catch {
                guard account == generation else { return }
                report(error, fallback: "Gmail couldn’t create that label.", log: .sync)
                return
            }
        } else if isDemo {
            label = GmailLabel(id: "Label_sample_\(UUID().uuidString)", name: name)
        } else {
            return
        }
        guard account == generation else { return }
        if !labels.contains(where: { $0.id == label.id }) { labels = GmailLabel.sorted(labels + [label]) }
        triage(.addLabel(label.id), on: ids)
    }

    private func labelName(_ id: String) -> String {
        labels.first { $0.id == id }?.name ?? "label"
    }

    func undo() {
        guard canUndo, let undoOperation else { return }
        apply(undoOperation, isUndo: true)
    }

    func dismissNotice() { notice = nil }
    func post(_ message: String) { notice = message }

    /// Changes local mail between syncs, for drafts saved or sent from this Mac. See `MailboxStore+Drafts`.
    func editLocalMail(_ change: (inout [String: MailThread], inout [String: String]) -> Void) {
        let previous = visibleThreads.map(\.id)
        change(&threads, &bodies)
        selectNearest(previous: previous)
        saveCache()
    }

    private func apply(_ operation: Operation, isUndo: Bool) {
        let account = generation
        let api = api
        let previous = visibleThreads.map(\.id)
        let source = navigation.view
        let sourceThread = navigation.threadID
        let sourceSelection = navigation.selection
        let inverse = operation.changes.mapValues { $0.map(\.inverse) }
        undoTimer?.cancel()
        undoOperation = nil
        undoTitle = nil
        isApplying = true
        revision += 1
        editLocally(operation.changes)
        selectedIDs.removeAll()
        selectNearest(previous: previous, keepOpen: false)
        if navigation.threadID == nil, navigation.selection != sourceSelection {
            requestScroll(to: navigation.selection)
        }

        Task { [self] in
            defer { if account == generation { isApplying = false } }
            do {
                if let api {
                    let edits = operation.changes.values.flatMap { $0 }
                    let groups = Dictionary(grouping: edits, by: \.add)
                    for group in groups.values { try await api.apply(LabelBatch(group)) }
                }
                guard account == generation else { return }
                saveCache()
                if isUndo {
                    notice = "Action undone."
                } else {
                    undoOperation = Operation(title: "Undo", changes: inverse)
                    undoTitle = operation.title
                    undoTimer = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(10)) } catch { return }
                        self?.undoOperation = nil
                        self?.undoTitle = nil
                    }
                }
            } catch {
                guard account == generation else { return }
                editLocally(inverse)
                if navigation.view == source, navigation.threadID == nil, let sourceThread {
                    navigation.open(sourceThread)
                }
                selectNearest(previous: previous)
                report(
                    error, fallback: "Gmail couldn’t confirm that action. Hypermail will check for changes.",
                    log: .sync)
            }
        }
    }

    private var targets: [String] {
        if let threadID = navigation.threadID { return [threadID] }
        if !selectedIDs.isEmpty { return visibleThreads.map(\.id).filter(selectedIDs.contains) }
        return navigation.selection.map { [$0] } ?? []
    }

    private func list(_ view: MailboxView) -> [MailThread] {
        if view == .search, query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        let confirmedIDs = remoteIDs[view] ?? []
        return threads.values.filter { thread in
            if case .inbox = view, snoozedUntil[thread.id] != nil { return false }
            if view == .search {
                return confirmedIDs.contains(thread.id)
                    || (view.includes(thread) && thread.matches(query, bodies: bodies))
            }
            return view.includes(thread)
        }.sorted {
            let lhs = $0.summary?.date ?? .distantPast
            let rhs = $1.summary?.date ?? .distantPast
            return lhs == rhs ? $0.id < $1.id : lhs > rhs
        }
    }

    private func merge(_ incoming: [MailThread]) {
        for thread in incoming where !deletedIDs.contains(thread.id) {
            if let previous = threads[thread.id]?.gmailHistoryID.flatMap(UInt64.init),
                let current = thread.gmailHistoryID.flatMap(UInt64.init), current < previous
            {
                continue
            }
            threads[thread.id] = thread.preservingManualUnread(from: threads[thread.id])
        }
    }

    private func editLocally(_ changes: [String: [LabelChange]]) {
        for (id, edits) in changes { threads[id]?.apply(edits) }
    }

    private func selectNearest(previous: [String], keepOpen: Bool = true) {
        let threadID = navigation.threadID
        let current = visibleThreads.map(\.id)
        navigation.reconcile(previous: previous, current: current)
        if keepOpen, let threadID, navigation.threadID == nil, threads[threadID] != nil {
            // Keep reading while a background sync moves the thread to a different mailbox.
            let selection = navigation.selection
            navigation.open(threadID)
            navigation.select(selection)
        }
        selectedIDs.formIntersection(current)
    }

    private func requestScroll(to id: String?) {
        keyboardScrollID = id
        scrollRequest += 1
    }

    private func saveCache() {
        guard let credentials else { return }
        let current = generation
        cacheTask?.cancel()
        cacheTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let self, generation == current, !isApplying else { return }
            let drafts = await gmailDrafts?.knownDrafts
            guard generation == current else { return }
            let all = list(.allMail)
            let inbox = all.filter { $0.split != nil }
            let other = all.lazy.filter { $0.split == nil }.prefix(max(0, 500 - inbox.count))
            let cached = Array(inbox.prefix(500)) + other
            let recentIDs = Set(cached.prefix(160).flatMap { $0.messages.map(\.id) })
            let cachedBodies = bodies.filter { recentIDs.contains($0.key) && $0.value.utf8.count <= 256_000 }
            let historyID = inbox.count > 500 ? nil : self.historyID
            let snapshot = CachedMailbox(
                account: credentials.subject, threads: cached, bodies: cachedBodies,
                historyID: historyID, nextInboxPage: historyID == nil ? nil : inboxNextPage,
                lastSync: lastSync, drafts: drafts)
            do { try await cache.save(snapshot) } catch {
                guard generation == current else { return }
                report(error, fallback: "Hypermail couldn’t save its encrypted cache.", log: .cache)
            }
        }
    }

    private func resetMailbox() {
        generation = UUID()
        revision = 0
        cacheTask?.cancel()
        undoTimer?.cancel()
        snoozeTimer?.cancel()
        undoOperation = nil
        undoTitle = nil
        notice = nil
        syncNotice = nil
        bodyFailure = nil
        historyID = nil
        deletedIDs.removeAll()
        draftGuard = DraftSyncGuard()
        gmailDrafts = nil
        inboxNextPage = nil
        lastSync = nil
        labels = []
        threads.removeAll()
        snoozedUntil.removeAll()
        bodies.removeAll()
        remoteIDs.removeAll()
        pages.removeAll()
        loadedViews.removeAll()
        selectedIDs.removeAll()
        navigation = MailboxNavigation()
        query = ""
        needsReconnect = false
        isSearching = false
        isSyncing = false
        isLoadingPage = false
        isApplying = false
    }

    private func markReconnectIfNeeded(_ error: Error) -> Bool {
        switch error {
        case OAuthError.invalidGrant, GmailError.http(401), GmailError.needsSignIn:
            Logger.auth.notice("Gmail access needs reconnecting: \(error.logSummary, privacy: .public)")
            needsReconnect = true
            notice = "Reconnect your Gmail account to continue syncing."
            return true
        default: return false
        }
    }

    /// Logs the failure, then shows it to the user. `fallback` is a fixed user-facing message, so it's public.
    private func report(_ error: Error, fallback: String, log: Logger) {
        log.error("\(fallback, privacy: .public) [\(error.logSummary, privacy: .public)]")
        guard !markReconnectIfNeeded(error) else { return }
        notice = (error as? LocalizedError)?.errorDescription ?? fallback
    }
}
