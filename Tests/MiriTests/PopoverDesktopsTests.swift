import AppKit
import SwiftUI
import Testing

@testable import Miri
@testable import MiriCore

@Suite @MainActor struct PopoverDesktopsTests {
    /// Measured as the menu bar popover measures its content.
    private func height(desktops count: UInt32) -> CGFloat {
        let desktops = (1...count).map { VirtualDesktop(number: $0, isInView: $0 == 1, isEmpty: false) }
        let section = PopoverDesktops(desktops: desktops, reduceMotion: true, goTo: { _ in }, add: {})
        return NSHostingView(rootView: section.fixedSize(horizontal: true, vertical: false)).fittingSize.height
    }

    @Test func heightGrowsWhenTheNumbersWrap() {
        let oneRow = height(desktops: 3)
        #expect(height(desktops: 7) == oneRow)
        // Eight numbers fill the first row, so the button to add one stands alone on the second row.
        #expect(height(desktops: 8) > oneRow)
        #expect(height(desktops: 9) == height(desktops: 8))
        #expect(height(desktops: 16) > height(desktops: 9))
    }
}
