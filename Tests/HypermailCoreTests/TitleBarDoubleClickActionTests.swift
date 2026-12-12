import Foundation
import Testing

@testable import HypermailCore

@Suite("Title bar double-click action")
struct TitleBarDoubleClickActionTests {
    @Test(
        "Maps the Desktop & Dock setting",
        arguments: [
            ("Fill", TitleBarDoubleClickAction.zoom),
            ("Zoom", .zoom),
            ("Maximize", .zoom),
            ("Minimize", .minimize),
            ("None", .doNothing)
        ])
    func setting(value: String, expected: TitleBarDoubleClickAction) {
        #expect(TitleBarDoubleClickAction(setting: value, legacyMinimize: false) == expected)
        // The newer setting wins over the old flag.
        #expect(TitleBarDoubleClickAction(setting: value, legacyMinimize: true) == expected)
    }

    @Test("Falls back to the old minimize flag, then to zoom")
    func fallback() {
        #expect(TitleBarDoubleClickAction(setting: nil, legacyMinimize: true) == .minimize)
        #expect(TitleBarDoubleClickAction(setting: nil, legacyMinimize: false) == .zoom)
    }

    @Test("Reads the setting from defaults")
    func defaults() throws {
        // A suite still searches the global domain, so set the key rather than assume it's missing.
        let suite = "TitleBarDoubleClickActionTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("Minimize", forKey: TitleBarDoubleClickAction.actionDefaultsKey)
        #expect(TitleBarDoubleClickAction(defaults: defaults) == .minimize)
        defaults.set("None", forKey: TitleBarDoubleClickAction.actionDefaultsKey)
        #expect(TitleBarDoubleClickAction(defaults: defaults) == .doNothing)
    }
}
