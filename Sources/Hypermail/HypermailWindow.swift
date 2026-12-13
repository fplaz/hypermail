import SwiftUI

#if SWIFT_PACKAGE
import HypermailCore
#endif

struct HypermailWindow: View {
    let store: MailboxStore
    let compose: ComposeStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appearsActive) var appearsActive
    @AppStorage("appearance.colorScheme") private var colorScheme: MailColorScheme = .system
    @AppStorage("appearance.fontSize") private var fontSize: MailFontSize = .medium
    @AppStorage("appearance.fontFamily") private var fontFamily: MailFontFamily = .system
    @FocusState var focus: Focus?
    @State var palette: Palette?
    @State var focusBeforePalette: Focus?
    @State var confirmSignOut = false
    @State var showSettings = false
    @State var focusBeforeSettings: Focus?
    @State var discardRequest: DiscardRequest?
    @State var pendingFocus: Focus?
    @State var windowSize = CGSize.zero
    @State var snoozingThread: MailThread?
    @State var activeMessage: String?
    @State var replyScrollRequest = 0
    @State var expandedMessages = Set<String>()
    @State var searchOrigin: (view: MailboxView, threadID: String?) = (.inbox(.important), nil)
    /// ⌘ alone is down right now.
    @State var commandKeyDown = false
    /// ⌘ alone has been held long enough to reveal the split inboxes' ⌘-number shortcuts. The delay keeps the
    /// badges from flashing during ordinary ⌘ shortcuts like ⌘E.
    @State var commandKeyHeld = false

    enum Focus: Hashable {
        case content, search, palette
        case compose(EditorField)
        case reply(EditorField)
    }
    enum Palette: Hashable {
        case commands, destinations
        /// Labels to add to or remove from the conversations the command acts on, or a new one to create.
        case applyLabel
        /// Labels to open as a list of conversations.
        case labels

        /// Whether the palette has a search field that filters its rows.
        var isSearchable: Bool { self != .commands }
    }

    private struct BrowseRequest: Hashable {
        let view: MailboxView
        let query: String
        let reading: Bool
    }

    /// Modifiers that change what a shortcut means; ⌘ shows the split badges only when it's the only one held.
    private static let shortcutModifiers: EventModifiers = [.command, .shift, .option, .control]

    private var theme: MailTheme { MailTheme(dark: scheme == .dark) }
    private var typography: MailTypography { MailTypography(size: fontSize, family: fontFamily) }

    var body: some View {
        ZStack {
            theme.canvas.ignoresSafeArea()
            WindowTitleBarStrip()
            if store.isMailboxOpen {
                workspace
            } else {
                welcome
            }
            if store.isMailboxOpen, compose.message != nil {
                composeOverlay
            }
            modalLayer
        }
        .onGeometryChange(for: CGSize.self) {
            $0.size
        } action: {
            windowSize = $0
        }
        .tint(theme.accent)
        .task { await store.start() }
        .task { await store.poll() }
        .onChange(of: store.isMailboxOpen) { _, open in
            if open {
                focus = .content
            } else {
                // Signing out or leaving the sample inbox from Settings shouldn't leave it over the welcome screen.
                if showSettings { closeSettings() }
                palette = nil
                compose.reset()
            }
        }
        .onChange(of: store.navigation.threadID) { old, id in
            compose.threadChanged(from: old, to: id)
            if case .reply = focus { focusMailbox() }
            if redirectDraftThread() { return }
            let initial = store.currentThread?.initialMessageID
            activeMessage = initial
            expandedMessages = initial.map { [$0] } ?? []
            replyScrollRequest += 1
        }
        .onModifierKeysChanged(mask: Self.shortcutModifiers) { _, keys in
            commandKeyDown = keys.intersection(Self.shortcutModifiers) == .command
            if !commandKeyDown { commandKeyHeld = false }
        }
        .task(id: commandKeyDown) { await revealSplitShortcutsAfterDelay() }
        // Key-up events stop reaching an inactive window, so a ⌘ released elsewhere would leave the badges up.
        .onChange(of: appearsActive) { _, active in
            if !active {
                commandKeyDown = false
                commandKeyHeld = false
            }
        }
        .onDisappear { compose.saveOpenDrafts() }
        .task(id: pendingFocus) { await applyPendingFocus() }
        .confirmationDialog("Sign Out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { Task { await store.signOut() } }
        } message: {
            Text("Hypermail will remove its local mail cache and your account tokens from this Mac.")
        }
        .confirmationDialog(
            discardRequest?.title ?? "", isPresented: isConfirmingDiscard, titleVisibility: .visible,
            presenting: discardRequest
        ) { request in
            discardButtons(request)
        } message: { request in
            Text(request.detail)
        }
        .sheet(item: $snoozingThread, onDismiss: { focus = .content }) { thread in
            SnoozeDialog(subject: thread.subject) { date in
                store.snooze(thread.id, until: date)
            }
        }
        .focusedSceneValue(\.mailCommands, commandHandler)
        .font(typography.bodyFont)
        .environment(\.mailTypography, typography)
        .onChange(of: colorScheme, initial: true) { _, choice in choice.apply() }
    }

    private var workspace: some View {
        VStack(spacing: 0) {
            toolbar
            if let thread = store.currentThread {
                ThreadReader(
                    store: store, compose: compose, thread: thread, activeMessage: activeMessage,
                    expanded: expandedMessages, scrollRequest: replyScrollRequest, focus: $focus,
                    toggleMessage: toggleMessage, sendReply: { send(.reply) }, closeReply: closeReply,
                    discardReply: discardReplyRequest
                )
                .id(thread.id)
            } else {
                inboxHeader
                ThreadList(store: store, view: store.navigation.view, unsavedDrafts: compose.replyThreadIDs) { id in
                    openThread(id)
                }
                .id(store.navigation.view)
            }
            statusBar
        }
        .foregroundStyle(theme.text)
        .focusable()
        .focusEffectDisabled()
        .focused($focus, equals: .content)
        .onKeyPress(phases: [.down, .repeat]) { handle($0) }
        .task(
            id: BrowseRequest(
                view: store.navigation.view, query: store.query,
                reading: store.navigation.threadID != nil)
        ) {
            if store.navigation.threadID == nil { await store.loadCurrentView() }
        }
        .accessibilityHidden(palette != nil || showSettings)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            if store.navigation.threadID != nil || store.navigation.view == .search {
                MailIconButton(label: "Back to list", symbol: "arrow.left", action: back)
            }
            // Clicks on the name fall through to the title bar area behind it.
            brand.allowsHitTesting(false)
            Spacer()
            Button(action: togglePalette) {
                HStack(spacing: 7) {
                    Text("Commands").fontWeight(.medium)
                    KeyCaps(label: "⌘K")
                }
                .font(typography.font(size: 12))
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(theme.elevated, in: RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(theme.line) }
            }
            .buttonStyle(.plain)
            .help("Open command palette")
        }
        .padding(.horizontal, 30)
        .frame(height: 58)
        .background(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
        .padding(.top, 24)
        .background { WindowTitleBarArea() }
    }

    private var brand: some View {
        HStack(spacing: 8) {
            Image(systemName: "envelope")
                .font(typography.font(size: 13, weight: .semibold))
                .foregroundStyle(theme.accent)
                .frame(width: 27, height: 27)
                .background(theme.accentBackground, in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
            Text("Hypermail")
                .font(typography.font(size: 16, weight: .semibold))
                .tracking(-0.45)
                .foregroundStyle(theme.text)
        }
    }

    @ViewBuilder
    private var inboxHeader: some View {
        if store.navigation.view == .search {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(theme.muted)
                TextField("Search mail", text: Binding(get: { store.query }, set: { store.setQuery($0) }))
                    .textFieldStyle(.plain)
                    .font(typography.font(size: 18, weight: .medium))
                    .focused($focus, equals: .search)
                    .onSubmit {
                        if let id = store.navigation.selection { openThread(id) }
                    }
                    .onKeyPress(.downArrow) {
                        focus = .content
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        back()
                        return .handled
                    }
                if store.isSearching {
                    ProgressView().controlSize(.small).accessibilityLabel("Searching Gmail")
                }
            }
            .padding(.horizontal, 31)
            .frame(height: 60)
            .background(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
        } else if case .inbox(let selected) = store.navigation.view {
            HStack(spacing: 22) {
                ForEach(InboxSplit.allCases, id: \.self) { split in
                    Button {
                        go(to: .inbox(split))
                    } label: {
                        let active = split == selected
                        HStack(spacing: 7) {
                            Text(split.rawValue).font(typography.font(size: 14, weight: active ? .semibold : .medium))
                            let count = store.count(in: split)
                            if count > 0 {
                                Text(count.formatted())
                                    .font(typography.font(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(active ? theme.accent : theme.muted)
                            }
                        }
                        .padding(.horizontal, 2)
                        .frame(height: 49)
                        .contentShape(Rectangle())
                        .foregroundStyle(active ? theme.text : theme.muted)
                        .background(alignment: .bottom) {
                            if active { Capsule().fill(theme.accent).frame(height: 2) }
                        }
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .topTrailing) {
                        if showsSplitShortcuts, let number = split.shortcutNumber {
                            KeyCaps(label: "⌘\(number)")
                                .fixedSize()
                                .offset(x: 12, y: 1)
                                .allowsHitTesting(false)
                        }
                    }
                    .accessibilityAddTraits(split == selected ? .isSelected : [])
                }
                Spacer()
                MailIconButton(label: "Search mail", symbol: "magnifyingglass") { go(to: .search) }
            }
            .padding(.horizontal, 30)
            .background(alignment: .bottom) { Rectangle().fill(theme.line.opacity(0.65)).frame(height: 1) }
        } else {
            HStack {
                Text(store.navigation.view.title).font(typography.font(size: 21, weight: .semibold))
                Spacer()
                Button("Inbox") { go(to: .inbox(.important)) }
                    .buttonStyle(.plain).foregroundStyle(theme.accent)
                MailIconButton(label: "Search mail", symbol: "magnifyingglass") { go(to: .search) }
            }
            .padding(.horizontal, 30)
            .frame(height: 56)
            .background(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
        }
    }

    private var welcome: some View {
        VStack(spacing: 22) {
            Image(systemName: "envelope")
                .font(typography.font(size: 31, weight: .medium))
                .foregroundStyle(theme.accent)
                .frame(width: 64, height: 64)
                .background(theme.accentBackground, in: RoundedRectangle(cornerRadius: 16))
                .accessibilityHidden(true)
            VStack(spacing: 10) {
                Text("Hypermail")
                    .font(typography.font(size: 42, design: .serif))
                    .tracking(-1.4)
                    .foregroundStyle(theme.text)
                Text("Connect Gmail to read and triage your mail.\nYour Mac connects directly to Google.")
                    .font(typography.font(size: 14))
                    .foregroundStyle(theme.muted)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
            }
            if store.isSigningOut {
                ProgressView("Signing out").controlSize(.small)
            } else if store.isConnecting {
                ProgressView("Signing in with Google…").controlSize(.small)
                Button("Cancel sign-in") { store.cancelSignIn() }
                    .buttonStyle(.plain).foregroundStyle(theme.accent)
            } else {
                VStack(spacing: 12) {
                    Button("Sign in") { store.signInWithGoogle() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                    Button("Try the sample inbox") {
                        store.openDemo()
                        focus = .content
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.accent)
                    .font(typography.font(size: 13, weight: .medium))
                    .padding(.top, 4)
                }
            }
            if let notice = store.notice {
                Text(notice)
                    .font(typography.font(size: 12))
                    .foregroundStyle(theme.accent)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var statusBar: some View {
        HStack(spacing: 9) {
            if store.isSyncing || store.isApplying || store.isConnecting {
                ProgressView().controlSize(.mini).accessibilityLabel("Working")
            }
            if let undo = store.undoTitle {
                Text(undo).foregroundStyle(theme.text)
                Button("Undo") {
                    store.undo()
                    focus = .content
                }
                .buttonStyle(.plain).foregroundStyle(theme.accent)
                .disabled(!store.canUndo)
                KeyCaps(label: "Z")
            } else if let notice = store.notice {
                Text(notice).foregroundStyle(theme.accent).lineLimit(2)
                if !store.needsReconnect {
                    Button {
                        store.dismissNotice()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain).accessibilityLabel("Dismiss message")
                }
            } else if let notice = store.syncNotice {
                Text(notice).foregroundStyle(theme.accent).lineLimit(2)
            } else if store.isDemo {
                Text("Sample mail").foregroundStyle(theme.muted)
            } else if let lastSync = store.lastSync {
                Text("Synced at \(lastSync.formatted(date: .omitted, time: .shortened))").foregroundStyle(theme.muted)
            } else {
                Text("Connecting to Gmail").foregroundStyle(theme.muted)
            }
            Spacer()
            if store.isConnecting, store.needsReconnect {
                Button("Cancel sign-in") { store.cancelSignIn() }
                    .buttonStyle(.plain).foregroundStyle(theme.accent)
            } else if store.needsReconnect {
                Button("Reconnect Gmail") { store.reconnect() }
                    .buttonStyle(.plain).foregroundStyle(theme.accent)
            } else if let email = store.credentials?.email {
                Text(email).lineLimit(1).foregroundStyle(theme.muted)
                Button {
                    Task { await store.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.plain)
                .disabled(store.isSyncing || store.isApplying)
                .help("Refresh Gmail")
                .accessibilityLabel("Refresh Gmail")
            }
        }
        .font(typography.font(size: 11))
        .padding(.horizontal, 30)
        .frame(minHeight: 37)
        .background(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

}
