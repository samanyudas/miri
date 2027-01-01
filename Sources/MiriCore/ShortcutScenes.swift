import CoreGraphics
import Foundation

/// A drawing of one moment on the displays: which windows sit in which columns, and which window has focus.
/// The Shortcuts settings page draws a before and an after sketch for each action (#351).
public struct StripSketch: Equatable, Sendable {
    var displays: [SketchDisplay]
    public var focused: String?
    /// False after Stop, when Miri no longer arranges the windows.
    public var managed = true
    /// True while the Find a window search picker sits over the display.
    public var showsPicker = false
    /// True while the Shortcut cheat sheet HUD sits over the display.
    public var showsCheatSheet = false
    /// How many desktops the display has. More than one draws a bar with their numbers above the windows.
    public var desktops = 1
    /// The number of the desktop on screen.
    public var shownDesktop = 1

    init(
        _ displays: [SketchDisplay], focused: String?, managed: Bool = true, showsPicker: Bool = false,
        showsCheatSheet: Bool = false, desktops: Int = 1, shownDesktop: Int = 1
    ) {
        self.displays = displays
        self.focused = focused
        self.managed = managed
        self.showsPicker = showsPicker
        self.showsCheatSheet = showsCheatSheet
        self.desktops = desktops
        self.shownDesktop = shownDesktop
    }

    public var windows: [String] {
        displays.flatMap { $0.columns.flatMap(\.windows) + $0.floating.map(\.window) }
    }

    /// Where a window sits: its display, its column, and its place in the column. A floating window has no column.
    public func place(of window: String) -> (display: Int, column: Int?, row: Int)? {
        for (displayIndex, display) in displays.enumerated() {
            for (columnIndex, column) in display.columns.enumerated() {
                if let row = column.windows.firstIndex(of: window) { return (displayIndex, columnIndex, row) }
            }
            if display.floating.contains(where: { $0.window == window }) { return (displayIndex, nil, 0) }
        }
        return nil
    }
}

struct SketchDisplay: Equatable, Sendable {
    /// The display's place in the arrangement, in whole displays, as in System Settings > Displays.
    var position: (x: Int, y: Int)
    var columns: [SketchColumn]
    var floating: [SketchFloat]
    /// How far the strip has scrolled, as a fraction of the display width. A negative value shows later columns.
    var offset: Double

    init(
        at position: (x: Int, y: Int) = (0, 0), _ columns: [SketchColumn], floating: [SketchFloat] = [],
        offset: Double = 0
    ) {
        self.position = position
        self.columns = columns
        self.floating = floating
        self.offset = offset
    }

    static func == (lhs: SketchDisplay, rhs: SketchDisplay) -> Bool {
        lhs.position == rhs.position && lhs.columns == rhs.columns && lhs.floating == rhs.floating
            && lhs.offset == rhs.offset
    }
}

/// A window that floats above the strip, placed in fractions of its display: `x` and `width` of the display width,
/// `y` and `height` of the display height.
struct SketchFloat: Equatable, Sendable {
    var window: String
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(_ window: String, x: Double, y: Double, width: Double, height: Double) {
        self.window = window
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

struct SketchColumn: Equatable, Sendable {
    var windows: [String]
    /// The column's width as a fraction of the display width.
    var width: Double
    /// Each window's share of the column height, from the top. Nil means equal shares.
    var heights: [Double]?

    init(_ windows: String..., width: Double = 0.28, heights: [Double]? = nil) {
        self.windows = windows
        self.width = width
        self.heights = heights
    }
}

/// What one shortcut does, as a before and after sketch with a caption that says what moves, where, and what stays.
public struct ShortcutScene: Equatable, Sendable {
    public let before: StripSketch
    public let after: StripSketch
    public let caption: String

    /// Places `sketch` in a box of `size` using `before`'s display arrangement so before and after share one scale.
    public func layout(_ sketch: StripSketch, in size: CGSize) -> SketchLayout {
        sketch.layout(in: size, arrangement: before)
    }
}

/// Where each display and window of a sketch is drawn, in points.
/// A window's rectangle is its full size, which can reach past its display when the strip is scrolled. The drawing
/// cuts it to `clips`, its display's rectangle, so a column that slides off the display keeps its width while it moves.
public struct SketchLayout: Equatable, Sendable {
    public var displays: [CGRect]
    public var windows: [String: CGRect]
    public var clips: [String: CGRect]
}

extension StripSketch {
    /// The gap between columns, and between a column and the display edge, as a fraction of the display width.
    static let gap = 0.03
    /// A display's height for a width of 1, as on a 16:10 display.
    private static let displayAspect = 0.625
    /// The height of the bar with the desktop numbers, as a fraction of the display height.
    public static let desktopBar = 0.16

    /// Places the displays and windows in a box of `size`, keeping the displays' shape.
    /// `frame` is the arrangement of both sketches of a scene, so the before and after sketches use one scale.
    public func layout(in size: CGSize, arrangement frame: StripSketch? = nil) -> SketchLayout {
        let reference = frame ?? self
        let columns = (reference.displays.map(\.position.x).max() ?? 0) + 1
        let rows = (reference.displays.map(\.position.y).max() ?? 0) + 1
        let spacing = 4.0
        let unit = min(
            (size.width - spacing * Double(columns - 1)) / Double(columns),
            (size.height - spacing * Double(rows - 1)) / (Double(rows) * Self.displayAspect))
        let displayHeight = unit * Self.displayAspect
        let used = CGSize(
            width: unit * Double(columns) + spacing * Double(columns - 1),
            height: displayHeight * Double(rows) + spacing * Double(rows - 1))
        let origin = CGPoint(x: (size.width - used.width) / 2, y: (size.height - used.height) / 2)
        var result = SketchLayout(displays: [], windows: [:], clips: [:])
        for display in displays {
            let box = CGRect(
                x: origin.x + Double(display.position.x) * (unit + spacing),
                y: origin.y + Double(display.position.y) * (displayHeight + spacing),
                width: unit, height: displayHeight)
            result.displays.append(box)
            let inset = Self.gap * unit
            let bar = desktops > 1 ? Self.desktopBar * box.height : 0
            var x = box.minX + (display.offset + Self.gap) * unit
            for column in display.columns {
                let width = column.width * unit
                let count = column.windows.count
                let shares = column.heights ?? Array(repeating: 1 / Double(count), count: count)
                var y = box.minY + bar + inset
                let height = box.height - bar - 2 * inset - inset * Double(count - 1)
                for (window, share) in zip(column.windows, shares) {
                    result.windows[window] = CGRect(x: x, y: y, width: width, height: height * share)
                    result.clips[window] = box
                    y += height * share + inset
                }
                x += width + inset
            }
            for float in display.floating {
                result.windows[float.window] = CGRect(
                    x: box.minX + float.x * unit, y: box.minY + float.y * box.height,
                    width: float.width * unit, height: float.height * box.height)
                result.clips[float.window] = box
            }
        }
        return result
    }
}
