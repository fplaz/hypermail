import SwiftUI

#if SWIFT_PACKAGE
import HypermailCore
#endif

/// The in-app Settings pane, shown over the mailbox like the command palette: the signed-in account, keyboard
/// shortcut reference, and appearance options.
struct HypermailSettings: View {
    let store: MailboxStore
    /// True while the window's sign-out confirmation is up, so the panel can take focus back if it's canceled.
    let isConfirmingSignOut: Bool
    let close: () -> Void
    let signOut: () -> Void
    let exitSample: () -> Void
    @Environment(\.colorScheme) private var scheme
    @AppStorage("appearance.colorScheme") private var colorScheme: MailColorScheme = .system
    @AppStorage("appearance.fontSize") private var fontSize: MailFontSize = .medium
    @AppStorage("appearance.fontFamily") private var fontFamily: MailFontFamily = .system
    @State private var section: Pane = .commands
    @FocusState private var panelFocused: Bool

    private enum Pane: String, CaseIterable {
        case account = "Account"
        case appearance = "Appearance"
        case commands = "Commands"

        var symbol: String {
            switch self {
            case .account: "person.crop.circle"
            case .commands: "keyboard"
            case .appearance: "circle.lefthalf.filled"
            }
        }

        /// The digit key that jumps to this section: 1 for the first, 2 for the second, and so on.
        var number: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }

        /// The section a digit key jumps to, if any.
        init?(digit: String) {
            guard let number = Int(digit), Self.allCases.indices.contains(number - 1) else { return nil }
            self = Self.allCases[number - 1]
        }

        /// The key range shown in the shortcut list, like "1–2".
        static var digitRange: String { allCases.count > 1 ? "1–\(allCases.count)" : "1" }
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
        .focusable()
        .focusEffectDisabled()
        .focused($panelFocused)
        .onKeyPress(phases: .down) { jumpToSection($0) }
        .onAppear { panelFocused = true }
        .onChange(of: isConfirmingSignOut) { _, confirming in
            if !confirming { panelFocused = true }
        }
    }

    /// Switches section on a bare digit key. Only runs while the panel itself has focus, so a focused text
    /// field or control inside Settings keeps its digits.
    private func jumpToSection(_ press: KeyPress) -> KeyPress.Result {
        guard panelFocused, press.modifiers.isDisjoint(with: [.command, .option, .control, .shift]),
            let pane = Pane(digit: press.characters)
        else { return .ignored }
        section = pane
        return .handled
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
                    HStack(spacing: 6) {
                        Label(option.rawValue, systemImage: option.symbol)
                            .font(typography.font(size: 13, weight: isSelected ? .semibold : .regular))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        KeyCaps(label: "\(option.number)")
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(isSelected ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityHint("Press \(option.number) to show")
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
                    case .account: AccountSettings(store: store, signOut: signOut, exitSample: exitSample)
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
                shortcut(CommandTitle.label, "L")
                shortcut(CommandTitle.goToLabel, "⇧L")
                shortcut(CommandTitle.undo, "Z", "⌥⌘Z")
                shortcut("Refresh Gmail", "⇧⌘N")
            }
            shortcutSection("Within a thread") {
                shortcut("Navigate replies", "↑  /  ↓")
                shortcut("Expand or collapse reply", "Space")
                shortcut("Expand or collapse all replies", "X")
                shortcut("Next conversation", "N", "⌥⌘↓")
                shortcut("Previous conversation", "P", "⌥⌘↑")
                shortcut("Mark unread and return to inbox", "U")
                shortcut(CommandTitle.reply, "R", "⌘R")
                shortcut(CommandTitle.replyAll, "A", "⇧⌘R")
                shortcut("Back to list", "Esc", "⌘[")
            }
            shortcutSection("Writing") {
                shortcut(CommandTitle.newMessage, "C", "⌘N")
                shortcut(CommandTitle.send, "⌘↩")
                shortcut(CommandTitle.closeMessage, "Esc")
                shortcut(CommandTitle.closeReply, "Esc")
                shortcut(CommandTitle.discardDrafts, "D")
            }
            shortcutSection(CommandTitle.settings) {
                shortcut("Jump to section", Pane.digitRange)
                shortcut("Close settings", "Esc")
            }
            shortcutSection("From a list view") {
                shortcut("Navigate conversations", "↑  /  ↓")
                shortcut("Extend selection", "⇧↑  /  ⇧↓")
                shortcut("Open conversation", "↵")
                shortcut("Select conversation", "Space")
                shortcut("Clear selection", "Esc")
                shortcut("Navigate split inboxes", "⌥⌘←  /  ⌥⌘→")
                shortcut("Jump to split inbox", Self.splitShortcutRange)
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

    /// "⌘1–⌘N" for however many split inboxes have a ⌘-number shortcut.
    private static var splitShortcutRange: String {
        let last = InboxSplit.allCases.compactMap(\.shortcutNumber).max() ?? 1
        return last > 1 ? "⌘1–⌘\(last)" : "⌘1"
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
