import Carbon.HIToolbox
import Foundation

/// A keyboard layout as the engine reads it, so Miri resolves a key name to the same physical key the engine does.
///
/// The engine translates each key in its US-position table with no modifiers (`generate_virtual_keymap` in
/// `vendor/paneru/crates/paneru-engine/src/config.rs`) and reads the layout once when it starts. On AZERTY, `a`
/// therefore names the key at the US Q position, while `minus` always names the US minus position.
public struct KeyLayout: Equatable, Sendable {
    struct Key: Equatable, Sendable {
        let code: UInt16
        let character: String
    }

    /// Compares and hashes strings by raw UTF-8 bytes to match Rust's string equality without allocating `[UInt8]`.
    private struct UTF8Key: Hashable, Sendable {
        let value: String

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.value.utf8.elementsEqual(rhs.value.utf8)
        }

        func hash(into hasher: inout Hasher) {
            for byte in value.utf8 {
                hasher.combine(byte)
            }
        }
    }

    /// The unshifted character of each translatable key, in the engine's table order.
    let keys: [Key]
    /// Pre-indexed UTF-8 byte keys for O(1) resolution matching Rust's byte comparison (first table entry wins).
    private let mainByUTF8: [UTF8Key: UInt16]
    private let keypadByUTF8: [UTF8Key: UInt16]
    private let characterByCode: [UInt16: String]

    init(keys: [Key]) {
        self.keys = keys
        var main: [UTF8Key: UInt16] = [:]
        var keypad: [UTF8Key: UInt16] = [:]
        var byCode: [UInt16: String] = [:]
        main.reserveCapacity(keys.count)
        byCode.reserveCapacity(keys.count)
        for key in keys {
            let utf8Key = UTF8Key(value: key.character)
            if EngineKey.isKeypad(key.code) {
                if keypad[utf8Key] == nil { keypad[utf8Key] = key.code }
            } else {
                if main[utf8Key] == nil { main[utf8Key] = key.code }
            }
            if byCode[key.code] == nil { byCode[key.code] = key.character }
        }
        self.mainByUTF8 = main
        self.keypadByUTF8 = keypad
        self.characterByCode = byCode
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.keys == rhs.keys
    }

    /// Names keys only by their US position and fixed names, as the engine does when it cannot read the layout.
    public static let positional = KeyLayout(keys: [])

    /// The current ASCII-capable layout. Without one, the engine falls back to US-position names, and so does this.
    /// HIToolbox aborts when two threads call the input source API at once, so every caller is on the main actor.
    @MainActor public static var current: KeyLayout {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else {
            return positional
        }
        return KeyLayout(source: source) ?? positional
    }

    /// Installed keyboard layouts are static for the lifetime of the process; caching avoids repeated
    /// synchronous Carbon HIToolbox IPC (`TISCreateInputSourceList`) on `@MainActor`.
    @MainActor private static var installedCache: [String: KeyLayout?] = [:]

    /// An installed layout, such as `com.apple.keylayout.French`, whether or not the user enabled it.
    @MainActor init?(inputSourceID: String) {
        if let cached = Self.installedCache[inputSourceID] {
            guard let layout = cached else { return nil }
            self = layout
            return
        }
        let filter = [kTISPropertyInputSourceID as String: inputSourceID] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource],
            let source = list.first,
            let resolved = KeyLayout(source: source)
        else {
            Self.installedCache[inputSourceID] = .some(nil)
            return nil
        }
        Self.installedCache[inputSourceID] = resolved
        self = resolved
    }

    @MainActor private init?(source: TISInputSource) {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        let keys = data.withUnsafeBytes { bytes -> [Key]? in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var deadKeyState: UInt32 = 0
            var characters = [UniChar](repeating: 0, count: 256)
            return EngineKey.layoutKeys.compactMap { entry in
                var length = 0
                let status = UCKeyTranslate(
                    layout, entry.code, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeyState, characters.count, &length, &characters)
                guard status == noErr else { return nil }
                return Key(code: entry.code, character: String(utf16CodeUnits: characters, count: length))
            }
        }
        guard let keys else { return nil }
        self.init(keys: keys)
    }

    /// The key the engine binds for `name` (`keycode_for_key_name`): a main key's character first, then the US
    /// position, then a keypad key's character, then a fixed key. On AZERTY only the keypad types digits, so `1` still
    /// names the top-row key.
    public func keyCode(for name: String) -> UInt16? {
        // Rust compares UTF-8 bytes, whereas Swift String equality also accepts canonical Unicode equivalents.
        let key = UTF8Key(value: name)
        return (mainByUTF8.isEmpty ? nil : mainByUTF8[key])
            ?? EngineKey.layoutCodeByName[name]
            ?? (keypadByUTF8.isEmpty ? nil : keypadByUTF8[key])
            ?? EngineKey.literalCodeByName[name]
    }

    /// The name Miri writes for a pressed key, which the engine reads back as the same key. Returns `nil` for a key
    /// no name reaches, such as one whose only character is shadowed by an earlier key.
    public func name(for keyCode: UInt16) -> String? {
        if let literal = EngineKey.literalNameByCode[keyCode] { return literal }
        // A dash would split the chord text, and the engine trims whitespace from the key name.
        if let character = characterByCode[keyCode], character.count == 1,
            character == character.lowercased(), character != "-", Self.isPrintable(character),
            self.keyCode(for: character) == keyCode
        {
            return character
        }
        if let position = EngineKey.layoutNameByCode[keyCode],
            self.keyCode(for: position) == keyCode
        {
            return position
        }
        return nil
    }

    /// Whether two chords press the same keys under this layout, such as `=` and `equal` on a US layout.
    public func conflicts(_ first: Chord, _ second: Chord) -> Bool {
        guard first.modifiers == second.modifiers else { return false }
        guard let firstCode = keyCode(for: first.key), let secondCode = keyCode(for: second.key) else {
            return first.key == second.key
        }
        return firstCode == secondCode
    }

    /// The chord as macOS menus show it, such as `⌃⌥←` or `⌃⌥⇧H`.
    public func label(for chord: Chord) -> String {
        Self.label(for: chord.modifiers) + keyLabel(for: chord.key)
    }

    /// The key cap label for a single engine key name under this keyboard layout, such as `←`, `H`, `=`, or `Space`.
    public func keyLabel(for name: String) -> String {
        keyLabel(name)
    }

    public func sentenceLabel(for chord: Chord) -> String {
        Self.isolated(label(for: chord))
    }

    /// A label between two left-to-right marks, so its symbols keep keyboard order, left to right, in a right-to-left
    /// language such as Arabic. Symbols such as `⌃⌥` take the direction of the text around them, so without the marks
    /// `⌃⌥R` reads `R⌥⌃` in an Arabic sentence. Unicode isolates did not keep the order inside a sentence.
    public static func isolated(_ label: String) -> String {
        "\u{200E}" + label + "\u{200E}"
    }

    /// Modifiers in the order macOS menus show them, such as `⌃⌥⇧⌘`.
    public static func label(for modifiers: Set<ChordModifier>) -> String {
        let symbols: [(ChordModifier, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return (modifiers.contains(.function) ? "fn" : "")
            + symbols.filter { modifiers.contains($0.0) }.map(\.1).joined()
    }

    private func keyLabel(_ name: String) -> String {
        if let symbol = Self.keySymbols[name] { return symbol }
        if EngineKey.isFunctionKey(name) { return name.uppercased() }
        if let code = keyCode(for: name), let character = characterByCode[code],
            Self.isPrintable(character)
        {
            return (EngineKey.isKeypad(code) ? String(localized: "Keypad ") : "") + character.uppercased()
        }
        return name
    }

    /// Keypad Enter and Clear translate to control characters, which neither a file nor a label should show.
    private static func isPrintable(_ character: String) -> Bool {
        !character.isEmpty
            && !character.unicodeScalars.contains {
                EngineKey.whitespace.contains($0) || $0.properties.generalCategory == .control
            }
    }

    private static let keySymbols = [
        "leftarrow": "←", "rightarrow": "→", "uparrow": "↑", "downarrow": "↓", "return": "↩", "tab": "⇥",
        "space": String(localized: "Space"), "delete": "⌫", "escape": "⎋", "forwarddelete": "⌦", "home": "↖",
        "end": "↘",
        "pageup": "⇞", "pagedown": "⇟",
    ]
}

extension EngineKey {
    static func problem(in text: String, layout: KeyLayout = .positional) -> Problem? {
        problem(in: text, keyCode: layout.keyCode(for:))
    }
}
