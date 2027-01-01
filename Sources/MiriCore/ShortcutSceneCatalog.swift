import Foundation

extension ShortcutAction {
    /// The before and after sketch of what this action does, as `decisions/keybinding reference.md` describes it.
    /// `ShortcutSceneTests` fails when an action in Settings has none.
    public var scene: ShortcutScene? {
        switch self {
        case .stop: Scenes.stop
        case .findWindow: Scenes.findWindow
        case .cheatSheet: Scenes.cheatSheet
        case .engine(let command): Scenes.forCommand(command)
        }
    }
}

/// The scenes, by engine command. Window names are letters, and only the focused window is drawn in color.
private enum Scenes {
    typealias Column = SketchColumn
    typealias Display = SketchDisplay

    static func strip(_ columns: Column..., focused: String, offset: Double = 0) -> StripSketch {
        StripSketch([Display(columns, offset: offset)], focused: focused)
    }

    static func scene(_ before: StripSketch, _ after: StripSketch, _ caption: String) -> ShortcutScene {
        ShortcutScene(before: before, after: after, caption: caption)
    }

    /// Two displays, `first` to the left of or above `second`. `offsets` scroll each display's strip.
    static func pair(
        _ first: [Column], _ second: [Column], focused: String, vertical: Bool = false,
        offsets: (Double, Double) = (0, 0)
    ) -> StripSketch {
        StripSketch(
            [
                Display(at: (0, 0), first, offset: offsets.0),
                Display(at: vertical ? (0, 1) : (1, 0), second, offset: offsets.1),
            ], focused: focused)
    }

    /// A display move keeps each column's width, so the strip scrolls to show the arriving column in the middle.
    static let arrival = -0.235

    static func forCommand(_ command: String) -> ShortcutScene? {
        let three = [Column("a"), Column("b"), Column("c")]
        switch command {
        case "window_focus_previous":
            return scene(
                StripSketch([Display(three)], focused: "c"), StripSketch([Display(three)], focused: "a"),
                String(localized: "Focus returns to the previous window. Press again to switch back."))
        case "window_focus_back":
            return scene(
                StripSketch([Display(three)], focused: "c"), StripSketch([Display(three)], focused: "b"),
                String(
                    localized: "Focus steps back to the window focused before this one. Press again to go further back."
                ))
        case "window_focus_forward":
            return scene(
                StripSketch([Display(three)], focused: "a"), StripSketch([Display(three)], focused: "b"),
                String(localized: "Focus steps forward again after you step back. Press again to go further forward."))
        case "window_focus_west":
            return scene(
                StripSketch([Display(three)], focused: "b"), StripSketch([Display(three)], focused: "a"),
                String(
                    localized:
                        "Focus moves to the column on the left. The strip scrolls if that column is off the display."))
        case "window_focus_east":
            return scene(
                StripSketch([Display(three)], focused: "b"), StripSketch([Display(three)], focused: "c"),
                String(
                    localized:
                        "Focus moves to the column on the right. The strip scrolls if that column is off the display."))
        case "window_focus_north":
            let columns = [Column("a", "b"), Column("c")]
            return scene(
                StripSketch([Display(columns)], focused: "b"), StripSketch([Display(columns)], focused: "a"),
                String(localized: "Focus moves to the window above in the same column. No window moves."))
        case "window_focus_south":
            let columns = [Column("a", "b"), Column("c")]
            return scene(
                StripSketch([Display(columns)], focused: "a"), StripSketch([Display(columns)], focused: "b"),
                String(localized: "Focus moves to the window below in the same column. No window moves."))
        case "window_focus_first":
            let columns = [
                Column("a", width: 0.21), Column("b", width: 0.21), Column("c", width: 0.21), Column("d", width: 0.21),
            ]
            return scene(
                StripSketch([Display(columns)], focused: "c"), StripSketch([Display(columns)], focused: "a"),
                String(
                    localized:
                        "Focus moves to the first column of the strip. The strip scrolls if that column is off the display."
                ))
        case "window_focus_last":
            let columns = [
                Column("a", width: 0.21), Column("b", width: 0.21), Column("c", width: 0.21), Column("d", width: 0.21),
            ]
            return scene(
                StripSketch([Display(columns)], focused: "b"), StripSketch([Display(columns)], focused: "d"),
                String(
                    localized:
                        "Focus moves to the last column of the strip. The strip scrolls if that column is off the display."
                ))
        case "window_focusdisplay_west":
            let left = [Column("a", width: 0.45), Column("b", width: 0.45)]
            let right = [Column("c", width: 0.45), Column("d", width: 0.45)]
            return scene(
                pair(left, right, focused: "c"), pair(left, right, focused: "b"),
                String(localized: "Focus moves to the display on the left. No window moves."))
        case "window_focusdisplay_east":
            let left = [Column("a", width: 0.45), Column("b", width: 0.45)]
            let right = [Column("c", width: 0.45), Column("d", width: 0.45)]
            return scene(
                pair(left, right, focused: "b"), pair(left, right, focused: "c"),
                String(localized: "Focus moves to the display on the right. No window moves."))
        case "window_focusdisplay_north":
            let top = [Column("a", width: 0.45), Column("b", width: 0.45)]
            let bottom = [Column("c", width: 0.45), Column("d", width: 0.45)]
            return scene(
                pair(top, bottom, focused: "c", vertical: true), pair(top, bottom, focused: "a", vertical: true),
                String(localized: "Focus moves to the display above. No window moves."))
        case "window_focusdisplay_south":
            let top = [Column("a", width: 0.45), Column("b", width: 0.45)]
            let bottom = [Column("c", width: 0.45), Column("d", width: 0.45)]
            return scene(
                pair(top, bottom, focused: "a", vertical: true), pair(top, bottom, focused: "c", vertical: true),
                String(localized: "Focus moves to the display below. No window moves."))
        case "window_swap_west":
            return scene(
                strip(Column("a"), Column("b"), Column("c"), focused: "b"),
                strip(Column("b"), Column("a"), Column("c"), focused: "b"),
                String(localized: "The focused column swaps places with the column on its left. Focus stays on it."))
        case "window_swap_east":
            return scene(
                strip(Column("a"), Column("b"), Column("c"), focused: "b"),
                strip(Column("a"), Column("c"), Column("b"), focused: "b"),
                String(localized: "The focused column swaps places with the column on its right. Focus stays on it."))
        case "window_swap_north":
            return scene(
                strip(Column("a", "b"), Column("c"), focused: "b"),
                strip(Column("b", "a"), Column("c"), focused: "b"),
                String(
                    localized:
                        "The focused window swaps places with the window above it in its column. Focus stays on it."))
        case "window_swap_south":
            return scene(
                strip(Column("a", "b"), Column("c"), focused: "a"),
                strip(Column("b", "a"), Column("c"), focused: "a"),
                String(
                    localized:
                        "The focused window swaps places with the window below it in its column. Focus stays on it."))
        case "window_swap_first":
            return scene(
                strip(
                    Column("a", width: 0.21), Column("b", width: 0.21), Column("c", width: 0.21),
                    Column("d", width: 0.21), focused: "c"),
                strip(
                    Column("c", width: 0.21), Column("a", width: 0.21), Column("b", width: 0.21),
                    Column("d", width: 0.21), focused: "c"),
                String(localized: "The focused column moves to the first position on its display. Focus stays on it."))
        case "window_swap_last":
            return scene(
                strip(
                    Column("a", width: 0.21), Column("b", width: 0.21), Column("c", width: 0.21),
                    Column("d", width: 0.21), focused: "b"),
                strip(
                    Column("a", width: 0.21), Column("c", width: 0.21), Column("d", width: 0.21),
                    Column("b", width: 0.21), focused: "b"),
                String(localized: "The focused column moves to the last position on its display. Focus stays on it."))
        case "window_movedisplay_west":
            return scene(
                pair(
                    [Column("a", width: 0.45), Column("b", width: 0.45)],
                    [Column("c", width: 0.45), Column("d", width: 0.45)], focused: "c"),
                pair(
                    [Column("a", width: 0.45), Column("c", width: 0.45), Column("b", width: 0.45)],
                    [Column("d", width: 0.45)], focused: "c", offsets: (arrival, 0)),
                String(
                    localized:
                        "The focused column moves to the display on the left, after its active column. Focus follows it."
                ))
        case "window_movedisplay_east", "window_nextdisplay":
            let caption =
                command == "window_nextdisplay"
                ? String(
                    localized:
                        "The focused column moves to the next display, after its active column. Focus follows it.")
                : String(
                    localized:
                        "The focused column moves to the display on the right, after its active column. Focus follows it."
                )
            return scene(
                pair(
                    [Column("a", width: 0.45), Column("b", width: 0.45)],
                    [Column("c", width: 0.45), Column("d", width: 0.45)], focused: "b"),
                pair(
                    [Column("a", width: 0.45)],
                    [Column("c", width: 0.45), Column("b", width: 0.45), Column("d", width: 0.45)], focused: "b",
                    offsets: (0, arrival)),
                caption)
        case "window_movedisplay_north":
            return scene(
                pair(
                    [Column("a", width: 0.45), Column("b", width: 0.45)],
                    [Column("c", width: 0.45), Column("d", width: 0.45)], focused: "d", vertical: true),
                pair(
                    [Column("a", width: 0.45), Column("d", width: 0.45), Column("b", width: 0.45)],
                    [Column("c", width: 0.45)], focused: "d", vertical: true, offsets: (arrival, 0)),
                String(
                    localized:
                        "The focused column moves to the display above, after its active column. Focus follows it."))
        case "window_movedisplay_south":
            return scene(
                pair(
                    [Column("a", width: 0.45), Column("b", width: 0.45)],
                    [Column("c", width: 0.45), Column("d", width: 0.45)], focused: "b", vertical: true),
                pair(
                    [Column("a", width: 0.45)],
                    [Column("c", width: 0.45), Column("b", width: 0.45), Column("d", width: 0.45)], focused: "b",
                    vertical: true, offsets: (0, arrival)),
                String(
                    localized:
                        "The focused column moves to the display below, after its active column. Focus follows it."))
        case "window_resize_grow":
            return scene(
                strip(Column("a", width: 0.2), Column("b", width: 0.28), Column("c", width: 0.2), focused: "b"),
                strip(
                    Column("a", width: 0.2), Column("b", width: 0.45), Column("c", width: 0.2), focused: "b",
                    offset: -0.085),
                String(
                    localized:
                        "The focused column takes the next preset width around its center. The columns beside it slide and keep their widths."
                ))
        case "window_resize_shrink":
            return scene(
                strip(
                    Column("a", width: 0.2), Column("b", width: 0.45), Column("c", width: 0.2), focused: "b",
                    offset: -0.085),
                strip(Column("a", width: 0.2), Column("b", width: 0.28), Column("c", width: 0.2), focused: "b"),
                String(
                    localized:
                        "The focused column takes the previous preset width around its center. The columns beside it slide and keep their widths."
                ))
        case "window_step_grow":
            return scene(
                strip(Column("a"), Column("b"), Column("c"), focused: "b"),
                strip(Column("a"), Column("b", width: 0.36), Column("c"), focused: "b", offset: -0.04),
                String(
                    localized:
                        "The focused column gets a step wider around its center. The columns beside it slide and keep their widths."
                ))
        case "window_step_shrink":
            return scene(
                strip(Column("a"), Column("b", width: 0.36), Column("c"), focused: "b", offset: -0.04),
                strip(Column("a"), Column("b"), Column("c"), focused: "b"),
                String(
                    localized:
                        "The focused column gets a step narrower around its center. The columns beside it slide and keep their widths."
                ))
        case "window_maximize":
            return scene(
                strip(Column("a"), Column("b"), Column("c"), focused: "b"),
                strip(Column("a"), Column("b", width: 0.94), Column("c"), focused: "b", offset: -0.31),
                String(
                    localized: "The focused window becomes as wide as the display. Press again to restore its width."))
        case "window_center":
            let columns = [
                Column("a", width: 0.35), Column("b", width: 0.35), Column("c", width: 0.35), Column("d", width: 0.35),
            ]
            return scene(
                StripSketch([Display(columns)], focused: "c"),
                StripSketch([Display(columns, offset: -0.465)], focused: "c"),
                String(
                    localized:
                        "The strip slides so the focused column sits in the middle of the display. No column changes size."
                ))
        case "window_vertical_step_grow":
            return scene(
                strip(Column("a", "b"), Column("c"), focused: "a"),
                strip(Column("a", "b", heights: [0.65, 0.35]), Column("c"), focused: "a"),
                String(
                    localized: "The focused window gets a step taller, and the other window in its column gets shorter."
                ))
        case "window_vertical_step_shrink":
            return scene(
                strip(Column("a", "b", heights: [0.65, 0.35]), Column("c"), focused: "a"),
                strip(Column("a", "b"), Column("c"), focused: "a"),
                String(
                    localized: "The focused window gets a step shorter, and the other window in its column gets taller."
                ))
        case "window_equalize":
            return scene(
                strip(Column("a", "b", "c", heights: [0.6, 0.2, 0.2]), Column("d"), focused: "a"),
                strip(Column("a", "b", "c"), Column("d"), focused: "a"),
                String(
                    localized:
                        "Every window in the focused column gets the same height. Other columns stay as they are."))
        case "window_balance":
            return scene(
                strip(Column("a", width: 0.22), Column("b", width: 0.28), Column("c", width: 0.38), focused: "b"),
                strip(Column("a", width: 0.28), Column("b", width: 0.28), Column("c", width: 0.28), focused: "b"),
                String(
                    localized:
                        "Every column on the strip takes the focused column's width. Maximized columns stay as they are."
                ))
        case "window_stack_west":
            return scene(
                strip(Column("a"), Column("b", "e"), Column("c"), focused: "b"),
                strip(Column("a", "b"), Column("e"), Column("c"), focused: "b"),
                String(
                    localized:
                        "The focused window joins the column on its left. The rest of its old column stays in place."))
        case "window_stack_east":
            return scene(
                strip(Column("a"), Column("b", "e"), Column("c"), focused: "b"),
                strip(Column("a"), Column("e"), Column("c", "b"), focused: "b"),
                String(
                    localized:
                        "The focused window joins the column on its right. The rest of its old column stays in place."))
        case "window_unstack_east":
            return scene(
                strip(Column("a", "b"), Column("c"), focused: "b"),
                strip(Column("a"), Column("b"), Column("c"), focused: "b"),
                String(
                    localized:
                        "The focused window leaves its stack and becomes its own column on the right. Focus stays on it."
                ))
        case "window_unstack_west":
            return scene(
                strip(Column("a", "b"), Column("c"), focused: "b"),
                strip(Column("b"), Column("a"), Column("c"), focused: "b"),
                String(
                    localized:
                        "The focused window leaves its stack and becomes its own column on the left. Focus stays on it."
                ))
        case "window_manage":
            return scene(
                strip(Column("a"), Column("b"), Column("c"), focused: "b"),
                // The window keeps its width, gets at most 4/5 of the display height, and shifts a little from
                // where its column was, as the engine floats it.
                StripSketch(
                    [
                        Display(
                            [Column("a"), Column("c")],
                            floating: [SketchFloat("b", x: 0.37, y: 0.1, width: 0.28, height: 0.8)])
                    ],
                    focused: "b"),
                String(
                    localized:
                        "The focused window floats above the strip, and the other columns close the gap. Press again to tile it."
                ))
        case "window_raise_floating":
            let floating = [SketchFloat("c", x: 0.37, y: 0.14, width: 0.28, height: 0.72)]
            return scene(
                StripSketch([Display([Column("a"), Column("b")], floating: floating)], focused: "a"),
                StripSketch([Display([Column("a"), Column("b")], floating: floating)], focused: "c"),
                String(
                    localized:
                        "Brings the last used floating window to the front and focuses it, raising other floating windows where macOS allows."
                ))
        case "overview":
            // Drawn as floating cards, because the overview shows the strip smaller and moves no window.
            let cards = ["a", "b", "c", "d"].enumerated().map { index, window in
                SketchFloat(window, x: 0.05 + 0.23 * Double(index), y: 0.32, width: 0.21, height: 0.36)
            }
            return scene(
                strip(Column("a"), Column("b"), Column("c"), Column("d"), focused: "b"),
                StripSketch([Display([], floating: cards)], focused: "b"),
                String(
                    localized:
                        "Shows every window of the strip in one row on each display. Choose one with the arrow keys and Return, or click it. Press Escape to go back."
                ))
        case "window_focus_managed":
            let floating = [SketchFloat("c", x: 0.37, y: 0.14, width: 0.28, height: 0.72)]
            return scene(
                StripSketch([Display([Column("a"), Column("b")], floating: floating)], focused: "c"),
                StripSketch([Display([Column("a"), Column("b")], floating: floating)], focused: "a"),
                String(
                    localized:
                        "Focus returns to the last tiled window in the strip. The strip scrolls if that column is off the display."
                ))
        case "window_focus_unmanaged":
            let floating = [SketchFloat("c", x: 0.37, y: 0.14, width: 0.28, height: 0.72)]
            return scene(
                StripSketch([Display([Column("a"), Column("b")], floating: floating)], focused: "a"),
                StripSketch([Display([Column("a"), Column("b")], floating: floating)], focused: "c"),
                String(
                    localized:
                        "Focus moves to the last used floating window on the active display. No tiled window moves."
                ))
        case "window_virtual_west":
            return showDesktop(
                1, from: 2,
                String(localized: "Switches to the previous desktop on the active display. No window moves."))
        case "window_virtual_east":
            return showDesktop(
                2, from: 1, String(localized: "Switches to the next desktop on the active display. No window moves."))
        case "window_virtualadd":
            return scene(
                desktop(Column("a"), Column("b"), focused: "b", shown: 1, of: 2),
                desktop(focused: nil, shown: 3, of: 3),
                String(localized: "Creates a new empty desktop on the active display and switches to it."))
        case "window_virtualclose":
            return scene(
                desktop(Column("c"), focused: "c", shown: 3, of: 3),
                desktop(Column("a"), Column("b"), Column("c"), focused: "b", shown: 2, of: 2),
                String(
                    localized:
                        "Closes the current desktop and moves its windows to the desktop beside it. Does nothing when only one desktop exists."
                ))
        case "window_virtualmove_west":
            return moveWindow(
                toDesktop: 1, from: 2,
                String(
                    localized:
                        "Moves the focused window to the previous desktop on the active display. Focus follows it."))
        case "window_virtualmove_east":
            return moveWindow(
                toDesktop: 2, from: 1,
                String(
                    localized: "Moves the focused window to the next desktop on the active display. Focus follows it."))
        case "window_virtualsend_west":
            return sendWindow(
                from: 2,
                String(
                    localized:
                        "Sends the focused window to the previous desktop without switching away from the current desktop."
                ))
        case "window_virtualsend_east":
            return sendWindow(
                from: 1,
                String(
                    localized:
                        "Sends the focused window to the next desktop without switching away from the current desktop."
                ))
        default:
            if let number = number(in: command, after: "window_focus_") { return jump(to: number) }
            if let number = number(in: command, after: "window_virtualnum_") {
                return showDesktop(
                    number, from: number == 1 ? 2 : 1,
                    String(localized: "Switches to desktop \(number) on the active display. No window moves."))
            }
            if let number = number(in: command, after: "window_virtualmovenum_") {
                return moveWindow(
                    toDesktop: number, from: number == 1 ? 2 : 1,
                    String(
                        localized:
                            "Moves the focused window to desktop \(number) on the active display. Focus follows it."))
            }
            if let number = number(in: command, after: "window_virtualsendnum_") {
                return sendWindow(
                    from: number == 1 ? 2 : 1, of: max(number, 3),
                    String(
                        localized:
                            "Sends the focused window to desktop \(number) without switching away from the current desktop."
                    ))
            }
            return nil
        }
    }

    private static func number(in command: String, after prefix: String) -> Int? {
        guard command.hasPrefix(prefix), let number = Int(command.dropFirst(prefix.count)), (1...9).contains(number)
        else { return nil }
        return number
    }

    /// One display that shows desktop `shown` of `count`.
    private static func desktop(
        _ columns: Column..., focused: String?, shown: Int, of count: Int
    ) -> StripSketch {
        StripSketch([Display(columns)], focused: focused, desktops: count, shownDesktop: shown)
    }

    /// The other desktop has a wider column, so that the two look different.
    private static func showDesktop(_ number: Int, from shown: Int, _ caption: String) -> ShortcutScene {
        let count = max(number, 3)
        return scene(
            desktop(Column("a"), Column("b"), focused: "a", shown: shown, of: count),
            desktop(Column("c", width: 0.45), Column("d"), focused: "c", shown: number, of: count), caption)
    }

    /// The window goes to the right end of its new desktop, as the engine puts it there.
    private static func moveWindow(toDesktop number: Int, from shown: Int, _ caption: String) -> ShortcutScene {
        let count = max(number, 3)
        return scene(
            desktop(Column("a"), Column("b"), focused: "b", shown: shown, of: count),
            desktop(Column("c", width: 0.45), Column("b"), focused: "b", shown: number, of: count), caption)
    }

    /// The window on the left of the one that leaves gets the focus.
    private static func sendWindow(from shown: Int, of count: Int = 3, _ caption: String) -> ShortcutScene {
        scene(
            desktop(Column("a"), Column("b"), Column("c"), focused: "b", shown: shown, of: count),
            desktop(Column("a"), Column("c"), focused: "a", shown: shown, of: count), caption)
    }

    /// Jump to column N: a strip of at least three columns, with focus moving to column N.
    static func jump(to number: Int) -> ShortcutScene {
        let count = max(number, 3)
        let width = (1 - StripSketch.gap * Double(count + 1)) / Double(count)
        let names = (0..<count).map { String(UnicodeScalar(UInt8(ascii: "a") + UInt8($0))) }
        let columns = names.map { Column($0, width: width) }
        let start = number == 1 ? names[count - 1] : names[0]
        return scene(
            StripSketch([Display(columns)], focused: start),
            StripSketch([Display(columns)], focused: names[number - 1]),
            String(
                localized:
                    "Focus moves to column \(number) of the strip. The strip scrolls if that column is off the display."
            ))
    }

    static let findWindow = scene(
        StripSketch(
            [Display([Column("a"), Column("b"), Column("c"), Column("d")])], focused: "a", showsPicker: true),
        StripSketch(
            [Display([Column("a"), Column("b"), Column("c"), Column("d")], offset: -0.27)], focused: "d"),
        String(localized: "Search by window title or app name, then focus the selected window."))

    static let cheatSheet = scene(
        strip(Column("a"), Column("b"), Column("c"), focused: "b"),
        StripSketch([Display([Column("a"), Column("b"), Column("c")])], focused: "b", showsCheatSheet: true),
        String(
            localized:
                "Shows a floating cheat sheet of your active shortcuts without moving focus. Press again or press Escape to close."
        ))

    static let stop = scene(
        strip(Column("a"), Column("b"), Column("c"), focused: "b"),
        // Stop leaves the focused app in front, so focus stays on b.
        StripSketch([Display([Column("a"), Column("b"), Column("c")])], focused: "b", managed: false),
        String(
            localized:
                "Miri stops arranging windows. A window open before Miri started goes back to where it was, and no window is left off the display."
        ))
}
