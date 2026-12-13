import SwiftUI

#if SWIFT_PACKAGE
import HypermailCore
#endif

/// The Account section of Settings: who is signed in, and the way to sign out (or leave the sample inbox).
struct AccountSettings: View {
    let store: MailboxStore
    /// Asks the window to confirm signing out.
    let signOut: () -> Void
    let exitSample: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTypography) private var typography

    private var theme: MailTheme { MailTheme(dark: scheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let account = store.account {
                summary(account)
                if store.isDemo {
                    note("This is the sample inbox. No Google account is connected.")
                } else if store.isMissingProfile {
                    note("Sign out and sign in again to show your name and photo.")
                }
                actions
            } else {
                note("You’re not signed in. Close Settings to sign in with Google.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func summary(_ account: MailAccount) -> some View {
        // Without a name, the address is the headline.
        let named = account.name != nil
        return HStack(spacing: 14) {
            AccountAvatar(account: account, size: 56)
            VStack(alignment: .leading, spacing: 3) {
                if let name = account.name {
                    Text(name)
                        .font(typography.font(size: 16, weight: .semibold))
                        .lineLimit(1)
                }
                Text(account.email)
                    .font(typography.font(size: named ? 13 : 15, weight: named ? .regular : .medium))
                    .foregroundStyle(named ? theme.muted : theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(theme.elevated, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line).allowsHitTesting(false) }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var actions: some View {
        if store.isDemo {
            Button("Exit Sample Inbox", action: exitSample)
                .disabled(!store.canExitSample)
                .help(store.isSamplePreview ? "The preview always shows the sample inbox." : "")
        } else {
            Button("Sign Out…", role: .destructive, action: signOut)
                .disabled(!store.canSignOut)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(typography.font(size: 12))
            .foregroundStyle(theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A round account photo, with the account's initials on a theme color while it loads or if there is none.
struct AccountAvatar: View {
    let account: MailAccount
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.mailTypography) private var typography

    var body: some View {
        let theme = MailTheme(dark: scheme == .dark)
        AsyncImage(url: account.picture(pixels: Int((size * displayScale).rounded(.up)))) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Text(account.initials)
                    .font(typography.font(size: size * 0.36, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.accentBackground)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay { Circle().strokeBorder(theme.line) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Account picture for \(account.name ?? account.email)")
        .accessibilityAddTraits(.isImage)
    }
}
