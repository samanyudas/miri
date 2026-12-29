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
    public private(set) var cheatSheetChordsToRegister = [DefaultBinding.cheatSheetChord]
    /// Last valid per-chord app exclusions for Stop, kept if a later file edit is malformed.
    public private(set) var stopChordExclusions: [Chord: Set<String>] = [:]
    /// Last valid per-chord app exclusions for Find a window, kept if a later file edit is malformed.
    public private(set) var findWindowChordExclusions: [Chord: Set<String>] = [:]
    /// Last valid per-chord app exclusions for Shortcut cheat sheet, kept if a later file edit is malformed.
    public private(set) var cheatSheetChordExclusions: [Chord: Set<String>] = [:]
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

    /// Reads and validates the file without creating directories, creating `config.toml`, writing backups, or saving.
    /// When the file does not exist yet, loads in-memory defaults (including default shortcuts) so read-only CLI queries
    /// leave the filesystem untouched.
    public func loadReadOnly(reduceMotion: Bool = false) {
        document = nil
        writtenGestureFingers = nil
        let manager = FileManager.default
        if !manager.fileExists(atPath: url.path) {
            do {
                let empty = try TOMLDocument(Self.header)
                let withDefaults = (try? DefaultBinding.adding(to: empty, layout: layout)) ?? empty
                document = withDefaults
                settings = MiriSettings()
                issue = nil
            } catch {
                issue = .unreadable(error.localizedDescription)
            }
            return
        }
        let text: String
        do {
            text = try String(contentsOf: url, encoding: .utf8)
        } catch {
            issue = .unreadable(error.localizedDescription)
            return
        }
        do throws(ConfigurationIssue) {
            let parsed: TOMLDocument
            do { parsed = try TOMLDocument(text) } catch { throw .invalidTOML(error) }
            let bindings = DefaultBinding.inspect(in: parsed, layout: layout)
            let stopIssue = Shortcuts.applicationShortcutIssue(.stop, in: parsed, layout: layout)
            let findIssue = Shortcuts.applicationShortcutIssue(.findWindow, in: parsed, layout: layout)
            let cheatSheetIssue = Shortcuts.applicationShortcutIssue(.cheatSheet, in: parsed, layout: layout)
            if case .usable = bindings {
                syncApplicationShortcuts(
                    from: parsed, stopIssue: stopIssue, findIssue: findIssue, cheatSheetIssue: cheatSheetIssue)
            }
            let read = try MiriSettings(document: parsed)
            if let issue = bindings.issue ?? stopIssue ?? findIssue ?? cheatSheetIssue { throw issue }
            document = parsed
            settings = read
            issue = nil
            // Run the same in-memory editability check as `load()` without committing to disk so inline engine tables
            // such as `options = { stack_limit = 3 }` surface the same `.notEditable` issue offline.
            do {
                let applied = try read.applying(
                    to: parsed, reduceMotion: reduceMotion, appBundleIdentifier: appBundleIdentifier,
                    gestureFingers: gestureFingers(read))
                if let path = applied.skipped.keys.filter({ !$0.hasPrefix("miri.") }).sorted().first {
                    throw TOMLEditError.notEditable(path: path)
                }
                _ = try DefaultBinding.adding(to: applied.document, layout: layout)
            } catch let error as TOMLEditError {
                issue = .notEditable(error.description)
            } catch let error as ConfigurationIssue {
                issue = error
            } catch {
                issue = .notEditable(String(describing: error))
            }
        } catch {
            issue = error
        }
    }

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
            let cheatSheetIssue = Shortcuts.applicationShortcutIssue(.cheatSheet, in: parsed, layout: layout)
            if case .usable = bindings {
                syncApplicationShortcuts(
                    from: parsed, stopIssue: stopIssue, findIssue: findIssue, cheatSheetIssue: cheatSheetIssue)
            }
            let read = try MiriSettings(document: parsed)
            if let issue = bindings.issue ?? stopIssue ?? findIssue ?? cheatSheetIssue { throw issue }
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
        guard document != nil else {
            throw issue ?? .unreadable(String(localized: "Fix the configuration file, save it, and try again."))
        }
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
            throw issue
                ?? ConfigurationIssue.unreadable(
                    String(localized: "Fix the configuration file, save it, and try again."))
        }
        let next: TOMLDocument
        do {
            next = try Shortcuts(document: current, layout: layout).applying(edit)
        } catch let error as TOMLEditError {
            throw ConfigurationIssue.notEditable(error.description)
        }
        try commit(
            next, replacing: current,
            backingUpBefore: edit == .resetToDefaults ? String(localized: "resetting shortcuts") : nil)
        clearTransientIssue()
        syncShortcutState(from: next)
    }

    /// Saves a change to `[windows.miri-rule-*]` window rules. On failure the file stays unchanged.
    public func apply(_ edit: WindowRuleEdit) throws(ConfigurationIssue) {
        guard let current = document else {
            throw issue ?? .unreadable(String(localized: "Fix the configuration file, save it, and try again."))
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
        clearTransientIssue()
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
        // `String(data:encoding:)` drops a leading byte order mark, so the next save would remove it from the file.
        guard let text = String(validating: data, as: UTF8.self) else {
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
        let hasUnresolvedEngineKeys: Bool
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
            hasUnresolvedEngineKeys = applied.skipped.keys.contains { !$0.hasPrefix("miri.") }
            next = try DefaultBinding.adding(to: applied.document, layout: layout)
        } catch let error as TOMLEditError {
            throw .notEditable(error.description)
        } catch let error as ConfigurationIssue {
            throw error
        } catch {
            throw .notEditable(String(describing: error))
        }
        let upgrades = current.value(at: DefaultBinding.versionPath) != next.value(at: DefaultBinding.versionPath)
        try commit(next, replacing: current, backingUpBefore: upgrades ? String(localized: "upgrading it") : nil)
        if !hasUnresolvedEngineKeys {
            issue = nil
        } else {
            clearTransientIssue()
        }
        writtenGestureFingers = fingers
        syncShortcutState(from: next)
    }

    /// Clears transient save errors (such as `.unwritable`) once a later save succeeds, while keeping
    /// `.notEditable` engine-key issues visible until the file itself resolves them.
    private func clearTransientIssue() {
        if case .notEditable = issue { return }
        issue = nil
    }

    private func syncShortcutState(from document: TOMLDocument) {
        let shortcuts = syncApplicationShortcuts(
            from: document, stopIssue: nil, findIssue: nil, cheatSheetIssue: nil)
        keptDefaults = shortcuts.keptDefaults()
    }

    @discardableResult
    private func syncApplicationShortcuts(
        from document: TOMLDocument,
        stopIssue: ConfigurationIssue?,
        findIssue: ConfigurationIssue?,
        cheatSheetIssue: ConfigurationIssue?
    ) -> Shortcuts {
        let shortcuts = Shortcuts(document: document, layout: layout)
        if stopIssue == nil {
            stopChordsToRegister = shortcuts.chordsToRegister(for: .stop)
            stopChordExclusions = Self.exclusions(for: stopChordsToRegister, using: shortcuts)
        }
        if findIssue == nil {
            findWindowChordsToRegister = shortcuts.chordsToRegister(for: .findWindow)
            findWindowChordExclusions = Self.exclusions(for: findWindowChordsToRegister, using: shortcuts)
        }
        if cheatSheetIssue == nil {
            cheatSheetChordsToRegister = shortcuts.chordsToRegister(for: .cheatSheet)
            cheatSheetChordExclusions = Self.exclusions(for: cheatSheetChordsToRegister, using: shortcuts)
        }
        return shortcuts
    }

    private static func exclusions(for chords: [Chord], using shortcuts: Shortcuts) -> [Chord: Set<String>] {
        var result: [Chord: Set<String>] = [:]
        for chord in chords {
            let apps = shortcuts.excludedApps(for: chord)
            if !apps.isEmpty { result[chord] = Set(apps) }
        }
        return result
    }

    private func resolvedWriteURL() -> URL {
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil else {
            return url
        }
        return url.resolvingSymlinksInPath()
    }

    private func commit(_ next: TOMLDocument, replacing current: TOMLDocument, backingUpBefore backupReason: String?)
        throws(ConfigurationIssue)
    {
        guard next.text != current.text else { return }
        let targetURL = resolvedWriteURL()
        // Refuse to replace a file that changed since Miri read it. The file watcher reloads it instead.
        let onDisk: Data
        do {
            onDisk = try Data(contentsOf: targetURL)
        } catch {
            throw .unwritable(error.localizedDescription)
        }
        guard onDisk == Data(current.text.utf8) else {
            throw .unwritable(
                String(localized: "The file changed while Miri was saving. Miri reloaded it - try your change again."))
        }
        if let backupReason { try backUp(current, before: backupReason) }
        do {
            try Data(next.text.utf8).write(to: targetURL, options: .atomic)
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
