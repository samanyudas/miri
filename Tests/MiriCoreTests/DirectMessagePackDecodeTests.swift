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
    @Test func randomizedQueryStatesMatchLegacyTripleCodecExactly() throws {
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
            let kind = depth >= 2 ? rng.nextInt(5) : rng.nextInt(7)
            switch kind {
            case 0: return .nil
            case 1: return .bool(rng.nextBool())
            case 2: return .uint(rng.next() % 100_000)
            case 3: return .int(-Int64(rng.next() % 100_000) - 1)
            case 4: return .string(randomString())
            case 5:
                let count = rng.nextInt(3)
                return .array((0..<count).map { _ in randomUnknownValue(depth: depth + 1) })
            default:
                let count = rng.nextInt(3)
                return .map((0..<count).map { i in .init(.string("extra_\(i)"), randomUnknownValue(depth: depth + 1)) })
            }
        }

        func maybeAddOptional(
            _ entries: inout [MessagePackValue.MapEntry],
            key: String,
            value: () -> MessagePackValue
        ) {
            switch rng.nextInt(3) {
            case 0: return  // omitted
            case 1: entries.append(.init(.string(key), .nil))
            default: entries.append(.init(.string(key), value()))
            }
        }

        func randomInt32() -> MessagePackValue {
            switch rng.nextInt(5) {
            case 0: return .int(Int64(Int32.min))
            case 1: return .int(Int64(Int32.max))
            case 2: return .int(0)
            case 3: return .int(-Int64(rng.next() % 50_000) - 1)
            default: return .uint(rng.next() % 50_000)
            }
        }

        func randomUInt32() -> MessagePackValue {
            switch rng.nextInt(4) {
            case 0: return .uint(0)
            case 1: return .uint(UInt64(UInt32.max))
            case 2: return .int(Int64(rng.next() % 50_000))
            default: return .uint(rng.next() % 100_000)
            }
        }

        func randomUInt64() -> MessagePackValue {
            switch rng.nextInt(4) {
            case 0: return .uint(0)
            case 1: return .uint(UInt64.max)
            case 2: return .int(Int64(rng.next() % 50_000))
            default: return .uint(rng.next())
            }
        }

        func randomFrame() -> MessagePackValue {
            var entries: [MessagePackValue.MapEntry] = [
                .init(.string("x"), randomInt32()),
                .init(.string("width"), randomInt32()),
            ]
            maybeAddOptional(&entries, key: "y", value: randomInt32)
            maybeAddOptional(&entries, key: "height", value: randomInt32)
            if rng.nextBool() {
                entries.append(.init(.string("unknown_frame"), randomUnknownValue(depth: 0)))
            }
            return .map(entries)
        }

        func randomWindow() -> MessagePackValue {
            var entries: [MessagePackValue.MapEntry] = [
                .init(.string("window_id"), randomInt32())
            ]
            maybeAddOptional(&entries, key: "bundle_id") { .string(randomString()) }
            maybeAddOptional(&entries, key: "app_name") { .string(randomString()) }
            maybeAddOptional(&entries, key: "title") { .string(randomString()) }
            maybeAddOptional(&entries, key: "role") { .string(randomString()) }
            maybeAddOptional(&entries, key: "subrole") { .string(randomString()) }
            maybeAddOptional(&entries, key: "focused") { .bool(rng.nextBool()) }
            maybeAddOptional(&entries, key: "floating") { .bool(rng.nextBool()) }
            maybeAddOptional(&entries, key: "minimized") { .bool(rng.nextBool()) }
            maybeAddOptional(&entries, key: "visible") { .bool(rng.nextBool()) }
            maybeAddOptional(&entries, key: "column", value: randomUInt32)
            maybeAddOptional(&entries, key: "row", value: randomUInt32)
            maybeAddOptional(&entries, key: "column_active") { .bool(rng.nextBool()) }
            maybeAddOptional(&entries, key: "frame", value: randomFrame)
            maybeAddOptional(&entries, key: "auto_floats") { .bool(rng.nextBool()) }
            maybeAddOptional(&entries, key: "manual_override") { .bool(rng.nextBool()) }
            if rng.nextBool() {
                entries.append(.init(.string("tabbed"), .bool(rng.nextBool())))
                entries.append(.init(.string("display_id"), randomUInt32()))
                entries.append(.init(.string("future_window_field"), randomUnknownValue(depth: 0)))
            }
            return .map(entries)
        }

        func randomWorkspace() -> MessagePackValue {
            let winCount = rng.nextInt(6)
            var entries: [MessagePackValue.MapEntry] = [
                .init(.string("windows"), .array((0..<winCount).map { _ in randomWindow() }))
            ]
            maybeAddOptional(&entries, key: "number", value: randomUInt32)
            maybeAddOptional(&entries, key: "native_workspace_id", value: randomUInt64)
            maybeAddOptional(&entries, key: "active") { .bool(rng.nextBool()) }
            maybeAddOptional(&entries, key: "shown") { .bool(rng.nextBool()) }
            if rng.nextBool() {
                entries.append(.init(.string("extra_ws"), randomUnknownValue(depth: 0)))
            }
            return .map(entries)
        }

        func randomActive() -> MessagePackValue {
            var entries: [MessagePackValue.MapEntry] = []
            maybeAddOptional(&entries, key: "display_id", value: randomUInt32)
            maybeAddOptional(&entries, key: "native_workspace_id", value: randomUInt64)
            maybeAddOptional(&entries, key: "virtual_workspace_number", value: randomUInt32)
            maybeAddOptional(&entries, key: "focused_window_id", value: randomInt32)
            if rng.nextBool() {
                entries.append(.init(.string("focused_bundle_id"), .string(randomString())))
                entries.append(.init(.string("focused_app_name"), .string(randomString())))
                entries.append(.init(.string("focused_window_title"), .string(randomString())))
            }
            return .map(entries)
        }

        for _ in 0..<200 {
            let wsCount = rng.nextInt(4)
            var stateEntries: [MessagePackValue.MapEntry] = [
                .init(.string("virtual_workspaces"), .array((0..<wsCount).map { _ in randomWorkspace() }))
            ]
            maybeAddOptional(&stateEntries, key: "active", value: randomActive)
            if rng.nextBool() {
                stateEntries.append(.init(.string("version"), .uint(1)))
                stateEntries.append(.init(.string("timestamp"), .uint(rng.next())))
                stateEntries.append(.init(.string("extra_state"), randomUnknownValue(depth: 0)))
            }
            var queryEntries: [MessagePackValue.MapEntry] = [.init(.string("State"), .map(stateEntries))]
            if rng.nextBool() {
                queryEntries.insert(.init(.string("extra_query"), randomUnknownValue(depth: 0)), at: 0)
            }
            let envelope: MessagePackValue = .map([.init(.string("Query"), .map(queryEntries))])
            let bytes = MessagePack.encode(envelope)

            let legacyJSON = try PaneruWire.decodeQueryStateJSON(bytes)
            let legacyState = try EngineQueryState(json: legacyJSON)
            let directState = try PaneruWire.decodeQueryState(bytes)
            #expect(directState == legacyState)
        }
    }

    @Test func randomizedSubscribeEventsMatchLegacyTripleCodecExactly() throws {
        var rng = SplitMix64(state: 0x4556_454E_5431)
        let tags = [
            "window_focused",
            "on_screen_changed",
            "cheat_sheet_hold",
            "virtual_workspace_changed",
            "windows_changed",
            "window_title_changed",
            "display_changed",
            "future_event_variant",
        ]

        for _ in 0..<250 {
            let tag = tags[rng.nextInt(tags.count)]
            let payloadValue: MessagePackValue
            switch rng.nextInt(5) {
            case 0:
                // Bare string unit variant
                payloadValue = .string(tag)
            case 1:
                // Non-map payload
                payloadValue = .map([.init(.string(tag), rng.nextBool() ? .nil : .uint(rng.next() % 1_000))])
            default:
                // Structured map payload
                var fields: [MessagePackValue.MapEntry] = []
                switch tag {
                case "window_focused":
                    switch rng.nextInt(3) {
                    case 0: break
                    case 1: fields.append(.init(.string("window_id"), .nil))
                    default:
                        fields.append(
                            .init(
                                .string("window_id"),
                                .int(Int64(Int32(bitPattern: UInt32(truncatingIfNeeded: rng.next()))))))
                    }
                    fields.append(.init(.string("bundle_id"), .string("org.example")))
                    fields.append(.init(.string("title"), .string("Title 🚀")))
                case "on_screen_changed":
                    let count = rng.nextInt(4)
                    fields.append(
                        .init(
                            .string("windows"),
                            .array((0..<count).map { makeRealisticWindowValue(index: $0, focused: $0 == 0) })))
                    switch rng.nextInt(3) {
                    case 0: break
                    case 1: fields.append(.init(.string("active"), .nil))
                    default:
                        var activeFields: [MessagePackValue.MapEntry] = [
                            .init(.string("display_id"), .uint(1)),
                            .init(.string("focused_app_name"), .string("Safari")),
                        ]
                        switch rng.nextInt(3) {
                        case 0: break
                        case 1: activeFields.append(.init(.string("focused_window_id"), .nil))
                        default:
                            activeFields.append(
                                .init(.string("focused_window_id"), .int(Int64(rng.next() % 10_000))))
                        }
                        fields.append(.init(.string("active"), .map(activeFields)))
                    }
                case "cheat_sheet_hold":
                    for field in ["visible", "shift", "command"] {
                        switch rng.nextInt(3) {
                        case 0: break
                        case 1: fields.append(.init(.string(field), .nil))
                        default: fields.append(.init(.string(field), .bool(rng.nextBool())))
                        }
                    }
                    if rng.nextBool() {
                        fields.append(.init(.string("extra"), .uint(rng.next() % 10)))
                    }
                default:
                    fields.append(.init(.string("display_id"), rng.nextBool() ? .nil : .uint(2)))
                    fields.append(.init(.string("nested"), .array([.bool(true), .double(1.5), .string("ok")])))
                }
                payloadValue = .map([.init(.string(tag), .map(fields))])
            }

            let bytes = MessagePack.encode(payloadValue)
            let legacyJSON = try PaneruWire.decodeSubscribeEventJSON(bytes)
            let legacyEvent = try #require(MiriDockEngineEvent.parse(line: legacyJSON))
            let directEvent = try PaneruWire.decodeSubscribeEvent(bytes)
            #expect(directEvent == legacyEvent)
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
        let legacy = try EngineQueryState(json: PaneruWire.decodeQueryStateJSON(raw))
        let direct = try PaneruWire.decodeQueryState(raw)
        #expect(direct == legacy)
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
    }

    @Test func directDecodeTimingComparisonOnRealistic30WindowPayloads() throws {
        let statePayload = makeRealistic30WindowQueryStatePayload()
        let eventPayload = makeRealistic30WindowOnScreenEventPayload()

        let legacyState = try EngineQueryState(json: PaneruWire.decodeQueryStateJSON(statePayload))
        let directState = try PaneruWire.decodeQueryState(statePayload)
        #expect(directState == legacyState)
        #expect(directState.virtualWorkspaces.flatMap(\.windows).count == 30)

        let legacyEvent = try #require(
            MiriDockEngineEvent.parse(line: try PaneruWire.decodeSubscribeEventJSON(eventPayload)))
        let directEvent = try PaneruWire.decodeSubscribeEvent(eventPayload)
        #expect(directEvent == legacyEvent)
        #expect(directEvent == .onScreenChanged(focusedWindowId: 1_003))

        let iterations = 500
        let clock = ContinuousClock()

        // Warm up
        for _ in 0..<20 {
            _ = try EngineQueryState(json: PaneruWire.decodeQueryStateJSON(statePayload))
            _ = try PaneruWire.decodeQueryState(statePayload)
            _ = MiriDockEngineEvent.parse(line: try PaneruWire.decodeSubscribeEventJSON(eventPayload))
            _ = try PaneruWire.decodeSubscribeEvent(eventPayload)
        }

        let legacyStateElapsed = try clock.measure {
            for _ in 0..<iterations {
                _ = try EngineQueryState(json: PaneruWire.decodeQueryStateJSON(statePayload))
            }
        }
        let directStateElapsed = try clock.measure {
            for _ in 0..<iterations {
                _ = try PaneruWire.decodeQueryState(statePayload)
            }
        }

        let legacyEventElapsed = try clock.measure {
            for _ in 0..<iterations {
                _ = MiriDockEngineEvent.parse(line: try PaneruWire.decodeSubscribeEventJSON(eventPayload))
            }
        }
        let directEventElapsed = try clock.measure {
            for _ in 0..<iterations {
                _ = try PaneruWire.decodeSubscribeEvent(eventPayload)
            }
        }

        func microseconds(_ duration: Duration) -> Double {
            let (s, a) = duration.components
            return Double(s) * 1_000_000.0 + Double(a) / 1_000_000_000_000.0
        }

        let legacyStateUs = microseconds(legacyStateElapsed) / Double(iterations)
        let directStateUs = microseconds(directStateElapsed) / Double(iterations)
        let stateSpeedup = legacyStateUs / max(directStateUs, 0.001)

        let legacyEventUs = microseconds(legacyEventElapsed) / Double(iterations)
        let directEventUs = microseconds(directEventElapsed) / Double(iterations)
        let eventSpeedup = legacyEventUs / max(directEventUs, 0.001)

        print(
            String(
                format:
                    "[DirectMessagePackDecode] 30-win QueryState (%d B): legacy=%.1f us/op direct=%.1f us/op (%.2fx faster)",
                statePayload.count, legacyStateUs, directStateUs, stateSpeedup))
        print(
            String(
                format:
                    "[DirectMessagePackDecode] 30-win OnScreenChanged (%d B): legacy=%.1f us/op direct=%.1f us/op (%.2fx faster)",
                eventPayload.count, legacyEventUs, directEventUs, eventSpeedup))
    }
}
