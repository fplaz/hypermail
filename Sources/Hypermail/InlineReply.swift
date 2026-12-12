import SwiftUI

/// A reply composed in the conversation, below the message it answers.
struct InlineReply: View {
    @Binding var reply: ComposeStore.Reply
    let focus: FocusState<HypermailWindow.Focus?>.Binding
    let send: () -> Void
    let cancel: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTypography) private var typography

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        let shape = RoundedRectangle(cornerRadius: 8)
        VStack(spacing: 0) {
            header(theme: theme)
            Group {
                ComposeFieldRow(label: "To", text: $reply.to, prompt: "Recipients", field: .reply(.to), focus: focus)
                if reply.all || !reply.cc.isEmpty {
                    ComposeFieldRow(label: "Cc", text: $reply.cc, prompt: "", field: .reply(.cc), focus: focus)
                }
                ComposeBodyEditor(text: $reply.body, prompt: "Write your reply", field: .reply(.body), focus: focus)
                    .frame(minHeight: 150, idealHeight: 190)
            }
            .disabled(reply.isSending)
            ComposeFooter(isSending: reply.isSending, error: reply.error, send: send) {
                Button("Cancel", action: cancel)
                    .buttonStyle(.plain)
                    .font(typography.font(size: 12))
                    .foregroundStyle(theme.muted)
                    .disabled(reply.isSending)
                KeyCaps(label: "Esc")
            }
            .background(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
        }
        .foregroundStyle(theme.text)
        .background(theme.elevated, in: shape)
        .overlay { shape.strokeBorder(theme.accent.opacity(0.65)).allowsHitTesting(false) }
        // Key down only: a held Esc must cancel once, not again (or go back to the list) as it repeats.
        .onKeyPress(.escape, phases: .down) { _ in
            cancel()
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(reply.all ? "Reply all" : "Reply")
    }

    private func header(theme: MailTheme) -> some View {
        HStack(spacing: 8) {
            Image(systemName: reply.all ? "arrowshape.turn.up.left.2" : "arrowshape.turn.up.left")
                .font(typography.font(size: 12, weight: .semibold))
                .foregroundStyle(theme.accent)
                .accessibilityHidden(true)
            Text(reply.all ? "Reply all" : "Reply")
                .font(typography.font(size: 13, weight: .semibold))
            if !reply.subject.isEmpty {
                Text(reply.subject)
                    .font(typography.font(size: 12))
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            ComposeIconButton(label: "Discard reply", symbol: "trash", action: cancel)
                .disabled(reply.isSending)
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 40)
        .background(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
    }
}
