import AppKit

/// Opens and closes the menu bar popover for a press through Accessibility, such as VoiceOver's.
///
/// On macOS 27, SwiftUI's `.window` menu bar style opens the popover only when the menu bar starts a session for it.
/// A click starts that session, but a press runs the button's action, and SwiftUI sets none.
/// AppKit has no public way to start a session, so this uses AppKit's own request and does nothing if it is gone.
@available(macOS 27.0, *)
@MainActor
final class MenuBarPress: NSObject {
    static let itemSelector = NSSelectorFromString("_statusItem")  // Not interface text
    static let requestSelector = NSSelectorFromString("_requestExpandedInterfaceSession")  // Not interface text

    /// SwiftUI does not hand out its status item, so this looks for the button in the app's windows.
    func attach() {
        let button = NSApp.windows.lazy.compactMap { $0.contentView.flatMap(Self.button) }.first
        guard let button, button.action == nil else { return }
        button.target = self
        button.action = #selector(press)
    }

    private static func button(in view: NSView) -> NSStatusBarButton? {
        view as? NSStatusBarButton ?? view.subviews.lazy.compactMap(button).first
    }

    @objc private func press(_ button: NSStatusBarButton) {
        guard button.responds(to: Self.itemSelector),
            let item = button.perform(Self.itemSelector)?.takeUnretainedValue() as? NSStatusItem
        else { return }
        if let session = item.expandedInterfaceSession {
            session.cancel()
        } else if item.responds(to: Self.requestSelector) {
            item.perform(Self.requestSelector)
        }
    }
}
