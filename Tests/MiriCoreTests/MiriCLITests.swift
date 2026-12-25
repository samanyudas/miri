import Foundation
import Synchronization
import Testing

@testable import MiriCore

private final class StubCLITransport: EngineTransport, Sendable {
    private struct Storage {
        var sentRequests: [EngineRequest] = []
        var queryResult: Result<EngineQueryState, any Error> = .success(EngineQueryState())
        var sendError: (any Error)?
    }

    private let storage = Mutex(Storage())

    init(
        queryResult: Result<EngineQueryState, any Error> = .success(EngineQueryState()),
        sendError: (any Error)? = nil
    ) {
        storage.withLock {
            $0.queryResult = queryResult
            $0.sendError = sendError
        }
    }

    var sentRequests: [EngineRequest] {
        storage.withLock { $0.sentRequests }
    }

    func queryState(timeout: Duration) async throws -> EngineQueryState {
        let result = storage.withLock { state -> Result<EngineQueryState, any Error> in
            state.sentRequests.append(.queryState)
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
        let temp = FileManager.default.temporaryDirectory
            .appending(path: "miri-cli-bundle-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)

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
        let temp = FileManager.default.temporaryDirectory
            .appending(path: "miri-cli-unbundled-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)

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
        ]

        for (arguments, expected) in cases {
            #expect(try MiriCLI.parse(arguments: arguments) == .window(expected), "Failed for \(arguments)")
        }
    }

    @Test func parsesHelpVersionAndQueryState() throws {
        #expect(try MiriCLI.parse(arguments: ["--help"]) == .help(.general))
        #expect(try MiriCLI.parse(arguments: ["-h"]) == .help(.general))
        #expect(try MiriCLI.parse(arguments: ["help"]) == .help(.general))
        #expect(try MiriCLI.parse(arguments: ["help", "window"]) == .help(.window))
        #expect(try MiriCLI.parse(arguments: ["help", "query"]) == .help(.query))
        #expect(try MiriCLI.parse(arguments: ["window", "--help"]) == .help(.window))
        #expect(try MiriCLI.parse(arguments: ["window", "-h"]) == .help(.window))
        #expect(try MiriCLI.parse(arguments: ["query", "--help"]) == .help(.query))
        #expect(try MiriCLI.parse(arguments: ["query", "-h"]) == .help(.query))
        #expect(try MiriCLI.parse(arguments: ["query", "state", "--help"]) == .help(.query))
        #expect(try MiriCLI.parse(arguments: ["--version"]) == .version)
        #expect(try MiriCLI.parse(arguments: ["-V"]) == .version)
        #expect(try MiriCLI.parse(arguments: ["query", "state"]) == .queryState)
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
            ["quit"],
            ["restart"],
            ["showmenu"],
            ["hidemenu"],
            ["printstate"],
            ["mouse", "nextdisplay"],
            ["state", "get", "foo"],
            ["subscribe"],
            ["send-cmd", "window", "center"],
            ["unknown"],
            ["query"],
            ["query", "active"],
            ["query", "virtual-workspaces"],
            ["query", "on-screen"],
            ["query", "state", "--json"],
            ["query", "state", "extra"],
            ["window"],
            ["window", "tabbeddisplay"],
            ["window", "virtual", "east"],
            ["window", "virtualfocus", "north"],
            ["window", "virtualnum", "1"],
            ["window", "virtualadd"],
            ["window", "virtualmove", "east"],
            ["window", "virtualmovenum", "1"],
            ["window", "virtualsend", "east"],
            ["window", "virtualsendnum", "1"],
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
        #expect(help.stdout.contains("miri query state"))

        let windowHelp = await MiriCLI.run(arguments: ["window", "--help"], bundleInfo: sampleBundle, client: client)
        #expect(windowHelp.exitCode == 0)
        #expect(windowHelp.stdout.contains("fire-and-forget"))
        #expect(windowHelp.stdout.contains("focusdisplay"))

        let version = await MiriCLI.run(arguments: ["--version"], bundleInfo: sampleBundle, client: client)
        #expect(version == MiriCLIResult(exitCode: 0, stdout: "miri 2.0.0\n", stderr: ""))
        #expect(transport.sentRequests.isEmpty)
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
        let viaJSON = try EngineQueryState(json: PaneruWire.decodeQueryStateJSON(payload))
        #expect(direct == viaJSON)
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

        let quitResult = await MiriCLI.run(arguments: ["quit"], bundleInfo: sampleBundle, client: client)
        #expect(quitResult.exitCode == 2)
        #expect(quitResult.stdout.isEmpty)
        #expect(quitResult.stderr.contains("Unknown command 'quit'"))

        let devResult = await MiriCLI.run(
            arguments: ["--dev", "window", "center"], bundleInfo: sampleBundle, client: client)
        #expect(devResult.exitCode == 2)
        #expect(devResult.stderr.contains("--dev"))
        #expect(transport.sentRequests.isEmpty)
    }
}
