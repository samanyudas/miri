import Foundation
import Synchronization
import Testing

@testable import MiriCore

private final class StubCLITransport: EngineTransport, Sendable {
    private struct Storage {
        var sentRequests: [EngineRequest] = []
        var queryCount = 0
        var queryResult: Result<EngineQueryState, any Error> = .success(EngineQueryState())
        var sendError: (any Error)?
        var cliEvents: [EngineSubscribeEvent] = []
        var subscribeError: (any Error)?
    }

    private let storage = Mutex(Storage())

    init(
        queryResult: Result<EngineQueryState, any Error> = .success(EngineQueryState()),
        sendError: (any Error)? = nil,
        cliEvents: [EngineSubscribeEvent] = [],
        subscribeError: (any Error)? = nil
    ) {
        storage.withLock {
            $0.queryResult = queryResult
            $0.sendError = sendError
            $0.cliEvents = cliEvents
            $0.subscribeError = subscribeError
        }
    }

    var sentRequests: [EngineRequest] {
        storage.withLock { $0.sentRequests }
    }

    var queryCount: Int {
        storage.withLock { $0.queryCount }
    }

    func queryState(timeout: Duration) async throws -> EngineQueryState {
        let result = storage.withLock { state -> Result<EngineQueryState, any Error> in
            state.queryCount += 1
            return state.queryResult
        }
        return try result.get()
    }

    func send(_ request: EngineRequest, timeout: Duration) async throws {
        let error = storage.withLock { state -> (any Error)? in
            state.sentRequests.append(request)
            return state.sendError
        }
        if let error {
            throw error
        }
    }

    func openEventStream() -> AsyncStream<MiriDockEngineEvent> {
        AsyncStream { $0.finish() }
    }

    func openCLISubscribeStream() -> AsyncThrowingStream<EngineSubscribeEvent, any Error> {
        let (events, error) = storage.withLock { ($0.cliEvents, $0.subscribeError) }
        return AsyncThrowingStream { continuation in
            for event in events {
                continuation.yield(event)
            }
            if let error {
                continuation.finish(throwing: error)
            } else {
                continuation.finish()
            }
        }
    }
}

private final class StubAppControlClient: AppControlClient, Sendable {
    private struct Storage {
        var requests: [AppControlRequest] = []
        var result: Result<AppControlResponse, any Error>
    }

    private let storage: Mutex<Storage>

    init(result: Result<AppControlResponse, any Error>) {
        storage = Mutex(Storage(result: result))
    }

    var sentRequests: [AppControlRequest] {
        storage.withLock { $0.requests }
    }

    func send(_ request: AppControlRequest, timeout: Duration) async throws -> AppControlResponse {
        let result = storage.withLock { state -> Result<AppControlResponse, any Error> in
            state.requests.append(request)
            return state.result
        }
        return try result.get()
    }
}

struct MiriCLIBundleResolutionTests {
    private func makeBundle(
        in root: URL,
        appName: String,
        infoPlist: [String: Any]?
    ) throws -> URL {
        let contents = root.appending(path: "\(appName)/Contents")
        let binDir = contents.appending(path: "Resources/bin")
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        let executable = binDir.appending(path: "miri")
        try Data("#!/bin/sh\n".utf8).write(to: executable)
        if let infoPlist {
            let plistData = try PropertyListSerialization.data(
                fromPropertyList: infoPlist, format: .xml, options: 0)
            try plistData.write(to: contents.appending(path: "Info.plist"))
        }
        return executable
    }

    @Test func resolvesReleaseAndDeveloperBundlesIncludingSymlinks() throws {
        let dir = try TempDirectory(prefix: "miri-cli-bundle-test")
        let temp = dir.url

        let releaseBin = try makeBundle(
            in: temp,
            appName: "Miri.app",
            infoPlist: [
                "CFBundleIdentifier": AppIdentity.releaseBundleID,
                "CFBundleShortVersionString": "2.1.0",
            ])
        let releaseInfo = MiriCLIBundleInfo.resolve(executableURL: releaseBin)
        #expect(releaseInfo.bundleID == AppIdentity.releaseBundleID)
        #expect(releaseInfo.machService == "io.github.samanyudas.miri.engine")
        #expect(releaseInfo.version == "2.1.0")

        // Homebrew cask links `/opt/homebrew/bin/miri` -> `.../Miri.app/Contents/Resources/bin/miri`.
        let homebrewBinDir = temp.appending(path: "homebrew/bin")
        try FileManager.default.createDirectory(at: homebrewBinDir, withIntermediateDirectories: true)
        let symlink = homebrewBinDir.appending(path: "miri")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: releaseBin)
        let symlinkInfo = MiriCLIBundleInfo.resolve(executableURL: symlink)
        #expect(symlinkInfo == releaseInfo)

        let devBin = try makeBundle(
            in: temp,
            appName: "Miri Developer.app",
            infoPlist: [
                "CFBundleIdentifier": AppIdentity.developerBundleID,
                "CFBundleShortVersionString": "0.0.1",
            ])
        let devInfo = MiriCLIBundleInfo.resolve(executableURL: devBin)
        #expect(devInfo.bundleID == AppIdentity.developerBundleID)
        #expect(devInfo.machService == "io.github.samanyudas.miri.dev.engine")
        #expect(devInfo.version == "0.0.1")
    }

    @Test func fallsBackToDeveloperEngineOutsideBundleOrWithInvalidPlist() throws {
        let dir = try TempDirectory(prefix: "miri-cli-unbundled-test")
        let temp = dir.url

        let unbundled = temp.appending(path: "debug/miri")
        try FileManager.default.createDirectory(
            at: unbundled.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: unbundled)
        let unbundledInfo = MiriCLIBundleInfo.resolve(executableURL: unbundled)
        #expect(unbundledInfo.bundleID == AppIdentity.developerBundleID)
        #expect(unbundledInfo.machService == "io.github.samanyudas.miri.dev.engine")
        #expect(unbundledInfo.version == MiriCLIBundleInfo.unbundledVersion)

        let missingPlistBin = try makeBundle(in: temp, appName: "NoPlist.app", infoPlist: nil)
        let missingPlistInfo = MiriCLIBundleInfo.resolve(executableURL: missingPlistBin)
        #expect(missingPlistInfo.bundleID == AppIdentity.developerBundleID)
        #expect(missingPlistInfo.machService == "io.github.samanyudas.miri.dev.engine")
        #expect(missingPlistInfo.version == MiriCLIBundleInfo.unbundledVersion)

        let emptyIDBin = try makeBundle(
            in: temp,
            appName: "EmptyID.app",
            infoPlist: ["CFBundleIdentifier": "   "])
        let emptyIDInfo = MiriCLIBundleInfo.resolve(executableURL: emptyIDBin)
        #expect(emptyIDInfo.bundleID == AppIdentity.developerBundleID)
        #expect(emptyIDInfo.machService == "io.github.samanyudas.miri.dev.engine")
        #expect(emptyIDInfo.version == MiriCLIBundleInfo.unbundledVersion)

        let noVersionBin = try makeBundle(
            in: temp,
            appName: "NoVersion.app",
            infoPlist: ["CFBundleIdentifier": AppIdentity.releaseBundleID])
        let noVersionInfo = MiriCLIBundleInfo.resolve(executableURL: noVersionBin)
        #expect(noVersionInfo.bundleID == AppIdentity.releaseBundleID)
        #expect(noVersionInfo.machService == "io.github.samanyudas.miri.engine")
        #expect(noVersionInfo.version == MiriCLIBundleInfo.unbundledVersion)
    }
}

struct MiriCLIParserTests {
    @Test func parsesEveryAllowlistedWindowCommandAndAlias() throws {
        let cases: [([String], EngineWindowOperation)] = [
            (["window", "focus", "west"], .focus(.west)),
            (["window", "focus", "east"], .focus(.east)),
            (["window", "focus", "north"], .focus(.north)),
            (["window", "focus", "south"], .focus(.south)),
            (["window", "focus", "first"], .focus(.first)),
            (["window", "focus", "last"], .focus(.last)),
            (["window", "focus", "1"], .focus(.nth(0))),
            (["window", "focus", "3"], .focus(.nth(2))),
            (["window", "focus", "12"], .focus(.nth(11))),
            (["window", "focus", "previous"], .focusPrevious),
            (["window", "focus", "back"], .focusBack),
            (["window", "focus", "forward"], .focusForward),
            (["window", "focus", "managed"], .focusManaged),
            (["window", "focus", "unmanaged"], .focusUnmanaged),
            (["window", "focus", "id", "42"], .focusId(42)),
            (["window", "swap", "west"], .swap(.west)),
            (["window", "swap", "east"], .swap(.east)),
            (["window", "swap", "north"], .swap(.north)),
            (["window", "swap", "south"], .swap(.south)),
            (["window", "swap", "first"], .swap(.first)),
            (["window", "swap", "last"], .swap(.last)),
            (["window", "center"], .center),
            (["window", "resize"], .resize(.grow)),
            (["window", "resize", "grow"], .resize(.grow)),
            (["window", "resize", "shrink"], .resize(.shrink)),
            (["window", "grow"], .resize(.grow)),
            (["window", "shrink"], .resize(.shrink)),
            (["window", "step"], .resizeStep(.grow)),
            (["window", "step", "grow"], .resizeStep(.grow)),
            (["window", "step", "shrink"], .resizeStep(.shrink)),
            (["window", "vertical"], .resizeVertical(.grow)),
            (["window", "vertical", "grow"], .resizeVertical(.grow)),
            (["window", "vertical", "shrink"], .resizeVertical(.shrink)),
            (["window", "vertical", "resize"], .resizeVertical(.grow)),
            (["window", "vertical", "resize", "grow"], .resizeVertical(.grow)),
            (["window", "vertical", "resize", "shrink"], .resizeVertical(.shrink)),
            (["window", "vertical", "step"], .resizeVerticalStep(.grow)),
            (["window", "vertical", "step", "grow"], .resizeVerticalStep(.grow)),
            (["window", "vertical", "step", "shrink"], .resizeVerticalStep(.shrink)),
            (["window", "maximize"], .maximize),
            (["window", "fullwidth"], .maximize),
            (["window", "manage"], .manage),
            (["window", "float", "id", "99"], .floatId(99)),
            (["window", "equalize"], .equalize),
            (["window", "balance"], .balance),
            (["window", "stack"], .stack(.west)),
            (["window", "stack", "west"], .stack(.west)),
            (["window", "stack", "east"], .stack(.east)),
            (["window", "unstack"], .unstack(.east)),
            (["window", "unstack", "west"], .unstack(.west)),
            (["window", "unstack", "east"], .unstack(.east)),
            (["window", "consume"], .consume),
            (["window", "expel"], .expel),
            (["window", "nextdisplay"], .toNextDisplay(.follow)),
            (["window", "nextdisplaysend"], .toNextDisplay(.stay)),
            (["window", "displaymove", "0"], .toDisplay(0, .follow)),
            (["window", "displaymove", "2"], .toDisplay(2, .follow)),
            (["window", "displaysend", "300"], .toDisplay(300, .stay)),
            (["window", "focusdisplay", "north"], .focusDisplay(.north)),
            (["window", "focusdisplay", "south"], .focusDisplay(.south)),
            (["window", "focusdisplay", "west"], .focusDisplay(.west)),
            (["window", "focusdisplay", "east"], .focusDisplay(.east)),
            (["window", "movedisplay", "north"], .moveToDisplay(.north)),
            (["window", "movedisplay", "south"], .moveToDisplay(.south)),
            (["window", "movedisplay", "west"], .moveToDisplay(.west)),
            (["window", "movedisplay", "east"], .moveToDisplay(.east)),
            (["window", "focusedge", "west"], .focusEdge(.west)),
            (["window", "focusedge", "east"], .focusEdge(.east)),
            (["window", "moveedge", "west"], .moveEdge(.west)),
            (["window", "moveedge", "east"], .moveEdge(.east)),
            (["window", "raise", "floating"], .raiseFloating),
            (["window", "togglefloatlayer"], .toggleFloatingLayer),
            (["window", "snap"], .snap),
            (["window", "copyrule"], .copyRule),
            (["window", "virtual", "west"], .virtual(.west)),
            (["window", "virtual", "last"], .virtual(.last)),
            (["window", "virtual", "1"], .virtualNumber(0)),
            (["window", "virtualnum", "12"], .virtualNumber(11)),
            (["window", "virtualadd"], .virtualAdd),
            (["window", "virtualclose"], .virtualClose),
            (["window", "virtualmove", "east"], .virtualMove(.east, .follow)),
            (["window", "virtualmove", "2"], .virtualMoveNumber(1, .follow)),
            (["window", "virtualmovenum", "9"], .virtualMoveNumber(8, .follow)),
            (["window", "virtualsend", "west"], .virtualMove(.west, .stay)),
            (["window", "virtualsend", "2"], .virtualMoveNumber(1, .stay)),
            (["window", "virtualsendnum", "9"], .virtualMoveNumber(8, .stay)),
        ]

        for (arguments, expected) in cases {
            #expect(try MiriCLI.parse(arguments: arguments) == .window(expected), "Failed for \(arguments)")
        }
    }

    @Test func parsesHelpVersionQuerySubscribeLifecycleOpenSettingsRulesAndShortcuts() throws {
        #expect(try MiriCLI.parse(arguments: ["--help"]) == .help(.general))
        #expect(try MiriCLI.parse(arguments: ["-h"]) == .help(.general))
        #expect(try MiriCLI.parse(arguments: ["help"]) == .help(.general))
        #expect(try MiriCLI.parse(arguments: ["help", "window"]) == .help(.window))
        #expect(try MiriCLI.parse(arguments: ["help", "query"]) == .help(.query))
        #expect(try MiriCLI.parse(arguments: ["help", "subscribe"]) == .help(.subscribe))
        #expect(try MiriCLI.parse(arguments: ["help", "status"]) == .help(.lifecycle))
        #expect(try MiriCLI.parse(arguments: ["help", "open"]) == .help(.open))
        #expect(try MiriCLI.parse(arguments: ["help", "settings"]) == .help(.settings))
        #expect(try MiriCLI.parse(arguments: ["help", "rules"]) == .help(.rules))
        #expect(try MiriCLI.parse(arguments: ["help", "shortcuts"]) == .help(.shortcuts))
        #expect(try MiriCLI.parse(arguments: ["window", "--help"]) == .help(.window))
        #expect(try MiriCLI.parse(arguments: ["window", "-h"]) == .help(.window))
        #expect(try MiriCLI.parse(arguments: ["query", "--help"]) == .help(.query))
        #expect(try MiriCLI.parse(arguments: ["query", "-h"]) == .help(.query))
        #expect(try MiriCLI.parse(arguments: ["query", "state", "--help"]) == .help(.query))
        #expect(try MiriCLI.parse(arguments: ["query", "active", "--help"]) == .help(.query))
        #expect(try MiriCLI.parse(arguments: ["query", "on-screen", "--help"]) == .help(.query))
        #expect(try MiriCLI.parse(arguments: ["subscribe", "--help"]) == .help(.subscribe))
        #expect(try MiriCLI.parse(arguments: ["open", "--help"]) == .help(.open))
        #expect(try MiriCLI.parse(arguments: ["settings", "--help"]) == .help(.settings))
        #expect(try MiriCLI.parse(arguments: ["rules", "--help"]) == .help(.rules))
        #expect(try MiriCLI.parse(arguments: ["shortcuts", "--help"]) == .help(.shortcuts))
        #expect(try MiriCLI.parse(arguments: ["--version"]) == .version)
        #expect(try MiriCLI.parse(arguments: ["-V"]) == .version)

        #expect(try MiriCLI.parse(arguments: ["query", "state"]) == .queryState)
        #expect(try MiriCLI.parse(arguments: ["query", "active"]) == .queryActive)
        #expect(try MiriCLI.parse(arguments: ["query", "on-screen"]) == .queryOnScreen)
        #expect(try MiriCLI.parse(arguments: ["subscribe"]) == .subscribe(count: nil))
        #expect(try MiriCLI.parse(arguments: ["subscribe", "--count", "3"]) == .subscribe(count: 3))

        #expect(try MiriCLI.parse(arguments: ["status"]) == .appControl(.status))
        #expect(try MiriCLI.parse(arguments: ["start"]) == .appControl(.start))
        #expect(try MiriCLI.parse(arguments: ["stop"]) == .appControl(.stop))
        #expect(try MiriCLI.parse(arguments: ["restart"]) == .appControl(.restart))
        #expect(try MiriCLI.parse(arguments: ["quit"]) == .appControl(.quit))

        #expect(try MiriCLI.parse(arguments: ["open", "find-window"]) == .appControl(.open(.findWindow)))
        #expect(try MiriCLI.parse(arguments: ["open", "cheat-sheet"]) == .appControl(.open(.cheatSheet)))
        #expect(try MiriCLI.parse(arguments: ["open", "diagnostics"]) == .appControl(.open(.diagnostics)))
        #expect(try MiriCLI.parse(arguments: ["open", "settings"]) == .appControl(.open(.settings(page: nil))))
        #expect(
            try MiriCLI.parse(arguments: ["open", "settings", "layout"]) == .appControl(.open(.settings(page: .layout)))
        )
        #expect(
            try MiriCLI.parse(arguments: ["open", "settings", "window-rules"])
                == .appControl(.open(.settings(page: .rules))))

        #expect(try MiriCLI.parse(arguments: ["settings", "list"]) == .appControl(.settingsList))
        #expect(try MiriCLI.parse(arguments: ["settings", "schema"]) == .settingsSchema)
        #expect(
            try MiriCLI.parse(arguments: ["settings", "get", "inner-gap"])
                == .appControl(.settingsGet(key: "inner_gap")))
        #expect(
            try MiriCLI.parse(arguments: ["settings", "set", "inner_gap", "12"])
                == .appControl(.settingsSet(key: "inner_gap", value: "12")))
        #expect(try MiriCLI.parse(arguments: ["settings", "reset"]) == .appControl(.settingsReset(key: nil)))
        #expect(
            try MiriCLI.parse(arguments: ["settings", "reset", "miri-dock"])
                == .appControl(.settingsReset(key: "miri_dock")))

        #expect(try MiriCLI.parse(arguments: ["rules", "list"]) == .appControl(.rulesList))
        #expect(
            try MiriCLI.parse(arguments: [
                "rules", "add", "--bundle-id", "com.apple.Calculator", "--placement", "float",
                "--open-in-background", "true", "--display", "main", "--width", "0.5", "--title-contains", "Calc",
            ])
                == .appControl(
                    .rulesAdd(
                        AppControlRuleMutation(
                            bundleID: "com.apple.Calculator",
                            matcher: .titleContains("Calc"),
                            placement: .float,
                            openInBackground: true,
                            display: "main",
                            width: "0.5"))))
        #expect(
            try MiriCLI.parse(arguments: [
                "rules", "update", "rule-1", "--placement", "keep-tiled", "--clear-display", "--clear-width",
            ])
                == .appControl(
                    .rulesUpdate(
                        id: "rule-1",
                        mutation: AppControlRuleMutation(
                            placement: .keepTiled,
                            clearDisplay: true,
                            clearWidth: true))))
        #expect(try MiriCLI.parse(arguments: ["rules", "remove", "rule-1"]) == .appControl(.rulesRemove(id: "rule-1")))
        #expect(
            try MiriCLI.parse(arguments: ["rules", "move", "rule-1", "--up"])
                == .appControl(.rulesMove(id: "rule-1", offset: -1)))
        #expect(
            try MiriCLI.parse(arguments: ["rules", "move", "rule-1", "--down"])
                == .appControl(.rulesMove(id: "rule-1", offset: 1)))
        #expect(
            try MiriCLI.parse(arguments: ["rules", "move", "rule-1", "--offset", "-2"])
                == .appControl(.rulesMove(id: "rule-1", offset: -2)))

        #expect(try MiriCLI.parse(arguments: ["shortcuts", "list"]) == .appControl(.shortcutsList))
        #expect(
            try MiriCLI.parse(arguments: ["shortcuts", "add", "window_center", "ctrl+alt-g", "--allow-system-conflict"])
                == .appControl(.shortcutsAdd(action: "window_center", chord: "ctrl+alt-g", allowSystemConflict: true)))
        #expect(
            try MiriCLI.parse(arguments: ["shortcuts", "move", "find_window", "ctrl+alt-p"])
                == .appControl(.shortcutsMove(action: "find_window", chord: "ctrl+alt-p", allowSystemConflict: false)))
        #expect(
            try MiriCLI.parse(arguments: ["shortcuts", "remove", "stop", "ctrl+alt-q"])
                == .appControl(.shortcutsRemove(action: "stop", chord: "ctrl+alt-q")))
        #expect(
            try MiriCLI.parse(arguments: ["shortcuts", "exclude", "ctrl+alt-h", "com.apple.Terminal"])
                == .appControl(.shortcutsExclude(chord: "ctrl+alt-h", bundleID: "com.apple.Terminal")))
        #expect(
            try MiriCLI.parse(arguments: ["shortcuts", "unexclude", "ctrl+alt-h", "com.apple.Terminal"])
                == .appControl(.shortcutsUnexclude(chord: "ctrl+alt-h", bundleID: "com.apple.Terminal")))
        #expect(try MiriCLI.parse(arguments: ["shortcuts", "reset"]) == .appControl(.shortcutsReset))
    }

    @Test func rejectsDisallowedEngineCommandsDroppedFeaturesAndInvalidArgs() {
        let invalid: [[String]] = [
            [],
            ["--dev"],
            ["--dev", "window", "focus", "east"],
            ["--dev", "query", "state"],
            ["--unknown"],
            ["--help", "extra"],
            ["--version", "extra"],
            ["help", "unknown"],
            ["status", "extra"],
            ["start", "extra"],
            ["stop", "extra"],
            ["restart", "extra"],
            ["quit", "extra"],
            ["showmenu"],
            ["hidemenu"],
            ["printstate"],
            ["mouse", "nextdisplay"],
            ["state", "get", "foo"],
            ["send-cmd", "window", "center"],
            ["unknown"],
            ["query"],
            ["query", "virtual-workspaces"],
            ["query", "state", "--json"],
            ["query", "state", "extra"],
            ["query", "active", "extra"],
            ["query", "on-screen", "extra"],
            ["subscribe", "--count"],
            ["subscribe", "--count", "0"],
            ["subscribe", "--count", "-1"],
            ["subscribe", "--bogus"],
            ["open"],
            ["open", "unknown"],
            ["open", "settings", "nonexistent"],
            ["open", "settings", "layout", "extra"],
            ["open", "find-window", "extra"],
            ["settings"],
            ["settings", "bogus"],
            ["settings", "get"],
            ["settings", "get", "nonexistent_key"],
            ["settings", "set", "inner_gap"],
            ["settings", "set", "inner_gap", "999"],
            ["settings", "set", "stack_layout", "invalid"],
            ["settings", "set", "focus_border_color", "red"],
            ["settings", "reset", "nonexistent_key"],
            ["rules"],
            ["rules", "bogus"],
            ["rules", "add"],
            ["rules", "add", "--bundle-id", "com.apple.Safari", "--placement", "none"],
            ["rules", "add", "--bundle-id", "com.apple.Safari", "--placement", "bogus"],
            ["rules", "add", "--bundle-id", "com.apple.Safari", "--placement", "float", "--width", "2.5"],
            [
                "rules", "add", "--bundle-id", "com.apple.Safari", "--placement", "float",
                "--exact-title", "a", "--title-contains", "b",
            ],
            ["rules", "update", "rule-1"],
            ["rules", "remove"],
            ["rules", "move", "rule-1"],
            ["rules", "move", "rule-1", "--offset", "0"],
            ["shortcuts"],
            ["shortcuts", "bogus"],
            ["shortcuts", "add", "unknown_action", "ctrl+alt-g"],
            ["shortcuts", "add", "window_center"],
            ["shortcuts", "remove", "window_center"],
            ["shortcuts", "exclude", "ctrl+alt-h"],
            ["shortcuts", "reset", "extra"],
            ["window"],
            ["window", "quit"],
            ["window", "restart"],
            ["window", "tabbeddisplay"],
            ["window", "virtualfocus", "north"],
            ["window", "virtual"],
            ["window", "virtual", "0"],
            ["window", "virtual", "up"],
            ["window", "virtual", "east", "extra"],
            ["window", "virtualnum", "east"],
            ["window", "virtualnum", "4294967296"],
            ["window", "virtualadd", "extra"],
            ["window", "virtualclose", "2"],
            ["window", "virtualmove"],
            ["window", "virtualsendnum", "0"],
            ["window", "unknown"],
            ["window", "focus"],
            ["window", "focus", "0"],
            ["window", "focus", "-1"],
            ["window", "focus", "+1"],
            ["window", "focus", "99999999999999999999999999"],
            ["window", "focus", "id"],
            ["window", "focus", "id", "0"],
            ["window", "focus", "id", "-5"],
            ["window", "focus", "id", "abc"],
            ["window", "focus", "id", "42", "extra"],
            ["window", "focus", "east", "extra"],
            ["window", "swap"],
            ["window", "swap", "1"],
            ["window", "swap", "east", "extra"],
            ["window", "center", "extra"],
            ["window", "resize", "sideways"],
            ["window", "resize", "grow", "extra"],
            ["window", "grow", "extra"],
            ["window", "shrink", "extra"],
            ["window", "step", "sideways"],
            ["window", "vertical", "bogus"],
            ["window", "vertical", "grow", "extra"],
            ["window", "vertical", "resize", "bogus"],
            ["window", "vertical", "step", "grow", "extra"],
            ["window", "maximize", "extra"],
            ["window", "fullwidth", "extra"],
            ["window", "manage", "extra"],
            ["window", "float"],
            ["window", "float", "42"],
            ["window", "float", "id"],
            ["window", "float", "id", "0"],
            ["window", "float", "id", "-9"],
            ["window", "float", "id", "42", "extra"],
            ["window", "equalize", "extra"],
            ["window", "balance", "extra"],
            ["window", "stack", "north"],
            ["window", "stack", "west", "extra"],
            ["window", "unstack", "first"],
            ["window", "consume", "extra"],
            ["window", "expel", "extra"],
            ["window", "nextdisplay", "extra"],
            ["window", "nextdisplaysend", "extra"],
            ["window", "displaymove"],
            ["window", "displaymove", "-1"],
            ["window", "displaymove", "2", "extra"],
            ["window", "displaysend", "left"],
            ["window", "focusdisplay"],
            ["window", "focusdisplay", "first"],
            ["window", "movedisplay", "2"],
            ["window", "focusedge"],
            ["window", "focusedge", "north"],
            ["window", "moveedge", "first"],
            ["window", "raise"],
            ["window", "raise", "tiled"],
            ["window", "raise", "floating", "extra"],
            ["window", "togglefloatlayer", "extra"],
            ["window", "snap", "extra"],
            ["window", "copyrule", "extra"],
        ]

        for arguments in invalid {
            #expect(throws: MiriCLIUsageError.self, "Expected usage error for \(arguments)") {
                _ = try MiriCLI.parse(arguments: arguments)
            }
        }
    }
}

struct MiriCLIRunnerTests {
    private let sampleBundle = MiriCLIBundleInfo(
        bundleID: AppIdentity.releaseBundleID,
        version: "2.0.0")

    @Test func helpAndVersionSucceedWithoutTouchingEngine() async {
        let transport = StubCLITransport(sendError: EngineClientError.transportFailed("should not be called"))
        let client = EngineClient(transport: transport)

        let help = await MiriCLI.run(arguments: ["--help"], bundleInfo: sampleBundle, client: client)
        #expect(help.exitCode == 0)
        #expect(help.stderr.isEmpty)
        #expect(help.stdout.contains("fire-and-forget"))
        #expect(help.stdout.contains("miri window"))
        #expect(help.stdout.contains("query"))
        #expect(help.stdout.contains("settings"))
        #expect(help.stdout.contains("rules"))
        #expect(help.stdout.contains("shortcuts"))
        #expect(help.stdout.contains("subscribe"))

        let windowHelp = await MiriCLI.run(arguments: ["window", "--help"], bundleInfo: sampleBundle, client: client)
        #expect(windowHelp.exitCode == 0)
        #expect(windowHelp.stdout.contains("fire-and-forget"))
        #expect(windowHelp.stdout.contains("focusdisplay"))

        let version = await MiriCLI.run(arguments: ["--version"], bundleInfo: sampleBundle, client: client)
        #expect(version == MiriCLIResult(exitCode: 0, stdout: "miri 2.0.0\n", stderr: ""))
        #expect(transport.sentRequests.isEmpty)
        #expect(transport.queryCount == 0)
    }

    @Test func windowCommandSendsOperationOverClientAndExitsZero() async {
        let transport = StubCLITransport()
        let client = EngineClient(transport: transport)

        let result = await MiriCLI.run(
            arguments: ["window", "focus", "east"],
            bundleInfo: sampleBundle,
            client: client)
        #expect(result == MiriCLIResult(exitCode: 0, stdout: "", stderr: ""))
        #expect(transport.sentRequests == [.window(.focus(.east))])
    }

    @Test func queryStateFormatsMiriOwnedVersionedJSONWithoutPaneruVirtualWorkspaceKeys() async throws {
        let engineState = EngineQueryState(
            active: EngineQueryState.Active(
                displayId: 2,
                nativeWorkspaceId: 9,
                virtualWorkspaceNumber: 1,
                focusedWindowId: 55,
                focusedBundleId: "com.apple.Safari",
                focusedAppName: "Safari",
                focusedWindowTitle: "https://miriwm.app/docs"
            ),
            virtualWorkspaces: [
                EngineQueryState.Workspace(
                    number: 1,
                    nativeWorkspaceId: 9,
                    active: true,
                    shown: true,
                    windows: [
                        EngineQueryState.Window(
                            windowId: 55,
                            bundleId: "com.apple.Safari",
                            appName: "Safari",
                            title: "https://miriwm.app/docs",
                            role: "AXWindow",
                            subrole: "AXStandardWindow",
                            focused: true,
                            floating: false,
                            minimized: false,
                            visible: true,
                            column: 0,
                            row: 0,
                            columnActive: true,
                            frame: EngineQueryState.Frame(x: 10, y: 38, width: 1200, height: 900),
                            displayId: 2
                        ),
                        EngineQueryState.Window(
                            windowId: 77,
                            bundleId: "com.apple.TextEdit",
                            appName: "TextEdit",
                            title: "Notes",
                            focused: false,
                            floating: true,
                            minimized: false,
                            visible: true,
                            column: nil,
                            row: nil,
                            columnActive: nil,
                            frame: nil,
                            displayId: nil
                        ),
                    ]
                )
            ],
            timestamp: 1_760_000_000
        )

        let transport = StubCLITransport(queryResult: .success(engineState))
        let client = EngineClient(transport: transport)
        let result = await MiriCLI.run(arguments: ["query", "state"], bundleInfo: sampleBundle, client: client)

        #expect(result.exitCode == 0)
        #expect(result.stderr.isEmpty)
        #expect(result.stdout.hasSuffix("\n"))
        #expect(!result.stdout.contains("virtual_workspaces"))
        #expect(!result.stdout.contains("virtual_workspace_number"))
        #expect(result.stdout.contains("https://miriwm.app/docs"))

        let jsonObject = try #require(
            try JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
        #expect(jsonObject["version"] as? Int == 1)
        #expect(jsonObject["timestamp"] as? Int == 1_760_000_000)

        let active = try #require(jsonObject["active"] as? [String: Any])
        #expect(
            Set(active.keys) == [
                "display_id",
                "native_workspace_id",
                "focused_window_id",
                "focused_bundle_id",
                "focused_app_name",
                "focused_window_title",
            ])
        #expect(active["display_id"] as? Int == 2)
        #expect(active["native_workspace_id"] as? Int == 9)
        #expect(active["focused_window_id"] as? Int == 55)
        #expect(active["focused_bundle_id"] as? String == "com.apple.Safari")
        #expect(active["focused_app_name"] as? String == "Safari")
        #expect(active["focused_window_title"] as? String == "https://miriwm.app/docs")

        let strips = try #require(jsonObject["strips"] as? [[String: Any]])
        #expect(strips.count == 1)
        let strip = strips[0]
        #expect(Set(strip.keys) == ["native_workspace_id", "active", "shown", "windows"])
        #expect(strip["native_workspace_id"] as? Int == 9)
        #expect(strip["active"] as? Bool == true)
        #expect(strip["shown"] as? Bool == true)

        let windows = try #require(strip["windows"] as? [[String: Any]])
        #expect(windows.count == 2)
        let expectedWindowKeys: Set<String> = [
            "window_id",
            "bundle_id",
            "app_name",
            "title",
            "focused",
            "floating",
            "minimized",
            "visible",
            "display_id",
            "column",
            "row",
            "column_active",
            "frame",
        ]
        #expect(Set(windows[0].keys) == expectedWindowKeys)
        #expect(windows[0]["window_id"] as? Int == 55)
        #expect(windows[0]["display_id"] as? Int == 2)
        #expect(windows[0]["column"] as? Int == 0)
        #expect(windows[0]["row"] as? Int == 0)
        #expect(windows[0]["column_active"] as? Bool == true)
        let frame = try #require(windows[0]["frame"] as? [String: Any])
        #expect(frame["x"] as? Int == 10)
        #expect(frame["y"] as? Int == 38)
        #expect(frame["width"] as? Int == 1200)
        #expect(frame["height"] as? Int == 900)

        #expect(Set(windows[1].keys) == expectedWindowKeys)
        #expect(windows[1]["floating"] as? Bool == true)
        #expect(windows[1]["display_id"] is NSNull)
        #expect(windows[1]["column"] is NSNull)
        #expect(windows[1]["row"] is NSNull)
        #expect(windows[1]["column_active"] is NSNull)
        #expect(windows[1]["frame"] is NSNull)
    }

    @Test func decodesWindowDisplayIdAcrossJSONAndMessagePack() throws {
        let payload = MessagePack.encode(
            .map([
                .init(
                    .string("Query"),
                    .map([
                        .init(
                            .string("State"),
                            .map([
                                .init(.string("timestamp"), .uint(42)),
                                .init(
                                    .string("virtual_workspaces"),
                                    .array([
                                        .map([
                                            .init(.string("number"), .uint(1)),
                                            .init(.string("native_workspace_id"), .uint(11)),
                                            .init(.string("active"), .bool(true)),
                                            .init(.string("shown"), .bool(true)),
                                            .init(
                                                .string("windows"),
                                                .array([
                                                    .map([
                                                        .init(.string("window_id"), .int(10)),
                                                        .init(.string("display_id"), .uint(69_733_248)),
                                                    ]),
                                                    .map([
                                                        .init(.string("window_id"), .int(11)),
                                                        .init(.string("display_id"), .nil),
                                                    ]),
                                                    .map([
                                                        .init(.string("window_id"), .int(12))
                                                    ]),
                                                ])
                                            ),
                                        ])
                                    ])
                                ),
                            ])
                        )
                    ])
                )
            ]))

        let direct = try PaneruWire.decodeQueryState(payload)
        let windows = try #require(direct.virtualWorkspaces.first?.windows)
        #expect(windows.map(\.displayId) == [69_733_248, nil, nil])
    }

    @Test func reportsMiriOwnedErrorWhenEngineIsUnavailableOrTimesOut() async {
        let missingService = MiriCLIBundleInfo(
            bundleID: "io.github.samanyudas.miri.nonexistent.\(UUID().uuidString)",
            version: "2.0.0")

        for arguments in [["window", "center"], ["query", "state"]] {
            let result = await MiriCLI.run(arguments: arguments, bundleInfo: missingService)
            #expect(result.exitCode == 1)
            #expect(result.stdout.isEmpty)
            #expect(result.stderr == "Miri is not managing windows. Open Miri to see why.\n")
            #expect(!result.stderr.lowercased().contains("paneru"))
        }

        let timeoutClient = EngineClient(transport: StubCLITransport(queryResult: .failure(EngineClientError.timedOut)))
        let timedOut = await MiriCLI.run(
            arguments: ["query", "state"], bundleInfo: sampleBundle, client: timeoutClient)
        #expect(timedOut.exitCode == 1)
        #expect(timedOut.stderr.contains("Miri did not respond in time"))
        #expect(!timedOut.stderr.lowercased().contains("paneru"))

        let decodeClient = EngineClient(
            transport: StubCLITransport(queryResult: .failure(EngineClientError.decodingFailed("bad wire"))))
        let decodedErr = await MiriCLI.run(
            arguments: ["query", "state"], bundleInfo: sampleBundle, client: decodeClient)
        #expect(decodedErr.exitCode == 1)
        #expect(decodedErr.stderr.contains("Miri returned an unreadable state response"))
        #expect(!decodedErr.stderr.lowercased().contains("paneru"))
    }

    @Test func usageErrorsExitTwoWithoutTouchingEngine() async {
        let transport = StubCLITransport(sendError: EngineClientError.transportFailed("should not run"))
        let client = EngineClient(transport: transport)

        let badCommand = await MiriCLI.run(arguments: ["showmenu"], bundleInfo: sampleBundle, client: client)
        #expect(badCommand.exitCode == 2)
        #expect(badCommand.stdout.isEmpty)
        #expect(badCommand.stderr.contains("Unknown command 'showmenu'"))

        let devResult = await MiriCLI.run(
            arguments: ["--dev", "window", "center"], bundleInfo: sampleBundle, client: client)
        #expect(devResult.exitCode == 2)
        #expect(devResult.stderr.contains("--dev"))
        #expect(transport.sentRequests.isEmpty)
        #expect(transport.queryCount == 0)
    }

    @Test func queryActiveAndQueryOnScreenFilterAndSortDeterministically() async throws {
        let state = EngineQueryState(
            active: EngineQueryState.Active(
                displayId: 2,
                nativeWorkspaceId: 9,
                virtualWorkspaceNumber: 1,
                focusedWindowId: 12,
                focusedBundleId: "com.apple.Safari",
                focusedAppName: "Safari",
                focusedWindowTitle: "Docs"
            ),
            virtualWorkspaces: [
                EngineQueryState.Workspace(
                    number: 1,
                    nativeWorkspaceId: 9,
                    active: true,
                    shown: true,
                    windows: [
                        EngineQueryState.Window(
                            windowId: 30, bundleId: "com.a", appName: "A", title: "Right",
                            focused: false, floating: false, minimized: false, visible: true,
                            column: 1, row: 0, columnActive: true,
                            frame: EngineQueryState.Frame(x: 800, y: 40, width: 600, height: 800), displayId: 2),
                        EngineQueryState.Window(
                            windowId: 12, bundleId: "com.apple.Safari", appName: "Safari", title: "Docs",
                            focused: true, floating: false, minimized: false, visible: true,
                            column: 0, row: 1, columnActive: true,
                            frame: EngineQueryState.Frame(x: 100, y: 400, width: 600, height: 400), displayId: 2),
                        EngineQueryState.Window(
                            windowId: 11, bundleId: "com.apple.Safari", appName: "Safari", title: "Top",
                            focused: false, floating: false, minimized: false, visible: true,
                            column: 0, row: 0, columnActive: false,
                            frame: EngineQueryState.Frame(x: 100, y: 40, width: 600, height: 350), displayId: 2),
                        EngineQueryState.Window(
                            windowId: 88, bundleId: "com.float", appName: "Float", title: "Display1",
                            focused: false, floating: true, minimized: false, visible: true,
                            frame: EngineQueryState.Frame(x: 50, y: 50, width: 300, height: 300), displayId: 1),
                        EngineQueryState.Window(
                            windowId: 90, bundleId: "com.hidden", appName: "Hidden", title: "Offscreen",
                            focused: false, floating: false, minimized: false, visible: false,
                            column: 2, row: 0, columnActive: true,
                            frame: EngineQueryState.Frame(x: 1500, y: 40, width: 600, height: 800), displayId: 2),
                    ]
                ),
                EngineQueryState.Workspace(
                    number: 2,
                    nativeWorkspaceId: 10,
                    active: false,
                    shown: false,
                    windows: [
                        EngineQueryState.Window(
                            windowId: 99, bundleId: "com.other", appName: "Other", title: "OtherSpace",
                            focused: false, floating: false, minimized: false, visible: false,
                            column: 0, row: 0, columnActive: true, displayId: 2)
                    ]
                ),
            ],
            timestamp: 1_760_000_100
        )

        let client = EngineClient(transport: StubCLITransport(queryResult: .success(state)))

        let activeResult = await MiriCLI.run(arguments: ["query", "active"], bundleInfo: sampleBundle, client: client)
        #expect(activeResult.exitCode == 0)
        #expect(!activeResult.stdout.contains("virtual_workspace_number"))
        let activeJSON = try #require(
            try JSONSerialization.jsonObject(with: Data(activeResult.stdout.utf8)) as? [String: Any])
        #expect(activeJSON["version"] as? Int == 1)
        #expect(activeJSON["timestamp"] as? Int == 1_760_000_100)
        let activeObj = try #require(activeJSON["active"] as? [String: Any])
        #expect(activeObj["focused_window_id"] as? Int == 12)
        #expect(activeObj["native_workspace_id"] as? Int == 9)

        let onScreenResult = await MiriCLI.run(
            arguments: ["query", "on-screen"], bundleInfo: sampleBundle, client: client)
        #expect(onScreenResult.exitCode == 0)
        let onScreenJSON = try #require(
            try JSONSerialization.jsonObject(with: Data(onScreenResult.stdout.utf8)) as? [String: Any])
        #expect(onScreenJSON["version"] as? Int == 1)
        #expect(onScreenJSON["timestamp"] as? Int == 1_760_000_100)
        let windows = try #require(onScreenJSON["windows"] as? [[String: Any]])
        // Visible windows sorted by (display_id, frame.x, window_id): display 1 (88), then display 2 x=100 (11, 12), x=800 (30).
        #expect(windows.compactMap { $0["window_id"] as? Int } == [88, 11, 12, 30])
    }

    @Test func subscribeNormalizesEventsDropsCheatSheetHoldAndHonorsCount() async throws {
        let wirePayloads: [Data] = [
            MessagePack.encode(
                .map([
                    .init(
                        .string("cheat_sheet_hold"),
                        .map([
                            .init(.string("visible"), .bool(true)),
                            .init(.string("shift"), .bool(false)),
                            .init(.string("command"), .bool(false)),
                        ]))
                ])),
            MessagePack.encode(
                .map([.init(.string("future_internal_event"), .map([.init(.string("secret"), .uint(123))]))])),
            MessagePack.encode(
                .map([
                    .init(
                        .string("window_focused"),
                        .map([
                            .init(.string("window_id"), .int(55)),
                            .init(.string("virtual_workspace_number"), .uint(1)),
                            .init(.string("bundle_id"), .string("com.apple.Safari")),
                            .init(.string("title"), .string("Docs")),
                            .init(.string("extra_raw"), .bool(true)),
                        ]))
                ])),
            MessagePack.encode(
                .map([
                    .init(
                        .string("virtual_workspace_changed"),
                        .map([
                            .init(.string("virtual_workspace_number"), .uint(1)),
                            .init(
                                .string("active"),
                                .map([
                                    .init(.string("display_id"), .uint(2)),
                                    .init(.string("virtual_workspace_number"), .uint(1)),
                                ])),
                        ]))
                ])),
            MessagePack.encode(
                .map([
                    .init(
                        .string("on_screen_changed"),
                        .map([
                            .init(
                                .string("active"),
                                .map([
                                    .init(.string("display_id"), .uint(2)),
                                    .init(.string("virtual_workspace_number"), .uint(1)),
                                ])),
                            .init(
                                .string("windows"),
                                .array([
                                    .map([
                                        .init(.string("window_id"), .int(55)),
                                        .init(.string("bundle_id"), .string("com.apple.Safari")),
                                        .init(.string("app_name"), .string("Safari")),
                                        .init(.string("title"), .string("Docs")),
                                        .init(.string("role"), .string("AXWindow")),
                                        .init(.string("subrole"), .string("AXStandardWindow")),
                                        .init(.string("focused"), .bool(true)),
                                        .init(.string("floating"), .bool(false)),
                                        .init(.string("minimized"), .bool(false)),
                                        .init(.string("visible"), .bool(true)),
                                        .init(.string("display_id"), .uint(2)),
                                        .init(.string("column"), .uint(0)),
                                        .init(.string("row"), .uint(0)),
                                        .init(.string("tabbed"), .bool(false)),
                                        .init(.string("column_active"), .bool(true)),
                                        .init(.string("auto_floats"), .bool(false)),
                                        .init(.string("manual_override"), .bool(true)),
                                        .init(.string("width_share"), .double(0.33)),
                                        .init(
                                            .string("frame"),
                                            .map([
                                                .init(.string("x"), .int(10)),
                                                .init(.string("y"), .int(38)),
                                                .init(.string("width"), .int(800)),
                                                .init(.string("height"), .int(600)),
                                            ])),
                                    ])
                                ])),
                        ]))
                ])),
        ]
        let events = try wirePayloads.compactMap { try PaneruWire.decodeCLISubscribeEvent($0) }
        #expect(events.count == 3)
        let client = EngineClient(transport: StubCLITransport(cliEvents: events))

        let result = await MiriCLI.run(
            arguments: ["subscribe", "--count", "3"],
            bundleInfo: sampleBundle,
            client: client)
        #expect(result.exitCode == 0)
        #expect(result.stderr.isEmpty)

        let lines = result.stdout.split(separator: "\n").map(String.init)
        #expect(lines.count == 3)

        let first = try #require(try JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
        #expect(Set(first.keys) == ["version", "event", "window_id", "bundle_id", "title"])
        #expect(first["version"] as? Int == 1)
        #expect(first["event"] as? String == "window_focused")
        #expect(first["window_id"] as? Int == 55)
        #expect(first["bundle_id"] as? String == "com.apple.Safari")
        #expect(first["title"] as? String == "Docs")

        let second = try #require(try JSONSerialization.jsonObject(with: Data(lines[1].utf8)) as? [String: Any])
        #expect(Set(second.keys) == ["version", "event", "active"])
        #expect(second["version"] as? Int == 1)
        #expect(second["event"] as? String == "strip_changed")
        let active = try #require(second["active"] as? [String: Any])
        #expect(active["display_id"] as? Int == 2)
        #expect(active["virtual_workspace_number"] == nil)

        // on_screen_changed strips engine-internal fields (role, subrole, tabbed, auto_floats, manual_override, width_share).
        let third = try #require(try JSONSerialization.jsonObject(with: Data(lines[2].utf8)) as? [String: Any])
        #expect(Set(third.keys) == ["version", "event", "active", "windows"])
        #expect(third["event"] as? String == "on_screen_changed")
        let thirdWindows = try #require(third["windows"] as? [[String: Any]])
        #expect(thirdWindows.count == 1)
        #expect(thirdWindows[0]["role"] == nil)
        #expect(thirdWindows[0]["subrole"] == nil)
        #expect(thirdWindows[0]["tabbed"] == nil)
        #expect(thirdWindows[0]["auto_floats"] == nil)
        #expect(thirdWindows[0]["manual_override"] == nil)
        #expect(thirdWindows[0]["width_share"] == nil)

        // Engine disconnecting before --count is reached exits 1 with Miri-owned error.
        let truncated = await MiriCLI.run(
            arguments: ["subscribe", "--count", "5"],
            bundleInfo: sampleBundle,
            client: client)
        #expect(truncated.exitCode == 1)
        #expect(truncated.stdout.split(separator: "\n").count == 3)
        #expect(truncated.stderr == "Miri is not managing windows. Open Miri to see why.\n")

        // Unlimited stream ending on engine disconnect exits 1 too.
        let eofResult = await MiriCLI.run(
            arguments: ["subscribe"],
            bundleInfo: sampleBundle,
            client: client)
        #expect(eofResult.exitCode == 1)
        #expect(eofResult.stderr == "Miri is not managing windows. Open Miri to see why.\n")

        // Broken stdout pipe stops cleanly with exit 0.
        let streamedCount = Mutex(0)
        let pipeStop = await MiriCLI.run(
            arguments: ["subscribe"],
            bundleInfo: sampleBundle,
            client: client,
            streamStdout: { _ in
                streamedCount.withLock { $0 += 1 }
                return false
            })
        #expect(pipeStop.exitCode == 0)
        #expect(streamedCount.withLock { $0 } == 1)

        // Engine unavailable exits 1 with Miri-owned message.
        let downClient = EngineClient(
            transport: StubCLITransport(subscribeError: EngineClientError.transportFailed("down")))
        let downResult = await MiriCLI.run(arguments: ["subscribe"], bundleInfo: sampleBundle, client: downClient)
        #expect(downResult.exitCode == 1)
        #expect(downResult.stderr == "Miri is not managing windows. Open Miri to see why.\n")
    }

    @Test func appControlForwardsWhenAppRunsAndHandlesNotRunningCleanly() async throws {
        let okClient = StubAppControlClient(
            result: .success(.success(stdout: "{\"status\":\"started\",\"version\":1}\n")))
        let startResult = await MiriCLI.run(arguments: ["start"], bundleInfo: sampleBundle, appClient: okClient)
        #expect(startResult.exitCode == 0)
        #expect(okClient.sentRequests == [.start])

        let openClient = StubAppControlClient(
            result: .success(.success(stdout: "{\"opened\":\"settings\",\"page\":\"layout\",\"version\":1}\n")))
        let openResult = await MiriCLI.run(
            arguments: ["open", "settings", "layout"], bundleInfo: sampleBundle, appClient: openClient)
        #expect(openResult.exitCode == 0)
        #expect(openClient.sentRequests == [.open(.settings(page: .layout))])

        let offlineClient = StubAppControlClient(result: .failure(AppControlClientError.appNotRunning))
        let statusOffline = await MiriCLI.run(arguments: ["status"], bundleInfo: sampleBundle, appClient: offlineClient)
        #expect(statusOffline.exitCode == 0)
        let statusObj = try #require(
            try JSONSerialization.jsonObject(with: Data(statusOffline.stdout.utf8)) as? [String: Any])
        #expect(statusObj["app_running"] as? Bool == false)
        #expect(statusObj["engine_state"] as? String == "stopped")

        let stopOffline = await MiriCLI.run(arguments: ["stop"], bundleInfo: sampleBundle, appClient: offlineClient)
        #expect(stopOffline.exitCode == 0)
        #expect(stopOffline.stdout.contains("\"not_running\""))

        let quitOffline = await MiriCLI.run(arguments: ["quit"], bundleInfo: sampleBundle, appClient: offlineClient)
        #expect(quitOffline.exitCode == 0)
        #expect(quitOffline.stdout.contains("\"not_running\""))

        for cmd in [["start"], ["restart"], ["open", "find-window"]] {
            let res = await MiriCLI.run(arguments: cmd, bundleInfo: sampleBundle, appClient: offlineClient)
            #expect(res.exitCode == 1)
            #expect(res.stderr.contains("is not running"))
        }

        // If the app process IS running but the control socket is unavailable, never claim not_running / app_running: false.
        for cmd in [["status"], ["stop"], ["quit"], ["start"]] {
            let res = await MiriCLI.run(
                arguments: cmd,
                bundleInfo: sampleBundle,
                appClient: offlineClient,
                isAppRunning: { _ in true },
                appTransitionRetryLimit: .zero)
            #expect(res.exitCode == 1)
            #expect(res.stderr.contains("control socket is not accepting connections"))
        }

        // If the app finishes quitting during the brief retry window, `status` converges cleanly to app_running: false.
        let polls = Mutex(0)
        let quittingStatus = await MiriCLI.run(
            arguments: ["status"],
            bundleInfo: sampleBundle,
            appClient: offlineClient,
            isAppRunning: { _ in
                polls.withLock { count in
                    count += 1
                    return count <= 1
                }
            },
            appTransitionRetryLimit: .milliseconds(500))
        #expect(quittingStatus.exitCode == 0)
        #expect(quittingStatus.stdout.contains("\"app_running\":false"))
    }

    @Test func settingsSchemaAndOfflineSettingsMutationsPreserveGestureFingers() async throws {
        let dir = try TempDirectory(prefix: "miri-cli-settings-test")
        let temp = dir.url

        let bundle = MiriCLIBundleInfo(
            bundleID: AppIdentity.developerBundleID,
            version: "2.0.0",
            appName: "Miri Developer",
            supportDirectory: temp)
        let offline = StubAppControlClient(result: .failure(AppControlClientError.appNotRunning))

        // Schema requires no running app and lists every MiriCLISettingKey.
        let schemaRes = await MiriCLI.run(arguments: ["settings", "schema"], bundleInfo: bundle, appClient: offline)
        #expect(schemaRes.exitCode == 0)
        let schemaJSON = try #require(
            try JSONSerialization.jsonObject(with: Data(schemaRes.stdout.utf8)) as? [String: Any])
        let entries = try #require(schemaJSON["settings"] as? [[String: Any]])
        #expect(entries.count == MiriCLISettingKey.allCases.count)
        #expect(Set(entries.compactMap { $0["key"] as? String }) == Set(MiriCLISettingKey.allCases.map(\.rawValue)))

        // Seed config with default punctuation bindings (`;`, `/`) and a verified 3-finger gesture;
        // offline settings reads/writes must resolve the keyboard layout (not `.positional`) and preserve fingers_count.
        try """
        [options]
        inner_gap = 6

        [miri]
        strip_gesture = "three"
        cheat_sheet_shortcut = "ctrl+alt-/"

        [bindings]
        window_focus_back = "ctrl+alt-;"

        [swipe.gesture]
        fingers_count = 3
        """.write(to: bundle.configURL, atomically: true, encoding: .utf8)

        let listOffline = await MiriCLI.run(
            arguments: ["settings", "list"], bundleInfo: bundle, appClient: offline)
        #expect(listOffline.exitCode == 0)
        let listOfflineJSON = try #require(
            try JSONSerialization.jsonObject(with: Data(listOffline.stdout.utf8)) as? [String: Any])
        #expect(listOfflineJSON["applied_live"] as? Bool == false)

        let setGap = await MiriCLI.run(
            arguments: ["settings", "set", "inner_gap", "14"], bundleInfo: bundle, appClient: offline)
        #expect(setGap.exitCode == 0)
        let gapJSON = try #require(
            try JSONSerialization.jsonObject(with: Data(setGap.stdout.utf8)) as? [String: Any])
        #expect(gapJSON["value"] as? Int == 14)
        #expect(gapJSON["changed"] as? Bool == true)
        #expect(gapJSON["applied_live"] as? Bool == false)

        // Setting the same value again is idempotent (changed: false).
        let setGapAgain = await MiriCLI.run(
            arguments: ["settings", "set", "inner_gap", "14"], bundleInfo: bundle, appClient: offline)
        #expect(setGapAgain.exitCode == 0)
        let gapAgainJSON = try #require(
            try JSONSerialization.jsonObject(with: Data(setGapAgain.stdout.utf8)) as? [String: Any])
        #expect(gapAgainJSON["changed"] as? Bool == false)

        let configAfterGap = try String(contentsOf: bundle.configURL, encoding: .utf8)
        #expect(configAfterGap.contains("fingers_count = 3"))

        // The engine key says the opposite of the setting.
        let dropEmpty = await MiriCLI.run(
            arguments: ["settings", "set", "keep-empty-desktops", "false"], bundleInfo: bundle, appClient: offline)
        #expect(dropEmpty.exitCode == 0)
        let showNumber = await MiriCLI.run(
            arguments: ["settings", "set", "desktop_number_on_switch", "true"], bundleInfo: bundle, appClient: offline)
        #expect(showNumber.exitCode == 0)
        let desktopsConfig = try String(contentsOf: bundle.configURL, encoding: .utf8)
        #expect(desktopsConfig.contains("reap_empty_workspaces = true"))
        #expect(desktopsConfig.contains("workspace_popup_status = true"))

        // The overview swipe is a separate finger count, and leaves the verified strip swipe alone.
        let setOverview = await MiriCLI.run(
            arguments: ["settings", "set", "overview-gesture", "four"], bundleInfo: bundle, appClient: offline)
        #expect(setOverview.exitCode == 0)
        let configAfterOverview = try String(contentsOf: bundle.configURL, encoding: .utf8)
        #expect(configAfterOverview.contains("overview_fingers = 4"))
        #expect(configAfterOverview.contains("fingers_count = 3"))
        let badOverview = await MiriCLI.run(
            arguments: ["settings", "set", "overview_gesture", "five"], bundleInfo: bundle, appClient: offline)
        #expect(badOverview.exitCode == MiriCLI.exitUsageError)
        let offOverview = await MiriCLI.run(
            arguments: ["settings", "set", "overview_gesture", "off"], bundleInfo: bundle, appClient: offline)
        #expect(offOverview.exitCode == 0)
        #expect(try !String(contentsOf: bundle.configURL, encoding: .utf8).contains("overview_fingers"))

        // Changing strip_gesture drops unverified fingers_count.
        let setGesture = await MiriCLI.run(
            arguments: ["settings", "set", "strip_gesture", "four"], bundleInfo: bundle, appClient: offline)
        #expect(setGesture.exitCode == 0)
        let configAfterGesture = try String(contentsOf: bundle.configURL, encoding: .utf8)
        #expect(!configAfterGesture.contains("fingers_count = 3"))

        // Enabling Screen Recording setting offline is refused without prompting.
        for key in ["slide_window_pictures", "overview_previews"] {
            let srDenied = await MiriCLI.run(
                arguments: ["settings", "set", key, "true"], bundleInfo: bundle, appClient: offline)
            #expect(srDenied.exitCode == 1)
            #expect(srDenied.stderr.contains("Screen Recording"))
        }

        // Reset single key and read back via get.
        let resetGap = await MiriCLI.run(
            arguments: ["settings", "reset", "inner_gap"], bundleInfo: bundle, appClient: offline)
        #expect(resetGap.exitCode == 0)
        let getGap = await MiriCLI.run(
            arguments: ["settings", "get", "inner_gap"], bundleInfo: bundle, appClient: offline)
        #expect(getGap.exitCode == 0)
        let getGapJSON = try #require(
            try JSONSerialization.jsonObject(with: Data(getGap.stdout.utf8)) as? [String: Any])
        #expect(getGapJSON["value"] as? Int == MiriSettings().innerGap)

        // Reset all settings succeeds cleanly.
        let resetAll = await MiriCLI.run(
            arguments: ["settings", "reset"], bundleInfo: bundle, appClient: offline)
        #expect(resetAll.exitCode == 0)
    }

    @Test func offlineRulesAndShortcutsLifecycle() async throws {
        let dir = try TempDirectory(prefix: "miri-cli-rules-shortcuts-test")
        let temp = dir.url

        let bundle = MiriCLIBundleInfo(
            bundleID: AppIdentity.developerBundleID,
            version: "2.0.0",
            appName: "Miri Developer",
            supportDirectory: temp)
        let offline = StubAppControlClient(result: .failure(AppControlClientError.appNotRunning))

        // Rules add, list, update, move, remove.
        let add1 = await MiriCLI.run(
            arguments: ["rules", "add", "--bundle-id", "com.apple.Calculator", "--placement", "float"],
            bundleInfo: bundle, appClient: offline)
        #expect(add1.exitCode == 0)
        let add1Obj = try #require(try JSONSerialization.jsonObject(with: Data(add1.stdout.utf8)) as? [String: Any])
        let id1 = try #require((add1Obj["rule"] as? [String: Any])?["id"] as? String)

        let add2 = await MiriCLI.run(
            arguments: [
                "rules", "add", "--bundle-id", "com.apple.Safari", "--placement", "keep-tiled", "--width", "0.5",
            ],
            bundleInfo: bundle, appClient: offline)
        #expect(add2.exitCode == 0)
        let add2Obj = try #require(try JSONSerialization.jsonObject(with: Data(add2.stdout.utf8)) as? [String: Any])
        let id2 = try #require((add2Obj["rule"] as? [String: Any])?["id"] as? String)

        let update2 = await MiriCLI.run(
            arguments: ["rules", "update", id2, "--open-in-background", "true", "--display", "main"],
            bundleInfo: bundle, appClient: offline)
        #expect(update2.exitCode == 0)
        let update2Obj = try #require(
            try JSONSerialization.jsonObject(with: Data(update2.stdout.utf8)) as? [String: Any])
        let updatedRule = try #require(update2Obj["rule"] as? [String: Any])
        #expect(updatedRule["open_in_background"] as? Bool == true)
        #expect(updatedRule["display"] as? String == "main")

        let moveUp = await MiriCLI.run(
            arguments: ["rules", "move", id2, "--up"], bundleInfo: bundle, appClient: offline)
        #expect(moveUp.exitCode == 0)
        let moveUpObj = try #require(try JSONSerialization.jsonObject(with: Data(moveUp.stdout.utf8)) as? [String: Any])
        #expect(moveUpObj["changed"] as? Bool == true)
        let movedIDs = (moveUpObj["rules"] as? [[String: Any]])?.compactMap { $0["id"] as? String }
        #expect(movedIDs == [id2, id1])

        // Moving top rule up is idempotent (changed: false).
        let moveBoundary = await MiriCLI.run(
            arguments: ["rules", "move", id2, "--up"], bundleInfo: bundle, appClient: offline)
        #expect(moveBoundary.exitCode == 0)
        let moveBoundaryObj = try #require(
            try JSONSerialization.jsonObject(with: Data(moveBoundary.stdout.utf8)) as? [String: Any])
        #expect(moveBoundaryObj["changed"] as? Bool == false)

        // Extreme Int.max / Int.min offsets on non-first rule never overflow or crash.
        for extreme in [String(Int.max), String(Int.min)] {
            let overflowMove = await MiriCLI.run(
                arguments: ["rules", "move", id1, "--offset", extreme], bundleInfo: bundle, appClient: offline)
            #expect(overflowMove.exitCode == 0)
            let overflowObj = try #require(
                try JSONSerialization.jsonObject(with: Data(overflowMove.stdout.utf8)) as? [String: Any])
            #expect(overflowObj["changed"] as? Bool == false)
        }

        let remove1 = await MiriCLI.run(
            arguments: ["rules", "remove", id1], bundleInfo: bundle, appClient: offline)
        #expect(remove1.exitCode == 0)

        let missingRemove = await MiriCLI.run(
            arguments: ["rules", "remove", "does-not-exist"], bundleInfo: bundle, appClient: offline)
        #expect(missingRemove.exitCode == 1)

        // Shortcuts list, add, conflict hint, move, exclude/unexclude, remove, reset.
        let listShortcuts = await MiriCLI.run(
            arguments: ["shortcuts", "list"], bundleInfo: bundle, appClient: offline, layout: .positional)
        #expect(listShortcuts.exitCode == 0)

        let addShortcut = await MiriCLI.run(
            arguments: ["shortcuts", "add", "window_center", "ctrl+alt+shift-z", "--allow-system-conflict"],
            bundleInfo: bundle, appClient: offline, layout: .positional)
        #expect(addShortcut.exitCode == 0)
        let addShortcutObj = try #require(
            try JSONSerialization.jsonObject(with: Data(addShortcut.stdout.utf8)) as? [String: Any])
        #expect(addShortcutObj["changed"] as? Bool == true)

        // Adding same chord again to same action is idempotent.
        let addAgain = await MiriCLI.run(
            arguments: ["shortcuts", "add", "window_center", "ctrl+alt+shift-z", "--allow-system-conflict"],
            bundleInfo: bundle, appClient: offline, layout: .positional)
        #expect(addAgain.exitCode == 0)
        let addAgainObj = try #require(
            try JSONSerialization.jsonObject(with: Data(addAgain.stdout.utf8)) as? [String: Any])
        #expect(addAgainObj["changed"] as? Bool == false)

        // Adding same chord to another action fails and hints `miri shortcuts move`.
        let conflict = await MiriCLI.run(
            arguments: ["shortcuts", "add", "window_equalize", "ctrl+alt+shift-z", "--allow-system-conflict"],
            bundleInfo: bundle, appClient: offline, layout: .positional)
        #expect(conflict.exitCode == 1)
        #expect(conflict.stderr.contains("miri shortcuts move"))

        // Moving reassigns cleanly.
        let moved = await MiriCLI.run(
            arguments: ["shortcuts", "move", "window_equalize", "ctrl+alt+shift-z", "--allow-system-conflict"],
            bundleInfo: bundle, appClient: offline, layout: .positional)
        #expect(moved.exitCode == 0)
        let movedObj = try #require(try JSONSerialization.jsonObject(with: Data(moved.stdout.utf8)) as? [String: Any])
        #expect(movedObj["moved_from"] as? String == "window_center")

        // Excluding an unbound chord fails cleanly instead of writing an invisible rule.
        let unboundExclude = await MiriCLI.run(
            arguments: ["shortcuts", "exclude", "ctrl+alt+shift-y", "com.apple.Terminal"],
            bundleInfo: bundle, appClient: offline, layout: .positional)
        #expect(unboundExclude.exitCode == 1)
        #expect(unboundExclude.stderr.contains("not assigned"))

        let excluded = await MiriCLI.run(
            arguments: ["shortcuts", "exclude", "ctrl+alt+shift-z", "com.apple.Terminal"],
            bundleInfo: bundle, appClient: offline, layout: .positional)
        #expect(excluded.exitCode == 0)
        #expect(excluded.stdout.contains("com.apple.Terminal"))

        let unexcluded = await MiriCLI.run(
            arguments: ["shortcuts", "unexclude", "ctrl+alt+shift-z", "com.apple.Terminal"],
            bundleInfo: bundle, appClient: offline, layout: .positional)
        #expect(unexcluded.exitCode == 0)
        let unexcludedObj = try #require(
            try JSONSerialization.jsonObject(with: Data(unexcluded.stdout.utf8)) as? [String: Any])
        #expect((unexcludedObj["excluded_apps"] as? [String]) == [])

        let removed = await MiriCLI.run(
            arguments: ["shortcuts", "remove", "window_equalize", "ctrl+alt+shift-z"],
            bundleInfo: bundle, appClient: offline, layout: .positional)
        #expect(removed.exitCode == 0)
        let removedObj = try #require(
            try JSONSerialization.jsonObject(with: Data(removed.stdout.utf8)) as? [String: Any])
        #expect(removedObj["changed"] as? Bool == true)

        let resetShortcuts = await MiriCLI.run(
            arguments: ["shortcuts", "reset"], bundleInfo: bundle, appClient: offline, layout: .positional)
        #expect(resetShortcuts.exitCode == 0)
    }

    @Test func offlineReadOnlyAndFailedCommandsNeverTouchDiskAndHonorReduceMotion() async throws {
        let dir = try TempDirectory(prefix: "miri-cli-readonly-test")
        let temp = dir.url

        let bundle = MiriCLIBundleInfo(
            bundleID: AppIdentity.developerBundleID,
            version: "2.0.0",
            appName: "Miri Developer",
            supportDirectory: temp)
        let offline = StubAppControlClient(result: .failure(AppControlClientError.appNotRunning))

        // With no config.toml on disk, read-only and failing commands do not create it.
        for cmd in [
            ["settings", "list"],
            ["settings", "get", "inner_gap"],
            ["rules", "list"],
            ["shortcuts", "list"],
            ["settings", "set", "auto_check_updates", "true"],
            ["rules", "remove", "miri-rule-999"],
        ] {
            _ = await MiriCLI.run(arguments: cmd, bundleInfo: bundle, appClient: offline, layout: .positional)
            #expect(
                !FileManager.default.fileExists(atPath: bundle.configURL.path), "Command \(cmd) created config.toml")
        }

        // With a minimal hand-written config.toml, read-only, no-op, and failed commands leave bytes identical.
        let minimal = "[miri]\ninner_gap = 6\n"
        try minimal.write(to: bundle.configURL, atomically: true, encoding: .utf8)
        let originalBytes = try Data(contentsOf: bundle.configURL)

        for cmd in [
            ["settings", "list"],
            ["settings", "get", "inner_gap"],
            ["settings", "set", "inner_gap", "6"],
            ["rules", "list"],
            ["shortcuts", "list"],
            ["settings", "set", "auto_check_updates", "true"],
            ["rules", "remove", "nope"],
        ] {
            _ = await MiriCLI.run(arguments: cmd, bundleInfo: bundle, appClient: offline, layout: .positional)
            let afterBytes = try Data(contentsOf: bundle.configURL)
            #expect(afterBytes == originalBytes, "Command \(cmd) rewrote config.toml")
            let files = try FileManager.default.contentsOfDirectory(atPath: temp.path)
            #expect(files == ["config.toml"], "Command \(cmd) created extra files: \(files)")
        }

        // An actual offline mutation respects the injected reduceMotion flag.
        let setReduced = await MiriCLI.run(
            arguments: ["settings", "set", "inner_gap", "10"],
            bundleInfo: bundle,
            appClient: offline,
            layout: .positional,
            reduceMotion: { true })
        #expect(setReduced.exitCode == 0)
        let writtenText = try String(contentsOf: bundle.configURL, encoding: .utf8)
        #expect(!writtenText.contains("animation_speed"))

        // Inline engine tables (`options = { stack_limit = 3 }`) surface configuration_issue offline without rewriting disk,
        // while still allowing unrelated settings to be updated or reset (matching live ConfigurationStore.update).
        let inlineTable = "options = { stack_limit = 3 }\n"
        try inlineTable.write(to: bundle.configURL, atomically: true, encoding: .utf8)
        let inlineBytes = try Data(contentsOf: bundle.configURL)
        let getInline = await MiriCLI.run(
            arguments: ["settings", "get", "stack_limit"],
            bundleInfo: bundle,
            appClient: offline,
            layout: .positional)
        #expect(getInline.exitCode == 0)
        let inlineObj = try #require(
            try JSONSerialization.jsonObject(with: Data(getInline.stdout.utf8)) as? [String: Any])
        #expect(inlineObj["configuration_issue"] as? String != nil)
        #expect(try Data(contentsOf: bundle.configURL) == inlineBytes)

        let setUnrelated = await MiriCLI.run(
            arguments: ["settings", "set", "show_in_dock", "false"],
            bundleInfo: bundle,
            appClient: offline,
            layout: .positional)
        #expect(setUnrelated.exitCode == 0)
        let setUnrelatedObj = try #require(
            try JSONSerialization.jsonObject(with: Data(setUnrelated.stdout.utf8)) as? [String: Any])
        #expect(setUnrelatedObj["changed"] as? Bool == true)

        let resetUnrelated = await MiriCLI.run(
            arguments: ["settings", "reset", "show_in_dock"],
            bundleInfo: bundle,
            appClient: offline,
            layout: .positional)
        #expect(resetUnrelated.exitCode == 0)

        // Setting the uneditable key itself (`stack_limit`) still fails cleanly.
        let setBlocked = await MiriCLI.run(
            arguments: ["settings", "set", "stack_limit", "4"],
            bundleInfo: bundle,
            appClient: offline,
            layout: .positional)
        #expect(setBlocked.exitCode == 1)

        // Inline swipe gesture table with verified fingers_count and matching strip_gesture produces no false issue.
        let inlineGesture = """
            [miri]
            strip_gesture = "three"

            [swipe]
            gesture = { fingers_count = 3, direction = "Natural", vertical = false, window_landing = false, target = "pointer" }
            """
        try inlineGesture.write(to: bundle.configURL, atomically: true, encoding: .utf8)
        let getGesture = await MiriCLI.run(
            arguments: ["settings", "get", "strip_gesture"],
            bundleInfo: bundle,
            appClient: offline,
            layout: .positional)
        #expect(getGesture.exitCode == 0)
        let getGestureObj = try #require(
            try JSONSerialization.jsonObject(with: Data(getGesture.stdout.utf8)) as? [String: Any])
        #expect(getGestureObj["configuration_issue"] is NSNull)

        // Inline options table omitting animation_speed matches Reduce Motion = true with no false issue.
        let reducedEntries = [
            "preset_column_widths = [0.25, 0.33, 0.5, 0.66, 0.75]",
            "stack_limit = 5",
            "stack_layout = \"split\"",
            "maximized_window_side = \"right\"",
            "focus_on_close = \"left\"",
            "auto_center = false",
            "shared_edge_slices = false",
            "slide_window_pictures = false",
            "focus_follows_mouse = false",
            "mouse_follows_focus = false",
            "display_layout_policy = \"restore\"",
            "portable_display_transfer = false",
            "new_window_width = 0.5",
        ]
        let reducedOptions = "options = { \(reducedEntries.joined(separator: ", ")) }\n"
        try reducedOptions.write(to: bundle.configURL, atomically: true, encoding: .utf8)
        let getReduced = await MiriCLI.run(
            arguments: ["settings", "get", "animations"],
            bundleInfo: bundle,
            appClient: offline,
            layout: .positional,
            reduceMotion: { true })
        #expect(getReduced.exitCode == 0)
        let getReducedObj = try #require(
            try JSONSerialization.jsonObject(with: Data(getReduced.stdout.utf8)) as? [String: Any])
        #expect(getReducedObj["configuration_issue"] is NSNull)

        // Hand-named exception tables (`miri-shortcut-exception-foo`) unexclude cleanly by bundle_id with accurate `changed`.
        let customExclusion = """
            [bindings]
            window_center = "ctrl+alt+shift-z"

            [windows.miri-shortcut-exception-foo]
            title = ".*"
            bundle_id = "com.example.foo"
            bindings_passthrough = ["ctrl+alt+shift-z"]
            """
        try customExclusion.write(to: bundle.configURL, atomically: true, encoding: .utf8)
        let unexCustom = await MiriCLI.run(
            arguments: ["shortcuts", "unexclude", "ctrl+alt+shift-z", "com.example.foo"],
            bundleInfo: bundle,
            appClient: offline,
            layout: .positional)
        #expect(unexCustom.exitCode == 0)
        let unexCustomObj = try #require(
            try JSONSerialization.jsonObject(with: Data(unexCustom.stdout.utf8)) as? [String: Any])
        #expect(unexCustomObj["changed"] as? Bool == true)
        #expect((unexCustomObj["excluded_apps"] as? [String]) == [])
    }

    @Test func cliDocsSettingsTableMatchesMiriCLISettingKeySchema() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let docsURL = repoRoot.appending(path: "docs/cli.md")
        let docs = try String(contentsOf: docsURL, encoding: .utf8)

        for key in MiriCLISettingKey.allCases {
            #expect(docs.contains("| `\(key.rawValue)` | `\(key.section)` | `\(key.typeName)` |"))
        }
        #expect(docs.contains("`\(MiriSettings.gapRange.lowerBound)...\(MiriSettings.gapRange.upperBound)`"))
        #expect(
            docs.contains(
                "`\(MiriSettings.dimInactivePercentRange.lowerBound)...\(MiriSettings.dimInactivePercentRange.upperBound)`"
            ))
        #expect(
            docs.contains(
                "`\(MiriSettings.dockHideDelayMsRange.lowerBound)...\(MiriSettings.dockHideDelayMsRange.upperBound)`"
            ))
    }
}
