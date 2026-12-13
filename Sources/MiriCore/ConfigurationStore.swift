import Foundation

/// Owns Miri's configuration file: creates it, reads it, and writes changes without touching anything else in it.
///
/// After any failure the store keeps the last valid settings. It never writes to a file it could not read correctly.
public final class ConfigurationStore {
    // Not interface text: the file header stays English, like the TOML keys it describes.
    static let header = """
        # Miri configuration.
        # Miri Settings writes this file, and you can also edit it by hand. Valid edits apply immediately.
        # Paneru keys keep their Paneru names. Miri-only settings are in [miri].
        # Miri derives [padding] and [windows.miri-gaps] from miri.inner_gap and miri.outer_gap.
        # [windows.miri-settings] keeps Miri's own windows floating.
        # [decorations.menu] hides the engine's menu bar item, because Miri has its own.
        # [bindings] starts with Miri's default shortcuts. Miri never changes a shortcut you set.
        # miri.default_bindings_version records which defaults Miri has offered, so a shortcut you delete stays deleted.
        # Miri owns [swipe.gesture]. fingers_count is present only while a tested strip swipe is on or being tested.
        # Miri also owns [swipe.scroll].window_step. It and [swipe.gesture].window_landing come from miri.strip_scrolling.

        """

    let url: URL
    let appBundleIdentifier: String
    public private(set) var settings = MiriSettings()
    public private(set) var issue: ConfigurationIssue?
    /// The keyboard layout that decides which chords press the same keys.
    public var layout: KeyLayout
    /// The strip swipe the engine should intercept for given settings, or `nil` for none. The app sets it, because
    /// the answer depends on the gesture test result and setup checks, which live outside the file.
    public var gestureFingers: (MiriSettings) -> GestureFingers? = { _ in nil }
    /// The finger count of the last write, so a change to it alone still reaches the file.
    private var writtenGestureFingers: GestureFingers?
    /// The Stop shortcuts Miri registers: `[miri].stop_shortcut` without the chords a `[bindings]` entry uses.
    /// When the engine would reject `[bindings]`, this keeps its previous value, as the engine keeps its old bindings.
    public private(set) var stopChordsToRegister = [DefaultBinding.stopChord]
    public private(set) var findWindowChordsToRegister: [Chord] = []
    /// Last valid per-chord app exclusions for Stop, kept if a later file edit is malformed.
    public private(set) var stopChordExclusions: [Chord: Set<String>] = [:]
    /// Last valid per-chord app exclusions for Find a window, kept if a later file edit is malformed.
    public private(set) var findWindowChordExclusions: [Chord: Set<String>] = [:]
    /// The default chords that an upgrade could not give an action, because another binding holds them.
    public private(set) var keptDefaults: [KeptDefault] = []
    /// The current file, when it was read correctly. Writes require it.
    private var document: TOMLDocument?

    public init(url: URL, appBundleIdentifier: String, layout: KeyLayout) {
        self.url = url
        self.appBundleIdentifier = appBundleIdentifier
        self.layout = layout
    }

    convenience init(url: URL, appBundleIdentifier: String) {
        self.init(url: url, appBundleIdentifier: appBundleIdentifier, layout: .positional)
    }

    public var shortcuts: Shortcuts? { document.map { Shortcuts(document: $0, layout: layout) } }

    public var windowRules: WindowRules? { document.map(WindowRules.init(document:)) }

    /// Reads the file, creating it with defaults when it is missing, then writes any derived engine keys it lacks.
    public func load(reduceMotion: Bool) {
        document = nil
        writtenGestureFingers = nil
        let text: String
        do {
            text = try read()
        } catch {
            issue = error
            return
        }
        do throws(ConfigurationIssue) {
            let parsed: TOMLDocument
            do { parsed = try TOMLDocument(text) } catch { throw .invalidTOML(error) }
            let bindings = DefaultBinding.inspect(in: parsed, layout: layout)
            let stopIssue = Shortcuts.applicationShortcutIssue(.stop, in: parsed, layout: layout)
            let findIssue = Shortcuts.applicationShortcutIssue(.findWindow, in: parsed, layout: layout)
            if case .usable = bindings {
                let shortcuts = Shortcuts(document: parsed, layout: layout)
                if stopIssue == nil {
                    stopChordsToRegister = shortcuts.chordsToRegister(for: .stop)
                    stopChordExclusions = Self.exclusions(for: stopChordsToRegister, using: shortcuts)
                }
                if findIssue == nil {
                    findWindowChordsToRegister = shortcuts.chordsToRegister(for: .findWindow)
                    findWindowChordExclusions = Self.exclusions(for: findWindowChordsToRegister, using: shortcuts)
                }
            }
            let read = try MiriSettings(document: parsed)
            if let issue = bindings.issue ?? stopIssue ?? findIssue { throw issue }
            document = parsed
            settings = read
            issue = nil
            try write(read, reduceMotion: reduceMotion)
        } catch {
            issue = error
        }
    }

    /// Validates and saves a change. On failure the file and the current settings stay unchanged.
    public func update(reduceMotion: Bool, _ change: (inout MiriSettings) -> Void) throws(ConfigurationIssue) {
        var changed = settings
        change(&changed)
        try changed.validate()
        guard document != nil else { throw issue ?? .unreadable(String(localized: "Reload the file and try again.")) }
        try write(changed, reduceMotion: reduceMotion, replacing: settings)
        settings = changed
    }

    /// Writes `[swipe.gesture].fingers_count` when `gestureFingers` now gives a different answer.
    /// Returns `true` when `gestureFingers` changed and a save was attempted.
    @discardableResult
    public func applyGestureFingers(reduceMotion: Bool) throws(ConfigurationIssue) -> Bool {
        guard document != nil, gestureFingers(settings) != writtenGestureFingers else { return false }
        try write(settings, reduceMotion: reduceMotion, replacing: settings)
        return true
    }

    /// Saves a change to the shortcuts. Throws `ShortcutRejection` when the chord is taken, or `ConfigurationIssue`.
    /// On failure the file stays unchanged. A reset backs up the file before replacing `[bindings]`.
    public func apply(_ edit: ShortcutEdit) throws {
        guard let current = document else {
            throw issue ?? ConfigurationIssue.unreadable(String(localized: "Reload the file and try again."))
        }
        let shortcuts = Shortcuts(document: current, layout: layout)
        let next: TOMLDocument
        do {
            switch edit {
            case .add(let chord, let action): next = try shortcuts.adding(chord, to: action)
            case .remove(let chord, let action): next = try shortcuts.removing(chord, from: action)
            case .move(let chord, let owner, let action):
                var cleaned = current
                // The owner can spell the same keys another way, such as `ctrl+alt-[` for `ctrl+alt-leftbracket`.
                for existing in shortcuts.chords(for: owner) where layout.conflicts(existing, chord) {
                    cleaned = try Shortcuts(document: cleaned, layout: layout).removing(existing, from: owner)
                }
                next = try Shortcuts(document: cleaned, layout: layout).adding(chord, to: action)
            case .addExclusion(let bundleID, let chord):
                next = try shortcuts.addingExclusion(bundleID, for: chord)
            case .removeExclusion(let bundleID, let chord):
                next = try shortcuts.removingExclusion(bundleID, for: chord)
            case .resetToDefaults: next = try shortcuts.resettingToDefaults()
            }
        } catch let error as TOMLEditError {
            throw ConfigurationIssue.notEditable(error.description)
        }
        try commit(
            next, replacing: current,
            backingUpBefore: edit == .resetToDefaults ? String(localized: "resetting shortcuts") : nil)
        issue = nil
        refreshKeptDefaults(in: next)
        let updatedShortcuts = Shortcuts(document: next, layout: layout)
        stopChordsToRegister = updatedShortcuts.chordsToRegister(for: .stop)
        findWindowChordsToRegister = updatedShortcuts.chordsToRegister(for: .findWindow)
        refreshApplicationChordExclusions(using: updatedShortcuts)
    }

    /// Saves a change to `[windows.miri-rule-*]` window rules. On failure the file stays unchanged.
    public func apply(_ edit: WindowRuleEdit) throws(ConfigurationIssue) {
        guard let current = document else {
            throw issue ?? .unreadable(String(localized: "Reload the file and try again."))
        }
        let rules = WindowRules(document: current)
        let next: TOMLDocument
        do {
            switch edit {
            case .save(let rule): next = try rules.saving(rule)
            case .remove(let id): next = try rules.removing(id: id)
            case .move(let id, let offset): next = try rules.moving(id: id, offset: offset)
            }
        } catch let error as TOMLEditError {
            throw .notEditable(error.description)
        } catch {
            throw .notEditable(String(describing: error))
        }
        try commit(next, replacing: current, backingUpBefore: nil)
        issue = nil
    }

    private func read() throws(ConfigurationIssue) -> String {
        let manager = FileManager.default
        if !manager.fileExists(atPath: url.path) {
            do {
                try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(Self.header.utf8).write(to: url, options: .withoutOverwriting)
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                // Another writer created it first. Read that file.
            } catch {
                throw .unwritable(error.localizedDescription)
            }
        }
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw .unreadable(error.localizedDescription) }
        guard let text = String(data: data, encoding: .utf8) else {
            throw .unreadable(String(localized: "The file is not UTF-8 text."))
        }
        return text
    }

    /// Writes `settings` into the file. A key the file defines in a form Miri does not rewrite is left alone, unless
    /// writing it is what changing `previous` to `settings` needs, in which case the save fails and names the key.
    ///
    /// Without `previous`, as on load, a skipped engine key means a setting is not in effect, so Miri reports it and
    /// writes nothing. The engine reads every table except `[miri]`.
    private func write(_ settings: MiriSettings, reduceMotion: Bool, replacing previous: MiriSettings? = nil)
        throws(ConfigurationIssue)
    {
        guard let current = document else { return }
        let fingers = gestureFingers(settings)
        let next: TOMLDocument
        do {
            let applied = try settings.applying(
                to: current, reduceMotion: reduceMotion, appBundleIdentifier: appBundleIdentifier,
                gestureFingers: fingers)
            if let previous, !applied.skipped.isEmpty {
                let before = try previous.applying(
                    to: current, reduceMotion: reduceMotion, appBundleIdentifier: appBundleIdentifier,
                    gestureFingers: writtenGestureFingers)
                // A key skipped both times still needs a write when the value Miri wants there changed.
                let needed = applied.skipped.filter { path, wanted in
                    before.skipped[path].map { $0 != wanted } ?? true
                }
                if let path = needed.keys.sorted().first {
                    throw TOMLEditError.notEditable(path: path)
                }
            } else if let path = applied.skipped.keys.filter({ !$0.hasPrefix("miri.") }).sorted().first {
                throw TOMLEditError.notEditable(path: path)
            }
            next = try DefaultBinding.adding(to: applied.document, layout: layout)
        } catch let error as TOMLEditError {
            throw .notEditable(error.description)
        } catch let error as ConfigurationIssue {
            throw error
        } catch {
            throw .notEditable(String(describing: error))
        }
        let versionPath = ["miri", "default_bindings_version"]
        let upgrades = current.value(at: versionPath) != next.value(at: versionPath)
        try commit(next, replacing: current, backingUpBefore: upgrades ? String(localized: "upgrading it") : nil)
        writtenGestureFingers = fingers
        refreshKeptDefaults(in: next)
        let updatedShortcuts = Shortcuts(document: next, layout: layout)
        stopChordsToRegister = updatedShortcuts.chordsToRegister(for: .stop)
        findWindowChordsToRegister = updatedShortcuts.chordsToRegister(for: .findWindow)
        refreshApplicationChordExclusions(using: updatedShortcuts)
    }

    private func refreshApplicationChordExclusions(using shortcuts: Shortcuts) {
        stopChordExclusions = Self.exclusions(for: stopChordsToRegister, using: shortcuts)
        findWindowChordExclusions = Self.exclusions(for: findWindowChordsToRegister, using: shortcuts)
    }

    private static func exclusions(for chords: [Chord], using shortcuts: Shortcuts) -> [Chord: Set<String>] {
        var result: [Chord: Set<String>] = [:]
        for chord in chords {
            let apps = shortcuts.excludedApps(for: chord)
            if !apps.isEmpty { result[chord] = Set(apps) }
        }
        return result
    }

    /// Reports each changed default that kept its old chords, and each chord of a version 4 or later action that
    /// another binding holds.
    private func refreshKeptDefaults(in document: TOMLDocument) {
        let shortcuts = Shortcuts(document: document, layout: layout)
        func owner(of chord: Chord, for action: ShortcutAction) -> ShortcutOwner? {
            guard case .usedBy(let owner) = shortcuts.rejection(adding: chord, to: action) else {
                return nil
            }
            return owner
        }
        let changes = DefaultBinding.keptChanges(in: document).compactMap { change -> KeptDefault? in
            let action = ShortcutAction.engine(command: EngineCommand.canonical(change.command)!)
            return change.wanted.lazy.compactMap { chord in
                owner(of: chord, for: action).map {
                    KeptDefault(action: action, kept: change.kept, wanted: chord, owner: $0)
                }
            }.first
        }
        guard case .integer(let offered) = document.value(at: ["miri", "default_bindings_version"]) else {
            keptDefaults = changes
            return
        }
        let additions = DefaultBinding.table.filter {
            $0.version >= DefaultBinding.reportsHeldChordsSince && $0.version <= offered
        }.flatMap { row -> [KeptDefault] in
            let action = ShortcutAction.engine(command: EngineCommand.canonical(row.command)!)
            let kept = shortcuts.chords(for: action)
            return row.chords.filter { chord in !kept.contains { layout.conflicts($0, chord) } }.compactMap { chord in
                owner(of: chord, for: action).map {
                    KeptDefault(action: action, kept: kept, wanted: chord, owner: $0)
                }
            }
        }
        keptDefaults = changes + additions
    }

    private func commit(_ next: TOMLDocument, replacing current: TOMLDocument, backingUpBefore backupReason: String?)
        throws(ConfigurationIssue)
    {
        guard next.text != current.text else { return }
        // Refuse to replace a file that changed since Miri read it. The file watcher reloads it instead.
        let onDisk: String
        do {
            onDisk = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw .unwritable(error.localizedDescription)
        }
        guard onDisk == current.text else {
            throw .unwritable(String(localized: "The file changed while Miri was saving. Miri reloaded it. Try again."))
        }
        if let backupReason { try backUp(current, before: backupReason) }
        do {
            try Data(next.text.utf8).write(to: url, options: .atomic)
        } catch {
            throw .unwritable(error.localizedDescription)
        }
        document = next
    }

    private func backUp(_ document: TOMLDocument, before reason: String) throws(ConfigurationIssue) {
        do {
            let backups = url.appendingPathExtension("backups")
            try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
            let backup = backups.appendingPathComponent(UUID().uuidString).appendingPathExtension("toml")
            try Data(document.text.utf8).write(to: backup, options: .withoutOverwriting)
        } catch {
            throw .unwritable(
                String(
                    localized:
                        "Miri could not back up the configuration before \(reason). \(error.localizedDescription)"))
        }
    }
}
