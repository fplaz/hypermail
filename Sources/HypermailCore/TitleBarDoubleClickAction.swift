import Foundation

/// What double-clicking a window's title bar does, per the user's "Double-click a window's title bar to" setting
/// in System Settings → Desktop & Dock.
public enum TitleBarDoubleClickAction: Sendable, Hashable {
    case zoom
    case minimize
    case doNothing

    /// The global default that holds the setting: "Fill", "Zoom" (or the older "Maximize"), "Minimize", or "None".
    public static let actionDefaultsKey = "AppleActionOnDoubleClick"
    /// The older flag that macOS used before `AppleActionOnDoubleClick` existed.
    public static let legacyMinimizeDefaultsKey = "AppleMiniaturizeOnDoubleClick"

    /// Reads the action from the user's defaults. "Fill" maps to `zoom`: AppKit has no public API to fill, and zooming
    /// a window with no maximum size fills the display too.
    public init(defaults: UserDefaults) {
        self.init(
            setting: defaults.string(forKey: Self.actionDefaultsKey),
            legacyMinimize: defaults.bool(forKey: Self.legacyMinimizeDefaultsKey))
    }

    init(setting: String?, legacyMinimize: Bool) {
        switch setting {
        case "Minimize": self = .minimize
        case "None": self = .doNothing
        case nil: self = legacyMinimize ? .minimize : .zoom
        default: self = .zoom
        }
    }
}
