/// The engine's reading of a `[bindings]` key, so that two spellings of one command compare equal.
///
/// The engine splits a key on `_` (`vendor/paneru/crates/paneru-engine/src/config.rs`), parses the words with
/// `parse_command` (`vendor/paneru/crates/paneru-types/src/types/argv.rs` lines 43-191), and ignores words after the
/// ones a command needs. Several keys therefore name one command, such as `window_grow`, `window_resize`, and
/// `window_resize_grow`. This mirrors that parser at the pinned engine and writes the result in the engine's own
/// encoding (`to_argv`, argv.rs lines 200-300).
enum EngineCommand {
    /// The engine's own spelling of the command a key names, such as `window_resize_grow` for `window_grow`.
    /// Returns `nil` for a key the engine rejects.
    static func canonical(_ key: String) -> String? {
        let words = key.unicodeScalars.split(separator: "_", omittingEmptySubsequences: false).map { String($0) }
        return command(words)?.joined(separator: "_")
    }

    private static func command(_ words: [String]) -> [String]? {
        switch words[0] {
        case "printstate", "quit", "restart": [words[0]]
        case "overview", "showmenu", "hidemenu": words.count == 1 ? [words[0]] : nil
        case "window": operation(Array(words.dropFirst())).map { ["window"] + $0 }
        case "mouse": mouseMove(Array(words.dropFirst())).map { ["mouse"] + $0 }
        default: nil
        }
    }

    private static func mouseMove(_ words: [String]) -> [String]? {
        switch words.first {
        case "nextdisplay": return ["nextdisplay"]
        case "display": return words.count > 1 ? displayId(words[1]).map { ["display", $0] } : nil
        default: return nil
        }
    }

    private static func operation(_ words: [String]) -> [String]? {
        let verb = words.first ?? ""
        let argument = words.count > 1 ? words[1] : nil
        switch verb {
        case "focus":
            guard let argument else { return nil }
            if ["unmanaged", "managed", "previous", "back", "forward"].contains(argument) { return [verb, argument] }
            if argument == "id", words.count > 2,
                let id = number(words[2], max: UInt64(Int32.max)), id > 0
            {
                return [verb, argument, String(id)]
            }
            return positional(argument).map { [verb, $0] }
        case "float":
            if argument == "id", words.count == 3,
                let id = number(words[2], max: UInt64(Int32.max)), id > 0
            {
                return [verb, "id", String(id)]
            }
            return nil
        case "raise": return argument == "floating" ? [verb, "floating"] : nil
        case "swap": return argument.flatMap(direction).map { [verb, $0] }
        case "resize", "step": return resizeDirection(argument).map { [verb, $0] }
        case "grow", "shrink": return ["resize", verb]
        case "vertical":
            let form = argument == "step" ? "step" : "resize"
            let direction = argument == nil || argument == form ? words.count > 2 ? words[2] : nil : argument
            return resizeDirection(direction).map { ["vertical", form, $0] }
        case "focusdisplay", "movedisplay": return argument.flatMap(compass).map { [verb, $0] }
        case "stack": return side(argument, default: "west").map { [verb, $0] }
        case "unstack": return side(argument, default: "east").map { [verb, $0] }
        // These take a side with no default (argv.rs lines 121-122).
        case "focusedge", "moveedge": return argument.flatMap { ["west", "east"].contains($0) ? [verb, $0] : nil }
        // `fullwidth` is the engine's older name for `maximize` (argv.rs line 106).
        case "fullwidth": return ["maximize"]
        case "center", "maximize", "manage", "equalize", "balance", "consume", "expel", "tabbeddisplay",
            "nextdisplay", "nextdisplaysend", "snap", "copyrule", "virtualadd", "virtualclose",
            "togglefloatlayer":
            return [verb]
        case "displaymove", "displaysend":
            return argument.flatMap(displayId).map { [verb, $0] }
        case "virtualfocus": return argument.flatMap(direction).map { [verb, $0] }
        case "virtualnum", "virtualmovenum", "virtualsendnum":
            return argument.flatMap(workspace).map { [verb, $0] }
        case "virtualsendid":
            guard words.count == 3, let id = number(words[1], max: UInt64(Int32.max)), id > 0 else { return nil }
            return workspace(words[2]).map { [verb, String(id), $0] }
        case "virtual", "virtualmove", "virtualsend":
            guard let argument else { return nil }
            // A number selects the `num` form, so `window_virtual_2` is `window_virtualnum_2` (argv.rs line 171).
            if number(argument, max: UInt64(UInt32.max)) != nil {
                return workspace(argument).map { [verb + "num", $0] }
            }
            return direction(argument).map { [verb, $0] }
        default: return nil
        }
    }

    /// `Direction::parse` (`vendor/paneru/crates/paneru-types/src/types/commands.rs` line 49).
    private static func direction(_ word: String) -> String? {
        ["north", "south", "west", "east", "first", "last"].contains(word) ? word : nil
    }

    /// `Direction::parse_compass` (commands.rs line 66).
    private static func compass(_ word: String) -> String? {
        ["north", "south", "west", "east"].contains(word) ? word : nil
    }

    /// `Direction::parse_positional` (commands.rs line 81): a 1-based number, or else a direction name.
    private static func positional(_ word: String) -> String? {
        guard let value = number(word, max: UInt64(UInt.max)) else { return direction(word) }
        return value == 0 ? nil : String(value)
    }

    /// `parse_virtual_workspace_number` (commands.rs line 268).
    private static func workspace(_ word: String) -> String? {
        guard let value = number(word, max: UInt64(UInt32.max)), value > 0 else { return nil }
        return String(value)
    }

    /// `parse_display_id` (argv.rs line 178).
    private static func displayId(_ word: String) -> String? {
        number(word, max: UInt64(UInt32.max)).map(String.init)
    }

    /// `ResizeDirection::parse` (commands.rs line 226), with `grow` when the word is absent (argv.rs line 145).
    private static func resizeDirection(_ word: String?) -> String? {
        guard let word else { return "grow" }
        return word == "grow" || word == "shrink" ? word : nil
    }

    /// `Side::parse` (commands.rs line 179), with the default for an absent side (argv.rs line 150).
    private static func side(_ word: String?, default fallback: String) -> String? {
        guard let word else { return fallback }
        return word == "west" || word == "east" ? word : nil
    }

    /// Rust's unsigned `str::parse`: an optional `+`, then one or more ASCII digits, within the type's range.
    private static func number(_ word: String, max: UInt64) -> UInt64? {
        let digits = word.hasPrefix("+") ? word.dropFirst() : Substring(word)
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let value = UInt64(digits),
            value <= max
        else { return nil }
        return value
    }
}
