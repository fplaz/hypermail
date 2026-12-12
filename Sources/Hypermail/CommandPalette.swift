import SwiftUI

struct PaletteCommand {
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

/// A highlighted row shared by the command palette and the snooze dialog.
struct MailMenuOption<Trailing: View>: View {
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
            if inside { hovered = index } else if hovered == index { hovered = nil }
        }
        .accessibilityAddTraits(index == selected ? .isSelected : [])
    }
}

struct CommandPalette: View {
    let commands: [PaletteCommand]
    let kind: HypermailWindow.Palette
    /// Room below the palette's top edge. The commands list grows to show every command and only scrolls past this.
    let availableHeight: CGFloat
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
                        .font(typography.font(size: 14, weight: .medium))
                        .foregroundStyle(theme.accent)
                    TextField("Find a mailbox", text: $query)
                        .textFieldStyle(.plain)
                        .font(typography.font(size: 16))
                        .focused($focus, equals: .palette)
                        .onSubmit(runSelected)
                        .onKeyPress(.downArrow) {
                            step(1)
                            return .handled
                        }
                        .onKeyPress(.upArrow) {
                            step(-1)
                            return .handled
                        }
                        .onKeyPress(.escape) {
                            dismiss()
                            return .handled
                        }
                }
                .padding(15)
                Rectangle().fill(theme.line).frame(height: 1)
                options(theme: theme)
            } else {
                options(theme: theme)
                    .focusable()
                    .focusEffectDisabled()
                    .focused($focus, equals: .palette)
                    .onKeyPress(.downArrow) {
                        step(1)
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        step(-1)
                        return .handled
                    }
                    .onKeyPress(.return) {
                        runSelected()
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        dismiss()
                        return .handled
                    }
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
                            MailMenuOption(
                                index: index, title: command.title, icon: command.icon,
                                selected: selected, hovered: $hovered, action: { run(command) }
                            ) {
                                if let key = command.key { KeyCaps(label: key) }
                            }
                        }
                    }
                    .padding(6)
                }
                .frame(height: listHeight(rows: items.count))
                .onChange(of: selected) { _, index in proxy.scrollTo(index) }
                .onChange(of: query) { _, _ in proxy.scrollTo(0, anchor: .top) }
            }
        }
    }

    /// Commands show in full; mailboxes (which can include many labels) show 9 rows and scroll.
    /// Either way, the list never runs past the window.
    private func listHeight(rows: Int) -> CGFloat {
        let shown = kind == .destinations ? min(rows, 9) : rows
        let content = CGFloat(shown) * (mailMenuOptionHeight + 1) + 11
        let header: CGFloat = kind == .destinations ? 52 : 0
        return max(mailMenuOptionHeight * 3, min(content, availableHeight - header))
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
