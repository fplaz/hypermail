import SwiftUI

#if SWIFT_PACKAGE
import HypermailCore
#endif

struct ThreadList: View {
    let store: MailboxStore
    let view: MailboxView
    /// Conversations with a reply that has text, which may not be saved yet.
    let unsavedDrafts: Set<String>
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
                            Button {
                                open(thread.id)
                            } label: {
                                ThreadRow(
                                    thread: thread, focusedRow: store.navigation.selection == thread.id,
                                    selected: store.selectedIDs.contains(thread.id),
                                    hasDraft: thread.hasDraft || unsavedDrafts.contains(thread.id))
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
                MailEmptyState(
                    symbol: "magnifyingglass", title: "Search your mail",
                    detail: "Enter a name, subject, or Gmail search query.")
            } else if store.isSearching {
                ProgressView("Searching Gmail").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                MailEmptyState(
                    symbol: "magnifyingglass", title: "No matching conversations",
                    detail: "Try another word or a broader search.")
            }
        } else if store.needsReconnect {
            MailEmptyState(
                symbol: "arrow.clockwise", title: "Reconnect Gmail",
                detail: "Reconnect to refresh your mailbox.")
        } else if store.lastSync == nil, !store.isDemo {
            if let notice = store.syncNotice ?? store.notice, !store.isSyncing {
                MailEmptyState(symbol: "wifi.slash", title: "Inbox unavailable", detail: notice)
            } else {
                ProgressView("Loading Gmail").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if case .inbox(let split) = view {
            let explanation =
                store.canLoadMore
                ? "Load older conversations to see more of this inbox."
                : "New mail assigned to this split will appear here."
            MailEmptyState(symbol: "tray", title: "\(split.rawValue) is clear", detail: explanation)
        } else {
            MailEmptyState(
                symbol: "tray", title: "No conversations in \(view.title)",
                detail: "Conversations will appear here as your mailbox changes.")
        }
    }
}

private struct ThreadRow: View {
    let thread: MailThread
    let focusedRow: Bool
    let selected: Bool
    let hasDraft: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTypography) private var typography
    @State private var hovering = false

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        let message = thread.summary
        let unreadCount = thread.knownUnreadCount
        let isUnread = thread.isUnread
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                // A selected row shows its checkbox in the badge's place, read or unread.
                if isUnread, !selected {
                    Group {
                        if unreadCount > 0 {
                            Text(unreadCount.formatted())
                                .font(typography.font(size: 11, weight: .semibold))
                                .monospacedDigit()
                        } else {
                            Circle().frame(width: 5, height: 5)
                        }
                    }
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 21, minHeight: 18)
                    .background(theme.accentBackground, in: Capsule())
                }
                if selected {
                    Image(systemName: "checkmark.square.fill")
                        .font(typography.font(size: 12))
                        .foregroundStyle(theme.accent)
                }
            }
            .frame(minWidth: 21, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityHidden(true)
            HStack(spacing: 6) {
                Text(thread.listSender)
                    .font(typography.font(size: 13, weight: isUnread ? .semibold : .medium))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                if hasDraft {
                    // Like Gmail, a conversation with an unsent draft says so in red after its sender.
                    Text("Draft")
                        .font(typography.font(size: 12, weight: .medium))
                        .foregroundStyle(theme.accent)
                        .fixedSize()
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 148, alignment: .leading)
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
                    .font(typography.font(size: 10))
                    .foregroundStyle(theme.accent)
                    .accessibilityLabel("Starred")
            }
            if let date = message?.date {
                Text(
                    date.formatted(
                        Calendar.current.isDateInToday(date)
                            ? .dateTime.hour().minute() : .dateTime.month(.abbreviated).day())
                )
                .font(typography.font(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(theme.muted)
                .lineLimit(1)
                .frame(minWidth: 60, alignment: .trailing)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 43)
        .contentShape(Rectangle())
        .background(
            focusedRow || selected ? theme.selected : (hovering ? theme.elevated : .clear),
            in: RoundedRectangle(cornerRadius: 6)
        )
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected || focusedRow ? .isSelected : [])
        .accessibilityValue(
            [unreadDescription(count: unreadCount, isUnread: isUnread), hasDraft ? "Has a draft" : nil]
                .compactMap { $0 }.joined(separator: ", "))
    }

    private func unreadDescription(count: Int, isUnread: Bool) -> String {
        switch count {
        case 0: isUnread ? "Unread conversation" : "Read conversation"
        case 1: "1 unread message"
        default: "\(count.formatted()) unread messages"
        }
    }
}
