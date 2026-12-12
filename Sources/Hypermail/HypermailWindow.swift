#if os(macOS)
import SwiftUI
#if SWIFT_PACKAGE
import HypermailCore
#endif

@MainActor
struct HypermailWindow: View {
    let store: MailboxStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL
    @AppStorage("appearance.colorScheme") private var colorScheme: MailColorScheme = .system
    @AppStorage("appearance.fontSize") private var fontSize: MailFontSize = .medium
    @AppStorage("appearance.fontFamily") private var fontFamily: MailFontFamily = .system
    @FocusState private var focus: Focus?
    @State private var palette: Palette?
    @State private var focusBeforePalette: Focus?
    @State private var showSettings = false
    @State private var settingsSection: SettingsSection = .commands
    @State private var confirmDisconnect = false
    @State private var showComposeError = false
    @State private var snoozingThread: MailThread?
    @State private var activeMessage: String?
    @State private var replyScrollRequest = 0
    @State private var expandedMessages = Set<String>()

    fileprivate enum Focus: Hashable { case content, search, palette }
    fileprivate enum Palette: Hashable { case commands, destinations }

    private enum CommandTitle {
        static let goTo = "Go to..."
        static let settings = "Settings"
        static let search = "Search"
        static let newMessage = "New message"
        static let done = "Mark as done / undone"
        static let undone = "Mark undone"
        static let snooze = "Snooze"
        static let unreadAndReturn = "Mark Unread and Return to Inbox"
        static let readStatus = "Mark read / unread"
        static let star = "Start / remove star"
        static let undo = "Undo"
        static let back = "Back to List"
        static let next = "Next Conversation"
        static let previous = "Previous Conversation"
    }

    private enum SettingsSection: String, CaseIterable {
        case commands = "Commands"
        case appearance = "Appearance"

        var symbol: String {
            switch self {
            case .commands: "keyboard"
            case .appearance: "circle.lefthalf.filled"
            }
        }
    }

    private struct BrowseRequest: Hashable {
        let view: MailboxView
        let query: String
        let reading: Bool
    }

    private var theme: MailTheme { MailTheme(dark: scheme == .dark) }
    private var typography: MailTypography { MailTypography(size: fontSize, family: fontFamily) }

    var body: some View {
        ZStack {
            theme.canvas.ignoresSafeArea()
            if store.isMailboxOpen {
                workspace
            } else {
                welcome
            }
            if let palette, store.isMailboxOpen {
                paletteOverlay(palette)
            }
        }
        .tint(theme.accent)
        .task { await store.start() }
        .task { await store.poll() }
        .onChange(of: store.isMailboxOpen) { _, open in
            if open { focus = .content }
            else { palette = nil }
        }
        .onChange(of: store.navigation.threadID) { _, _ in
            let initial = store.currentThread?.initialMessageID
            activeMessage = initial
            expandedMessages = initial.map { [$0] } ?? []
            replyScrollRequest += 1
        }
        .confirmationDialog("Disconnect Gmail?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { Task { await store.disconnect() } }
        } message: {
            Text("Hypermail will remove its local mail cache and your account tokens from this Mac.")
        }
        .alert("Couldn’t open a new message", isPresented: $showComposeError) {
            Button("OK", role: .cancel) { focus = .content }
        } message: {
            Text("Check your Mac’s default email app and try again.")
        }
        .sheet(isPresented: $showSettings, onDismiss: {
            focus = store.navigation.view == .search && store.currentThread == nil ? .search : .content
        }) {
            settingsPane.preferredColorScheme(colorScheme.preferredScheme)
        }
        .sheet(item: $snoozingThread, onDismiss: { focus = .content }) { thread in
            SnoozeDialog(subject: thread.subject) { date in
                store.snooze(thread.id, until: date)
            }
            .preferredColorScheme(colorScheme.preferredScheme)
        }
        .font(typography.bodyFont)
        .environment(\.mailTypography, typography)
        .preferredColorScheme(colorScheme.preferredScheme)
    }

    private var workspace: some View {
        VStack(spacing: 0) {
            toolbar
            if let thread = store.currentThread {
                ThreadReader(store: store, thread: thread, activeMessage: activeMessage, expanded: expandedMessages,
                             scrollRequest: replyScrollRequest, toggleMessage: toggleMessage)
                    .id(thread.id)
            } else {
                inboxHeader
                ThreadList(store: store, view: store.navigation.view) { id in
                    store.open(id)
                    focus = .content
                }
                .id(store.navigation.view)
            }
            statusBar
        }
        .padding(.top, 24)
        .foregroundStyle(theme.text)
        .focusable()
        .focusEffectDisabled()
        .focused($focus, equals: .content)
        .onKeyPress(phases: [.down, .repeat]) { handle($0) }
        .task(id: BrowseRequest(view: store.navigation.view, query: store.query,
                                 reading: store.navigation.threadID != nil)) {
            if store.navigation.threadID == nil { await store.loadCurrentView() }
        }
        .accessibilityHidden(palette != nil)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            if store.navigation.threadID != nil || store.navigation.view == .search {
                MailIconButton(label: "Back to list", symbol: "arrow.left", action: back)
            }
            brand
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
            .keyboardShortcut("k", modifiers: .command)
            .buttonStyle(.plain)
            .help("Open command palette")
        }
        .padding(.horizontal, 30)
        .frame(height: 58)
        .background(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    private var brand: some View {
        HStack(spacing: 8) {
            Image(systemName: "envelope")
                .font(.system(size: 13, weight: .semibold))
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
                        if let id = store.navigation.selection {
                            store.open(id)
                            focus = .content
                        }
                    }
                    .onKeyPress(.downArrow) { focus = .content; return .handled }
                    .onKeyPress(.escape) { back(); return .handled }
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
                .font(.system(size: 31, weight: .medium))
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
            if store.isDisconnecting {
                ProgressView("Disconnecting Gmail").controlSize(.small)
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
                Button("Undo") { store.undo(); focus = .content }
                    .buttonStyle(.plain).foregroundStyle(theme.accent)
                    .disabled(!store.canUndo)
                KeyCaps(label: "Z")
            } else if let notice = store.notice {
                Text(notice).foregroundStyle(theme.accent).lineLimit(2)
                if !store.needsReconnect {
                    Button { store.dismissNotice() } label: { Image(systemName: "xmark") }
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

    private func paletteOverlay(_ kind: Palette) -> some View {
        ZStack(alignment: .top) {
            Color.black.opacity(scheme == .dark ? 0.50 : 0.19)
                .ignoresSafeArea().onTapGesture { closePalette() }.accessibilityHidden(true)
            CommandPalette(commands: kind == .destinations ? destinations : commands,
                           kind: kind, dismiss: closePalette, focus: $focus)
                .id(kind)
                .frame(width: 490)
                .padding(.top, 106)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var mailboxes: [MailboxView] {
        [.inbox(.important), .inbox(.other), .done, .allMail, .sent, .drafts, .starred, .spam, .trash]
            + store.labels.map { .label(id: $0.id, name: $0.name) }
    }

    private var destinations: [PaletteCommand] {
        let inbox = PaletteCommand("Inbox", icon: "tray") { go(to: .inbox(store.navigation.lastInboxSplit)) }
        let first: [MailboxView] = [.allMail, .done, .sent, .drafts]
        let remaining = mailboxes.filter { mailbox in
            if case .inbox = mailbox { return false }
            return !first.contains(mailbox)
        }
        return [inbox] + (first + remaining).map { mailbox in
            PaletteCommand(mailbox == .done ? "Marked as done" : mailbox.title, icon: "tray") { go(to: mailbox) }
        }
    }

    private var commands: [PaletteCommand] {
        let reading = store.currentThread != nil
        var items = [
            PaletteCommand(CommandTitle.search, icon: "magnifyingglass", key: "/") { go(to: .search) },
            PaletteCommand(CommandTitle.goTo, icon: "arrow.turn.down.right", key: "G") {
                openPalette(.destinations)
            },
            PaletteCommand(CommandTitle.settings, icon: "gearshape", key: "T") {
                showSettings = true
            },
            PaletteCommand(CommandTitle.newMessage, icon: "square.and.pencil", key: "N") { newMessage() }
        ]
        if store.canPerform(.done) {
            items.insert(PaletteCommand(CommandTitle.done, icon: "tray", key: reading ? "⌘E" : "E") { store.triage(.done) }, at: 0)
        }
        if store.canPerform(.notDone) {
            items.append(PaletteCommand(CommandTitle.undone, icon: "arrow.uturn.backward", key: "⇧E") { store.triage(.notDone) })
        }
        if let thread = store.snoozableThread {
            items.append(PaletteCommand(CommandTitle.snooze, icon: "clock", key: "H") { snoozingThread = thread })
        }
        if reading, store.canMarkUnreadAndReturn {
            items.append(PaletteCommand(CommandTitle.unreadAndReturn, icon: "envelope.badge", key: "U") {
                store.markUnreadAndReturn()
            })
        } else if !reading, store.canPerform(.toggleUnread) {
            items.append(PaletteCommand(CommandTitle.readStatus, icon: "envelope.badge", key: "U") { store.triage(.toggleUnread) })
        }
        if store.canPerform(.toggleStar) {
            items.append(PaletteCommand(CommandTitle.star, icon: "star", key: "S") {
                store.triage(.toggleStar)
            })
        }
        if store.canUndo {
            items.append(PaletteCommand(CommandTitle.undo, icon: "arrow.uturn.backward", key: "Z") { store.undo() })
        }
        if reading {
            items.append(PaletteCommand(CommandTitle.back, icon: "arrow.left", key: "Esc") { back() })
            items.append(PaletteCommand(CommandTitle.next, icon: "arrow.down", key: "O") { store.advance(1) })
            items.append(PaletteCommand(CommandTitle.previous, icon: "arrow.up", key: "P") { store.advance(-1) })
        }
        if store.credentials != nil {
            items.append(PaletteCommand("Refresh Gmail", icon: "arrow.clockwise") { Task { await store.refresh() } })
            if !store.isConnecting, !store.isApplying {
                items.append(PaletteCommand("Disconnect Gmail…", icon: "person.crop.circle.badge.minus") {
                    confirmDisconnect = true
                })
            }
        } else if store.isDemo, !store.isSamplePreview {
            items.append(PaletteCommand("Exit Sample Inbox", icon: "door.left.hand.open") { store.closeDemo() })
        }
        return items
    }

    private var settingsPane: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Settings")
                    .font(typography.font(size: 16, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
                    .accessibilityAddTraits(.isHeader)
                ForEach(SettingsSection.allCases, id: \.self) { section in
                    let isSelected = section == settingsSection
                    Button {
                        settingsSection = section
                    } label: {
                        Label(section.rawValue, systemImage: section.symbol)
                            .font(typography.font(size: 13, weight: isSelected ? .semibold : .regular))
                            .lineLimit(1)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(isSelected ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .padding(.top, 6)
            .frame(width: 188)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .background(theme.elevated)

            Divider().overlay(theme.line)

            VStack(spacing: 0) {
                HStack {
                    Text(settingsSection.rawValue)
                        .font(typography.font(size: 18, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    MailIconButton(label: "Close Settings", symbol: "xmark") { showSettings = false }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 12)

                Divider().overlay(theme.line)

                ScrollView {
                    Group {
                        switch settingsSection {
                        case .commands: shortcutList
                        case .appearance:
                            AppearanceSettings(colorScheme: $colorScheme, fontSize: $fontSize, fontFamily: $fontFamily)
                        }
                    }
                    .padding(22)
                }
            }
        }
        .frame(width: 680, height: 520)
        .foregroundStyle(theme.text)
        .background(theme.canvas)
    }

    private var shortcutList: some View {
        VStack(alignment: .leading, spacing: 22) {
            shortcutSection("Global") {
                shortcut("Command palette", "⌘K")
                shortcut(CommandTitle.done, "E")
                shortcut(CommandTitle.search, "/")
                shortcut(CommandTitle.goTo, "G")
                shortcut(CommandTitle.settings, "T")
                shortcut(CommandTitle.newMessage, "N")
                shortcut(CommandTitle.snooze, "H")
                shortcut(CommandTitle.readStatus, "U")
                shortcut("Star / remove star", "S")
                shortcut(CommandTitle.undo, "Z")
                shortcut("Compose new message", "N")
            }
            shortcutSection("Within a thread") {
                shortcut("Navigate replies", "↑  /  ↓")
                shortcut("Expand all replies", "X")
                shortcut("Collapse all replies", "C")
                shortcut("Previous conversation", "O")
                shortcut("Next conversation", "P")
                shortcut("Reply", "R")
                shortcut("Reply all", "A")
                shortcut("Back to list", "Esc")
            }
            shortcutSection("From a list view") {
                shortcut("Navigate conversations", "↑  /  ↓")
                shortcut("Open conversation", "↵")
                shortcut("Select conversation", "Space")
                shortcut("navigate split inboxes", "⌥⌘←  /  ⌥⌘→")
            }
        }
    }

    private func shortcutSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(typography.font(size: 14, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 14, content: content)
                .padding(16)
                .background(theme.elevated, in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line) }
        }
    }

    private func shortcut(_ title: String, _ key: String) -> some View {
        HStack {
            Text(title).font(typography.font(size: 13))
            Spacer()
            KeyCaps(label: key)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(key)
    }

    private func go(to view: MailboxView) {
        if view == .search, store.navigation.view != .search {
            searchOrigin = (store.navigation.view, store.navigation.threadID)
        }
        store.show(view)
        focus = view == .search ? .search : .content
    }

    private func back() {
        if store.navigation.threadID != nil {
            store.back()
            focus = .content
        } else if store.navigation.view == .search {
            go(to: searchOrigin.view)
            if let threadID = searchOrigin.threadID { store.open(threadID) }
        }
    }

    @State private var searchOrigin: (view: MailboxView, threadID: String?) = (.inbox(.important), nil)

    private func togglePalette() {
        if palette == .commands { closePalette() }
        else { openPalette(.commands) }
    }

    private func openPalette(_ kind: Palette) {
        if palette == nil { focusBeforePalette = focus }
        palette = kind
        focus = .palette
    }

    private func closePalette() {
        palette = nil
        focus = focusBeforePalette ?? .content
    }

    private func newMessage() {
        openURL(URL(string: "mailto:")!) { accepted in
            if !accepted { showComposeError = true }
        }
    }

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        guard palette == nil, !showSettings, snoozingThread == nil else { return .ignored }
        let typingModifier: EventModifiers = [.command, .option, .control]
        let modifiers = press.modifiers.intersection(typingModifier)
        if press.phase == .down, modifiers == [.command, .option], !press.modifiers.contains(.shift) {
            return switchInbox(using: press.key)
        }
        guard focus == .content, modifiers.isEmpty else { return .ignored }
        if press.key == .escape {
            if store.navigation.threadID != nil || store.navigation.view == .search { back(); return .handled }
            if !store.selectedIDs.isEmpty { store.clearSelection(); return .handled }
        }
        if press.key == .return, store.navigation.threadID == nil, let id = store.navigation.selection {
            store.open(id)
            return .handled
        }
        if press.key == .downArrow || press.key == .upArrow {
            let direction = press.key == .downArrow ? 1 : -1
            if store.navigation.threadID != nil { moveReply(direction) }
            else if press.modifiers.contains(.shift) { store.extendSelection(direction) }
            else { store.advance(direction) }
            return .handled
        }
        let key = press.characters.lowercased()
        let shift = press.modifiers.contains(.shift)
        if press.phase == .repeat, !["o", "p"].contains(key) { return .ignored }
        if press.key == .space, !shift {
            if let thread = store.currentThread {
                let id = thread.messages.first { $0.id == activeMessage }?.id ?? thread.initialMessageID
                guard let id else { return .ignored }
                toggleMessage(id)
            } else {
                store.toggleSelection()
            }
            return .handled
        }
        switch key {
        case "/": go(to: .search)
        case "g": openPalette(.destinations)
        case "t": showSettings = true
        case "o", "p":
            guard store.navigation.threadID != nil else { return .ignored }
            store.advance(key == "o" ? 1 : -1)
        case "n" where !shift: newMessage()
        case "e": store.triage(shift ? .notDone : .done)
        case "u":
            if store.navigation.threadID != nil { store.markUnreadAndReturn() }
            else { store.triage(.toggleUnread) }
        case "h": snoozingThread = store.snoozableThread
        case "s": store.triage(.toggleStar)
        case "z": store.undo()
        case "x" where store.currentThread != nil:
            expandedMessages = Set(store.currentThread?.messages.map(\.id) ?? [])
        case "c" where store.currentThread != nil: expandedMessages.removeAll()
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

    private func toggleMessage(_ id: String) {
        activeMessage = id
        if !expandedMessages.insert(id).inserted { expandedMessages.remove(id) }
    }

    private func switchInbox(using key: KeyEquivalent) -> KeyPress.Result {
        switch key {
        case .leftArrow: go(to: .inbox(.important))
        case .rightArrow: go(to: .inbox(.other))
        default: return .ignored
        }
        return .handled
    }
}

private struct PaletteCommand {
    let title: String
    let icon: String
    let key: String?
    let action: () -> Void

    init(_ title: String, icon: String, key: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.key = key
        self.action = action
    }
}

private let mailMenuOptionHeight: CGFloat = 36

private struct MailMenuOption<Trailing: View>: View {
    let index: Int
    let title: String
    let icon: String
    let selected: Int
    @Binding var hovered: Int?
    let action: () -> Void
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTypography) private var typography

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        let highlighted = index == (hovered ?? selected)
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(theme.subdued)
                    .frame(width: 17)
                    .accessibilityHidden(true)
                Text(title).fontWeight(highlighted ? .semibold : .regular)
                Spacer()
                trailing().font(typography.font(size: 12)).foregroundStyle(theme.muted)
            }
            .font(typography.font(size: 13))
            .padding(.horizontal, 9)
            .frame(height: mailMenuOptionHeight)
            .contentShape(Rectangle())
            .background(highlighted ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = index }
            else if hovered == index { hovered = nil }
        }
        .accessibilityAddTraits(index == selected ? .isSelected : [])
    }
}

private struct CommandPalette: View {
    let commands: [PaletteCommand]
    let kind: HypermailWindow.Palette
    let dismiss: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTypography) private var typography
    @FocusState.Binding var focus: HypermailWindow.Focus?
    @State private var query = ""
    @State private var selected = 0
    @State private var hovered: Int?

    private var filtered: [PaletteCommand] {
        guard kind == .destinations else { return commands }
        let words = query.split(whereSeparator: \.isWhitespace)
        return commands.filter { command in
            words.allSatisfy { command.title.localizedStandardContains(String($0)) }
        }
    }

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        VStack(spacing: 0) {
            if kind == .destinations {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(theme.accent)
                    TextField("Find a mailbox", text: $query)
                        .textFieldStyle(.plain)
                        .font(typography.font(size: 16))
                        .focused($focus, equals: .palette)
                        .onSubmit(runSelected)
                        .onKeyPress(.downArrow) { step(1); return .handled }
                        .onKeyPress(.upArrow) { step(-1); return .handled }
                        .onKeyPress(.escape) { dismiss(); return .handled }
                    Button(action: dismiss) { KeyCaps(label: "Esc") }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityLabel("Close mailboxes")
                }
                .padding(15)
                Rectangle().fill(theme.line).frame(height: 1)
                options(theme: theme)
            } else {
                options(theme: theme)
                    .focusable()
                    .focusEffectDisabled()
                    .focused($focus, equals: .palette)
                    .onKeyPress(.downArrow) { step(1); return .handled }
                    .onKeyPress(.upArrow) { step(-1); return .handled }
                    .onKeyPress(.return) { runSelected(); return .handled }
                    .onKeyPress(.escape) { dismiss(); return .handled }
            }
        }
        .foregroundStyle(theme.text)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(theme.elevated)
                .shadow(color: .black.opacity(0.16), radius: 22, y: 12)
        }
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(theme.line) }
        .defaultFocus($focus, .palette)
        .task {
            await Task.yield()
            guard !Task.isCancelled else { return }
            focus = .palette
        }
        .onChange(of: query) { _, _ in
            selected = 0
            hovered = nil
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(kind == .destinations ? "Go to mailbox" : "Commands")
        .onExitCommand(perform: dismiss)
    }

    @ViewBuilder
    private func options(theme: MailTheme) -> some View {
        let items = filtered
        if items.isEmpty {
            Text(kind == .destinations ? "No matching mailboxes" : "No commands available")
                .font(typography.font(size: 13))
                .foregroundStyle(theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(Array(items.enumerated()), id: \.offset) { index, command in
                            MailMenuOption(index: index, title: command.title, icon: command.icon,
                                           selected: selected, hovered: $hovered, action: { run(command) }) {
                                if let key = command.key { KeyCaps(label: key) }
                            }
                        }
                    }
                    .padding(6)
                }
                .frame(height: CGFloat(min(items.count, 9)) * (mailMenuOptionHeight + 1) + 11)
                .onChange(of: selected) { _, index in proxy.scrollTo(index) }
                .onChange(of: query) { _, _ in proxy.scrollTo(0, anchor: .top) }
            }
        }
    }

    private func step(_ offset: Int) {
        hovered = nil
        selected = max(0, min(filtered.count - 1, selected + offset))
    }

    private func runSelected() {
        let items = filtered
        if items.indices.contains(selected) { run(items[selected]) }
    }

    private func run(_ command: PaletteCommand) {
        dismiss()
        command.action()
    }
}

private struct SnoozeDialog: View {
    let subject: String
    let confirm: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTypography) private var typography
    @Environment(\.calendar) private var calendar
    @FocusState private var optionsFocused: Bool
    @State private var referenceDate = Date()
    @State private var date = Date()
    @State private var pickingDate = false
    @State private var selected = 0
    @State private var hovered: Int?

    private var theme: MailTheme { MailTheme(dark: scheme == .dark) }
    private var customIndex: Int { SnoozePreset.allCases.count }
    private let localNotice = "Snoozes apply to Hypermail on this Mac."

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if pickingDate {
                    MailIconButton(label: "Back to snooze options", symbol: "arrow.left") {
                        pickingDate = false
                    }
                } else {
                    Image(systemName: "clock")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .frame(width: 32, height: 32)
                        .background(theme.accentBackground, in: RoundedRectangle(cornerRadius: 7))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(pickingDate ? "Pick a date" : "Snooze conversation")
                        .font(typography.font(size: 15, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(subject)
                        .font(typography.font(size: 12))
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button { dismiss() } label: { KeyCaps(label: "Esc") }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Cancel snooze")
            }
            .padding(15)

            divider
            if pickingDate {
                customDatePicker
            } else {
                options
                divider
                Text(localNotice)
                    .font(typography.font(size: 11))
                    .foregroundStyle(theme.muted)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 10)
            }
        }
        .frame(width: 392)
        .foregroundStyle(theme.text)
        .tint(theme.accent)
        .presentationBackground(theme.elevated)
    }

    private var divider: some View {
        Rectangle().fill(theme.line).frame(height: 1)
    }

    private var options: some View {
        VStack(spacing: 1) {
            ForEach(Array(SnoozePreset.allCases.enumerated()), id: \.element) { index, preset in
                if let date = preset.date(relativeTo: referenceDate, calendar: calendar) {
                    option(index, title: title(for: preset, date: date), icon: "calendar") {
                        Text(date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                    }
                }
            }
            option(customIndex, title: "Pick a date", icon: "calendar.badge.plus") {
                Image(systemName: "chevron.right").accessibilityHidden(true)
            }
        }
        .padding(6)
        .focusable()
        .focusEffectDisabled()
        .focused($optionsFocused)
        .defaultFocus($optionsFocused, true)
        .task {
            await Task.yield()
            guard !Task.isCancelled else { return }
            optionsFocused = true
        }
        .onKeyPress(.upArrow) { moveSelection(-1); return .handled }
        .onKeyPress(.downArrow) { moveSelection(1); return .handled }
        .onKeyPress(.return) { choose(selected); return .handled }
    }

    private func option<Trailing: View>(
        _ index: Int, title: String, icon: String, @ViewBuilder trailing: @escaping () -> Trailing
    ) -> some View {
        MailMenuOption(index: index, title: title, icon: icon, selected: selected,
                       hovered: $hovered, action: { choose(index) }, trailing: trailing)
    }

    private var customDatePicker: some View {
        let future = date > Date()
        return VStack(spacing: 0) {
            SnoozeCalendar(selection: $date, today: calendar.startOfDay(for: referenceDate), theme: theme)
                .padding(12)
            divider
            HStack {
                Text(date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
                    .fontWeight(.medium)
                Spacer()
                DatePicker("Snooze time", selection: $date, displayedComponents: .hourAndMinute)
                    .labelsHidden()
            }
            .font(typography.font(size: 13))
            .padding(12)
            divider
            HStack(spacing: 12) {
                Text(future ? localNotice : "Choose a time in the future.")
                    .font(typography.font(size: 11))
                    .foregroundStyle(future ? theme.muted : theme.accent)
                Spacer()
                Button("Snooze") { snooze(until: date) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!future)
            }
            .padding(12)
        }
    }

    private func title(for preset: SnoozePreset, date: Date) -> String {
        switch preset {
        case .tomorrow: return "Tomorrow"
        case .inTwoDays, .inThreeDays: return date.formatted(.dateTime.weekday(.wide))
        case .nextWeek: return "Next week"
        }
    }

    private func moveSelection(_ offset: Int) {
        hovered = nil
        selected = max(0, min(customIndex, selected + offset))
    }

    private func choose(_ index: Int) {
        if index == customIndex {
            selected = index
            hovered = nil
            referenceDate = Date()
            date = SnoozePreset.tomorrow.date(relativeTo: referenceDate, calendar: calendar)
                ?? referenceDate.addingTimeInterval(3_600)
            pickingDate = true
        } else if let date = SnoozePreset.allCases[index].date(relativeTo: referenceDate, calendar: calendar) {
            snooze(until: date)
        }
    }

    private func snooze(until date: Date) {
        let now = Date()
        guard date > now else {
            referenceDate = now
            return
        }
        confirm(date)
        dismiss()
    }
}

private struct SnoozeCalendar: View {
    @Binding var selection: Date
    let today: Date
    let theme: MailTheme
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @Environment(\.mailTypography) private var typography
    @FocusState private var gridFocused: Bool
    @State private var browsedMonth: Date?
    @State private var hoveredDay: Date?

    private var month: Date {
        let date = browsedMonth ?? selection
        return calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    private var dateFormat: Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }

    var body: some View {
        let weekdays = calendar.shortStandaloneWeekdaySymbols
        let firstWeekday = calendar.firstWeekday - 1
        let weekdayCount = weekdays.count
        let leadingCells = (calendar.component(.weekday, from: month) - 1 - firstWeekday + weekdayCount) % weekdayCount
        let days = calendar.range(of: .day, in: .month, for: month)?.count ?? 0
        let isCurrentMonth = calendar.isDate(month, equalTo: today, toGranularity: .month)

        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Text(month.formatted(dateFormat.month(.wide).year()))
                    .font(typography.font(size: 14, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                MailIconButton(label: "Previous month", symbol: "chevron.left") { browse(-1) }
                    .disabled(isCurrentMonth)
                    .opacity(isCurrentMonth ? 0.42 : 1)
                MailIconButton(label: "Next month", symbol: "chevron.right") { browse(1) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: weekdayCount), spacing: 3) {
                ForEach(weekdays.indices, id: \.self) { index in
                    Text(weekdays[(firstWeekday + index) % weekdayCount])
                        .font(typography.font(size: 11, weight: .medium))
                        .foregroundStyle(theme.muted)
                        .frame(height: 22)
                        .accessibilityHidden(true)
                }
                ForEach(0..<(leadingCells + days), id: \.self) { index in
                    if index >= leadingCells,
                       let day = calendar.date(byAdding: .day, value: index - leadingCells, to: month) {
                        dayButton(day)
                    } else {
                        Color.clear.frame(height: 30).accessibilityHidden(true)
                    }
                }
            }
            .frame(height: 220, alignment: .top)
            .focusable()
            .focusEffectDisabled()
            .focused($gridFocused)
            .defaultFocus($gridFocused, true)
            .onKeyPress(.leftArrow) { moveDay(-1); return .handled }
            .onKeyPress(.rightArrow) { moveDay(1); return .handled }
            .onKeyPress(.upArrow) { moveDay(-weekdayCount); return .handled }
            .onKeyPress(.downArrow) { moveDay(weekdayCount); return .handled }
        }
        .padding(10)
        .background(theme.canvas, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line).allowsHitTesting(false) }
    }

    private func dayButton(_ day: Date) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: selection)
        let isToday = calendar.isDate(day, inSameDayAs: today)
        let isPast = day < today
        let shape = RoundedRectangle(cornerRadius: 5)

        return Button {
            select(day)
            gridFocused = true
        } label: {
            Text(calendar.component(.day, from: day), format: .number)
                .font(typography.font(size: 13, weight: isToday || isSelected ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(isSelected || isToday ? theme.accent : theme.text)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(isSelected ? theme.accentBackground : hoveredDay == day ? theme.selected : .clear, in: shape)
                .overlay { shape.strokeBorder(isToday || (isSelected && gridFocused) ? theme.accent : .clear) }
                .contentShape(Rectangle())
                .opacity(isPast ? 0.35 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isPast)
        .onHover { inside in
            if inside && !isPast { hoveredDay = day }
            else if hoveredDay == day { hoveredDay = nil }
        }
        .accessibilityLabel(day.formatted(dateFormat.weekday(.wide).month(.wide).day().year()))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func browse(_ offset: Int) {
        guard let next = calendar.date(byAdding: .month, value: offset, to: month),
              let end = calendar.dateInterval(of: .month, for: next)?.end,
              end > today else { return }
        browsedMonth = next
        hoveredDay = nil
    }

    private func moveDay(_ offset: Int) {
        if calendar.isDate(selection, equalTo: month, toGranularity: .month) {
            guard let next = calendar.date(byAdding: .day, value: offset, to: selection) else { return }
            select(next)
        } else {
            select(max(month, today))
        }
    }

    private func select(_ day: Date) {
        guard calendar.startOfDay(for: day) >= today else { return }
        let time = calendar.dateComponents([.hour, .minute], from: selection)
        guard let hour = time.hour, let minute = time.minute,
              let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day,
                                       matchingPolicy: .nextTimePreservingSmallerComponents),
              calendar.isDate(date, inSameDayAs: day) else { return }
        selection = date
        browsedMonth = nil
        hoveredDay = nil
    }
}
#endif
