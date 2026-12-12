import SwiftUI

/// A labeled single-line field in the compose pane or the inline reply.
struct ComposeFieldRow<Trailing: View>: View {
    let label: String
    @Binding var text: String
    let prompt: String
    let field: HypermailWindow.Focus
    let focus: FocusState<HypermailWindow.Focus?>.Binding
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTypography) private var typography

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        HStack(spacing: 8) {
            if !label.isEmpty {
                Text(label)
                    .font(typography.font(size: 12))
                    .foregroundStyle(theme.muted)
                    .frame(minWidth: 26, alignment: .leading)
                    .accessibilityHidden(true)
            }
            TextField(label.isEmpty ? prompt : label, text: $text, prompt: Text(prompt).foregroundStyle(theme.muted))
                .textFieldStyle(.plain)
                .font(typography.font(size: 13))
                .foregroundStyle(theme.text)
                .focused(focus, equals: field)
            trailing()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 34)
        .background(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
    }
}

extension ComposeFieldRow where Trailing == EmptyView {
    init(
        label: String, text: Binding<String>, prompt: String, field: HypermailWindow.Focus,
        focus: FocusState<HypermailWindow.Focus?>.Binding
    ) {
        self.init(label: label, text: text, prompt: prompt, field: field, focus: focus) { EmptyView() }
    }
}

/// The plain-text body editor, with a placeholder while it's empty.
struct ComposeBodyEditor: View {
    @Binding var text: String
    let prompt: String
    let field: HypermailWindow.Focus
    let focus: FocusState<HypermailWindow.Focus?>.Binding
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTypography) private var typography

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        TextEditor(text: $text)
            .font(typography.font(size: 14))
            .foregroundStyle(theme.text)
            .scrollContentBackground(.hidden)
            .lineSpacing(3)
            .focused(focus, equals: field)
            .accessibilityLabel(prompt)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(prompt)
                        .font(typography.font(size: 14))
                        .foregroundStyle(theme.muted)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 10)
    }
}

/// The Send button, its shortcut, the last send error, and whether the draft is saved.
struct ComposeFooter<Trailing: View>: View {
    let isSending: Bool
    let error: String?
    let saveStatus: DraftSaveStatus?
    let send: () -> Void
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTypography) private var typography

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        HStack(spacing: 8) {
            Button(action: send) {
                HStack(spacing: 6) {
                    if isSending { ProgressView().controlSize(.mini) }
                    Text(isSending ? "Sending…" : "Send").font(typography.font(size: 13, weight: .semibold))
                }
                .padding(.horizontal, 4)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isSending)
            .help("Send (⌘↩)")
            KeyCaps(label: "⌘↩")
            if let error {
                Text(error)
                    .font(typography.font(size: 12))
                    .foregroundStyle(theme.accent)
                    .lineLimit(2)
                    .accessibilityLabel("Couldn’t send: \(error)")
            } else if !isSending, let saveStatus {
                saveLabel(saveStatus, theme: theme)
            }
            Spacer(minLength: 4)
            trailing()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
    }

    private func saveLabel(_ status: DraftSaveStatus, theme: MailTheme) -> some View {
        let text: String
        switch status {
        case .saving: text = "Saving…"
        case .saved: text = "Draft saved"
        case .failed(let detail): text = "Couldn’t save draft. \(detail)"
        }
        let failed = if case .failed = status { true } else { false }
        return Text(text)
            .font(typography.font(size: 12))
            .foregroundStyle(failed ? theme.accent : theme.muted)
            .lineLimit(2)
            .help(text)
    }
}

/// A small borderless icon button for compose title bars.
struct ComposeIconButton: View {
    let label: String
    let symbol: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTypography) private var typography
    @State private var hovering = false

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        Button(action: action) {
            Image(systemName: symbol)
                .font(typography.font(size: 11, weight: .semibold))
                .foregroundStyle(hovering ? theme.text : theme.muted)
                .frame(width: 24, height: 24)
                .background(hovering ? theme.line : .clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

extension ComposeStore {
    /// A binding to the pane's draft that can't trap once the draft is gone. SwiftUI updates a view's bindings one
    /// more time while removing it, so after the draft closes this reads the last value and ignores writes.
    func binding(for draft: Message) -> Binding<Message> {
        Binding(
            get: { self.message?.id == draft.id ? self.message ?? draft : draft },
            set: { new in self.updateMessage(draft.id) { $0 = new } })
    }

    /// A binding to an inline reply that can't trap once the reply is gone. See `binding(for:)` for messages.
    func binding(for draft: Reply) -> Binding<Reply> {
        Binding(
            get: {
                guard let current = self.replies[draft.threadID], current.id == draft.id else { return draft }
                return current
            },
            set: { new in self.updateReply(draft) { $0 = new } })
    }
}
