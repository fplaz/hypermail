import SwiftUI

/// The floating New Message pane, anchored to the bottom-right corner of the window.
struct ComposePane: View {
    @Binding var message: ComposeStore.Message
    let saveStatus: DraftSaveStatus?
    /// The space the pane can grow into: the window minus its toolbar and status bar.
    let available: CGSize
    let focus: FocusState<HypermailWindow.Focus?>.Binding
    let requestFocus: (HypermailWindow.Focus) -> Void
    let minimize: () -> Void
    let restore: () -> Void
    let toggleExpanded: () -> Void
    /// The X button: closes the pane and keeps the draft. An empty message closes without one.
    let close: () -> Void
    /// Esc: an empty draft just closes, and one with content asks whether to save it.
    let escape: () -> Void
    let discard: () -> Void
    let send: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTypography) private var typography

    static let margin: CGFloat = 16
    private static let titleHeight: CGFloat = 36
    /// Normal mode's size when the window has room for it.
    private static let normalSize = CGSize(width: 572, height: 494)

    private var size: CGSize {
        let width = max(260, available.width - 2 * Self.margin)
        let height = max(Self.titleHeight, available.height - Self.margin)
        switch message.mode {
        case .minimized: return CGSize(width: min(300, width), height: Self.titleHeight)
        case .normal:
            return CGSize(width: min(Self.normalSize.width, width), height: min(Self.normalSize.height, height))
        case .expanded: return CGSize(width: min(1080, width), height: height)
        }
    }

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        let shape = RoundedRectangle(cornerRadius: 10)
        VStack(spacing: 0) {
            titleBar(theme: theme)
            if message.mode != .minimized {
                editor(theme: theme)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .foregroundStyle(theme.text)
        .background(theme.elevated, in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(theme.line).allowsHitTesting(false) }
        .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.18), radius: 20, y: 8)
        .onKeyPress(.escape, phases: .down) { _ in
            // Esc closes: an empty draft just closes, one with content asks whether to save it.
            guard message.mode != .minimized else { return .ignored }
            escape()
            return .handled
        }
        .animation(.snappy(duration: 0.18), value: message.mode)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("New message")
    }

    private func titleBar(theme: MailTheme) -> some View {
        let minimized = message.mode == .minimized
        let subject = message.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(spacing: 2) {
            Button(action: minimized ? restore : minimize) {
                HStack(spacing: 7) {
                    if message.isSending { ProgressView().controlSize(.mini) }
                    Text(subject.isEmpty ? "New Message" : subject)
                        .font(typography.font(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(subject.isEmpty ? "New Message" : subject)
            .accessibilityHint(minimized ? "Restore the message" : "Minimize the message")
            ComposeIconButton(
                label: minimized ? "Restore" : "Minimize", symbol: minimized ? "chevron.up" : "minus",
                action: minimized ? restore : minimize)
            ComposeIconButton(
                label: message.mode == .expanded ? "Collapse" : "Expand",
                symbol: message.mode == .expanded
                    ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                action: toggleExpanded)
            ComposeIconButton(label: "Close (saves draft)", symbol: "xmark", action: close)
                .disabled(message.isSending)
        }
        .padding(.leading, 14)
        .padding(.trailing, 7)
        .frame(height: Self.titleHeight)
        .background(theme.selected)
        .background(alignment: .bottom) {
            if !minimized { Rectangle().fill(theme.line).frame(height: 1) }
        }
    }

    private func editor(theme: MailTheme) -> some View {
        let showsCopies = message.showsCopies || !message.cc.isEmpty || !message.bcc.isEmpty
        return VStack(spacing: 0) {
            Group {
                ComposeFieldRow(
                    label: "To", text: $message.to, prompt: "Recipients", field: .compose(.to), focus: focus
                ) {
                    if !showsCopies {
                        Button("Cc Bcc") {
                            message.showsCopies = true
                            requestFocus(.compose(.cc))
                        }
                        .buttonStyle(.plain)
                        .font(typography.font(size: 12))
                        .foregroundStyle(theme.muted)
                        .help("Add Cc and Bcc recipients")
                    }
                }
                if showsCopies {
                    ComposeFieldRow(label: "Cc", text: $message.cc, prompt: "", field: .compose(.cc), focus: focus)
                    ComposeFieldRow(label: "Bcc", text: $message.bcc, prompt: "", field: .compose(.bcc), focus: focus)
                }
                ComposeFieldRow(
                    label: "", text: $message.subject, prompt: "Subject", field: .compose(.subject), focus: focus)
                ComposeBodyEditor(text: $message.body, prompt: "Message", field: .compose(.body), focus: focus)
                    .frame(maxHeight: .infinity)
            }
            .disabled(message.isSending)
            ComposeFooter(
                isSending: message.isSending, error: message.error, saveStatus: saveStatus, send: send
            ) {
                ComposeIconButton(label: "Discard draft", symbol: "trash", action: discard)
                    .disabled(message.isSending)
            }
            .background(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
        }
    }
}
