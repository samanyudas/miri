/// One numbered desktop of a native Space, as the menu bar, the Miri dock, and Find a Window show it.
public struct VirtualDesktop: Equatable, Identifiable, Sendable {
    /// Counts from 1, as the user sees it.
    public let number: UInt32
    public let isInView: Bool
    public let isEmpty: Bool

    public init(number: UInt32, isInView: Bool, isEmpty: Bool) {
        self.number = number
        self.isInView = isInView
        self.isEmpty = isEmpty
    }

    public var id: UInt32 { number }

    public var name: String { String(localized: "Desktop \(Int(number))") }

    /// The engine command that goes to this desktop. The engine counts from 0.
    public var goTo: EngineWindowOperation { .virtualNumber(number - 1) }
}

extension EngineQueryState {
    /// The desktops to show for the display with the keyboard, in order.
    /// Empty with one desktop, and while a full-screen window is in view, because that window has its own Space.
    public var desktopsToShow: [VirtualDesktop] {
        active.nativeWorkspaceId.map(desktopsToShow(inSpace:)) ?? []
    }

    func desktopsToShow(inSpace space: UInt64) -> [VirtualDesktop] {
        let desktops = virtualWorkspaces.filter { $0.nativeWorkspaceId == space }
        guard desktops.count > 1 else { return [] }
        return desktops.map {
            VirtualDesktop(number: $0.number, isInView: $0.shown, isEmpty: $0.windows.isEmpty)
        }
    }
}
