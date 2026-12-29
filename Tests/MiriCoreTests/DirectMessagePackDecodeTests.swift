import Foundation
import Testing

@testable import MiriCore

private struct SplitMix64 {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func nextBool() -> Bool {
        (next() & 1) == 1
    }

    mutating func nextInt(_ upperBound: Int) -> Int {
        Int(next() % UInt64(upperBound))
    }
}

private func hexData(_ hex: String) throws -> Data {
    let chars = Array(hex.utf8)
    try #require(chars.count.isMultiple(of: 2))
    var out = Data(capacity: chars.count / 2)
    for idx in stride(from: 0, to: chars.count, by: 2) {
        let pair = String(decoding: chars[idx..<(idx + 2)], as: UTF8.self)
        let byte = try #require(UInt8(pair, radix: 16))
        out.append(byte)
    }
    return out
}

private func makeRealisticWindowValue(index: Int, focused: Bool) -> MessagePackValue {
    let apps = [
        ("com.apple.Safari", "Safari"),
        ("com.mitchellh.ghostty", "Ghostty"),
        ("com.microsoft.VSCode", "Code"),
        ("com.tinyspeck.slackmacgap", "Slack"),
        ("md.obsidian", "Obsidian"),
        ("com.apple.finder", "Finder"),
    ]
    let (bundleId, appName) = apps[index % apps.count]
    let titles = [
        "Pull Request #712 - Performance profiling & IPC hot path",
        "miri - zsh - 180×52",
        "Sources/MiriCore/MachEngineTransport.swift - miri",
        "Design Review - Q4 Planning Notes (日本語 / 🚀)",
        "Activity Monitor - CPU & Memory",
    ]
    var entries: [MessagePackValue.MapEntry] = [
        .init(.string("window_id"), .int(Int64(1_000 + index))),
        .init(.string("bundle_id"), .string(bundleId)),
        .init(.string("app_name"), .string(appName)),
        .init(.string("title"), .string(titles[index % titles.count])),
        .init(.string("role"), .string("AXWindow")),
        .init(.string("subrole"), .string("AXStandardWindow")),
        .init(.string("focused"), .bool(focused)),
        .init(.string("visible"), .bool(index < 6)),
        .init(.string("floating"), .bool(index == 29)),
        .init(.string("minimized"), .bool(index == 28)),
        .init(.string("display_id"), .uint(index < 20 ? 1 : 2)),
        .init(
            .string("frame"),
            .map([
                .init(.string("x"), .int(Int64((index - 2) * 720))),
                .init(.string("y"), .int(38)),
                .init(.string("width"), .int(712)),
                .init(.string("height"), .int(1_042)),
            ])
        ),
        .init(.string("column"), index == 29 ? .nil : .uint(UInt64(index / 2))),
        .init(.string("row"), index == 29 ? .nil : .uint(UInt64(index % 2))),
        .init(.string("tabbed"), .bool(false)),
        .init(.string("column_active"), index == 29 ? .nil : .bool(focused || index.isMultiple(of: 2))),
        .init(.string("auto_floats"), .bool(index == 29)),
        .init(.string("width_share"), index == 29 ? .nil : .double(0.5)),
    ]
    if index.isMultiple(of: 7) {
        entries.append(.init(.string("manual_override"), .bool(false)))
    }
    return .map(entries)
}

private func makeRealistic30WindowQueryStatePayload() -> Data {
    let ws1Windows = (0..<14).map { makeRealisticWindowValue(index: $0, focused: $0 == 3) }
    let ws2Windows = (14..<22).map { makeRealisticWindowValue(index: $0, focused: false) }
    let ws3Windows = (22..<30).map { makeRealisticWindowValue(index: $0, focused: false) }
    let payload: MessagePackValue = .map([
        .init(
            .string("Query"),
            .map([
                .init(
                    .string("State"),
                    .map([
                        .init(.string("version"), .uint(1)),
                        .init(.string("timestamp"), .uint(1_760_000_000)),
                        .init(
                            .string("active"),
                            .map([
                                .init(.string("display_id"), .uint(1)),
                                .init(.string("native_workspace_id"), .uint(9)),
                                .init(.string("virtual_workspace_number"), .uint(1)),
                                .init(.string("focused_window_id"), .int(1_003)),
                                .init(.string("focused_bundle_id"), .string("com.tinyspeck.slackmacgap")),
                                .init(.string("focused_app_name"), .string("Slack")),
                                .init(
                                    .string("focused_window_title"),
                                    .string("Design Review - Q4 Planning Notes (日本語 / 🚀)")),
                            ])
                        ),
                        .init(
                            .string("virtual_workspaces"),
                            .array([
                                .map([
                                    .init(.string("number"), .uint(1)),
                                    .init(.string("native_workspace_id"), .uint(9)),
                                    .init(.string("active"), .bool(true)),
                                    .init(.string("shown"), .bool(true)),
                                    .init(.string("windows"), .array(ws1Windows)),
                                ]),
                                .map([
                                    .init(.string("number"), .uint(2)),
                                    .init(.string("native_workspace_id"), .uint(9)),
                                    .init(.string("active"), .bool(false)),
                                    .init(.string("shown"), .bool(false)),
                                    .init(.string("windows"), .array(ws2Windows)),
                                ]),
                                .map([
                                    .init(.string("number"), .uint(1)),
                                    .init(.string("native_workspace_id"), .uint(10)),
                                    .init(.string("active"), .bool(false)),
                                    .init(.string("shown"), .bool(true)),
                                    .init(.string("windows"), .array(ws3Windows)),
                                ]),
                            ])
                        ),
                    ])
                )
            ])
        )
    ])
    return MessagePack.encode(payload)
}

private func makeRealistic30WindowOnScreenEventPayload() -> Data {
    let windows = (0..<30).map { makeRealisticWindowValue(index: $0, focused: $0 == 3) }
    let payload: MessagePackValue = .map([
        .init(
            .string("on_screen_changed"),
            .map([
                .init(.string("windows"), .array(windows)),
                .init(
                    .string("active"),
                    .map([
                        .init(.string("display_id"), .uint(1)),
                        .init(.string("native_workspace_id"), .uint(9)),
                        .init(.string("virtual_workspace_number"), .uint(1)),
                        .init(.string("focused_window_id"), .int(1_003)),
                        .init(.string("focused_bundle_id"), .string("com.tinyspeck.slackmacgap")),
                        .init(.string("focused_app_name"), .string("Slack")),
                        .init(.string("focused_window_title"), .string("Slack")),
                    ])
                ),
            ])
        )
    ])
    return MessagePack.encode(payload)
}

struct DirectMessagePackDecodeTests {
    @Test func randomizedQueryStatesRoundTripDirectlyWithUnknownFieldsSkipped() throws {
        var rng = SplitMix64(state: 0x5155_4552_5931)
        let strings = [
            "",
            "Safari",
            "com.apple.Terminal",
            "line1\nline2\t\"quoted\"\\slash",
            "日本語タイトル 🚀",
            "\u{0001}\u{0008}\u{000C}\u{001F}",
            String(repeating: "x", count: 300),
        ]

        func randomString() -> String {
            strings[rng.nextInt(strings.count)]
        }

        func randomUnknownValue(depth: Int) -> MessagePackValue {
            let kind = depth >= 2 ? rng.nextInt(6) : rng.nextInt(8)
            switch kind {
            case 0: return .nil
            case 1: return .bool(rng.nextBool())
            case 2: return .uint(rng.next() % 100_000)
            case 3: return .int(-Int64(rng.next() % 100_000) - 1)
            case 4: return .string(randomString())
            case 5: return .binary(Data([0x00, 0x7F, 0xFF]))
            case 6:
                let count = rng.nextInt(3)
                return .array((0..<count).map { _ in randomUnknownValue(depth: depth + 1) })
            default:
                let count = rng.nextInt(3)
                return .map((0..<count).map { i in .init(.string("extra_\(i)"), randomUnknownValue(depth: depth + 1)) })
            }
        }

        func maybeAddOptional<T>(
            _ entries: inout [MessagePackValue.MapEntry],
            key: String,
            make: () -> (T, MessagePackValue)
        ) -> T? {
            switch rng.nextInt(3) {
            case 0: return nil
            case 1:
                entries.append(.init(.string(key), .nil))
                return nil
            default:
                let (swiftVal, wireVal) = make()
                entries.append(.init(.string(key), wireVal))
                return swiftVal
            }
        }

        func randomInt32() -> (Int32, MessagePackValue) {
            switch rng.nextInt(5) {
            case 0: return (Int32.min, .int(Int64(Int32.min)))
            case 1: return (Int32.max, .int(Int64(Int32.max)))
            case 2: return (0, .int(0))
            case 3:
                let v = -Int32(rng.next() % 50_000) - 1
                return (v, .int(Int64(v)))
            default:
                let v = Int32(rng.next() % 50_000)
                return (v, .uint(UInt64(v)))
            }
        }

        func randomUInt32() -> (UInt32, MessagePackValue) {
            switch rng.nextInt(4) {
            case 0: return (0, .uint(0))
            case 1: return (UInt32.max, .uint(UInt64(UInt32.max)))
            case 2:
                let v = UInt32(rng.next() % 50_000)
                return (v, .int(Int64(v)))
            default:
                let v = UInt32(rng.next() % 100_000)
                return (v, .uint(UInt64(v)))
            }
        }

        func randomUInt64() -> (UInt64, MessagePackValue) {
            switch rng.nextInt(4) {
            case 0: return (0, .uint(0))
            case 1: return (UInt64.max, .uint(UInt64.max))
            case 2:
                let v = rng.next() % 50_000
                return (v, .int(Int64(v)))
            default:
                let v = rng.next()
                return (v, .uint(v))
            }
        }

        func randomFrame() -> (EngineQueryState.Frame, MessagePackValue) {
            let (x, xWire) = randomInt32()
            let (width, widthWire) = randomInt32()
            var entries: [MessagePackValue.MapEntry] = [
                .init(.string("x"), xWire),
                .init(.string("width"), widthWire),
            ]
            let y = maybeAddOptional(&entries, key: "y", make: randomInt32) ?? 0
            let height = maybeAddOptional(&entries, key: "height", make: randomInt32) ?? 0
            if rng.nextBool() {
                entries.append(.init(.string("unknown_frame"), randomUnknownValue(depth: 0)))
            }
            return (EngineQueryState.Frame(x: Int(x), y: Int(y), width: Int(width), height: Int(height)), .map(entries))
        }

        func randomWindow() -> (EngineQueryState.Window, MessagePackValue) {
            let (windowId, windowIdWire) = randomInt32()
            var entries: [MessagePackValue.MapEntry] = [.init(.string("window_id"), windowIdWire)]
            let bundleId =
                maybeAddOptional(&entries, key: "bundle_id") {
                    let s = randomString()
                    return (s, .string(s))
                } ?? ""
            let appName =
                maybeAddOptional(&entries, key: "app_name") {
                    let s = randomString()
                    return (s, .string(s))
                } ?? ""
            let title =
                maybeAddOptional(&entries, key: "title") {
                    let s = randomString()
                    return (s, .string(s))
                } ?? ""
            let role = maybeAddOptional(&entries, key: "role") {
                let s = randomString()
                return (s, .string(s))
            }
            let subrole = maybeAddOptional(&entries, key: "subrole") {
                let s = randomString()
                return (s, .string(s))
            }
            let focused =
                maybeAddOptional(&entries, key: "focused") {
                    let b = rng.nextBool()
                    return (b, .bool(b))
                } ?? false
            let floating =
                maybeAddOptional(&entries, key: "floating") {
                    let b = rng.nextBool()
                    return (b, .bool(b))
                } ?? false
            let minimized =
                maybeAddOptional(&entries, key: "minimized") {
                    let b = rng.nextBool()
                    return (b, .bool(b))
                } ?? false
            let visible =
                maybeAddOptional(&entries, key: "visible") {
                    let b = rng.nextBool()
                    return (b, .bool(b))
                } ?? false
            let column = maybeAddOptional(&entries, key: "column", make: randomUInt32)
            let row = maybeAddOptional(&entries, key: "row", make: randomUInt32)
            let columnActive = maybeAddOptional(&entries, key: "column_active") {
                let b = rng.nextBool()
                return (b, .bool(b))
            }
            let frame = maybeAddOptional(&entries, key: "frame", make: randomFrame)
            let autoFloats = maybeAddOptional(&entries, key: "auto_floats") {
                let b = rng.nextBool()
                return (b, .bool(b))
            }
            let manualOverride = maybeAddOptional(&entries, key: "manual_override") {
                let b = rng.nextBool()
                return (b, .bool(b))
            }
            var displayId: UInt32?
            if rng.nextBool() {
                let (d, dWire) = randomUInt32()
                displayId = d
                entries.append(.init(.string("tabbed"), .bool(rng.nextBool())))
                entries.append(.init(.string("display_id"), dWire))
                entries.append(.init(.string("future_window_field"), randomUnknownValue(depth: 0)))
            }
            let expected = EngineQueryState.Window(
                windowId: windowId, bundleId: bundleId, appName: appName, title: title, role: role, subrole: subrole,
                focused: focused, floating: floating, minimized: minimized, visible: visible, column: column, row: row,
                columnActive: columnActive, frame: frame, autoFloats: autoFloats, manualOverride: manualOverride,
                displayId: displayId)
            return (expected, .map(entries))
        }

        func randomWorkspace() -> (EngineQueryState.Workspace, MessagePackValue) {
            let winPairs = (0..<rng.nextInt(6)).map { _ in randomWindow() }
            var entries: [MessagePackValue.MapEntry] = [.init(.string("windows"), .array(winPairs.map(\.1)))]
            let number = maybeAddOptional(&entries, key: "number", make: randomUInt32) ?? 0
            let nativeWorkspaceId = maybeAddOptional(&entries, key: "native_workspace_id", make: randomUInt64) ?? 0
            let active =
                maybeAddOptional(&entries, key: "active") {
                    let b = rng.nextBool()
                    return (b, .bool(b))
                } ?? false
            let shown =
                maybeAddOptional(&entries, key: "shown") {
                    let b = rng.nextBool()
                    return (b, .bool(b))
                } ?? false
            if rng.nextBool() {
                entries.append(.init(.string("extra_ws"), randomUnknownValue(depth: 0)))
            }
            let expected = EngineQueryState.Workspace(
                number: number, nativeWorkspaceId: nativeWorkspaceId, active: active, shown: shown,
                windows: winPairs.map(\.0))
            return (expected, .map(entries))
        }

        func randomActive() -> (EngineQueryState.Active, MessagePackValue) {
            var entries: [MessagePackValue.MapEntry] = []
            let displayId = maybeAddOptional(&entries, key: "display_id", make: randomUInt32)
            let nativeWorkspaceId = maybeAddOptional(&entries, key: "native_workspace_id", make: randomUInt64)
            let virtualWorkspaceNumber = maybeAddOptional(&entries, key: "virtual_workspace_number", make: randomUInt32)
            let focusedWindowId = maybeAddOptional(&entries, key: "focused_window_id", make: randomInt32)
            var focusedBundleId: String?
            var focusedAppName: String?
            var focusedWindowTitle: String?
            if rng.nextBool() {
                focusedBundleId = randomString()
                focusedAppName = randomString()
                focusedWindowTitle = randomString()
                entries.append(.init(.string("focused_bundle_id"), .string(focusedBundleId!)))
                entries.append(.init(.string("focused_app_name"), .string(focusedAppName!)))
                entries.append(.init(.string("focused_window_title"), .string(focusedWindowTitle!)))
            }
            let expected = EngineQueryState.Active(
                displayId: displayId, nativeWorkspaceId: nativeWorkspaceId,
                virtualWorkspaceNumber: virtualWorkspaceNumber, focusedWindowId: focusedWindowId,
                focusedBundleId: focusedBundleId, focusedAppName: focusedAppName,
                focusedWindowTitle: focusedWindowTitle)
            return (expected, .map(entries))
        }

        for _ in 0..<200 {
            let wsPairs = (0..<rng.nextInt(4)).map { _ in randomWorkspace() }
            var stateEntries: [MessagePackValue.MapEntry] = [
                .init(.string("virtual_workspaces"), .array(wsPairs.map(\.1)))
            ]
            let active = maybeAddOptional(&stateEntries, key: "active", make: randomActive) ?? EngineQueryState.Active()
            var timestamp: UInt64 = 0
            if rng.nextBool() {
                timestamp = rng.next()
                stateEntries.append(.init(.string("version"), .uint(1)))
                stateEntries.append(.init(.string("timestamp"), .uint(timestamp)))
                stateEntries.append(.init(.string("extra_state"), randomUnknownValue(depth: 0)))
            }
            var queryEntries: [MessagePackValue.MapEntry] = [.init(.string("State"), .map(stateEntries))]
            if rng.nextBool() {
                queryEntries.insert(.init(.string("extra_query"), randomUnknownValue(depth: 0)), at: 0)
            }
            let bytes = MessagePack.encode(.map([.init(.string("Query"), .map(queryEntries))]))
            let expected = EngineQueryState(active: active, virtualWorkspaces: wsPairs.map(\.0), timestamp: timestamp)
            #expect(try PaneruWire.decodeQueryState(bytes) == expected)
        }
    }

    @Test func decodesAllDockAndCLISubscribeEventsDirectly() throws {
        // 1. Bare string & non-map envelopes
        #expect(
            try PaneruWire.decodeSubscribeEvent(MessagePack.encode(.string("window_focused")))
                == .windowFocused(windowId: nil))
        #expect(
            try PaneruWire.decodeCLISubscribeEvent(MessagePack.encode(.string("window_focused")))
                == .windowFocused(windowId: nil, bundleId: nil, title: nil))
        #expect(
            try PaneruWire.decodeCLISubscribeEvent(MessagePack.encode(.string("display_changed")))
                == .displayChanged(displayId: nil))
        #expect(try PaneruWire.decodeCLISubscribeEvent(MessagePack.encode(.string("on_screen_changed"))) == nil)
        #expect(try PaneruWire.decodeCLISubscribeEvent(MessagePack.encode(.string("windows_changed"))) == nil)
        #expect(try PaneruWire.decodeCLISubscribeEvent(MessagePack.encode(.string("virtual_workspace_changed"))) == nil)
        #expect(try PaneruWire.decodeCLISubscribeEvent(MessagePack.encode(.string("window_title_changed"))) == nil)
        #expect(try PaneruWire.decodeCLISubscribeEvent(MessagePack.encode(.string("cheat_sheet_hold"))) == nil)
        #expect(try PaneruWire.decodeCLISubscribeEvent(MessagePack.encode(.string("future_event"))) == nil)

        // 2. All 6 allowlisted CLI events + ignored events with structured map payloads
        let activeWire: MessagePackValue = .map([
            .init(.string("display_id"), .uint(2)),
            .init(.string("native_workspace_id"), .uint(9)),
            .init(.string("virtual_workspace_number"), .uint(1)),
            .init(.string("focused_window_id"), .int(55)),
            .init(.string("focused_bundle_id"), .string("com.apple.Safari")),
            .init(.string("focused_app_name"), .string("Safari")),
            .init(.string("focused_window_title"), .string("Docs")),
        ])
        let expectedActive = EngineQueryState.Active(
            displayId: 2, nativeWorkspaceId: 9, virtualWorkspaceNumber: 1, focusedWindowId: 55,
            focusedBundleId: "com.apple.Safari", focusedAppName: "Safari", focusedWindowTitle: "Docs")

        let windowsChangedBytes = MessagePack.encode(
            .map([
                .init(
                    .string("windows_changed"),
                    .map([
                        .init(.string("virtual_workspace_number"), .uint(1)),
                        .init(.string("active"), activeWire),
                    ]))
            ]))
        #expect(try PaneruWire.decodeSubscribeEvent(windowsChangedBytes) == .layoutChanged)
        #expect(try PaneruWire.decodeCLISubscribeEvent(windowsChangedBytes) == .windowsChanged(active: expectedActive))

        let stripChangedBytes = MessagePack.encode(
            .map([.init(.string("virtual_workspace_changed"), .map([.init(.string("active"), activeWire)]))]))
        #expect(try PaneruWire.decodeSubscribeEvent(stripChangedBytes) == .layoutChanged)
        #expect(try PaneruWire.decodeCLISubscribeEvent(stripChangedBytes) == .stripChanged(active: expectedActive))

        let titleChangedBytes = MessagePack.encode(
            .map([
                .init(
                    .string("window_title_changed"),
                    .map([
                        .init(.string("window_id"), .int(77)),
                        .init(.string("title"), .string("New Title 🚀")),
                    ]))
            ]))
        #expect(try PaneruWire.decodeSubscribeEvent(titleChangedBytes) == .layoutChanged)
        #expect(
            try PaneruWire.decodeCLISubscribeEvent(titleChangedBytes)
                == .windowTitleChanged(windowId: 77, title: "New Title 🚀"))

        // Missing required fields in CLI events return nil cleanly rather than failing the stream.
        let incompleteTitle = MessagePack.encode(
            .map([.init(.string("window_title_changed"), .map([.init(.string("window_id"), .int(77))]))]))
        #expect(try PaneruWire.decodeCLISubscribeEvent(incompleteTitle) == nil)
        let incompleteOnScreen = MessagePack.encode(
            .map([.init(.string("on_screen_changed"), .map([.init(.string("active"), activeWire)]))]))
        #expect(try PaneruWire.decodeCLISubscribeEvent(incompleteOnScreen) == nil)

        let displayChangedBytes = MessagePack.encode(
            .map([.init(.string("display_changed"), .map([.init(.string("display_id"), .uint(3))]))]))
        #expect(try PaneruWire.decodeCLISubscribeEvent(displayChangedBytes) == .displayChanged(displayId: 3))

        // Realistic 30-window payloads decode cleanly on both dock and CLI paths.
        let statePayload = makeRealistic30WindowQueryStatePayload()
        let directState = try PaneruWire.decodeQueryState(statePayload)
        #expect(directState.virtualWorkspaces.flatMap(\.windows).count == 30)

        let eventPayload = makeRealistic30WindowOnScreenEventPayload()
        #expect(try PaneruWire.decodeSubscribeEvent(eventPayload) == .onScreenChanged(focusedWindowId: 1_003))
        if case .onScreenChanged(let active, let windows) = try PaneruWire.decodeCLISubscribeEvent(eventPayload) {
            #expect(active.focusedWindowId == 1_003)
            #expect(windows.count == 30)
        } else {
            Issue.record("Expected CLI onScreenChanged event with 30 windows")
        }

        // Random raw bytes must never crash either decoder.
        var rng = SplitMix64(state: 0x4556_454E_5431)
        for _ in 0..<300 {
            let len = rng.nextInt(48)
            let raw = Data((0..<len).map { _ in UInt8(truncatingIfNeeded: rng.next()) })
            _ = try? PaneruWire.decodeQueryState(raw)
            _ = try? PaneruWire.decodeSubscribeEvent(raw)
            _ = try? PaneruWire.decodeCLISubscribeEvent(raw)
        }
    }

    @Test func acceptsEverySignedAndUnsignedIntegerWireWidth() throws {
        // Hand-craft a Response::Query(State) using all MessagePack integer widths:
        // int8 (0xD0), int16 (0xD1), int32 (0xD2), int64 (0xD3),
        // uint8 (0xCC), uint16 (0xCD), uint32 (0xCE), uint64 (0xCF),
        // positive fixint (0x00..0x7F), negative fixint (0xE0..0xFF).
        let raw = try hexData(
            "81a5517565727981a5537461746582"
                // active: display_id=uint8(7), native_workspace_id=int64(42), virtual_workspace_number=int16(3), focused_window_id=int32(55)
                + "a661637469766584"
                + "aa646973706c61795f6964cc07"
                + "b36e61746976655f776f726b73706163655f6964d3000000000000002a"
                + "b87669727475616c5f776f726b73706163655f6e756d626572d10003"
                + "b1666f63757365645f77696e646f775f6964d200000037"
                // virtual_workspaces: [ { number: uint16(1), native_workspace_id: uint64(42), windows: [ { window_id: int8(55), column: uint32(2), row: int8(0), frame: { x: negfix(-1), y: int16(-300), width: uint16(800), height: int64(600) } } ] } ]
                + "b27669727475616c5f776f726b7370616365739183"
                + "a66e756d626572cd0001"
                + "b36e61746976655f776f726b73706163655f6964cf000000000000002a"
                + "a777696e646f77739184"
                + "a977696e646f775f6964d037"
                + "a6636f6c756d6ece00000002"
                + "a3726f77d000"
                + "a56672616d6584"
                + "a178ff"
                + "a179d1fed4"
                + "a57769647468cd0320"
                + "a6686569676874d30000000000000258"
        )
        let direct = try PaneruWire.decodeQueryState(raw)
        #expect(direct.active.displayId == 7)
        #expect(direct.active.nativeWorkspaceId == 42)
        #expect(direct.active.virtualWorkspaceNumber == 3)
        #expect(direct.active.focusedWindowId == 55)
        let window = try #require(direct.virtualWorkspaces.first?.windows.first)
        #expect(window.windowId == 55)
        #expect(window.column == 2)
        #expect(window.row == 0)
        #expect(window.frame == EngineQueryState.Frame(x: -1, y: -300, width: 800, height: 600))
    }

    @Test func rejectsTruncatedTrailingDeeplyNestedInvalidUTF8AndNonFinitePayloads() throws {
        let validState = makeRealistic30WindowQueryStatePayload()
        let validEvent = makeRealistic30WindowOnScreenEventPayload()

        // Every truncated prefix must throw decodingFailed without crashing.
        for prefixLength in 0..<min(validState.count, 512) {
            let truncated = validState.prefix(prefixLength)
            #expect(throws: EngineClientError.self) {
                _ = try PaneruWire.decodeQueryState(Data(truncated))
            }
        }
        for prefixLength in 0..<min(validEvent.count, 512) {
            let truncated = validEvent.prefix(prefixLength)
            #expect(throws: EngineClientError.self) {
                _ = try PaneruWire.decodeSubscribeEvent(Data(truncated))
            }
        }

        // Trailing bytes after valid payloads.
        #expect(throws: EngineClientError.decodingFailed("Invalid MessagePack response: trailingBytes(1)")) {
            _ = try PaneruWire.decodeQueryState(validState + Data([0x00]))
        }
        #expect(throws: EngineClientError.decodingFailed("Invalid MessagePack event: trailingBytes(2)")) {
            _ = try PaneruWire.decodeSubscribeEvent(validEvent + Data([0x01, 0x02]))
        }

        // Deeply nested unknown field exceeding maxDepth (64).
        var deep: MessagePackValue = .uint(0)
        for _ in 0..<70 {
            deep = .array([deep])
        }
        let deepState = MessagePack.encode(
            .map([
                .init(
                    .string("Query"),
                    .map([
                        .init(
                            .string("State"),
                            .map([
                                .init(.string("extra"), deep),
                                .init(.string("virtual_workspaces"), .array([])),
                            ])
                        )
                    ])
                )
            ]))
        #expect(throws: EngineClientError.decodingFailed("Invalid MessagePack response: nestingTooDeep")) {
            _ = try PaneruWire.decodeQueryState(deepState)
        }
        let deepEvent = MessagePack.encode(
            .map([.init(.string("display_changed"), .map([.init(.string("deep"), deep)]))]))
        #expect(throws: EngineClientError.decodingFailed("Invalid MessagePack event: nestingTooDeep")) {
            _ = try PaneruWire.decodeSubscribeEvent(deepEvent)
        }

        // Invalid UTF-8 in known field, unknown value, unknown map key, and event tag.
        let invalidUTF8Cases: [Data] = [
            // Overlong UTF-8 in title: {"Query":{"State":{"virtual_workspaces":[{"windows":[{"window_id":1,"title":<0xC0 0xAF>}]}]}}}
            try hexData(
                "81a5517565727981a5537461746581b27669727475616c5f776f726b7370616365739181"
                    + "a777696e646f77739182a977696e646f775f696401a57469746c65a2c0af"),
            // Invalid UTF-8 in unknown skipped string value
            try hexData(
                "81a5517565727981a5537461746582a56578747261a3eda080"
                    + "b27669727475616c5f776f726b73706163657390"),
            // Invalid UTF-8 in unknown map key
            try hexData(
                "81a5517565727981a5537461746582a2fffe01b27669727475616c5f776f726b73706163657390"),
        ]
        for bad in invalidUTF8Cases {
            #expect(throws: EngineClientError.decodingFailed("Invalid MessagePack response: invalidUTF8")) {
                _ = try PaneruWire.decodeQueryState(bad)
            }
        }
        // Invalid UTF-8 in bare event tag and map event tag
        #expect(throws: EngineClientError.decodingFailed("Invalid MessagePack event: invalidUTF8")) {
            _ = try PaneruWire.decodeSubscribeEvent(Data([0xA2, 0xFF, 0xFE]))
        }
        #expect(throws: EngineClientError.decodingFailed("Invalid MessagePack event: invalidUTF8")) {
            _ = try PaneruWire.decodeSubscribeEvent(Data([0x81, 0xA2, 0xE2, 0x82, 0xC0]))
        }

        // Non-finite floats in skipped fields.
        let nanState = MessagePack.encode(
            .map([
                .init(
                    .string("Query"),
                    .map([
                        .init(
                            .string("State"),
                            .map([
                                .init(.string("extra"), .double(.nan)),
                                .init(.string("virtual_workspaces"), .array([])),
                            ])
                        )
                    ])
                )
            ]))
        #expect(throws: EngineClientError.decodingFailed("Invalid MessagePack response: nonFiniteFloat")) {
            _ = try PaneruWire.decodeQueryState(nanState)
        }
        let infEvent = MessagePack.encode(
            .map([.init(.string("display_changed"), .map([.init(.string("x"), .double(.infinity))]))]))
        #expect(throws: EngineClientError.decodingFailed("Invalid MessagePack event: nonFiniteFloat")) {
            _ = try PaneruWire.decodeSubscribeEvent(infEvent)
        }

        // Non-string map keys inside State and StateEvent.
        let nonStringKeyState = MessagePack.encode(
            .map([
                .init(
                    .string("Query"),
                    .map([
                        .init(
                            .string("State"),
                            .map([
                                .init(.uint(1), .string("bad")),
                                .init(.string("virtual_workspaces"), .array([])),
                            ])
                        )
                    ])
                )
            ]))
        #expect(throws: EngineClientError.decodingFailed("Invalid MessagePack response: nonStringMapKey")) {
            _ = try PaneruWire.decodeQueryState(nonStringKeyState)
        }
        let nonStringKeyEvent = MessagePack.encode(
            .map([.init(.string("window_focused"), .map([.init(.uint(1), .int(5))]))]))
        #expect(throws: EngineClientError.decodingFailed("Invalid MessagePack event: nonStringMapKey")) {
            _ = try PaneruWire.decodeSubscribeEvent(nonStringKeyEvent)
        }
    }

    @Test func rejectsMissingRequiredFieldsWrongTypesOverflowsAndUnexpectedEnvelopes() {
        func wrapState(_ state: MessagePackValue) -> Data {
            MessagePack.encode(.map([.init(.string("Query"), .map([.init(.string("State"), state)]))]))
        }

        // Missing required fields
        let missingRequired: [MessagePackValue] = [
            .map([]),  // missing virtual_workspaces
            .map([.init(.string("virtual_workspaces"), .nil)]),  // null virtual_workspaces
            .map([.init(.string("virtual_workspaces"), .array([.map([])]))]),  // missing windows
            .map([.init(.string("virtual_workspaces"), .array([.map([.init(.string("windows"), .array([.map([])]))])]))]
            ),  // missing window_id
            .map([
                .init(
                    .string("virtual_workspaces"),
                    .array([
                        .map([
                            .init(
                                .string("windows"),
                                .array([
                                    .map([
                                        .init(.string("window_id"), .int(1)),
                                        // missing x
                                        .init(.string("frame"), .map([.init(.string("width"), .int(100))])),
                                    ])
                                ]))
                        ])
                    ]))
            ]),
            .map([
                .init(
                    .string("virtual_workspaces"),
                    .array([
                        .map([
                            .init(
                                .string("windows"),
                                .array([
                                    .map([
                                        .init(.string("window_id"), .int(1)),
                                        // missing width
                                        .init(.string("frame"), .map([.init(.string("x"), .int(10))])),
                                    ])
                                ]))
                        ])
                    ]))
            ]),
        ]
        for state in missingRequired {
            #expect(throws: EngineClientError.self) {
                _ = try PaneruWire.decodeQueryState(wrapState(state))
            }
        }

        // Wrong types & integer overflows
        let invalidTypedStates: [MessagePackValue] = [
            .map([.init(.string("active"), .uint(42)), .init(.string("virtual_workspaces"), .array([]))]),
            .map([
                .init(.string("active"), .map([.init(.string("display_id"), .int(-1))])),
                .init(.string("virtual_workspaces"), .array([])),
            ]),
            .map([
                .init(.string("active"), .map([.init(.string("focused_window_id"), .uint(UInt64(Int32.max) + 1))])),
                .init(.string("virtual_workspaces"), .array([])),
            ]),
            .map([
                .init(
                    .string("virtual_workspaces"),
                    .array([
                        .map([
                            .init(
                                .string("windows"),
                                .array([
                                    .map([
                                        .init(.string("window_id"), .string("not-int"))
                                    ])
                                ]))
                        ])
                    ]))
            ]),
            .map([
                .init(
                    .string("virtual_workspaces"),
                    .array([
                        .map([
                            .init(
                                .string("windows"),
                                .array([
                                    .map([
                                        .init(.string("window_id"), .int(1)),
                                        .init(.string("focused"), .uint(1)),
                                    ])
                                ]))
                        ])
                    ]))
            ]),
            .map([
                .init(
                    .string("virtual_workspaces"),
                    .array([
                        .map([
                            .init(
                                .string("windows"),
                                .array([
                                    .map([
                                        .init(.string("window_id"), .int(1)),
                                        .init(.string("title"), .uint(99)),
                                    ])
                                ]))
                        ])
                    ]))
            ]),
        ]
        for state in invalidTypedStates {
            #expect(throws: EngineClientError.self) {
                _ = try PaneruWire.decodeQueryState(wrapState(state))
            }
        }

        // Envelopes
        #expect(throws: EngineClientError.transportFailed("engine busy")) {
            _ = try PaneruWire.decodeQueryState(
                MessagePack.encode(.map([.init(.string("Error"), .string("engine busy"))])))
        }
        let unexpectedEnvelopes: [MessagePackValue] = [
            .uint(7),
            .string("Query"),
            .array([]),
            .map([.init(.string("Error"), .uint(404))]),
            .map([.init(.string("Query"), .string("Active"))]),
            .map([.init(.string("Query"), .map([.init(.string("Active"), .map([]))]))]),
            .map([.init(.string("WindowSet"), .map([]))]),
        ]
        for envelope in unexpectedEnvelopes {
            #expect(throws: EngineClientError.decodingFailed("Unexpected Mach response payload")) {
                _ = try PaneruWire.decodeQueryState(MessagePack.encode(envelope))
            }
        }

        // Event envelope errors and wrong field types
        #expect(throws: EngineClientError.decodingFailed("Unexpected StateEvent wire shape")) {
            _ = try PaneruWire.decodeSubscribeEvent(MessagePack.encode(.map([])))
        }
        #expect(throws: EngineClientError.decodingFailed("Unexpected StateEvent wire shape")) {
            _ = try PaneruWire.decodeSubscribeEvent(
                MessagePack.encode(.map([.init(.string("a"), .nil), .init(.string("b"), .nil)])))
        }
        #expect(throws: EngineClientError.decodingFailed("Non-string StateEvent tag")) {
            _ = try PaneruWire.decodeSubscribeEvent(MessagePack.encode(.map([.init(.uint(9), .map([]))])))
        }
        #expect(throws: EngineClientError.self) {
            _ = try PaneruWire.decodeSubscribeEvent(
                MessagePack.encode(
                    .map([.init(.string("window_focused"), .map([.init(.string("window_id"), .string("bad"))]))])))
        }
        #expect(throws: EngineClientError.self) {
            _ = try PaneruWire.decodeSubscribeEvent(
                MessagePack.encode(
                    .map([.init(.string("on_screen_changed"), .map([.init(.string("active"), .uint(1))]))])))
        }
        #expect(throws: EngineClientError.self) {
            _ = try PaneruWire.decodeSubscribeEvent(
                MessagePack.encode(
                    .map([
                        .init(
                            .string("on_screen_changed"),
                            .map([.init(.string("active"), .map([.init(.string("focused_window_id"), .string("bad"))]))]
                            ))
                    ])))
        }
        #expect(throws: EngineClientError.self) {
            _ = try PaneruWire.decodeSubscribeEvent(
                MessagePack.encode(
                    .map([.init(.string("cheat_sheet_hold"), .map([.init(.string("visible"), .string("yes"))]))])))
        }
        #expect(throws: EngineClientError.self) {
            _ = try PaneruWire.decodeCLISubscribeEvent(
                MessagePack.encode(
                    .map([.init(.string("window_title_changed"), .map([.init(.string("window_id"), .string("bad"))]))]))
            )
        }
        #expect(throws: EngineClientError.self) {
            _ = try PaneruWire.decodeCLISubscribeEvent(
                MessagePack.encode(
                    .map([.init(.string("display_changed"), .map([.init(.string("display_id"), .int(-1))]))])))
        }
    }
}
