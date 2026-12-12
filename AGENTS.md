# AGENTS.md

Hypermail is a native macOS Gmail client: SwiftUI, Swift 6 toolchain (Swift 5 language mode), macOS 15+.

## Layout

- `Sources/HypermailCore`: models, Gmail API, OAuth. No SwiftUI or AppKit imports. Keep it testable.
- `Sources/Hypermail`: SwiftUI app, views, stores, Keychain and local storage.
- `Tests/HypermailCoreTests`: unit tests for Core.
- `Config/`: xcconfig and Info.plist. `Google.local.xcconfig` is gitignored and holds the OAuth client ID.

## Commands

```sh
swift build                 # fast compile check
swift test                  # run Core tests
xcodebuild -project Hypermail.xcodeproj -scheme Hypermail -configuration Debug build
./scripts/dev-preview       # live preview with sample mail
```

Run `swift build` and `swift test` before calling a change done.

## Swift

- Use `@Observable` for app state, not `ObservableObject`. Mark UI-facing types `@MainActor`.
- Use async/await and actors for concurrency. Don't use completion handlers, `DispatchQueue`, or `Task.detached` unless you need them.
- Prefer `struct` and `enum`. Use `final class` only for identity or shared mutable state.
- Make models `Sendable`, `Codable`, and `Hashable`/`Identifiable` where useful.
- Throw typed errors. Don't use `try!`, force unwraps, or `fatalError` outside of truly unreachable code.
- Keep files focused and short. Split a view when its `body` gets hard to read.
- Mark helpers `private` by default.

## SwiftUI and macOS

- Follow macOS conventions: menu bar commands (`.commands`), keyboard shortcuts, `Settings` scene, toolbar, sidebar with `NavigationSplitView`.
- Every action should have a keyboard shortcut or menu item. Use the native shortcut when one exists (⌘N, ⌘F, ⌘Z, ⌘,).
- Use system colors, SF Symbols, and semantic fonts so light/dark mode and accessibility work for free.
- Add accessibility labels to icon-only buttons.
- Keep views dumb: logic lives in stores or Core, not in `body`.
- Reach for AppKit (`NSViewRepresentable`) only when SwiftUI can't do the job.

## Security and data

- Store tokens and secrets in the Keychain only. Never in `UserDefaults`, files, or logs.
- Never commit `Google.local.xcconfig`, `client_secret*.json`, or `credentials.json`.
- Don't log email content, addresses, or tokens.
- Keep the mailbox cache encrypted at rest.

## Tests

- Test Core logic (parsing, mailbox rules, OAuth) with XCTest. New Core behavior gets a test.
- Don't hit the network in tests. Use fixtures and injected `URLSession`/protocols.
- Use the sample mailbox to check UI changes without a Google account.

## Git

- Small, focused commits with imperative messages ("Add unread badge to sidebar").
- Don't commit build output (`.build/`, `DerivedData/`) or `xcuserdata/`.
- SwiftPM finds source files automatically, but `Hypermail.xcodeproj` lists them by hand. When you add, rename, or delete a Swift file, update `project.pbxproj` too.
