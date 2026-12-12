# AGENTS.md

Hypermail is a native macOS Gmail client: SwiftUI, Swift 6 language mode, macOS 15+.

## Layout

- `Sources/HypermailCore`: models, Gmail API, OAuth. No SwiftUI or AppKit imports. Keep it testable.
- `Sources/Hypermail`: SwiftUI app, views, stores, Keychain and local storage.
- `Tests/HypermailCoreTests`: unit tests for Core (SwiftPM only; the Xcode project has no test target).
- `Config/`: xcconfig and Info.plist. `Google.local.xcconfig` is gitignored and holds the OAuth client ID.

## Commands

```sh
swift build                 # fast compile check
swift test                  # run Core tests
swift format lint -r Sources Tests
xcodebuild -project Hypermail.xcodeproj -scheme Hypermail -configuration Debug build
./scripts/dev-preview       # live preview with sample mail
```

Run `swift build`, `swift test`, and the `xcodebuild` build before calling a change done.

## Swift

- Swift 6 language mode with strict concurrency. Don't silence the checker with `@unchecked Sendable`, `nonisolated(unsafe)`, or `@preconcurrency` without a comment explaining why it's safe.
- Use `@Observable` for app state, not `ObservableObject`. Mark stores `@MainActor`.
- Use async/await and actors for concurrency. Don't use completion handlers, `DispatchQueue`, or `Task.detached` unless you need them.
- Prefer `struct` and `enum`. Use `final class` only for identity or shared mutable state.
- Make models `Sendable`, `Codable`, and `Hashable`/`Identifiable` where useful.
- Throw domain error enums that conform to `LocalizedError` (like `GmailError`, `OAuthError`). Don't use `try!`, force unwraps, or `fatalError` outside of truly unreachable code.
- Don't use deprecated APIs. Fix deprecation warnings when you touch the code around them.
- Keep files focused. Split a file once it passes ~400 lines, and split a view when its `body` gets hard to read.
- Mark helpers `private` by default.
- Format with `swift format` using the repo's `.swift-format` config.

## SwiftUI and macOS

- Hypermail uses one window with a custom layout and a command palette (⌘K), not a `NavigationSplitView` sidebar.
- Settings is an in-app sheet over the mailbox window, not a separate `Settings` scene window. ⌘, and the app menu's "Settings…" item open that sheet, as does `T`.
- Every command belongs in the menu bar with its shortcut shown, even if it also has a single-key shortcut or a palette entry. Use the native shortcut when one exists (⌘N, ⌘F, ⌘Z, ⌘,).
- When you add or change a shortcut, update the menu bar, the command palette, and the shortcut list in Settings together.
- Use `MailTheme` colors and `MailTypography` fonts (`typography.font(...)`). Don't hardcode colors or use `.font(.system(size:))`, which ignores the user's font size setting.
- Use SF Symbols for icons. Add accessibility labels to icon-only buttons.
- Keep views dumb: logic lives in stores or Core, not in `body`.
- Reach for AppKit (`NSViewRepresentable`, `NSApp`) only when SwiftUI can't do the job.

## Security and data

- Store tokens and secrets in the Keychain only, through the `Keychain` helper. Never in `UserDefaults`, files, or logs.
- Builds are ad-hoc signed with no team, so the data protection keychain (`kSecUseDataProtectionKeychain`) isn't available. It fails with -34018. Don't switch to it without adding a signing team and provisioning profile first.
- Never commit `Google.local.xcconfig`, `client_secret*.json`, or `credentials.json`.
- Log with `os.Logger` (subsystem = bundle ID, one category per area). Mark anything about mail, accounts, or tokens `privacy: .private`, and never log tokens at all. No `print`.
- Keep the mailbox cache encrypted at rest.
- Gmail gives a draft a new message ID on every save. Any code that merges fetched threads into `MailboxStore` must read `draftGuard.mark` before fetching and pass the result through `draftGuard.reconcile(_:since:)`, or a stale fetch brings back replaced drafts (see `DraftSyncGuard`).

## Tests

- Use Swift Testing (`import Testing`, `@Test`, `#expect`). New Core behavior gets a test.
- Don't hit the network in tests. Use fixtures and an injected `HTTPTransport`.
- Use the sample mailbox to check UI changes without a Google account.

## Git

- Small, focused commits with imperative messages ("Add unread badge to sidebar").
- Don't commit build output (`.build/`, `DerivedData/`) or `xcuserdata/`.
- SwiftPM finds source files automatically, but `Hypermail.xcodeproj` lists them by hand. When you add, rename, or delete a Swift file, update `project.pbxproj` too.
