import AppKit
import SwiftUI

#if SWIFT_PACKAGE
import HypermailCore
#endif

// The window uses `.hiddenTitleBar`, which makes AppKit's title bar transparent. A transparent title bar still
// drags the window, but it ignores double-clicks, so these views do what a native title bar would.

/// An empty area that acts as title bar: dragging moves the window, and double-clicking zooms or minimizes it as the
/// user's Desktop & Dock setting says. Put it behind header content so buttons keep their own clicks.
struct WindowTitleBarArea: View {
    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: performTitleBarDoubleClick)
            .gesture(WindowDragGesture())
            // Lets an inactive window be dragged in one go, like a native title bar.
            .allowsWindowActivationEvents(true)
            .accessibilityHidden(true)
    }
}

/// Covers the strip at the top of the window that holds the traffic lights. SwiftUI lays content out below it,
/// so without this the strip only gets AppKit's transparent title bar.
struct WindowTitleBarStrip: View {
    var body: some View {
        Color.clear.frame(height: 0)
            .background { WindowTitleBarArea().ignoresSafeArea(edges: .top) }
            .frame(maxHeight: .infinity, alignment: .top)
    }
}

@MainActor
private func performTitleBarDoubleClick() {
    guard let window = NSApp.keyWindow else { return }
    switch TitleBarDoubleClickAction(defaults: .standard) {
    case .zoom: window.performZoom(nil)
    case .minimize: window.performMiniaturize(nil)
    case .doNothing: break
    }
}
