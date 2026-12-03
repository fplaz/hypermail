#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers
#if SWIFT_PACKAGE
import HypermailCore
#endif

@MainActor
struct HypermailWindow: View {
    let store: MailboxStore
    @Environment(\.colorScheme) private var scheme
    @AppStorage("singleKeyShortcuts") private var singleKeyShortcuts = true
    @FocusState private var focus: Focus?
    @State private var palette = false
    @State private var focusBeforePalette: Focus?
    @State private var showShortcuts = false
    @State private var pickClient = false
    @State private var confirmDisconnect = false
    @State private var prefixDeadline: Date?
    @State private var activeMessage: String?

    private enum Focus: Hashable { case content, search }
    private struct BrowseRequest: Hashable {
        let view: MailboxView
        let query: String
        let reading: Bool
    }

    private var theme: MailTheme { MailTheme(dark: scheme == .dark) }

    var body: some View {
        ZStack {
            theme.canvas.ignoresSafeArea()
            if store.isMailboxOpen {
                workspace
            } else {
                welcome
            }
            if palette, store.isMailboxOpen {
                paletteOverlay
            }
        }
        .tint(theme.accent)
        .task { await store.start() }
        .task { await store.poll() }
        .onChange(of: store.isMailboxOpen) { _, open in
            if open { focus = .content }
            else { palette = false }
        }
        .onChange(of: store.navigation.threadID) { _, _ in
            activeMessage = store.currentThread?.initialMessageID
        }
        .fileImporter(isPresented: $pickClient, allowedContentTypes: [.json]) { result in
            if case .success(let file) = result { store.connect(from: file) }
        }
        .confirmationDialog("Disconnect Gmail?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { Task { await store.disconnect() } }
        } message: {
            Text("Hypermail will remove its local mail cache and Google credentials from this Mac.")
        }
        .sheet(isPresented: $showShortcuts) { shortcutSheet }
    }

    private var workspace: some View {
        VStack(spacing: 0) {
            toolbar
            if let thread = store.currentThread {
                ThreadReader(store: store, thread: thread, activeMessage: activeMessage)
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
        .accessibilityHidden(palette)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            if store.navigation.threadID != nil || store.navigation.view == .search {
                MailIconButton(label: "Back to list", symbol: "arrow.left", action: back)
            }
            brand
            Spacer()
            if store.isDemo {
                Text("Sample inbox")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.muted)
            }
            Button(action: togglePalette) {
                HStack(spacing: 7) {
                    Image(systemName: "command").foregroundStyle(theme.accent)
                    Text("Commands").fontWeight(.medium)
                    KeyCaps(label: "⌘K")
                }
                .font(.system(size: 12))
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(theme.elevated, in: RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(theme.line) }
            }
            .keyboardShortcut("k", modifiers: .command)
            .buttonStyle(.plain)
            .help("Open command palette")
            Menu {
                ForEach(mailboxes, id: \.self) { view in
                    Button(view.title) { go(to: view) }
                }
                if store.isDemo {
                    Divider()
                    Button("Exit Sample Inbox") { store.closeDemo() }
                } else {
                    Divider()
                    Button("Disconnect Gmail…", role: .destructive) { confirmDisconnect = true }
                        .disabled(store.isConnecting || store.isApplying)
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 17))
                    .frame(width: 27, height: 26)
            }
            .menuIndicator(.hidden)
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Mailboxes and account")
            .accessibilityLabel("Mailboxes and account")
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
                .font(.system(size: 16, weight: .semibold))
                .tracking(-0.45)
                .foregroundStyle(theme.text)
        }
    }

    @ViewBuilder
    private var inboxHeader: some View {
        if store.navigation.view == .search {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(theme.muted)
                TextField("Search mail", text: Binding(get: { store.query }, set: store.setQuery))
                    .textFieldStyle(.plain)
                    .font(.system(size: 18, weight: .medium))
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
                            Text(split.rawValue).font(.system(size: 14, weight: active ? .semibold : .medium))
                            let count = store.count(in: split)
                            if count > 0 {
                                Text(count.formatted())
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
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
                Text(store.navigation.view.title).font(.system(size: 21, weight: .semibold))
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
                    .font(.system(size: 42, weight: .regular, design: .serif))
                    .tracking(-1.4)
                    .foregroundStyle(theme.text)
                Text("Connect Gmail to read and triage your mail.\nYour Mac connects directly to Google.")
                    .font(.system(size: 14))
                    .foregroundStyle(theme.muted)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
            }
            if store.isDisconnecting {
                ProgressView("Disconnecting Gmail").controlSize(.small)
            } else if store.isConnecting {
                ProgressView().controlSize(.small)
                Button("Cancel sign-in") { store.cancelSignIn() }
                    .buttonStyle(.plain).foregroundStyle(theme.accent)
            } else {
                VStack(spacing: 12) {
                    Button("Add Gmail Account") { pickClient = true }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                    Text("Choose your Google OAuth Desktop client JSON to continue.")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.muted)
                    Button("Try the sample inbox") {
                        store.openDemo()
                        focus = .content
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.accent)
                    .font(.system(size: 13, weight: .medium))
                    .padding(.top, 4)
                }
            }
            if let notice = store.notice {
                Text(notice)
                    .font(.system(size: 12))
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
            if store.needsReconnect {
                Button("Reconnect Gmail") { store.reconnect() }
                    .buttonStyle(.plain).foregroundStyle(theme.accent).disabled(store.isConnecting)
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
        .font(.system(size: 11))
        .padding(.horizontal, 30)
        .frame(minHeight: 37)
        .background(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    private var paletteOverlay: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(scheme == .dark ? 0.50 : 0.19)
                .ignoresSafeArea().onTapGesture { closePalette() }.accessibilityHidden(true)
            CommandPalette(commands: commands, dismiss: closePalette)
                .frame(width: 490)
                .padding(.top, 106)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var mailboxes: [MailboxView] {
        [.inbox(.important), .inbox(.other), .done, .allMail, .sent, .drafts, .starred, .spam, .trash]
            + store.labels.map { .label(id: $0.id, name: $0.name) }
    }

    private var commands: [PaletteCommand] {
        var items = [
            PaletteCommand("Search Mail", icon: "magnifyingglass", key: "/", keywords: "find") { go(to: .search) },
            PaletteCommand("Go to Important", icon: "tray", key: "G I") { go(to: .inbox(.important)) },
            PaletteCommand("Go to Other", icon: "tray", key: "G O") { go(to: .inbox(.other)) }
        ]
        if store.canPerform(.done) {
            items.insert(PaletteCommand("Mark Done", icon: "checkmark", key: "E", keywords: "archive") { store.triage(.done) }, at: 0)
        }
        if store.canPerform(.notDone) {
            items.append(PaletteCommand("Mark Not Done", icon: "arrow.uturn.backward", key: "⇧E",
                                        keywords: "unarchive move to inbox") { store.triage(.notDone) })
        }
        if store.canPerform(.toggleUnread) {
            items.append(PaletteCommand("Toggle Read Status", icon: "envelope.badge", key: "U",
                                        keywords: "unread mark read") { store.triage(.toggleUnread) })
        }
        if store.canPerform(.toggleStar) {
            items.append(PaletteCommand("Toggle Star", icon: "star", key: "S") { store.triage(.toggleStar) })
        }
        if store.canUndo {
            items.append(PaletteCommand("Undo", icon: "arrow.uturn.backward", key: "Z") { store.undo() })
        }
        if store.navigation.threadID != nil {
            items.append(PaletteCommand("Back to List", icon: "arrow.left", key: "Esc", keywords: "close thread") { back() })
        } else if let id = store.navigation.selection {
            items.append(PaletteCommand("Open Conversation", icon: "envelope.open", key: "↵") { store.open(id) })
            items.append(PaletteCommand("Select Conversation", icon: "checkmark.square", key: "X") { store.toggleSelection() })
        }
        items += [
            PaletteCommand("Next Conversation", icon: "arrow.down", key: "J") { store.advance(1) },
            PaletteCommand("Previous Conversation", icon: "arrow.up", key: "K") { store.advance(-1) }
        ]
        items += mailboxes.dropFirst(2).map { mailbox in
            PaletteCommand("Go to " + mailbox.title, icon: "tray") { go(to: mailbox) }
        }
        if store.credentials != nil {
            items.append(PaletteCommand("Refresh Gmail", icon: "arrow.clockwise") { Task { await store.refresh() } })
        }
        items.append(PaletteCommand("Show Shortcuts", icon: "keyboard", keywords: "help keys") { showShortcuts = true })
        return items
    }

    private var shortcutSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Keyboard shortcuts").font(.system(size: 23, weight: .semibold))
                Spacer()
                Button("Done") { showShortcuts = false }.keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    shortcut("Commands", "⌘K")
                    shortcut("Search", "/")
                    shortcut("Important or Other", "G I  /  G O")
                    shortcut("Next or previous conversation", "J  /  K")
                    shortcut("Next or previous message", "N  /  P")
                    shortcut("Open conversation or go back", "↵  /  Esc")
                    shortcut("Mark Done or Mark Not Done", "E  /  ⇧E")
                    shortcut("Toggle read status", "U")
                    shortcut("Toggle star", "S")
                    shortcut("Select or extend selection", "X  /  ⇧J  /  ⇧K")
                    shortcut("Undo", "Z")
                }
            }
            Toggle("Single-key shortcuts", isOn: $singleKeyShortcuts)
        }
        .foregroundStyle(theme.text)
        .padding(24)
        .frame(width: 440, height: 460)
        .background(theme.elevated)
    }

    private func shortcut(_ title: String, _ key: String) -> some View {
        HStack {
            Text(title).font(.system(size: 13))
            Spacer()
            KeyCaps(label: key)
        }
    }

    private func go(to view: MailboxView) {
        if view == .search, store.navigation.view != .search { searchOrigin = store.navigation.view }
        store.show(view)
        focus = view == .search ? .search : .content
    }

    private func back() {
        if store.navigation.threadID != nil {
            store.back()
            focus = .content
        } else if store.navigation.view == .search {
            go(to: searchOrigin)
        }
    }

    @State private var searchOrigin: MailboxView = .inbox(.important)

    private func togglePalette() {
        if palette { closePalette(); return }
        focusBeforePalette = focus
        focus = nil
        prefixDeadline = nil
        palette = true
    }

    private func closePalette() {
        palette = false
        focus = focusBeforePalette ?? .content
    }

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        guard !palette, !showShortcuts, focus == .content else { return .ignored }
        let typingModifier: EventModifiers = [.command, .option, .control]
        guard press.modifiers.intersection(typingModifier).isEmpty else { return .ignored }
        if press.key == .escape {
            if store.navigation.threadID != nil || store.navigation.view == .search { back(); return .handled }
            if !store.selectedIDs.isEmpty { store.clearSelection(); return .handled }
        }
        if press.key == .return, store.navigation.threadID == nil, let id = store.navigation.selection {
            store.open(id)
            return .handled
        }
        if press.key == .downArrow || press.key == .upArrow {
            if store.navigation.threadID != nil { return .ignored }
            store.advance(press.key == .downArrow ? 1 : -1)
            return .handled
        }
        guard singleKeyShortcuts else { return .ignored }
        let key = press.characters.lowercased()
        let shift = press.modifiers.contains(.shift)
        if press.phase == .repeat, !["j", "k", "n", "p"].contains(key) { return .ignored }
        if let deadline = prefixDeadline {
            prefixDeadline = nil
            if Date() <= deadline, key == "i" || key == "o" {
                go(to: .inbox(key == "i" ? .important : .other))
                return .handled
            }
        }
        switch key {
        case "g": prefixDeadline = Date().addingTimeInterval(1.2)
        case "/": go(to: .search)
        case "j", "k":
            let offset = key == "j" ? 1 : -1
            if shift, store.navigation.threadID == nil { store.extendSelection(offset) }
            else { store.advance(offset) }
        case "n", "p":
            guard store.navigation.threadID != nil else { return .ignored }
            activeMessage = store.moveMessage(key == "n" ? 1 : -1, from: activeMessage)
        case "e": store.triage(shift ? .notDone : .done)
        case "u": store.triage(.toggleUnread)
        case "s": store.triage(.toggleStar)
        case "z": store.undo()
        case "x" where store.navigation.threadID == nil: store.toggleSelection()
        default: return .ignored
        }
        return .handled
    }
}

struct PaletteCommand: Identifiable {
    let title: String
    let icon: String
    let key: String?
    let keywords: String
    let action: () -> Void
    var id: String { title }

    init(_ title: String, icon: String, key: String? = nil, keywords: String = "", action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.key = key
        self.keywords = keywords
        self.action = action
    }
}

private struct CommandPalette: View {
    let commands: [PaletteCommand]
    let dismiss: () -> Void
    @Environment(\.colorScheme) private var scheme
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var selected = 0

    private var filtered: [PaletteCommand] {
        let words = query.split(whereSeparator: \.isWhitespace)
        return Array(commands.filter { command in
            let text = command.title + " " + command.keywords
            return words.allSatisfy { text.localizedStandardContains(String($0)) }
        }.prefix(9))
    }

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.accent)
                TextField("Type a command", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16))
                    .focused($searchFocused)
                    .onSubmit {
                        if filtered.indices.contains(selected) { run(filtered[selected]) }
                    }
                    .onKeyPress(.downArrow) { step(1); return .handled }
                    .onKeyPress(.upArrow) { step(-1); return .handled }
                    .onKeyPress(.escape) { dismiss(); return .handled }
                KeyCaps(label: "Esc")
            }
            .padding(15)
            Rectangle().fill(theme.line).frame(height: 1)
            if filtered.isEmpty {
                Text("No matching commands")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            } else {
                VStack(spacing: 1) {
                    ForEach(Array(filtered.enumerated()), id: \.element.id) { index, command in
                        Button { run(command) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: command.icon)
                                    .foregroundStyle(theme.subdued)
                                    .frame(width: 17)
                                Text(command.title).fontWeight(index == selected ? .semibold : .regular)
                                Spacer()
                                if let key = command.key { KeyCaps(label: key) }
                            }
                            .font(.system(size: 13))
                            .padding(.horizontal, 9)
                            .frame(height: 32)
                            .contentShape(Rectangle())
                            .background(index == selected ? theme.selected : .clear,
                                        in: RoundedRectangle(cornerRadius: 5))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(index == selected ? .isSelected : [])
                    }
                }
                .padding(6)
            }
        }
        .foregroundStyle(theme.text)
        .background(theme.elevated, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(theme.line) }
        .shadow(color: .black.opacity(0.16), radius: 22, y: 12)
        .onAppear { searchFocused = true }
        .onChange(of: query) { _, _ in selected = 0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Commands")
    }

    private func step(_ offset: Int) {
        selected = max(0, min(filtered.count - 1, selected + offset))
    }

    private func run(_ command: PaletteCommand) {
        dismiss()
        command.action()
    }
}
#endif
