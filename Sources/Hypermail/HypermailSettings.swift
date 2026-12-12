import SwiftUI

/// The in-app Settings pane, shown over the mailbox like the command palette: keyboard shortcut reference and
/// appearance options.
struct HypermailSettings: View {
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    @AppStorage("appearance.colorScheme") private var colorScheme: MailColorScheme = .system
    @AppStorage("appearance.fontSize") private var fontSize: MailFontSize = .medium
    @AppStorage("appearance.fontFamily") private var fontFamily: MailFontFamily = .system
    @State private var section: Pane = .commands

    private enum Pane: String, CaseIterable {
        case commands = "Commands"
        case appearance = "Appearance"

        var symbol: String {
            switch self {
            case .commands: "keyboard"
            case .appearance: "circle.lefthalf.filled"
            }
        }
    }

    private var theme: MailTheme { MailTheme(dark: scheme == .dark) }
    private var typography: MailTypography { MailTypography(size: fontSize, family: fontFamily) }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().overlay(theme.line)
            detail
        }
        .frame(width: 680, height: 520)
        .foregroundStyle(theme.text)
        .background(theme.canvas)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(theme.line) }
        .shadow(color: .black.opacity(0.16), radius: 22, y: 12)
        .accessibilityAddTraits(.isModal)
        .tint(theme.accent)
        .font(typography.bodyFont)
        .environment(\.mailTypography, typography)
        .preferredColorScheme(colorScheme.preferredScheme)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Settings")
                .font(typography.font(size: 16, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
                .accessibilityAddTraits(.isHeader)
            ForEach(Pane.allCases, id: \.self) { option in
                let isSelected = option == section
                Button {
                    section = option
                } label: {
                    Label(option.rawValue, systemImage: option.symbol)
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
    }

    private var detail: some View {
        VStack(spacing: 0) {
            HStack {
                Text(section.rawValue)
                    .font(typography.font(size: 18, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                MailIconButton(label: "Close Settings", symbol: "xmark", action: close)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 22)
            .frame(height: 54)

            Divider().overlay(theme.line)

            ScrollView {
                Group {
                    switch section {
                    case .commands: shortcutList
                    case .appearance:
                        AppearanceSettings(colorScheme: $colorScheme, fontSize: $fontSize, fontFamily: $fontFamily)
                    }
                }
                .padding(22)
            }
        }
    }

    private var shortcutList: some View {
        VStack(alignment: .leading, spacing: 22) {
            shortcutSection("Global") {
                shortcut("Command palette", "⌘K")
                shortcut(CommandTitle.done, "E", "⌘E")
                shortcut(CommandTitle.undone, "⇧E", "⇧⌘E")
                shortcut(CommandTitle.search, "/", "⌘F")
                shortcut(CommandTitle.goTo, "G", "⇧⌘G")
                shortcut(CommandTitle.settings, "T", "⌘,")
                shortcut(CommandTitle.snooze, "H", "⇧⌘H")
                shortcut(CommandTitle.readStatus, "U", "⇧⌘U")
                shortcut(CommandTitle.star, "S", "⇧⌘L")
                shortcut(CommandTitle.undo, "Z", "⌥⌘Z")
                shortcut("Refresh Gmail", "⇧⌘N")
            }
            shortcutSection("Within a thread") {
                shortcut("Navigate replies", "↑  /  ↓")
                shortcut("Expand or collapse reply", "Space")
                shortcut("Expand all replies", "X")
                shortcut("Collapse all replies", "C")
                shortcut("Next conversation", "O", "⌥⌘↓")
                shortcut("Previous conversation", "P", "⌥⌘↑")
                shortcut("Mark unread and return to inbox", "U")
                shortcut(CommandTitle.reply, "R", "⌘R")
                shortcut(CommandTitle.replyAll, "A", "⇧⌘R")
                shortcut("Back to list", "Esc", "⌘[")
            }
            shortcutSection("Writing") {
                shortcut(CommandTitle.newMessage, "N", "⌘N")
                shortcut(CommandTitle.send, "⌘↩")
                shortcut(CommandTitle.minimizeMessage, "Esc")
                shortcut(CommandTitle.cancelReply, "Esc")
            }
            shortcutSection("From a list view") {
                shortcut("Navigate conversations", "↑  /  ↓")
                shortcut("Extend selection", "⇧↑  /  ⇧↓")
                shortcut("Open conversation", "↵")
                shortcut("Select conversation", "Space")
                shortcut("Clear selection", "Esc")
                shortcut("Navigate split inboxes", "⌥⌘←  /  ⌥⌘→")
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

    private func shortcut(_ title: String, _ keys: String...) -> some View {
        HStack(spacing: 6) {
            Text(title).font(typography.font(size: 13))
            Spacer()
            ForEach(Array(keys.enumerated()), id: \.offset) { index, key in
                if index > 0 {
                    Text("or").font(typography.font(size: 11)).foregroundStyle(theme.muted)
                }
                KeyCaps(label: key)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(keys.joined(separator: " or "))
    }
}
