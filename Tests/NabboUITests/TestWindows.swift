import AppKit
import Testing

nonisolated let visibleTestWindows = ProcessInfo.processInfo.environment["NABBO_VISIBLE_TESTS"] == "1"

extension NSWindow {
    /// Keep SwiftUI's layout and scrolling active without covering the desktop or intercepting clicks.
    func showForTest() {
        if !visibleTestWindows {
            animationBehavior = .none
            hasShadow = false
            alphaValue = 0
            ignoresMouseEvents = true
        }
        orderFront(nil)
        if !visibleTestWindows {
            #expect(!isKeyWindow && alphaValue == 0 && ignoresMouseEvents)
        }
    }
}
