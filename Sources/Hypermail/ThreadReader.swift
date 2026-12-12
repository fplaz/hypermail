import SwiftUI

#if SWIFT_PACKAGE
import HypermailCore
#endif

/// One conversation's messages, with the inline reply below the message it answers. Drafts aren't shown as
/// messages: the conversation's saved reply opens in the reply editor instead.
struct ThreadReader: View {
    let store: MailboxStore
    let compose: ComposeStore
    let thread: MailThread
    let activeMessage: String?
    let expanded: Set<String>
    let scrollRequest: Int
    let focus: FocusState<HypermailWindow.Focus?>.Binding
    let toggleMessage: (String) -> Void
    let sendReply: () -> Void
    let closeReply: () -> Void
    let discardReply: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTypography) private var typography
    @State private var retry = 0

    private static let replyID = "inline-reply"

    private struct BodyRequest: Hashable {
        let ids: [String]
        let retry: Int
    }

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text(thread.subject)
                        .font(typography.font(size: 33, design: .serif))
                        .tracking(-0.85)
                        .foregroundStyle(theme.text)
                        .textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)
                    VStack(spacing: 12) {
                        let replyAnchor = replyAnchor
                        ForEach(thread.conversation) { message in
                            messageCard(message, theme: theme)
                                .id(message.id)
                            if message.id == replyAnchor { inlineReply }
                        }
                        if replyAnchor == nil { inlineReply }
                    }
                }
                .frame(maxWidth: 760)
                .padding(.horizontal, 28)
                .padding(.top, 32)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: scrollRequest) { _, _ in
                if let activeMessage, thread.conversation.contains(where: { $0.id == activeMessage }) {
                    proxy.scrollTo(activeMessage, anchor: .top)
                }
            }
            .onChange(of: compose.replyScrollRequest) { _, _ in
                Task {
                    // Wait a moment for a newly inserted reply to lay out before scrolling to it.
                    do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
                    withAnimation(.snappy) { proxy.scrollTo(Self.replyID, anchor: .bottom) }
                }
            }
        }
        .task(id: BodyRequest(ids: thread.conversation.map(\.id), retry: retry)) {
            await store.loadBodies(for: thread.id)
        }
    }

    /// The message the open reply follows, or nil when the reply isn't for this thread or its message is gone.
    private var replyAnchor: String? {
        guard let reply = compose.replies[thread.id] else { return nil }
        return thread.conversation.contains { $0.id == reply.messageID } ? reply.messageID : nil
    }

    @ViewBuilder
    private var inlineReply: some View {
        // Not a `Binding` to the dictionary entry: force-unwrapping it traps once the reply closes.
        if let draft = compose.replies[thread.id] {
            InlineReply(
                reply: compose.binding(for: draft), saveStatus: compose.drafts.statuses[draft.key], focus: focus,
                send: sendReply, close: closeReply, discard: discardReply
            )
            .id(Self.replyID)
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
                        .font(typography.font(size: 8, weight: .semibold))
                        .foregroundStyle(theme.muted)
                        .frame(width: 10)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(message.displaySender).font(typography.font(size: 13, weight: .semibold)).foregroundStyle(
                            theme.text)
                        if !isExpanded {
                            Text(message.snippet).lineLimit(1).foregroundStyle(theme.subdued).font(
                                typography.font(size: 12))
                        } else if !message.recipient.isEmpty {
                            let copied = message.cc.map { $0.isEmpty ? "" : " · Cc \($0)" } ?? ""
                            Text("To \(message.recipient)\(copied)").foregroundStyle(theme.subdued).font(
                                typography.font(size: 11)
                            )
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
                                Text(verbatim: message.snippet).foregroundStyle(theme.text).font(
                                    typography.font(size: 13))
                            }
                            Button("Try Again") { retry += 1 }
                        }
                    } else if store.needsReconnect {
                        Text(
                            verbatim: message.snippet.isEmpty
                                ? "Reconnect Gmail to load this message." : message.snippet
                        )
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
