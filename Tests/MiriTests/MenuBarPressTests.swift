import AppKit
import Testing

@testable import Miri

/// `MenuBarPress` uses two methods of AppKit that are not public. Without them, VoiceOver cannot open the popover.
@MainActor
struct MenuBarPressTests {
    @Test func appKitStillHasTheRequestForThePopover() {
        guard #available(macOS 27.0, *) else { return }
        #expect(NSStatusBarButton.instancesRespond(to: MenuBarPress.itemSelector))
        #expect(NSStatusItem.instancesRespond(to: MenuBarPress.requestSelector))
    }
}
