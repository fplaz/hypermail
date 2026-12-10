#if os(macOS)
import SwiftUI
#if SWIFT_PACKAGE
import HypermailCore
#endif

@main
@MainActor
struct HypermailApp: App {
    @State private var mailbox = MailboxStore(isSamplePreview: Bundle.main.bundleIdentifier == "com.hypermail.preview")

    var body: some Scene {
        Window(mailbox.isSamplePreview ? "Hypermail Preview" : "Hypermail", id: "mailbox") {
            HypermailWindow(store: mailbox)
                .frame(minWidth: 680, minHeight: 520)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1000, height: 700)
        .commands {
            CommandMenu("Mailbox") {
                Button("Refresh Gmail") { Task { await mailbox.refresh() } }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(mailbox.credentials == nil || mailbox.isSyncing)
                Button("Mark Done") { mailbox.triage(.done) }
                    .disabled(!mailbox.canPerform(.done))
                Button("Mark Not Done") { mailbox.triage(.notDone) }
                    .disabled(!mailbox.canPerform(.notDone))
                Button("Toggle Read Status") { mailbox.triage(.toggleUnread) }
                    .disabled(!mailbox.canPerform(.toggleUnread))
                Button("Undo Triage") { mailbox.undo() }
                    .disabled(!mailbox.canUndo)
            }
        }
    }
}
#else
import Foundation

@main
struct HypermailApp {
    static func main() {
        print("Hypermail’s desktop window runs on macOS 15 or later.")
    }
}
#endif
