#if os(macOS)
import SwiftUI
#if SWIFT_PACKAGE
import HypermailCore
#endif

@MainActor
struct ThreadList: View {
    let store: MailboxStore
    let view: MailboxView
    let open: (String) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var topID: String?

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        let rows = store.visibleThreads
        if rows.isEmpty {
            VStack(spacing: 0) {
                emptyState
                if store.canLoadMore {
                    loadMore
                        .padding(.bottom, 28)
                }
            }
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { thread in
                            Button { open(thread.id) } label: {
                                ThreadRow(thread: thread, focusedRow: store.navigation.selection == thread.id,
                                          selected: store.selectedIDs.contains(thread.id))
                            }
                            .buttonStyle(.plain)
                            .id(thread.id)
                            Rectangle().fill(theme.line.opacity(0.7)).frame(height: 1).padding(.horizontal, 12)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 19)
                    .padding(.top, 9)
                    if store.canLoadMore {
                        loadMore.padding(.vertical, 20)
                    }
                }
                .scrollPosition(id: $topID, anchor: .top)
                .onAppear { topID = store.navigation.anchor }
                .onChange(of: topID) { _, id in
                    if store.navigation.view == view { store.recordScroll(id) }
                }
                .onChange(of: store.scrollRequest) { _, _ in
                    if let id = store.keyboardScrollID { proxy.scrollTo(id) }
                }
            }
        }
    }

    private var loadMore: some View {
        Button(store.isLoadingPage ? "Loading…" : "Load Older Conversations") {
            Task { await store.more() }
        }
        .controlSize(.small)
        .disabled(store.isLoadingPage)
    }

    @ViewBuilder
    private var emptyState: some View {
        if view == .search {
            if store.query.isEmpty {
                MailEmptyState(symbol: "magnifyingglass", title: "Search your mail",
                               detail: "Enter a name, subject, or Gmail search query.")
            } else if store.isSearching {
                ProgressView("Searching Gmail").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                MailEmptyState(symbol: "magnifyingglass", title: "No matching conversations",
                               detail: "Try another word or a broader search.")
            }
        } else if store.needsReconnect {
            MailEmptyState(symbol: "arrow.clockwise", title: "Reconnect Gmail",
                           detail: "Reconnect to refresh your mailbox.")
        } else if store.lastSync == nil, !store.isDemo {
            if let notice = store.syncNotice ?? store.notice, !store.isSyncing {
                MailEmptyState(symbol: "wifi.slash", title: "Inbox unavailable", detail: notice)
            } else {
                ProgressView("Loading Gmail").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if case .inbox(let split) = view {
            let explanation = store.canLoadMore ? "Load older conversations to see more of this inbox."
                : "New mail assigned to this split will appear here."
            MailEmptyState(symbol: "tray", title: "\(split.rawValue) is clear", detail: explanation)
        } else {
            MailEmptyState(symbol: "tray", title: "No conversations in \(view.title)",
                           detail: "Conversations will appear here as your mailbox changes.")
        }
    }
}

private struct ThreadRow: View {
    let thread: MailThread
    let focusedRow: Bool
    let selected: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTypography) private var typography
    @State private var hovering = false

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        let message = thread.latest
        let unreadCount = thread.unreadCount
        let isUnread = unreadCount > 0
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                if isUnread {
                    Text(unreadCount.formatted())
                        .font(typography.font(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 21, minHeight: 18)
                        .background(theme.accentBackground, in: Capsule())
                }
                if selected {
                    Image(systemName: "checkmark.square.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.accent)
                }
            }
            .frame(minWidth: 21, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityHidden(true)
            Text(message?.displaySender ?? "Unknown sender")
                .font(typography.font(size: 13, weight: isUnread ? .semibold : .medium))
                .foregroundStyle(theme.text)
                .frame(width: 148, alignment: .leading)
                .lineLimit(1)
            HStack(spacing: 8) {
                Text(thread.subject)
                    .font(typography.font(size: 13, weight: isUnread ? .semibold : .medium))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                    .layoutPriority(1)
                if let snippet = message?.snippet, !snippet.isEmpty {
                    Text(snippet)
                        .font(typography.font(size: 12))
                        .foregroundStyle(theme.subdued)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if thread.messages.contains(where: { $0.labels.contains("STARRED") }) {
                Image(systemName: "star.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.accent)
                    .accessibilityLabel("Starred")
            }
            if let date = message?.date {
                Text(date.formatted(Calendar.current.isDateInToday(date)
                                    ? .dateTime.hour().minute() : .dateTime.month(.abbreviated).day()))
                    .font(typography.font(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
                    .frame(minWidth: 60, alignment: .trailing)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 43)
        .contentShape(Rectangle())
        .background(focusedRow || selected ? theme.selected : (hovering ? theme.elevated : .clear),
                    in: RoundedRectangle(cornerRadius: 6))
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected || focusedRow ? .isSelected : [])
        .accessibilityValue(isUnread ? (unreadCount == 1 ? "1 unread message" : "\(unreadCount.formatted()) unread messages") : "Read conversation")
    }
}

@MainActor
struct ThreadReader: View {
    let store: MailboxStore
    let thread: MailThread
    let activeMessage: String?
    let expanded: Set<String>
    let scrollRequest: Int
    let toggleMessage: (String) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTypography) private var typography
    @State private var retry = 0

    private struct BodyRequest: Hashable {
        let ids: [String]
        let retry: Int
    }

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(thread.subject)
                            .font(typography.font(size: 33, design: .serif))
                            .tracking(-0.85)
                            .foregroundStyle(theme.text)
                            .textSelection(.enabled)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 6)
                        triage
                    }
                    VStack(spacing: 12) {
                        ForEach(thread.messages) { message in
                            messageCard(message, theme: theme)
                                .id(message.id)
                        }
                    }
                }
                .frame(maxWidth: 760)
                .padding(.horizontal, 28)
                .padding(.top, 32)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: scrollRequest) { _, _ in
                if let activeMessage, thread.messages.contains(where: { $0.id == activeMessage }) {
                    proxy.scrollTo(activeMessage, anchor: .top)
                }
            }
        }
        .task(id: BodyRequest(ids: thread.messages.map(\.id), retry: retry)) { await store.loadBodies(for: thread.id) }
    }

    private var triage: some View {
        HStack(spacing: 8) {
            if thread.split != nil {
                Button { store.triage(.done) } label: {
                    HStack(spacing: 6) {
                        Text("Mark Done")
                        KeyCaps(label: "⌘E").accessibilityHidden(true)
                    }
                }
                .controlSize(.regular)
                .keyboardShortcut("e", modifiers: .command)
                .disabled(!store.canPerform(.done))
                .help("Mark Done (⌘E)")
            }
            Menu {
                Button(thread.isUnread ? "Mark Read" : "Mark Unread") { store.triage(.toggleUnread) }
                    .disabled(!store.canPerform(.toggleUnread))
                Button("Toggle Star") { store.triage(.toggleStar) }.disabled(!store.canPerform(.toggleStar))
                if thread.split == nil {
                    Button("Mark Not Done") { store.triage(.notDone) }.disabled(!store.canPerform(.notDone))
                }
            } label: {
                Image(systemName: "ellipsis").accessibilityLabel("Conversation actions")
            }
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private func messageCard(_ message: MailMessage, theme: MailTheme) -> some View {
        let isActive = activeMessage == message.id
        let isExpanded = expanded.contains(message.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                toggleMessage(message.id)
            } label: {
                HStack(spacing: 11) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(theme.muted)
                        .frame(width: 10)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(message.displaySender).font(typography.font(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                        if !isExpanded {
                            Text(message.snippet).lineLimit(1).foregroundStyle(theme.subdued).font(typography.font(size: 12))
                        } else if !message.recipient.isEmpty {
                            Text("To \(message.recipient)").foregroundStyle(theme.subdued).font(typography.font(size: 11))
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Text(message.date.formatted(date: .abbreviated, time: .shortened))
                        .font(typography.font(size: 11))
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                }
                .padding(15)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isActive ? .isSelected : [])
            .accessibilityHint(isExpanded ? "Collapse message" : "Expand message")
            if isExpanded {
                Rectangle().fill(theme.line).frame(height: 1)
                Group {
                    if let body = store.bodies[message.id] {
                        let content = body.isEmpty ? message.snippet : body
                        Text(verbatim: content.isEmpty ? "This message has no text body." : content)
                            .font(typography.font(size: 14))
                            .foregroundStyle(theme.text)
                            .lineSpacing(5)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if let bodyFailure = store.bodyFailure {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(bodyFailure).foregroundStyle(theme.muted).font(typography.font(size: 13))
                            if !message.snippet.isEmpty {
                                Text(verbatim: message.snippet).foregroundStyle(theme.text).font(typography.font(size: 13))
                            }
                            Button("Try Again") { retry += 1 }
                        }
                    } else if store.needsReconnect {
                        Text(verbatim: message.snippet.isEmpty ? "Reconnect Gmail to load this message." : message.snippet)
                            .foregroundStyle(theme.muted)
                    } else {
                        ProgressView("Loading message").controlSize(.small)
                    }
                }
                .padding(18)
            }
        }
        .background(theme.elevated, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isActive ? theme.accent.opacity(0.65) : theme.line)
                .allowsHitTesting(false)
        }
    }
}
#endif
