import Foundation
import Testing

@testable import MiriCore

private struct ConfigFixture {
    let temp: TempDirectory
    var directory: URL { temp.url }
    var url: URL { temp.child("config.toml") }

    init(prefix: String) throws {
        temp = try TempDirectory(prefix: prefix, create: false)
    }

    func contents() throws -> String { try String(contentsOf: url, encoding: .utf8) }

    func store(_ text: String? = nil, load: Bool = false) throws -> ConfigurationStore {
        if let text {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        if load { store.load(reduceMotion: false) }
        return store
    }
}

struct ConfigurationStoreTests {
    private let fixture: ConfigFixture
    private var directory: URL { fixture.directory }
    private var url: URL { fixture.url }

    init() throws { fixture = try ConfigFixture(prefix: "miri-config") }

    private func contents() throws -> String { try fixture.contents() }

    @Test func createsTheFileWithAcceptedDefaultsAndDerivedEngineKeys() throws {
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        #expect(store.settings == MiriSettings())
        let document = try TOMLDocument(contents())
        #expect(document.text.hasPrefix(ConfigurationStore.header))
        #expect(
            document.value(at: ["options", "preset_column_widths"])
                == .array([0.25, 0.33, 0.5, 0.66, 0.75].map(TOMLValue.float)))
        #expect(document.value(at: ["options", "animation_speed"]) == .float(14))
        #expect(document.value(at: ["options", "new_window_width"]) == .float(0.5))
        #expect(document.value(at: ["options", "stack_limit"]) == .integer(5))
        #expect(document.value(at: ["options", "maximized_window_side"]) == .string("right"))
        #expect(document.value(at: ["options", "focus_on_close"]) == .string("left"))
        #expect(document.value(at: ["options", "auto_center"]) == .boolean(false))
        #expect(document.value(at: ["decorations", "active", "border", "enabled"]) == nil)
        #expect(document.value(at: ["miri", "new_window_width"]) == nil)
        #expect(document.value(at: ["options", "focus_follows_mouse"]) == .boolean(false))
        #expect(document.value(at: ["options", "mouse_follows_focus"]) == .boolean(false))
        #expect(document.value(at: ["options", "display_layout_policy"]) == .string("restore"))
        #expect(document.value(at: ["options", "portable_display_transfer"]) == .boolean(false))
        for side in ["top", "right", "bottom", "left"] {
            #expect(document.value(at: ["padding", side]) == .integer(4))
        }
        #expect(document.value(at: ["windows", "miri-gaps", "title"]) == .string(".*"))
        #expect(document.value(at: ["windows", "miri-gaps", "horizontal_padding"]) == .integer(4))
        #expect(document.value(at: ["windows", "miri-gaps", "vertical_padding"]) == .integer(4))
        #expect(document.value(at: ["decorations", "menu", "visible"]) == .boolean(false))
        #expect(
            document.value(at: ["windows", "miri-settings"])
                == .table([
                    "title": .string(".*"), "bundle_id": .string("io.github.samanyudas.miri"),
                    "floating": .boolean(true),
                ]))
    }

    @Test func loadingTwiceDoesNotRewriteTheFile() throws {
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        let first = try contents()
        let past = Date(timeIntervalSinceNow: -60)
        try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: url.path)
        let before = try FileManager.default.attributesOfItem(atPath: url.path)
        store.load(reduceMotion: false)
        let after = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect(try contents() == first)
        #expect(after[.systemFileNumber] as? NSNumber == before[.systemFileNumber] as? NSNumber)
        #expect(after[.modificationDate] as? Date == before[.modificationDate] as? Date)
    }

    @Test func parsesAndValidatesWidthPresetsText() throws {
        #expect(try MiriSettings.parseWidthPresets("0.25, 0.5, 0.75") == [0.25, 0.5, 0.75])
        #expect(throws: ConfigurationIssue.self) { _ = try MiriSettings.parseWidthPresets("0.25, abc") }
        #expect(throws: ConfigurationIssue.self) { _ = try MiriSettings.parseWidthPresets("0.5, 0.25") }
    }

    @Test func keepsUserContentWhenSaving() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = """
            # My notes
            [options]
            focus_follows_mouse = true # I like this

            [bindings]
            window_focus_west = "ctrl + alt - h"
            """
        try original.write(to: url, atomically: true, encoding: .utf8)
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        try store.update(reduceMotion: false) { $0.innerGap = 12 }
        let text = try contents()
        #expect(text.hasPrefix("# My notes\n[options]\nfocus_follows_mouse = true # I like this\n"))
        #expect(text.contains("[bindings]\nwindow_focus_west = \"ctrl + alt - h\"\n"))
        let document = try TOMLDocument(text)
        #expect(document.value(at: ["miri", "inner_gap"]) == .integer(12))
        #expect(document.value(at: ["windows", "miri-gaps", "horizontal_padding"]) == .integer(6))
        #expect(document.value(at: ["padding", "top"]) == .integer(2))
    }

    @Test func invalidTOMLKeepsTheLastValidSettingsAndTheFile() throws {
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        try store.update(reduceMotion: false) { $0.outerGap = 16 }
        let broken = try contents() + "\n[miri\n"
        try broken.write(to: url, atomically: true, encoding: .utf8)
        store.load(reduceMotion: false)
        guard case .invalidTOML(let error) = store.issue else {
            Issue.record("Expected a TOML error, got \(String(describing: store.issue))")
            return
        }
        #expect(error.line == broken.split(separator: "\n", omittingEmptySubsequences: false).count - 1)
        #expect(store.settings.outerGap == 16)
        #expect(throws: ConfigurationIssue.self) { try store.update(reduceMotion: false) { $0.outerGap = 4 } }
        #expect(try contents() == broken)
    }

    @Test func invalidValuesAreReportedByKey() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try "[miri]\ninner_gap = 99\n".write(to: url, atomically: true, encoding: .utf8)
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        guard case .invalidValue(let key, _) = store.issue else {
            Issue.record("Expected an invalid value, got \(String(describing: store.issue))")
            return
        }
        #expect(key == "miri.inner_gap")
        #expect(try contents() == "[miri]\ninner_gap = 99\n")
    }

    @Test func rejectsInvalidChangesWithoutWriting() throws {
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        let before = try contents()
        #expect(throws: ConfigurationIssue.self) {
            try store.update(reduceMotion: false) { $0.widthPresets = [0.5, 0.25] }
        }
        #expect(throws: ConfigurationIssue.self) { try store.update(reduceMotion: false) { $0.innerGap = -1 } }
        #expect(try contents() == before)
        #expect(store.settings == MiriSettings())
    }

    @Test func refusesToOverwriteAFileThatChangedSinceItWasRead() throws {
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        let external = try contents() + "\n# edited elsewhere\n"
        try external.write(to: url, atomically: true, encoding: .utf8)
        #expect(throws: ConfigurationIssue.self) { try store.update(reduceMotion: false) { $0.innerGap = 2 } }
        #expect(try contents() == external)
    }

    @Test func animationFollowsTheSettingAndReduceMotion() throws {
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: true)
        #expect(try TOMLDocument(contents()).value(at: ["options", "animation_speed"]) == nil)
        store.load(reduceMotion: false)
        #expect(try TOMLDocument(contents()).value(at: ["options", "animation_speed"]) == .float(14))
        try store.update(reduceMotion: false) { $0.animations = false }
        #expect(try TOMLDocument(contents()).value(at: ["options", "animation_speed"]) == nil)
    }

    @Test func writesTheNewWindowWidthOnlyWhenTheKeyIsAbsent() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let width = { [self] (text: String) throws -> TOMLValue? in
            try text.write(to: url, atomically: true, encoding: .utf8)
            ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri").load(reduceMotion: false)
            return try TOMLDocument(contents()).value(at: ["options", "new_window_width"])
        }
        #expect(try width("") == .float(0.5))
        #expect(try width("[options]\nnew_window_width = 0.75\n") == .float(0.75))
        #expect(try width("[options]\nnew_window_width = 1\n") == .integer(1))
    }

    @Test func reportsAFormMiriCannotRewrite() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try "padding = { top = 1 }\n".write(to: url, atomically: true, encoding: .utf8)
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        guard case .notEditable(let message) = store.issue else {
            Issue.record("Expected notEditable, got \(String(describing: store.issue))")
            return
        }
        #expect(message.contains("padding"))
        #expect(try contents() == "padding = { top = 1 }\n")
        try store.update(reduceMotion: false) { $0.widthPresets = [0.4, 0.6] }
        let saved = try TOMLDocument(contents())
        #expect(saved.text.hasPrefix("padding = { top = 1 }\n"))
        #expect(saved.value(at: ["options", "preset_column_widths"]) == .array([.float(0.4), .float(0.6)]))
        // Saving an unrelated setting or window rule must keep reporting the unresolved non-editable key.
        guard case .notEditable(let remainingAfterUpdate) = store.issue else {
            Issue.record("Expected unresolved notEditable issue to remain, got \(String(describing: store.issue))")
            return
        }
        #expect(remainingAfterUpdate.contains("padding"))
        try store.apply(
            WindowRuleEdit.save(
                WindowRule(bundleID: "com.example.app", matcher: .allWindows, placement: .float)))
        guard case .notEditable(let remainingAfterRule) = store.issue else {
            Issue.record(
                "Expected unresolved notEditable issue after rule save, got \(String(describing: store.issue))")
            return
        }
        #expect(remainingAfterRule.contains("padding"))
    }

    @Test func readsAndWritesSingleKeySwitchesAndChoices() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try """
        [miri]
        show_in_dock = false

        [options]
        maximized_window_side = "left"
        focus_on_close = "right"
        shared_edge_slices = true
        slide_window_pictures = true
        focus_follows_mouse = true
        mouse_follows_focus = true
        """.write(to: url, atomically: true, encoding: .utf8)
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        #expect(store.settings.showInDock == false)
        #expect(store.settings.maximizedWindowSide == .left)
        #expect(store.settings.focusOnClose == .right)
        #expect(store.settings.sharedEdgeSlices)
        #expect(store.settings.slideWindowPictures)
        #expect(store.settings.focusFollowsMouse)
        #expect(store.settings.mouseFollowsFocus)
        try store.update(reduceMotion: false) {
            $0.showInDock = true
            $0.maximizedWindowSide = .right
            $0.focusOnClose = .left
            $0.sharedEdgeSlices = false
            $0.slideWindowPictures = false
            $0.focusFollowsMouse = false
            $0.mouseFollowsFocus = false
        }
        let saved = try TOMLDocument(contents())
        #expect(saved.value(at: ["miri", "show_in_dock"]) == .boolean(true))
        #expect(saved.value(at: ["options", "maximized_window_side"]) == .string("right"))
        #expect(saved.value(at: ["options", "focus_on_close"]) == .string("left"))
        #expect(saved.value(at: ["options", "shared_edge_slices"]) == .boolean(false))
        #expect(saved.value(at: ["options", "slide_window_pictures"]) == .boolean(false))
        #expect(saved.value(at: ["options", "focus_follows_mouse"]) == .boolean(false))
        #expect(saved.value(at: ["options", "mouse_follows_focus"]) == .boolean(false))
    }

    @Test func desktopSettingsKeepTheirDefaultsUntilTheUserChangesThem() throws {
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        #expect(!store.settings.menuBarDesktopNumber)
        #expect(store.settings.keepEmptyDesktops)
        #expect(!store.settings.desktopNumberOnSwitch)
        // An unrelated change adds neither engine key.
        try store.update(reduceMotion: false) { $0.showInDock = false }
        #expect(try TOMLDocument(contents()).value(at: ["options", "reap_empty_workspaces"]) == nil)
        #expect(try TOMLDocument(contents()).value(at: ["decorations", "workspace_popup_status"]) == nil)

        try store.update(reduceMotion: false) {
            $0.menuBarDesktopNumber = true
            $0.keepEmptyDesktops = false
            $0.desktopNumberOnSwitch = true
        }
        let relaunched = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        relaunched.load(reduceMotion: false)
        #expect(relaunched.issue == nil)
        #expect(relaunched.settings.menuBarDesktopNumber)
        #expect(!relaunched.settings.keepEmptyDesktops)
        #expect(relaunched.settings.desktopNumberOnSwitch)
        let saved = try TOMLDocument(contents())
        #expect(saved.value(at: ["miri", "menu_bar_desktop_number"]) == .boolean(true))
        #expect(saved.value(at: ["options", "reap_empty_workspaces"]) == .boolean(true))
        #expect(saved.value(at: ["decorations", "workspace_popup_status"]) == .boolean(true))

        try relaunched.update(reduceMotion: false) {
            $0.keepEmptyDesktops = true
            $0.desktopNumberOnSwitch = false
        }
        #expect(try TOMLDocument(contents()).value(at: ["options", "reap_empty_workspaces"]) == .boolean(false))
        #expect(try TOMLDocument(contents()).value(at: ["decorations", "workspace_popup_status"]) == .boolean(false))
    }

    @Test func overviewPicturesAreOnAndTheSwipeIsOffUntilTheUserChangesThem() throws {
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        #expect(store.settings.overviewPreviews)
        #expect(store.settings.overviewFingers == nil)
        // An unrelated change adds neither key.
        try store.update(reduceMotion: false) { $0.showInDock = false }
        #expect(try TOMLDocument(contents()).value(at: ["overview", "previews"]) == nil)
        #expect(try TOMLDocument(contents()).value(at: ["swipe", "gesture", "overview_fingers"]) == nil)

        try store.update(reduceMotion: false) {
            $0.overviewPreviews = false
            $0.overviewFingers = .three
        }
        let relaunched = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        relaunched.load(reduceMotion: false)
        #expect(relaunched.issue == nil)
        #expect(!relaunched.settings.overviewPreviews)
        #expect(relaunched.settings.overviewFingers == .three)
        #expect(try TOMLDocument(contents()).value(at: ["swipe", "gesture", "overview_fingers"]) == .integer(3))

        try relaunched.update(reduceMotion: false) {
            $0.overviewPreviews = true
            $0.overviewFingers = nil
        }
        #expect(try TOMLDocument(contents()).value(at: ["overview", "previews"]) == .boolean(true))
        #expect(try TOMLDocument(contents()).value(at: ["swipe", "gesture", "overview_fingers"]) == nil)
    }

    @Test(arguments: [
        ("miri", "show_in_dock", "0"),
        ("overview", "previews", "1"),
        ("swipe.gesture", "overview_fingers", "5"),
        ("swipe.gesture", "overview_fingers", "\"three\""),
        ("options", "maximized_window_side", "\"up\""),
        ("options", "maximized_window_side", "1"),
        ("options", "focus_on_close", "\"up\""),
        ("options", "focus_on_close", "1"),
        ("options", "auto_center", "1"),
        ("options", "auto_center", "\"never\""),
        ("options", "auto_center", "\"always\""),
        ("options", "new_window_width", "0"),
        ("options", "new_window_width", "1.5"),
        ("options", "new_window_width", "\"half\""),
        ("miri", "new_window_width", "\"custom\""),
        ("decorations.active.border", "enabled", "1"),
        ("decorations.active.border", "color", "\"blue\""),
        ("decorations.active.border", "color", "\"#12345\""),
        ("decorations.active.border", "width", "-1"),
        ("decorations.active.border", "width", "\"wide\""),
        ("options", "shared_edge_slices", "\"yes\""),
        ("options", "focus_follows_mouse", "1"),
        ("options", "mouse_follows_focus", "1"),
        ("options", "display_layout_policy", "\"move\""),
        ("options", "display_layout_policy", "\"Restore\""),
        ("options", "display_layout_policy", "1"),
        ("options", "portable_display_transfer", "1"),
        ("options", "portable_display_transfer", "\"yes\""),
        ("options", "reap_empty_workspaces", "1"),
        ("decorations", "workspace_popup_status", "\"yes\""),
        ("miri", "dim_inactive_windows", "1"),
        ("miri", "dim_inactive_percent", "95"),
        ("miri", "miri_dock_placement", "\"top\""),
        ("miri", "miri_dock_visibility", "\"never\""),
        ("miri", "miri_dock_hide_delay_ms", "50"),
    ])
    func rejectsInvalidSingleKeyValues(section: String, key: String, raw: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let text = "[\(section)]\n\(key) = \(raw)\n"
        try text.write(to: url, atomically: true, encoding: .utf8)
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        guard case .invalidValue(let reportedKey, let message) = store.issue else {
            Issue.record("Expected invalidValue for \(section).\(key), got \(String(describing: store.issue))")
            return
        }
        #expect(reportedKey == "\(section).\(key)")
        #expect(message.contains("\(section).\(key)"))
        #expect(try contents() == text)
    }

    @Test(arguments: [
        ("restore", DisplayLayoutPolicy.restore, true),
        ("keep", DisplayLayoutPolicy.keep, false),
        ("rules", DisplayLayoutPolicy.rules, true),
    ])
    func readsEachDisplayLayoutPolicyAndTransfer(raw: String, policy: DisplayLayoutPolicy, transfer: Bool) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let text = "[options]\ndisplay_layout_policy = \"\(raw)\"\nportable_display_transfer = \(transfer)\n"
        try text.write(to: url, atomically: true, encoding: .utf8)
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        #expect(store.settings.displayLayoutPolicy == policy)
        #expect(store.settings.portableDisplayTransfer == transfer)
    }

    @Test func displayLayoutChoicesSurviveARestart() throws {
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        for policy in DisplayLayoutPolicy.allCases {
            for transfer in [true, false] {
                try store.update(reduceMotion: false) {
                    $0.displayLayoutPolicy = policy
                    $0.portableDisplayTransfer = transfer
                }
                let document = try TOMLDocument(contents())
                #expect(document.value(at: ["options", "display_layout_policy"]) == .string(policy.rawValue))
                #expect(document.value(at: ["options", "portable_display_transfer"]) == .boolean(transfer))
                let relaunched = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
                relaunched.load(reduceMotion: false)
                #expect(relaunched.issue == nil)
                #expect(relaunched.settings.displayLayoutPolicy == policy)
                #expect(relaunched.settings.portableDisplayTransfer == transfer)
                #expect(try contents() == document.text)
            }
        }
    }

    @Test func dimInactiveWindowsRoundTripsAndWritesEngineKeys() throws {
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        #expect(store.settings.dimInactiveWindows == false)
        #expect(store.settings.dimInactivePercent == 25)
        #expect(store.settings.dimFloatingWindows == false)

        try store.update(reduceMotion: false) {
            $0.dimInactiveWindows = true
            $0.dimInactivePercent = 40
            $0.dimFloatingWindows = true
        }
        let enabled = try TOMLDocument(contents())
        #expect(enabled.value(at: ["miri", "dim_inactive_windows"]) == .boolean(true))
        #expect(enabled.value(at: ["miri", "dim_inactive_percent"]) == .integer(40))
        #expect(enabled.value(at: ["decorations", "inactive", "dim", "opacity"]) == .float(-0.4))
        #expect(enabled.value(at: ["decorations", "inactive", "dim", "opacity_night"]) == nil)
        #expect(enabled.value(at: ["decorations", "inactive", "dim", "dim_floating"]) == .boolean(true))
        #expect(enabled.value(at: ["decorations", "inactive", "dim", "color"]) == nil)

        try store.update(reduceMotion: false) {
            $0.dimInactiveWindows = false
        }
        let disabled = try TOMLDocument(contents())
        #expect(disabled.value(at: ["miri", "dim_inactive_windows"]) == .boolean(false))
        #expect(disabled.value(at: ["miri", "dim_inactive_percent"]) == .integer(40))
        #expect(disabled.value(at: ["decorations", "inactive", "dim", "opacity"]) == nil)
        #expect(disabled.value(at: ["decorations", "inactive", "dim", "dim_floating"]) == .boolean(true))
    }

    @Test func loadingExistingNativeDimConfigPreservesKeysWhenMiriDimIsOff() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try """
        [decorations.inactive.dim]
        opacity = -0.15
        opacity_night = -0.25
        """.write(to: url, atomically: true, encoding: .utf8)
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        #expect(store.settings.dimInactiveWindows == false)
        let saved = try TOMLDocument(contents())
        #expect(saved.value(at: ["decorations", "inactive", "dim", "opacity"]) == .float(-0.15))
        #expect(saved.value(at: ["decorations", "inactive", "dim", "opacity_night"]) == .float(-0.25))
    }

    @Test func loadingExistingCutoutDimConfigPreservesColorAndOpacityWhenMiriDimIsOff() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try """
        [decorations.inactive.dim]
        color = "#000000"
        opacity = 0.3
        """.write(to: url, atomically: true, encoding: .utf8)
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        #expect(store.settings.dimInactiveWindows == false)
        let saved = try TOMLDocument(contents())
        #expect(saved.value(at: ["decorations", "inactive", "dim", "color"]) == .string("#000000"))
        #expect(saved.value(at: ["decorations", "inactive", "dim", "opacity"]) == .float(0.3))
    }

    @Test func newWindowWidthRoundTripsRatiosAppSizeAndHandWrittenOverrides() throws {
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        #expect(store.settings.newWindowWidth == .ratio(0.5))
        #expect(try TOMLDocument(contents()).value(at: ["options", "new_window_width"]) == .float(0.5))
        #expect(try TOMLDocument(contents()).value(at: ["miri", "new_window_width"]) == nil)

        try store.update(reduceMotion: false) { $0.newWindowWidth = .appSize }
        let appSizeDoc = try TOMLDocument(contents())
        #expect(appSizeDoc.value(at: ["options", "new_window_width"]) == nil)
        #expect(appSizeDoc.value(at: ["miri", "new_window_width"]) == .string("app"))

        // Reloading keeps appSize without writing options.new_window_width back.
        let reloaded = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        reloaded.load(reduceMotion: false)
        #expect(reloaded.issue == nil)
        #expect(reloaded.settings.newWindowWidth == .appSize)
        #expect(try TOMLDocument(contents()).value(at: ["options", "new_window_width"]) == nil)

        // Switching to a ratio writes options.new_window_width and removes miri.new_window_width.
        try reloaded.update(reduceMotion: false) { $0.newWindowWidth = .ratio(0.33) }
        let ratioDoc = try TOMLDocument(contents())
        #expect(ratioDoc.value(at: ["options", "new_window_width"]) == .float(0.33))
        #expect(ratioDoc.value(at: ["miri", "new_window_width"]) == nil)

        // A hand-edited options.new_window_width overrides a stale miri.new_window_width marker.
        try "[miri]\nnew_window_width = \"app\"\n\n[options]\nnew_window_width = 0.66\n"
            .write(to: url, atomically: true, encoding: .utf8)
        let handEdited = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        handEdited.load(reduceMotion: false)
        #expect(handEdited.issue == nil)
        #expect(handEdited.settings.newWindowWidth == .ratio(0.66))
        #expect(try TOMLDocument(contents()).value(at: ["options", "new_window_width"]) == .float(0.66))
        #expect(try TOMLDocument(contents()).value(at: ["miri", "new_window_width"]) == nil)

        // Offered options preserve a saved hand-written ratio even after selecting another preset.
        #expect(
            NewWindowWidth.offeredOptions(
                presets: [0.33, 0.5, 0.66], preserving: .ratio(0.42), selected: .ratio(0.5)
            ) == [.ratio(0.33), .ratio(0.5), .ratio(0.66), .ratio(0.42), .appSize])
    }

    @Test func autoCenterRoundTrips() throws {
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        #expect(store.settings.autoCenter == .off)

        try store.update(reduceMotion: false) { $0.autoCenter = .wide }
        #expect(try TOMLDocument(contents()).value(at: ["options", "auto_center"]) == .string("wide"))

        let reloadedWide = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        reloadedWide.load(reduceMotion: false)
        #expect(reloadedWide.issue == nil)
        #expect(reloadedWide.settings.autoCenter == .wide)

        try store.update(reduceMotion: false) { $0.autoCenter = .always }
        #expect(try TOMLDocument(contents()).value(at: ["options", "auto_center"]) == .boolean(true))

        let reloadedAlways = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        reloadedAlways.load(reduceMotion: false)
        #expect(reloadedAlways.issue == nil)
        #expect(reloadedAlways.settings.autoCenter == .always)

        try store.update(reduceMotion: false) { $0.autoCenter = .off }
        #expect(try TOMLDocument(contents()).value(at: ["options", "auto_center"]) == .boolean(false))

        let reloadedOff = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        reloadedOff.load(reduceMotion: false)
        #expect(reloadedOff.issue == nil)
        #expect(reloadedOff.settings.autoCenter == .off)
    }

    @Test func autoCenterPreservesExistingBooleanTomlFiles() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (raw, expected) in [("true", AutoCenterMode.always), ("false", AutoCenterMode.off)] {
            try "[options]\nauto_center = \(raw)\n".write(to: url, atomically: true, encoding: .utf8)
            let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
            store.load(reduceMotion: false)
            #expect(store.issue == nil)
            #expect(store.settings.autoCenter == expected)
        }
    }

    @Test func focusBorderRoundTripsAndPreservesHandWrittenConfig() throws {
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        #expect(store.settings.focusBorder == false)
        #expect(store.settings.focusBorderColor == MiriSettings.defaultFocusBorderColor)
        #expect(store.settings.focusBorderWidth == 2.0)
        #expect(try TOMLDocument(contents()).value(at: ["decorations", "active", "border", "enabled"]) == nil)

        try store.update(reduceMotion: false) {
            $0.focusBorder = true
            $0.focusBorderColor = "#1F9D55"
            $0.focusBorderWidth = 3.0
        }
        let enabled = try TOMLDocument(contents())
        #expect(enabled.value(at: ["decorations", "active", "border", "enabled"]) == .boolean(true))
        #expect(enabled.value(at: ["decorations", "active", "border", "color"]) == .string("#1F9D55"))
        #expect(enabled.value(at: ["decorations", "active", "border", "width"]) == .float(3.0))

        // Turning off keeps the chosen color and width for when it is turned back on.
        try store.update(reduceMotion: false) { $0.focusBorder = false }
        let disabled = try TOMLDocument(contents())
        #expect(disabled.value(at: ["decorations", "active", "border", "enabled"]) == .boolean(false))
        #expect(disabled.value(at: ["decorations", "active", "border", "color"]) == .string("#1F9D55"))
        #expect(disabled.value(at: ["decorations", "active", "border", "width"]) == .float(3.0))

        // Hand-written lowercase color, integer width, and color_night survive load unchanged,
        // and changing color in Settings removes color_night so the new color applies in dark mode too.
        try """
        [decorations.active.border]
        enabled = true
        color = "#ff00aa"
        color_night = "#ffffff"
        width = 4
        """.write(to: url, atomically: true, encoding: .utf8)
        let custom = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        custom.load(reduceMotion: false)
        #expect(custom.issue == nil)
        #expect(custom.settings.focusBorder == true)
        #expect(custom.settings.focusBorderColor == "#FF00AA")
        #expect(custom.settings.focusBorderWidth == 4.0)
        let preserved = try TOMLDocument(contents())
        #expect(preserved.value(at: ["decorations", "active", "border", "color"]) == .string("#ff00aa"))
        #expect(preserved.value(at: ["decorations", "active", "border", "color_night"]) == .string("#ffffff"))
        #expect(preserved.value(at: ["decorations", "active", "border", "width"]) == .integer(4))

        try custom.update(reduceMotion: false) { $0.focusBorderColor = "#4F6BF5" }
        let recolored = try TOMLDocument(contents())
        #expect(recolored.value(at: ["decorations", "active", "border", "color"]) == .string("#4F6BF5"))
        #expect(recolored.value(at: ["decorations", "active", "border", "color_night"]) == nil)
        #expect(recolored.value(at: ["decorations", "active", "border", "width"]) == .integer(4))

        // Legacy options.border_active_window = true (including widths outside the Stepper range) is reflected on load
        // without rewriting the border keys, and overridden cleanly when turned off.
        try "[options]\nborder_active_window = true\nborder_color = \"#00AAFF\"\nborder_width = 10\n"
            .write(to: url, atomically: true, encoding: .utf8)
        let legacy = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        legacy.load(reduceMotion: false)
        #expect(legacy.issue == nil)
        #expect(legacy.settings.focusBorder == true)
        #expect(legacy.settings.focusBorderColor == "#00AAFF")
        #expect(legacy.settings.focusBorderWidth == 10.0)
        #expect(try TOMLDocument(contents()).value(at: ["decorations", "active", "border", "width"]) == nil)
        try legacy.update(reduceMotion: false) { $0.focusBorder = false }
        #expect(
            try TOMLDocument(contents()).value(at: ["decorations", "active", "border", "enabled"]) == .boolean(false))

        // Hand-written decorations.active.border.width outside the 1...6 Stepper range loads and stays untouched.
        let outOfRangeWidths: [(raw: String, loaded: Double, toml: TOMLValue)] = [
            ("0.5", 0.5, .float(0.5)),
            ("8", 8.0, .integer(8)),
        ]
        for entry in outOfRangeWidths {
            try "[decorations.active.border]\nenabled = true\nwidth = \(entry.raw)\n"
                .write(to: url, atomically: true, encoding: .utf8)
            let wide = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
            wide.load(reduceMotion: false)
            #expect(wide.issue == nil)
            #expect(wide.settings.focusBorderWidth == entry.loaded)
            #expect(try TOMLDocument(contents()).value(at: ["decorations", "active", "border", "width"]) == entry.toml)
        }
    }
}

struct ConfigurationIssueMenuSummaryTests {
    private let fixture: ConfigFixture

    init() throws { fixture = try ConfigFixture(prefix: "miri-menu-summary") }

    private func issue(_ text: String) throws -> ConfigurationIssue? {
        try fixture.store(text, load: true).issue
    }

    @Test func showsTheLineAndMessageOfASyntaxError() throws {
        let summary = try #require(try issue("[miri]\ninner_gap = 4\nouter_gap =\n")?.menuSummary)
        #expect(summary.contains("line 3:"))
        #expect(!summary.hasSuffix("…"))
    }

    @Test func keepsAnUnclosedTableHeaderWhole() throws {
        let summary = try #require(try issue("[miri\n")?.menuSummary)
        #expect(summary.contains("line 1:"))
        #expect(summary.count <= 80)
        #expect(!summary.hasSuffix("…"))
    }

    @Test func cutsALongErrorButKeepsItsLine() throws {
        let summary = try #require(try issue("[miri]\n\(String(repeating: "a", count: 80))\n")?.menuSummary)
        #expect(summary.contains("line 2:"))
        #expect(summary.hasSuffix("…"))
        #expect(summary.count == 80)
    }

    @Test func showsOtherIssuesWithoutALine() {
        let summary = ConfigurationIssue.invalidValue(key: "miri.inner_gap", message: "Something is wrong.").menuSummary
        #expect(!summary.contains("line "))
        #expect(summary.contains("Something is wrong."))
    }
}

struct StackLimitConfigurationTests {
    private let fixture: ConfigFixture

    init() throws { fixture = try ConfigFixture(prefix: "miri-stack-limit") }

    private func contents() throws -> String { try fixture.contents() }

    private func store(_ text: String) throws -> ConfigurationStore {
        try fixture.store(text, load: true)
    }

    @Test func readsANumberOrFit() throws {
        #expect(try store("[options]\nstack_limit = 3\n").settings.stackLimit == .count(3))
        #expect(try store("[options]\nstack_limit = \"fit\"\n").settings.stackLimit == .fit)
    }

    @Test func writesTheChoiceAsTheEngineReadsIt() throws {
        let store = try store("")
        try store.update(reduceMotion: false) { $0.stackLimit = .fit }
        #expect(try TOMLDocument(contents()).value(at: ["options", "stack_limit"]) == .string("fit"))
        try store.update(reduceMotion: false) { $0.stackLimit = .count(2) }
        #expect(try TOMLDocument(contents()).value(at: ["options", "stack_limit"]) == .integer(2))
        #expect(store.settings.stackLimit == .count(2))
    }

    @Test func rejectsValuesTheEngineRejects() throws {
        for bad in ["0", "-1", "\"bogus\"", "2.5", "true"] {
            let text = "[options]\nstack_limit = \(bad)\n"
            let store = try store(text)
            guard case .invalidValue(let key, let message) = store.issue else {
                Issue.record("Expected invalidValue for \(bad), got \(String(describing: store.issue))")
                continue
            }
            #expect(key == "options.stack_limit", "\(bad)")
            #expect(!message.isEmpty, "\(bad)")
            #expect(try contents() == text)
        }
    }

    @Test func refusesAZeroLimitWithoutWriting() throws {
        let store = try store("[options]\nstack_limit = 4\n")
        let before = try contents()
        #expect(throws: ConfigurationIssue.self) { try store.update(reduceMotion: false) { $0.stackLimit = .count(0) } }
        #expect(try contents() == before)
        #expect(store.settings.stackLimit == .count(4))
    }

    @Test func countsWhatFitsAsTheEngineDoes() {
        #expect(StackLimit.fitCount(columnHeight: 1270) == 6)
        #expect(StackLimit.fitCount(columnHeight: 748) == 3)
        #expect(StackLimit.fitCount(columnHeight: 1399.5) == 6)
        #expect(StackLimit.fitCount(columnHeight: 1400) == 7)
        #expect(StackLimit.fitCount(columnHeight: 150) == 1)
    }

    @Test func offeredCountsKeepALargerHandSetNumberWithoutListingEveryCount() {
        #expect(StackLimit.offeredCounts(fit: 3, configured: .fit) == [1, 2, 3])
        #expect(StackLimit.offeredCounts(fit: 3, configured: .count(2)) == [1, 2, 3])
        #expect(StackLimit.offeredCounts(fit: 3, configured: .count(9)) == [1, 2, 3, 9])
        #expect(StackLimit.offeredCounts(fit: 6, configured: .count(Int.max)) == [1, 2, 3, 4, 5, 6, Int.max])
        #expect(StackLimit.offeredCounts(fit: 0, configured: .fit) == [1])
    }

    @Test func stackLayoutDefaultsPersistsValidatesAndUpdatesStackLimitChoices() throws {
        let defaultStore = try store("")
        #expect(defaultStore.settings.stackLayout == .split)
        #expect(try TOMLDocument(contents()).value(at: ["options", "stack_layout"]) == .string("split"))

        try defaultStore.update(reduceMotion: false) { $0.stackLayout = .fullHeight }
        #expect(defaultStore.settings.stackLayout == .fullHeight)
        #expect(try TOMLDocument(contents()).value(at: ["options", "stack_layout"]) == .string("full_height"))

        let reloaded = try store(try contents())
        #expect(reloaded.settings.stackLayout == .fullHeight)

        try defaultStore.update(reduceMotion: false) { $0.stackLayout = .split }
        #expect(try TOMLDocument(contents()).value(at: ["options", "stack_layout"]) == .string("split"))

        for bad in ["\"tabbed\"", "true", "1"] {
            let text = "[options]\nstack_layout = \(bad)\n"
            let badStore = try store(text)
            guard case .invalidValue(let key, let message) = badStore.issue else {
                Issue.record("Expected invalidValue for \(bad), got \(String(describing: badStore.issue))")
                continue
            }
            #expect(key == "options.stack_layout", "\(bad)")
            #expect(!message.isEmpty, "\(bad)")
            #expect(try contents() == text)
        }

        // Windows per stack switches "Fit the display" to "No limit" and offers numeric caps without height capping.
        #expect(StackLimit.unlimitedOptionTitle(for: .split) == String(localized: "Fit the display"))
        #expect(StackLimit.unlimitedOptionTitle(for: .fullHeight) == String(localized: "No limit"))
        #expect(StackLimit.offeredCounts(fit: 3, configured: .fit, layout: .fullHeight) == [1, 2, 3, 4, 5, 6, 7, 8])
        #expect(
            StackLimit.offeredCounts(fit: 3, configured: .count(12), layout: .fullHeight)
                == [1, 2, 3, 4, 5, 6, 7, 8, 12])
        #expect(StackLimit.offeredCounts(fit: 10, configured: .fit, layout: .fullHeight) == Array(1...10))
    }
}

struct GestureConfigurationTests {
    private let fixture: ConfigFixture
    private var directory: URL { fixture.directory }
    private var url: URL { fixture.url }

    init() throws { fixture = try ConfigFixture(prefix: "miri-gesture") }

    private func contents() throws -> String { try fixture.contents() }

    private func store(_ text: String? = nil) throws -> ConfigurationStore {
        try fixture.store(text)
    }

    @Test func aNewFileHasTheSwipeOffAndFollowingTheFingers() throws {
        let store = try store()
        store.load(reduceMotion: false)
        let document = try TOMLDocument(contents())
        #expect(document.value(at: ["miri", "strip_gesture"]) == .string("off"))
        #expect(document.value(at: ["miri", "reverse_swipe"]) == .boolean(false))
        #expect(
            document.value(at: ["swipe", "gesture"])
                == .table([
                    "direction": .string("Natural"), "vertical": .boolean(false), "window_landing": .boolean(false),
                    "target": .string("pointer"),
                ]))
    }

    @Test func writesTheFingerCountOnlyWhileASwipeIsActive() throws {
        let store = try store("[miri]\nstrip_gesture = \"four\"\n")
        var active: GestureFingers?
        store.gestureFingers = { settings in active == nil ? nil : settings.stripGesture.fingers }
        store.load(reduceMotion: false)
        #expect(store.settings.stripGesture == .four)
        #expect(try TOMLDocument(contents()).value(at: ["swipe", "gesture", "fingers_count"]) == nil)
        active = .four
        try store.applyGestureFingers(reduceMotion: false)
        #expect(try TOMLDocument(contents()).value(at: ["swipe", "gesture", "fingers_count"]) == .integer(4))
        try store.update(reduceMotion: false) { $0.stripGesture = .three }
        #expect(try TOMLDocument(contents()).value(at: ["swipe", "gesture", "fingers_count"]) == .integer(3))
        active = nil
        try store.applyGestureFingers(reduceMotion: false)
        let document = try TOMLDocument(contents())
        #expect(document.value(at: ["swipe", "gesture", "fingers_count"]) == nil)
        #expect(document.value(at: ["miri", "strip_gesture"]) == .string("three"))
    }

    @Test func writesTheDirectionFromReverseSwipe() throws {
        let store = try store("[miri]\nreverse_swipe = true\n")
        store.load(reduceMotion: false)
        #expect(try TOMLDocument(contents()).value(at: ["swipe", "gesture", "direction"]) == .string("Reversed"))
        try store.update(reduceMotion: false) { $0.reverseSwipe = false }
        #expect(try TOMLDocument(contents()).value(at: ["swipe", "gesture", "direction"]) == .string("Natural"))
    }

    @Test func removesLegacyAndHandEditedSwipeKeysButKeepsTheRest() throws {
        let store = try store(
            """
            # keep me
            [options]
            swipe_gesture_fingers = 3
            swipe_gesture_direction = "Reversed"
            focus_follows_mouse = true

            [swipe]
            sensitivity = 0.5 # mine

            [swipe.gesture]
            fingers_count = 3
            """)
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        let text = try contents()
        #expect(text.hasPrefix("# keep me\n[options]\nfocus_follows_mouse = true\n"))
        #expect(text.contains("[swipe]\nsensitivity = 0.5 # mine\n"))
        let document = try TOMLDocument(text)
        #expect(document.value(at: ["options", "swipe_gesture_fingers"]) == nil)
        #expect(document.value(at: ["options", "swipe_gesture_direction"]) == nil)
        #expect(
            document.value(at: ["swipe", "gesture"])
                == .table([
                    "direction": .string("Natural"), "vertical": .boolean(false), "window_landing": .boolean(false),
                    "target": .string("pointer"),
                ]))
    }

    @Test func reportsAnUnknownStripGestureByKey() throws {
        let store = try store("[miri]\nstrip_gesture = \"five\"\n")
        store.load(reduceMotion: false)
        guard case .invalidValue(let key, let message) = store.issue else {
            Issue.record("Expected invalidValue, got \(String(describing: store.issue))")
            return
        }
        #expect(key == "miri.strip_gesture")
        #expect(!message.isEmpty)
        #expect(try contents() == "[miri]\nstrip_gesture = \"five\"\n")
    }

    @Test func scrollsContinuouslyByDefault() throws {
        let store = try store()
        store.load(reduceMotion: false)
        #expect(store.settings.stripScrolling == .continuous)
        let document = try TOMLDocument(contents())
        #expect(document.value(at: ["miri", "strip_scrolling"]) == .string("continuous"))
        #expect(document.value(at: ["swipe", "gesture", "window_landing"]) == .boolean(false))
        #expect(document.value(at: ["swipe", "scroll"]) == .table(["window_step": .boolean(false)]))
    }

    @Test func windowByWindowTurnsOnWindowLandingAndWheelStepsAndSurvivesARestart() throws {
        let store = try store()
        store.load(reduceMotion: false)
        try store.update(reduceMotion: false) { $0.stripScrolling = .window }
        let document = try TOMLDocument(contents())
        #expect(document.value(at: ["miri", "strip_scrolling"]) == .string("window"))
        #expect(document.value(at: ["swipe", "gesture", "window_landing"]) == .boolean(true))
        #expect(document.value(at: ["swipe", "gesture", "paging"]) == nil)
        #expect(document.value(at: ["swipe", "gesture", "haptics"]) == nil)
        #expect(document.value(at: ["swipe", "scroll"]) == .table(["window_step": .boolean(true)]))
        let relaunched = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        relaunched.load(reduceMotion: false)
        #expect(relaunched.issue == nil)
        #expect(relaunched.settings.stripScrolling == .window)
        #expect(try contents() == document.text)
    }

    @Test func removesPagingThatWouldStopTheStripFollowingTheFingers() throws {
        let store = try store("[miri]\nstrip_scrolling = \"window\"\n[swipe.gesture]\npaging = true\n")
        store.load(reduceMotion: false)
        let document = try TOMLDocument(contents())
        #expect(document.value(at: ["swipe", "gesture", "paging"]) == nil)
        #expect(document.value(at: ["swipe", "gesture", "window_landing"]) == .boolean(true))
    }

    @Test func reportsAnUnknownStripScrollingByKey() throws {
        let text = "[miri]\nstrip_scrolling = \"page\"\n"
        let store = try store(text)
        store.load(reduceMotion: false)
        guard case .invalidValue(let key, let message) = store.issue else {
            Issue.record("Expected invalidValue, got \(String(describing: store.issue))")
            return
        }
        #expect(key == "miri.strip_scrolling")
        #expect(!message.isEmpty)
        #expect(store.settings.stripScrolling == .continuous)
        #expect(try contents() == text)
    }

    @Test func swipesTheStripUnderThePointerByDefault() throws {
        let store = try store()
        store.load(reduceMotion: false)
        #expect(store.settings.swipeTarget == .pointer)
        let document = try TOMLDocument(contents())
        #expect(document.value(at: ["miri", "swipe_target"]) == .string("pointer"))
        #expect(document.value(at: ["swipe", "gesture", "target"]) == .string("pointer"))
    }

    @Test func theFocusedTargetIsWrittenForTheEngineAndSurvivesARestart() throws {
        let store = try store()
        store.load(reduceMotion: false)
        try store.update(reduceMotion: false) { $0.swipeTarget = .focused }
        let document = try TOMLDocument(contents())
        #expect(document.value(at: ["miri", "swipe_target"]) == .string("focused"))
        #expect(document.value(at: ["swipe", "gesture", "target"]) == .string("focused"))
        let relaunched = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        relaunched.load(reduceMotion: false)
        #expect(relaunched.issue == nil)
        #expect(relaunched.settings.swipeTarget == .focused)
        #expect(try contents() == document.text)
    }

    @Test func reportsAnUnknownSwipeTargetByKey() throws {
        let text = "[miri]\nswipe_target = \"window\"\n"
        let store = try store(text)
        store.load(reduceMotion: false)
        guard case .invalidValue(let key, let message) = store.issue else {
            Issue.record("Expected invalidValue, got \(String(describing: store.issue))")
            return
        }
        #expect(key == "miri.swipe_target")
        #expect(!message.isEmpty)
        #expect(store.settings.swipeTarget == .pointer)
        #expect(try contents() == text)
    }

    @Test func leavesAnInlineSwipeTableAlone() throws {
        let original = "swipe = { sensitivity = 0.5 }\n"
        let store = try store(original)
        store.load(reduceMotion: false)
        guard case .notEditable(let message) = store.issue else {
            Issue.record("Expected notEditable, got \(String(describing: store.issue))")
            return
        }
        #expect(message.contains("swipe.gesture"))
        #expect(try contents() == original)
    }

    @Test func preservesSymlinkedConfigurationFileOnSave() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let dotfilesDir = directory.appending(path: "dotfiles", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dotfilesDir, withIntermediateDirectories: true)
        let realTarget = dotfilesDir.appending(path: "miri.toml")
        try "[options]\npreset_column_widths = [0.25, 0.5]\n".write(to: realTarget, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: realTarget)

        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        try store.update(reduceMotion: false) { $0.widthPresets = [0.33, 0.66] }

        // The configuration path must still be a symlink pointing to the dotfiles target, with the update written there.
        let destination = try FileManager.default.destinationOfSymbolicLink(atPath: url.path)
        #expect(destination == realTarget.path)
        let targetDocument = try TOMLDocument(String(contentsOf: realTarget, encoding: .utf8))
        #expect(targetDocument.value(at: ["options", "preset_column_widths"]) == .array([.float(0.33), .float(0.66)]))
    }

    @Test func keepsTheByteOrderMarkOnDiskWhenLoadingAndSaving() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bom = Data([0xEF, 0xBB, 0xBF])
        try (bom + Data("# mine\n[options]\n".utf8)).write(to: url)

        let readOnly = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        readOnly.loadReadOnly(reduceMotion: false)
        #expect(readOnly.issue == nil)
        #expect(readOnly.shortcuts?.document.text.hasPrefix("\u{FEFF}# mine\n") == true)

        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        #expect(try Data(contentsOf: url).starts(with: bom + Data("# mine\n".utf8)))

        try store.update(reduceMotion: false) { $0.widthPresets = [0.33, 0.66] }
        #expect(try Data(contentsOf: url).starts(with: bom + Data("# mine\n".utf8)))
    }

    @Test func loadReadOnlyReportsInvalidUTF8ConsistentlyWithLoad() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data([0xFF, 0xFE, 0x00]).write(to: url)

        let readOnly = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        readOnly.loadReadOnly(reduceMotion: false)
        guard case .unreadable(let message) = readOnly.issue else {
            Issue.record("Expected unreadable issue, got \(String(describing: readOnly.issue))")
            return
        }
        #expect(message == String(localized: "The file is not UTF-8 text."))
    }

    @Test func successfulRuleSaveClearsTransientUnwritableIssueFromLoad() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try "[options]\nfocus_follows_mouse = true\n".write(to: url, atomically: true, encoding: .utf8)
        // Make the directory read-only so `load()` reads the file but its derived-key atomic write fails with `.unwritable`.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }

        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        guard case .unwritable = store.issue else {
            Issue.record("Expected transient unwritable issue on load, got \(String(describing: store.issue))")
            return
        }

        // Restoring write permission and saving a window rule must clear the stale transient error banner.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try store.apply(
            WindowRuleEdit.save(
                WindowRule(bundleID: "com.example.app", matcher: .allWindows, placement: .float)))
        #expect(store.issue == nil)
    }

    @Test func persistsAndValidatesCheatSheetHoldSetting() throws {
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri")
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        #expect(store.settings.cheatSheetHold == true)
        #expect(try TOMLDocument(contents()).value(at: ["miri", "cheat_sheet_hold"]) == .boolean(true))

        try store.update(reduceMotion: false) { $0.cheatSheetHold = false }
        #expect(store.settings.cheatSheetHold == false)
        #expect(try TOMLDocument(contents()).value(at: ["miri", "cheat_sheet_hold"]) == .boolean(false))

        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        #expect(store.settings.cheatSheetHold == false)

        try "[miri]\ncheat_sheet_hold = \"yes\"\n".write(to: url, atomically: true, encoding: .utf8)
        store.load(reduceMotion: false)
        guard case .invalidValue(let key, _) = store.issue else {
            Issue.record("Expected invalidValue for miri.cheat_sheet_hold, got \(String(describing: store.issue))")
            return
        }
        #expect(key == "miri.cheat_sheet_hold")
    }
}
