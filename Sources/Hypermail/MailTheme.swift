import AppKit
import SwiftUI

enum MailColorScheme: String, CaseIterable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    /// Applies the scheme to the whole app: windows, sheets, overlays and menus.
    ///
    /// This uses `NSApp.appearance` rather than `.preferredColorScheme`, because on macOS
    /// `.preferredColorScheme(nil)` never clears the appearance an earlier `.light` or `.dark` forced on the
    /// window, so "System" would stay stuck on the last explicit choice. A nil app appearance follows the
    /// system setting live.
    @MainActor
    func apply() {
        NSApp.appearance =
            switch self {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
    }
}

enum MailFontSize: String, CaseIterable {
    case small = "Small"
    case medium = "Medium"
    case large = "Large"

    var scale: CGFloat {
        switch self {
        case .small: 0.9
        case .medium: 1
        case .large: 1.2
        }
    }
}

enum MailFontFamily: String, CaseIterable {
    case system = "System"
    case avenir = "Avenir Next"
    case georgia = "Georgia"
    case menlo = "Menlo"
}

struct MailTypography {
    var size: MailFontSize = .medium
    var family: MailFontFamily = .system

    var bodyFont: Font? {
        size == .medium && family == .system ? nil : font(size: 13)
    }

    func font(size points: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        let scaledSize = points * size.scale
        if family == .system || design == .monospaced {
            return .system(size: scaledSize, weight: weight, design: design)
        }
        return .custom(family.rawValue, fixedSize: scaledSize).weight(weight)
    }
}

private struct MailTypographyKey: EnvironmentKey {
    static let defaultValue = MailTypography()
}

extension EnvironmentValues {
    var mailTypography: MailTypography {
        get { self[MailTypographyKey.self] }
        set { self[MailTypographyKey.self] = newValue }
    }
}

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
        return Color(
            red: Double((value >> 16) & 255) / 255,
            green: Double((value >> 8) & 255) / 255,
            blue: Double(value & 255) / 255)
    }
}

struct AppearanceSettings: View {
    @Binding var colorScheme: MailColorScheme
    @Binding var fontSize: MailFontSize
    @Binding var fontFamily: MailFontFamily
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTypography) private var typography

    private var theme: MailTheme { MailTheme(dark: scheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("Color Scheme") {
                HStack(spacing: 8) {
                    ForEach(MailColorScheme.allCases, id: \.self) { option in
                        let selected = colorScheme == option
                        Button {
                            colorScheme = option
                        } label: {
                            VStack(spacing: 7) {
                                MailSchemePreview(option: option)
                                Text(option.rawValue)
                                    .font(typography.font(size: 12, weight: selected ? .semibold : .regular))
                            }
                            .padding(7)
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(AppearanceCardStyle(theme: theme, selected: selected))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }

            section("Font Size") {
                HStack(spacing: 8) {
                    ForEach(MailFontSize.allCases, id: \.self) { option in
                        let selected = fontSize == option
                        Button {
                            fontSize = option
                        } label: {
                            HStack(spacing: 8) {
                                Text("A")
                                    .font(
                                        MailTypography(size: option, family: fontFamily).font(
                                            size: 19, weight: .semibold)
                                    )
                                    .accessibilityHidden(true)
                                Text(option.rawValue)
                                    .font(typography.font(size: 12, weight: selected ? .semibold : .regular))
                            }
                            .frame(maxWidth: .infinity, minHeight: 39)
                        }
                        .buttonStyle(AppearanceCardStyle(theme: theme, selected: selected))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }

            section("Typography") {
                VStack(spacing: 2) {
                    ForEach(MailFontFamily.allCases, id: \.self) { option in
                        let selected = fontFamily == option
                        Button {
                            fontFamily = option
                        } label: {
                            HStack {
                                Text(option.rawValue)
                                    .font(MailTypography(size: fontSize, family: option).font(size: 13))
                                Spacer()
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(typography.font(size: 11, weight: .semibold))
                                        .foregroundStyle(theme.accent)
                                        .accessibilityHidden(true)
                                }
                            }
                            .padding(.horizontal, 9)
                            .frame(minHeight: 28)
                            .background(selected ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: 5))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(4)
                .background(theme.elevated, in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line).allowsHitTesting(false) }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(typography.font(size: 13, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

private struct AppearanceCardStyle: ButtonStyle {
    let theme: MailTheme
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        configuration.label
            .foregroundStyle(selected ? theme.text : theme.muted)
            .background(selected || configuration.isPressed ? theme.selected : theme.elevated, in: shape)
            .overlay { shape.strokeBorder(selected ? theme.accent : theme.line).allowsHitTesting(false) }
            .contentShape(shape)
    }
}

private struct MailSchemePreview: View {
    let option: MailColorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5)
        GeometryReader { geometry in
            inbox(theme: MailTheme(dark: option != .light))
                .overlay {
                    if option == .system {
                        inbox(theme: MailTheme(dark: false))
                            .mask(alignment: .leading) { Rectangle().frame(width: geometry.size.width / 2) }
                    }
                }
        }
        .frame(height: 70)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.black.opacity(0.13)).allowsHitTesting(false) }
        .accessibilityHidden(true)
    }

    private func inbox(theme: MailTheme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(theme.accentBackground)
                    .overlay {
                        Image(systemName: "envelope")
                            .font(.system(size: 5, weight: .semibold))
                            .foregroundStyle(theme.accent)
                    }
                    .frame(width: 9, height: 9)
                Capsule().fill(theme.text.opacity(0.55)).frame(width: 22, height: 3)
                Spacer()
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(theme.line)
                    .frame(width: 16, height: 8)
            }
            .padding(.horizontal, 6)
            .frame(height: 17)
            .background(theme.elevated)

            HStack(spacing: 5) {
                Capsule().fill(theme.accent).frame(width: 18, height: 2)
                Capsule().fill(theme.subdued.opacity(0.38)).frame(width: 12, height: 2)
            }
            .padding(.horizontal, 6)
            .frame(height: 12)

            ForEach(0..<3) { index in
                HStack(spacing: 5) {
                    Circle()
                        .fill(index == 0 ? theme.accent : theme.line)
                        .frame(width: 3, height: 3)
                    Capsule().fill(theme.text.opacity(0.4)).frame(width: 19, height: 2)
                    Capsule().fill(theme.text.opacity(0.25)).frame(height: 2)
                    Capsule().fill(theme.subdued.opacity(0.34)).frame(width: 10, height: 2)
                }
                .padding(.horizontal, 4)
                .frame(height: 10)
                .background(index == 0 ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: 2))
                .padding(.horizontal, 3)
            }
            Spacer(minLength: 0)
        }
        .background(theme.canvas)
    }
}

struct KeyCaps: View {
    let label: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTypography) private var typography

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        Text(label)
            .font(typography.font(size: 10, weight: .medium, design: .monospaced))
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
    @Environment(\.mailTypography) private var typography

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        Button(action: action) {
            Image(systemName: symbol)
                .font(typography.font(size: 13, weight: .medium))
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
    @Environment(\.mailTypography) private var typography

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(typography.font(size: 18, weight: .medium))
                .foregroundStyle(theme.accent)
                .frame(width: 42, height: 42)
                .background(theme.accentBackground, in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            Text(title).font(typography.font(size: 19, weight: .semibold)).foregroundStyle(theme.text)
            Text(detail).font(typography.font(size: 13)).foregroundStyle(theme.muted)
                .multilineTextAlignment(.center).frame(maxWidth: 320)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Dims the window behind a modal panel (the command palette and Settings). Clicking it dismisses the panel.
struct MailModalBackdrop: View {
    let dismiss: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Color.black.opacity(scheme == .dark ? 0.50 : 0.19)
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture(perform: dismiss)
            .accessibilityHidden(true)
    }
}

extension Animation {
    /// How modal panels (the command palette and Settings) come and go.
    static let mailModal = Animation.spring(duration: 0.28, bounce: 0.16)
}

extension AnyTransition {
    /// Modal panels grow in slightly while fading, the way a sheet appears.
    static var mailModalPanel: AnyTransition { .scale(scale: 0.94).combined(with: .opacity) }
}
