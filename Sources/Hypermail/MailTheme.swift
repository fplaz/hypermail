#if os(macOS)
import SwiftUI

struct MailTheme {
    let dark: Bool

    var canvas: Color { color(0xf8f7f4, 0x201f1d) }
    var elevated: Color { color(0xfffefa, 0x282724) }
    var text: Color { color(0x23241f, 0xf0ede6) }
    var muted: Color { color(0x66635b, 0xb6b1a6) }
    var subdued: Color { color(0x6f6b62, 0xa7a094) }
    var line: Color { color(0xe6e2d9, 0x393631) }
    var accent: Color { color(0xa0442d, 0xf09b82) }
    var accentBackground: Color { color(0xf3e5df, 0x4d3028) }
    var selected: Color { color(0xf0ede6, 0x34312b) }

    private func color(_ light: UInt32, _ darkValue: UInt32) -> Color {
        let value = dark ? darkValue : light
        return Color(red: Double((value >> 16) & 255) / 255,
                     green: Double((value >> 8) & 255) / 255,
                     blue: Double(value & 255) / 255)
    }
}

struct KeyCaps: View {
    let label: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        Text(label)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(theme.muted)
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(theme.elevated, in: RoundedRectangle(cornerRadius: 4))
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(theme.line) }
            .accessibilityHidden(true)
    }
}

struct MailIconButton: View {
    let label: String
    let symbol: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 32, height: 30)
                .background(theme.elevated, in: RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(theme.line) }
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.text)
        .help(label)
        .accessibilityLabel(label)
    }
}

struct MailEmptyState: View {
    let symbol: String
    let title: String
    let detail: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(theme.accent)
                .frame(width: 42, height: 42)
                .background(theme.accentBackground, in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            Text(title).font(.system(size: 19, weight: .semibold)).foregroundStyle(theme.text)
            Text(detail).font(.system(size: 13)).foregroundStyle(theme.muted)
                .multilineTextAlignment(.center).frame(maxWidth: 320)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
#endif
