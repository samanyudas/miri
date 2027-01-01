import Darwin
import Foundation
import Synchronization
import Testing

@testable import MiriCore

/// Minimal in-process kernel Mach server speaking Paneru's `async-mach-ports` framing so tests exercise
/// real `mach_msg` OOL send/receive, send-once replies, and subscriber port notifications in isolation.
private final class LocalMachServer: @unchecked Sendable {
    let receivePort: mach_port_name_t
    let sendPort: mach_port_t

    init() throws {
        let selfTask = mach_task_self_
        var recv = mach_port_name_t(MACH_PORT_NULL)
        let allocRc = mach_port_allocate(selfTask, MACH_PORT_RIGHT_RECEIVE, &recv)
        guard allocRc == KERN_SUCCESS else {
            throw EngineClientError.transportFailed("mach_port_allocate failed (\(allocRc))")
        }
        let insertRc = mach_port_insert_right(
            selfTask, recv, recv, mach_msg_type_name_t(MACH_MSG_TYPE_MAKE_SEND))
        guard insertRc == KERN_SUCCESS else {
            mach_port_mod_refs(selfTask, recv, MACH_PORT_RIGHT_RECEIVE, -1)
            throw EngineClientError.transportFailed("mach_port_insert_right failed (\(insertRc))")
        }
        self.receivePort = recv
        self.sendPort = recv
    }

    deinit {
        let selfTask = mach_task_self_
        mach_port_deallocate(selfTask, sendPort)
        mach_port_mod_refs(selfTask, receivePort, MACH_PORT_RIGHT_RECEIVE, -1)
    }

    struct Received {
        let payload: Data
        let replyPort: mach_port_t?
        let carriedPort: mach_port_t?
    }

    /// Waits outside the Swift concurrency thread pool, so a sender that is a `Task` can start on a busy machine.
    func receiveOffPool(timeoutMs: mach_msg_timeout_t) async -> Received? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: self.receive(timeoutMs: timeoutMs)) }
        }
    }

    func receive(timeoutMs: mach_msg_timeout_t = 2_000) -> Received? {
        var buffer = [UInt64](repeating: 0, count: 32)
        return buffer.withUnsafeMutableBytes { buf in
            guard let base = buf.baseAddress else { return nil }
            let hdrPtr = base.assumingMemoryBound(to: mach_msg_header_t.self)
            let rc = mach_msg(
                hdrPtr,
                MACH_RCV_MSG | MACH_RCV_TIMEOUT,
                0,
                mach_msg_size_t(buf.count),
                receivePort,
                timeoutMs,
                mach_port_name_t(MACH_PORT_NULL))
            guard rc == KERN_SUCCESS else { return nil }

            let header = buf.load(fromByteOffset: 0, as: mach_msg_header_t.self)
            let remoteBits = header.msgh_bits & UInt32(MACH_MSGH_BITS_REMOTE_MASK)
            let replyPort: mach_port_t? =
                (remoteBits == UInt32(MACH_MSG_TYPE_MOVE_SEND_ONCE)
                    && header.msgh_remote_port != mach_port_t(MACH_PORT_NULL))
                ? header.msgh_remote_port : nil

            let body = buf.load(fromByteOffset: 24, as: mach_msg_body_t.self)
            var ool = mach_msg_ool_descriptor_t()
            withUnsafeMutableBytes(of: &ool) { dst in
                dst.baseAddress?.copyMemory(from: base.advanced(by: 28), byteCount: 16)
            }
            let payload: Data
            if let addr = ool.address, ool.size > 0 {
                payload = Data(bytes: addr, count: Int(ool.size))
                mach_vm_deallocate(
                    mach_task_self_, mach_vm_address_t(UInt(bitPattern: addr)), mach_vm_size_t(ool.size))
            } else {
                payload = Data()
            }

            var carriedPort: mach_port_t?
            if body.msgh_descriptor_count == 2 {
                var portDesc = mach_msg_port_descriptor_t()
                withUnsafeMutableBytes(of: &portDesc) { dst in
                    dst.baseAddress?.copyMemory(from: base.advanced(by: 44), byteCount: 12)
                }
                if portDesc.name != mach_port_t(MACH_PORT_NULL) {
                    carriedPort = portDesc.name
                }
            }
            return Received(payload: payload, replyPort: replyPort, carriedPort: carriedPort)
        }
    }

    static func sendReply(to sendOncePort: mach_port_t, payload: Data) -> kern_return_t {
        sendOol(to: sendOncePort, disposition: MACH_MSG_TYPE_MOVE_SEND_ONCE, payload: payload)
    }

    static func sendEvent(to subscriberPort: mach_port_t, payload: Data) -> kern_return_t {
        sendOol(to: subscriberPort, disposition: MACH_MSG_TYPE_COPY_SEND, payload: payload)
    }

    static func sendNonComplexFrame(to subscriberPort: mach_port_t) -> kern_return_t {
        let size = mach_msg_size_t(MemoryLayout<mach_msg_header_t>.size)
        var hdr = mach_msg_header_t()
        hdr.msgh_bits = UInt32(MACH_MSG_TYPE_COPY_SEND)
        hdr.msgh_size = size
        hdr.msgh_remote_port = subscriberPort
        hdr.msgh_local_port = mach_port_t(MACH_PORT_NULL)
        hdr.msgh_voucher_port = mach_port_t(MACH_PORT_NULL)
        hdr.msgh_id = 0
        return withUnsafeMutablePointer(to: &hdr) { ptr in
            mach_msg(
                ptr,
                MACH_SEND_MSG | MACH_SEND_TIMEOUT,
                size, 0, mach_port_name_t(MACH_PORT_NULL), 1_000,
                mach_port_name_t(MACH_PORT_NULL))
        }
    }

    private static func sendOol(to dest: mach_port_t, disposition: Int32, payload: Data) -> kern_return_t {
        let totalSize = 44
        var sendBuf = [UInt8](repeating: 0, count: totalSize)
        return payload.withUnsafeBytes { rawPayload in
            sendBuf.withUnsafeMutableBytes { buf in
                guard let base = buf.baseAddress else { return KERN_FAILURE }
                var hdr = mach_msg_header_t()
                hdr.msgh_bits = UInt32(MACH_MSGH_BITS_COMPLEX) | UInt32(disposition)
                hdr.msgh_size = mach_msg_size_t(totalSize)
                hdr.msgh_remote_port = dest
                hdr.msgh_local_port = mach_port_t(MACH_PORT_NULL)
                hdr.msgh_voucher_port = mach_port_t(MACH_PORT_NULL)
                hdr.msgh_id = 0
                buf.storeBytes(of: hdr, toByteOffset: 0, as: mach_msg_header_t.self)
                buf.storeBytes(
                    of: mach_msg_body_t(msgh_descriptor_count: 1), toByteOffset: 24, as: mach_msg_body_t.self)

                var ool = mach_msg_ool_descriptor_t()
                ool.address = UnsafeMutableRawPointer(mutating: rawPayload.baseAddress)
                ool.deallocate = 0
                ool.copy = mach_msg_copy_options_t(MACH_MSG_VIRTUAL_COPY)
                ool.pad1 = 0
                ool.type = mach_msg_descriptor_type_t(MACH_MSG_OOL_DESCRIPTOR)
                ool.size = mach_msg_size_t(rawPayload.count)
                withUnsafeBytes(of: ool) { src in
                    if let srcPtr = src.baseAddress {
                        base.advanced(by: 28).copyMemory(from: srcPtr, byteCount: 16)
                    }
                }
                return mach_msg(
                    base.assumingMemoryBound(to: mach_msg_header_t.self),
                    MACH_SEND_MSG | MACH_SEND_TIMEOUT,
                    mach_msg_size_t(totalSize), 0, mach_port_name_t(MACH_PORT_NULL), 1_000,
                    mach_port_name_t(MACH_PORT_NULL))
            }
        }
    }
}

struct MessagePackCodecTests {
    @Test func paneruWireEncodesRequestsAndDecodesEventsMatchingSerdeFormat() throws {
        #expect(
            PaneruWire.queryStatePayload
                == MessagePack.encode(.map([.init(.string("Query"), .string("state"))])))

        let focus = try PaneruWire.encodeRequest(.focusWindow(id: 42))
        #expect(
            focus
                == MessagePack.encode(
                    .map([
                        .init(
                            .string("Command"),
                            .map([.init(.string("window"), .map([.init(.string("focus_id"), .uint(42))]))]))
                    ])))

        let floatCmd = try PaneruWire.encodeRequest(.floatWindow(id: 99))
        #expect(
            floatCmd
                == MessagePack.encode(
                    .map([
                        .init(
                            .string("Command"),
                            .map([.init(.string("window"), .map([.init(.string("float_id"), .uint(99))]))]))
                    ])))

        for badId: Int32 in [0, -5] {
            #expect(throws: EngineClientError.transportFailed("Invalid window id: \(badId)")) {
                _ = try PaneruWire.encodeRequest(.focusWindow(id: badId))
            }
            #expect(throws: EngineClientError.transportFailed("Invalid window id: \(badId)")) {
                _ = try PaneruWire.encodeRequest(.floatWindow(id: badId))
            }
        }

        let eventBytes = MessagePack.encode(
            .map([
                .init(
                    .string("window_focused"),
                    .map([
                        .init(.string("window_id"), .int(12)),
                        .init(.string("bundle_id"), .string("com.apple.Terminal")),
                        .init(.string("title"), .string("zsh")),
                        .init(.string("virtual_workspace_number"), .uint(1)),
                    ])
                )
            ]))
        #expect(try PaneruWire.decodeSubscribeEvent(eventBytes) == .windowFocused(windowId: 12))
        #expect(
            try PaneruWire.decodeCLISubscribeEvent(eventBytes)
                == .windowFocused(windowId: 12, bundleId: "com.apple.Terminal", title: "zsh"))

        for (visible, shift, command) in [
            (true, false, false),
            (true, true, false),
            (true, false, true),
            (true, true, true),
            (false, false, false),
        ] {
            let holdBytes = MessagePack.encode(
                .map([
                    .init(
                        .string("cheat_sheet_hold"),
                        .map([
                            .init(.string("visible"), .bool(visible)),
                            .init(.string("shift"), .bool(shift)),
                            .init(.string("command"), .bool(command)),
                        ])
                    )
                ]))
            let expected = MiriDockEngineEvent.cheatSheetHold(visible: visible, shift: shift, command: command)
            #expect(try PaneruWire.decodeSubscribeEvent(holdBytes) == expected)
            #expect(try PaneruWire.decodeCLISubscribeEvent(holdBytes) == nil)
        }
    }

    @Test func paneruWireMatchesRustGoldenMessagePackBytes() throws {
        func hexData(_ hex: String) -> Data {
            let chars = Array(hex.utf8)
            precondition(chars.count.isMultiple(of: 2))
            var out = Data(capacity: chars.count / 2)
            for idx in stride(from: 0, to: chars.count, by: 2) {
                let pair = String(decoding: chars[idx..<(idx + 2)], as: UTF8.self)
                out.append(UInt8(pair, radix: 16)!)
            }
            return out
        }

        // Exact bytes produced by `paneru_types::types::wire::MessagePack::encode` (`rmp_serde::to_vec_named`)
        // generated at engine revision `5a444fae` (including flattened `WindowPresence`).
        #expect(PaneruWire.queryStatePayload == hexData("81a55175657279a57374617465"))
        // `{"Command": "overview"}`, with no reply to wait for.
        #expect(try PaneruWire.encodeRequest(.overview) == hexData("81a7436f6d6d616e64a86f76657276696577"))
        #expect(
            try PaneruWire.encodeRequest(.focusWindow(id: 42))
                == hexData("81a7436f6d6d616e6481a677696e646f7781a8666f6375735f69642a"))
        #expect(
            try PaneruWire.encodeRequest(.floatWindow(id: 99))
                == hexData("81a7436f6d6d616e6481a677696e646f7781a8666c6f61745f696463"))
        #expect(PaneruWire.subscribePayload == hexData("a9537562736372696265"))

        let rustError = hexData("81a54572726f72ae6e6f20737563682077696e646f77")
        #expect(throws: EngineClientError.transportFailed("no such window")) {
            _ = try PaneruWire.decodeQueryState(rustError)
        }

        // From engine revision `1d1aa0c0`, before `overview_open` and the `display_id` of a workspace.
        let olderState = hexData(
            "81a5517565727981a5537461746584a776657273696f6e01a974696d657374616d70ce6553f100"
                + "a661637469766587aa646973706c61795f696402b36e61746976655f776f726b73706163655f696409"
                + "b87669727475616c5f776f726b73706163655f6e756d62657201b1666f63757365645f77696e646f775f696437"
                + "b1666f63757365645f62756e646c655f6964b06f72672e6d6972692e66697874757265"
                + "b0666f63757365645f6170705f6e616d65a746697874757265"
                + "b4666f63757365645f77696e646f775f7469746c65a557696e2031"
                + "b27669727475616c5f776f726b7370616365739185a66e756d62657201"
                + "b36e61746976655f776f726b73706163655f696409a6616374697665c3a573686f776ec3"
                + "a777696e646f7773918fa977696e646f775f696437"
                + "a962756e646c655f6964b06f72672e6d6972692e66697874757265"
                + "a86170705f6e616d65a746697874757265a57469746c65a557696e2031"
                + "a4726f6c65a8415857696e646f77a7737562726f6c65b041585374616e6461726457696e646f77"
                + "a7666f6375736564c3a776697369626c65c3a8666c6f6174696e67c2aa646973706c61795f696402"
                + "a56672616d6584a178d088a17919a57769647468cd0320a6686569676874cd0258"
                + "a6636f6c756d6e00a3726f7700a6746162626564c2ab6175746f5f666c6f617473c2"
        )
        // The overview is open, and desktop 2 is empty.
        let rustState = hexData(
            "81a5517565727981a5537461746585a776657273696f6e01a974696d657374616d70ce6553f100ad6f76657276696577"
                + "5f6f70656ec3a661637469766587aa646973706c61795f696402b36e61746976655f776f726b73706163655f696409b8"
                + "7669727475616c5f776f726b73706163655f6e756d62657201b1666f63757365645f77696e646f775f696437b1666f63"
                + "757365645f62756e646c655f6964b06f72672e6d6972692e66697874757265b0666f63757365645f6170705f6e616d65"
                + "a746697874757265b4666f63757365645f77696e646f775f7469746c65a557696e2031b27669727475616c5f776f726b"
                + "7370616365739286a66e756d62657201b36e61746976655f776f726b73706163655f696409aa646973706c61795f6964"
                + "02a6616374697665c3a573686f776ec3a777696e646f777391de0012a977696e646f775f696437a962756e646c655f69"
                + "64b06f72672e6d6972692e66697874757265a86170705f6e616d65a746697874757265a57469746c65a557696e2031a4"
                + "726f6c65a8415857696e646f77a7737562726f6c65b041585374616e6461726457696e646f77a7666f6375736564c3a7"
                + "76697369626c65c3a8666c6f6174696e67c2a96d696e696d697a6564c2aa646973706c61795f696402a56672616d6584"
                + "a178d088a17919a57769647468cd0320a6686569676874cd0258a6636f6c756d6e00a3726f7700a6746162626564c2ad"
                + "636f6c756d6e5f616374697665c3ab6175746f5f666c6f617473c2ab77696474685f7368617265cb3fe0000000000000"
                + "86a66e756d62657202b36e61746976655f776f726b73706163655f696409aa646973706c61795f696402a66163746976"
                + "65c2a573686f776ec2a777696e646f777390"
        )
        for state in [olderState, rustState] {
            let directState = try PaneruWire.decodeQueryState(state)
            #expect(directState.timestamp == 1_700_000_000)
            #expect(directState.active.displayId == 2)
            #expect(directState.active.focusedWindowId == 55)
            #expect(directState.active.focusedBundleId == "org.miri.fixture")
            #expect(directState.active.focusedAppName == "Fixture")
            #expect(directState.active.focusedWindowTitle == "Win 1")
            let window = try #require(directState.virtualWorkspaces.first?.windows.first)
            #expect(window.windowId == 55)
            #expect(window.displayId == 2)
            #expect(window.focused == true)
            #expect(window.minimized == false)
            #expect(window.visible == true)
            #expect(window.frame == EngineQueryState.Frame(x: -120, y: 25, width: 800, height: 600))
            #expect(window.autoFloats == false)
            #expect(window.manualOverride == nil)
        }
        let desktops = try PaneruWire.decodeQueryState(rustState).virtualWorkspaces
        #expect(desktops.map(\.number) == [1, 2])
        #expect(desktops.map(\.nativeWorkspaceId) == [9, 9])
        #expect(desktops.map(\.shown) == [true, false])
        #expect(desktops.map(\.windows.count) == [1, 0])

        let rustFocused = hexData(
            "81ae77696e646f775f666f637573656484a977696e646f775f696437"
                + "a962756e646c655f6964b06f72672e6d6972692e66697874757265"
                + "a57469746c65a557696e2031b87669727475616c5f776f726b73706163655f6e756d62657201"
        )
        #expect(try PaneruWire.decodeSubscribeEvent(rustFocused) == .windowFocused(windowId: 55))
        #expect(
            try PaneruWire.decodeCLISubscribeEvent(rustFocused)
                == .windowFocused(windowId: 55, bundleId: "org.miri.fixture", title: "Win 1"))

        let rustOnScreen = hexData(
            "81b16f6e5f73637265656e5f6368616e67656482a777696e646f777390"
                + "a661637469766587aa646973706c61795f696402b36e61746976655f776f726b73706163655f696409"
                + "b87669727475616c5f776f726b73706163655f6e756d62657201b1666f63757365645f77696e646f775f696437"
                + "b1666f63757365645f62756e646c655f6964c0b0666f63757365645f6170705f6e616d65c0"
                + "b4666f63757365645f77696e646f775f7469746c65c0"
        )
        #expect(try PaneruWire.decodeSubscribeEvent(rustOnScreen) == .onScreenChanged(focusedWindowId: 55))
        #expect(
            try PaneruWire.decodeCLISubscribeEvent(rustOnScreen)
                == .onScreenChanged(
                    active: EngineQueryState.Active(
                        displayId: 2, nativeWorkspaceId: 9, virtualWorkspaceNumber: 1, focusedWindowId: 55),
                    windows: []))

        let rustDisplay = hexData("81af646973706c61795f6368616e67656481aa646973706c61795f6964c0")
        #expect(try PaneruWire.decodeSubscribeEvent(rustDisplay) == .desktopsChanged)
        let decodedDisplay = try #require(try PaneruWire.decodeCLISubscribeEvent(rustDisplay))
        #expect(decodedDisplay == .displayChanged(displayId: nil))
        let encodedDisplay = try #require(MiriCLI.encodeSubscribeEvent(decodedDisplay))
        let displayJSON = try #require(
            try JSONSerialization.jsonObject(with: Data(encodedDisplay.utf8)) as? [String: Any])
        #expect(displayJSON["event"] as? String == "display_changed")
        #expect(displayJSON["display_id"] is NSNull)

        // `overview_changed` with `open` true and false, which Miri does not read.
        for hex in [
            "81b06f766572766965775f6368616e67656481a46f70656ec3",
            "81b06f766572766965775f6368616e67656481a46f70656ec2",
        ] {
            #expect(try PaneruWire.decodeSubscribeEvent(hexData(hex)) == .layoutChanged)
            #expect(try PaneruWire.decodeCLISubscribeEvent(hexData(hex)) == nil)
        }
    }

    @Test func paneruWireWindowOperationsMatchRustGoldenMessagePackBytes() throws {
        func hexData(_ hex: String) throws -> Data {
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

        // Exact bytes produced by `paneru_types::types::wire::MessagePack::encode` (`rmp_serde::to_vec_named`)
        // for `Request::Command(Command::Window(op))` at the pinned engine revision.
        let cases: [(EngineWindowOperation, String)] = [
            (.focus(.west), "81a7436f6d6d616e6481a677696e646f7781a5666f637573a477657374"),
            (.focus(.east), "81a7436f6d6d616e6481a677696e646f7781a5666f637573a465617374"),
            (.focus(.north), "81a7436f6d6d616e6481a677696e646f7781a5666f637573a56e6f727468"),
            (.focus(.south), "81a7436f6d6d616e6481a677696e646f7781a5666f637573a5736f757468"),
            (.focus(.first), "81a7436f6d6d616e6481a677696e646f7781a5666f637573a56669727374"),
            (.focus(.last), "81a7436f6d6d616e6481a677696e646f7781a5666f637573a46c617374"),
            (.focus(.nth(0)), "81a7436f6d6d616e6481a677696e646f7781a5666f63757381a36e746800"),
            (.focus(.nth(2)), "81a7436f6d6d616e6481a677696e646f7781a5666f63757381a36e746802"),
            (.focusPrevious, "81a7436f6d6d616e6481a677696e646f77ae666f6375735f70726576696f7573"),
            (.focusBack, "81a7436f6d6d616e6481a677696e646f77aa666f6375735f6261636b"),
            (.focusForward, "81a7436f6d6d616e6481a677696e646f77ad666f6375735f666f7277617264"),
            (.focusManaged, "81a7436f6d6d616e6481a677696e646f77ad666f6375735f6d616e61676564"),
            (.focusUnmanaged, "81a7436f6d6d616e6481a677696e646f77af666f6375735f756e6d616e61676564"),
            (.focusId(42), "81a7436f6d6d616e6481a677696e646f7781a8666f6375735f69642a"),
            (.swap(.west), "81a7436f6d6d616e6481a677696e646f7781a473776170a477657374"),
            (.swap(.first), "81a7436f6d6d616e6481a677696e646f7781a473776170a56669727374"),
            (.center, "81a7436f6d6d616e6481a677696e646f77a663656e746572"),
            (.resize(.grow), "81a7436f6d6d616e6481a677696e646f7781a6726573697a65a467726f77"),
            (.resize(.shrink), "81a7436f6d6d616e6481a677696e646f7781a6726573697a65a6736872696e6b"),
            (.resizeVertical(.grow), "81a7436f6d6d616e6481a677696e646f7781af726573697a655f766572746963616ca467726f77"),
            (
                .resizeVertical(.shrink),
                "81a7436f6d6d616e6481a677696e646f7781af726573697a655f766572746963616ca6736872696e6b"
            ),
            (.resizeStep(.grow), "81a7436f6d6d616e6481a677696e646f7781ab726573697a655f73746570a467726f77"),
            (.resizeStep(.shrink), "81a7436f6d6d616e6481a677696e646f7781ab726573697a655f73746570a6736872696e6b"),
            (
                .resizeVerticalStep(.grow),
                "81a7436f6d6d616e6481a677696e646f7781b4726573697a655f766572746963616c5f73746570a467726f77"
            ),
            (
                .resizeVerticalStep(.shrink),
                "81a7436f6d6d616e6481a677696e646f7781b4726573697a655f766572746963616c5f73746570a6736872696e6b"
            ),
            (.maximize, "81a7436f6d6d616e6481a677696e646f77a86d6178696d697a65"),
            (.manage, "81a7436f6d6d616e6481a677696e646f77a66d616e616765"),
            (.floatId(99), "81a7436f6d6d616e6481a677696e646f7781a8666c6f61745f696463"),
            (.equalize, "81a7436f6d6d616e6481a677696e646f77a8657175616c697a65"),
            (.balance, "81a7436f6d6d616e6481a677696e646f77a762616c616e6365"),
            (.stack(.west), "81a7436f6d6d616e6481a677696e646f7781a5737461636ba477657374"),
            (.stack(.east), "81a7436f6d6d616e6481a677696e646f7781a5737461636ba465617374"),
            (.unstack(.west), "81a7436f6d6d616e6481a677696e646f7781a7756e737461636ba477657374"),
            (.unstack(.east), "81a7436f6d6d616e6481a677696e646f7781a7756e737461636ba465617374"),
            (.consume, "81a7436f6d6d616e6481a677696e646f77a7636f6e73756d65"),
            (.expel, "81a7436f6d6d616e6481a677696e646f77a5657870656c"),
            (
                .toNextDisplay(.follow),
                "81a7436f6d6d616e6481a677696e646f7781af746f5f6e6578745f646973706c6179a6666f6c6c6f77"
            ),
            (.toNextDisplay(.stay), "81a7436f6d6d616e6481a677696e646f7781af746f5f6e6578745f646973706c6179a473746179"),
            (.toDisplay(2, .follow), "81a7436f6d6d616e6481a677696e646f7781aa746f5f646973706c61799202a6666f6c6c6f77"),
            (.toDisplay(300, .stay), "81a7436f6d6d616e6481a677696e646f7781aa746f5f646973706c617992cd012ca473746179"),
            (.focusDisplay(.north), "81a7436f6d6d616e6481a677696e646f7781ad666f6375735f646973706c6179a56e6f727468"),
            (.moveToDisplay(.east), "81a7436f6d6d616e6481a677696e646f7781af6d6f76655f746f5f646973706c6179a465617374"),
            (
                .focusEdge(.west),
                "81a7436f6d6d616e6481a677696e646f7781aa666f6375735f6564676592a477657374a7646973706c6179"
            ),
            (
                .moveEdge(.east),
                "81a7436f6d6d616e6481a677696e646f7781a96d6f76655f6564676592a465617374a7646973706c6179"
            ),
            (.raiseFloating, "81a7436f6d6d616e6481a677696e646f77ae72616973655f666c6f6174696e67"),
            (.toggleFloatingLayer, "81a7436f6d6d616e6481a677696e646f77b5746f67676c655f666c6f6174696e675f6c61796572"),
            (.snap, "81a7436f6d6d616e6481a677696e646f77a4736e6170"),
            (.copyRule, "81a7436f6d6d616e6481a677696e646f77a9636f70795f72756c65"),
            (.virtual(.west), "81a7436f6d6d616e6481a677696e646f7781a77669727475616ca477657374"),
            (.virtualNumber(0), "81a7436f6d6d616e6481a677696e646f7781ae7669727475616c5f6e756d62657200"),
            (.virtualAdd, "81a7436f6d6d616e6481a677696e646f77ab7669727475616c5f616464"),
            (.virtualClose, "81a7436f6d6d616e6481a677696e646f77ad7669727475616c5f636c6f7365"),
            (
                .virtualMove(.east, .follow),
                "81a7436f6d6d616e6481a677696e646f7781ac7669727475616c5f6d6f766592a465617374a6666f6c6c6f77"
            ),
            (
                .virtualMove(.west, .stay),
                "81a7436f6d6d616e6481a677696e646f7781ac7669727475616c5f6d6f766592a477657374a473746179"
            ),
            (
                .virtualMoveNumber(8, .follow),
                "81a7436f6d6d616e6481a677696e646f7781b37669727475616c5f6d6f76655f6e756d6265729208a6666f6c6c6f77"
            ),
            (
                .virtualMoveNumber(0, .stay),
                "81a7436f6d6d616e6481a677696e646f7781b37669727475616c5f6d6f76655f6e756d6265729200a473746179"
            ),
        ]

        for (operation, expectedHex) in cases {
            let payload = try PaneruWire.encodeRequest(.window(operation))
            #expect(payload == (try hexData(expectedHex)), "Mismatch for \(operation)")
        }
    }
}

struct MachEngineTransportTests {
    @Test(.timeLimit(.minutes(1))) func queriesLargeStateOverRealMachPorts() async throws {
        let server = try LocalMachServer()
        let transport = MachEngineTransport(fixedServicePort: server.sendPort)
        let client = EngineClient(transport: transport, requestTimeout: .seconds(5))
        let largeTitle = String(repeating: "A", count: 110_000)

        let responder = Task.detached {
            guard let req = server.receive(), let replyPort = req.replyPort else {
                Issue.record("Expected Mach query request with reply port")
                return
            }
            #expect(req.payload == PaneruWire.queryStatePayload)

            let statePayload = MessagePack.encode(
                .map([
                    .init(
                        .string("Query"),
                        .map([
                            .init(
                                .string("State"),
                                .map([
                                    .init(.string("version"), .uint(1)),
                                    .init(.string("timestamp"), .uint(12345)),
                                    .init(
                                        .string("active"),
                                        .map([
                                            .init(.string("display_id"), .uint(1)),
                                            .init(.string("native_workspace_id"), .uint(9)),
                                            .init(.string("virtual_workspace_number"), .uint(1)),
                                            .init(.string("focused_window_id"), .int(55)),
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
                                                .init(
                                                    .string("windows"),
                                                    .array([
                                                        .map([
                                                            .init(.string("window_id"), .int(55)),
                                                            .init(.string("bundle_id"), .string("org.test")),
                                                            .init(.string("app_name"), .string("App")),
                                                            .init(.string("title"), .string(largeTitle)),
                                                            .init(.string("focused"), .bool(true)),
                                                            .init(.string("floating"), .bool(false)),
                                                            .init(.string("visible"), .bool(true)),
                                                            .init(.string("column"), .uint(0)),
                                                            .init(.string("row"), .uint(0)),
                                                        ])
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
            let rc = LocalMachServer.sendReply(to: replyPort, payload: statePayload)
            #expect(rc == KERN_SUCCESS)
        }

        let state = try await client.queryState()
        await responder.value
        #expect(state.active.focusedWindowId == 55)
        #expect(state.virtualWorkspaces.first?.windows.first?.title.count == 110_000)
    }

    @Test(.timeLimit(.minutes(1))) func sendsFocusAndFloatCommandsFireAndForget() async throws {
        let server = try LocalMachServer()
        let transport = MachEngineTransport(fixedServicePort: server.sendPort)
        let client = EngineClient(transport: transport, requestTimeout: .seconds(2))

        try await client.focusWindow(id: 42)
        try await client.floatWindow(id: 99)
        try await client.sendWindowOperation(.focus(.nth(2)))
        try await client.sendWindowOperation(.toDisplay(300, .stay))

        let first = try #require(server.receive())
        #expect(first.replyPort == nil)
        #expect(first.payload == (try PaneruWire.encodeRequest(.focusWindow(id: 42))))

        let second = try #require(server.receive())
        #expect(second.replyPort == nil)
        #expect(second.payload == (try PaneruWire.encodeRequest(.floatWindow(id: 99))))

        let third = try #require(server.receive())
        #expect(third.replyPort == nil)
        #expect(third.payload == (try PaneruWire.encodeRequest(.window(.focus(.nth(2))))))

        let fourth = try #require(server.receive())
        #expect(fourth.replyPort == nil)
        #expect(fourth.payload == (try PaneruWire.encodeRequest(.window(.toDisplay(300, .stay)))))
    }

    @Test(.timeLimit(.minutes(1))) func reportsTimeoutPeerGoneAndCancellationCleanly() async throws {
        let server = try LocalMachServer()
        let transport = MachEngineTransport(fixedServicePort: server.sendPort)

        // 1) Hung server triggers timeout without blocking.
        let timeoutClient = EngineClient(transport: transport, requestTimeout: .milliseconds(120))
        await #expect(throws: EngineClientError.timedOut) {
            _ = try await timeoutClient.queryState()
        }
        // Drain timed-out message and release its send-once right.
        if let drained = server.receive(timeoutMs: 500), let reply = drained.replyPort {
            mach_port_deallocate(mach_task_self_, reply)
        }

        // 2) Server dropping reply send-once right immediately surfaces transportFailed via MACH_NOTIFY_SEND_ONCE.
        let dropClient = EngineClient(transport: transport, requestTimeout: .seconds(5))
        let dropper = Task.detached {
            if let req = server.receive(timeoutMs: 2_000), let reply = req.replyPort {
                mach_port_deallocate(mach_task_self_, reply)
            }
        }
        do {
            _ = try await dropClient.queryState()
            Issue.record("Expected transportFailed when peer drops send-once reply right")
        } catch let error as EngineClientError {
            guard case .transportFailed = error else {
                Issue.record("Expected transportFailed, got \(error)")
                return
            }
        }
        await dropper.value

        // 3) Cancelling an in-flight query resumes immediately with CancellationError.
        let cancelClient = EngineClient(transport: transport, requestTimeout: .seconds(10))
        let queryTask = Task { try await cancelClient.queryState() }
        let received = try #require(await server.receiveOffPool(timeoutMs: 30_000))
        queryTask.cancel()
        await #expect(throws: CancellationError.self) {
            _ = try await queryTask.value
        }
        if let reply = received.replyPort {
            mach_port_deallocate(mach_task_self_, reply)
        }
    }

    @Test(.timeLimit(.minutes(1))) func streamsSubscribeEventsAndEndsOnNoSendersNotification() async throws {
        let server = try LocalMachServer()
        let transport = MachEngineTransport(fixedServicePort: server.sendPort)
        let stream = transport.openEventStream()

        let producer = Task.detached {
            guard let req = server.receive(timeoutMs: 2_000), let subscriberPort = req.carriedPort else {
                Issue.record("Expected Subscribe request carrying subscriber send right")
                return
            }
            #expect(req.payload == PaneruWire.subscribePayload)

            let ev1 = MessagePack.encode(
                .map([.init(.string("window_focused"), .map([.init(.string("window_id"), .int(101))]))]))
            let bad = Data([0xC1])
            let ev2 = MessagePack.encode(
                .map([
                    .init(
                        .string("on_screen_changed"),
                        .map([
                            .init(.string("windows"), .array([.map([.init(.string("window_id"), .int(101))])])),
                            .init(.string("active"), .map([.init(.string("focused_window_id"), .int(101))])),
                        ])
                    )
                ]))
            let ev3 = MessagePack.encode(
                .map([
                    .init(
                        .string("cheat_sheet_hold"),
                        .map([
                            .init(.string("visible"), .bool(true)),
                            .init(.string("shift"), .bool(true)),
                            .init(.string("command"), .bool(false)),
                        ])
                    )
                ]))
            let ev4 = MessagePack.encode(
                .map([
                    .init(
                        .string("cheat_sheet_hold"),
                        .map([
                            .init(.string("visible"), .bool(false)),
                            .init(.string("shift"), .bool(false)),
                            .init(.string("command"), .bool(false)),
                        ])
                    )
                ]))
            #expect(LocalMachServer.sendEvent(to: subscriberPort, payload: ev1) == KERN_SUCCESS)
            #expect(LocalMachServer.sendEvent(to: subscriberPort, payload: bad) == KERN_SUCCESS)
            #expect(LocalMachServer.sendEvent(to: subscriberPort, payload: ev2) == KERN_SUCCESS)
            #expect(LocalMachServer.sendEvent(to: subscriberPort, payload: ev3) == KERN_SUCCESS)
            #expect(LocalMachServer.sendEvent(to: subscriberPort, payload: ev4) == KERN_SUCCESS)
            // Dropping the only send right triggers MACH_NOTIFY_NO_SENDERS and closes the stream cleanly.
            mach_port_deallocate(mach_task_self_, subscriberPort)
        }

        var decoded: [MiriDockEngineEvent] = []
        for await event in stream {
            decoded.append(event)
        }
        await producer.value
        #expect(
            decoded == [
                .windowFocused(windowId: 101),
                .onScreenChanged(focusedWindowId: 101),
                .cheatSheetHold(visible: true, shift: true, command: false),
                .cheatSheetHold(visible: false, shift: false, command: false),
            ])
    }

    @Test(.timeLimit(.minutes(1))) func surfacesMalformedEventDecodeFailuresWithoutLoggingCleanShutdown() async throws {
        let server = try LocalMachServer()
        let reported = Mutex<[EngineClientError]>([])
        let transport = MachEngineTransport(fixedServicePort: server.sendPort) { error in
            reported.withLock { $0.append(error) }
        }
        let stream = transport.openEventStream()

        let producer = Task.detached {
            guard let req = server.receive(timeoutMs: 2_000), let subscriberPort = req.carriedPort else {
                Issue.record("Expected Subscribe request carrying subscriber send right")
                return
            }

            let validBefore = MessagePack.encode(
                .map([.init(.string("window_focused"), .map([.init(.string("window_id"), .int(10))]))]))
            let invalidMsgPack = Data([0xC1])
            let wrongShape = MessagePack.encode(.uint(42))
            let nonStringTag = MessagePack.encode(.map([.init(.uint(1), .nil)]))
            let validAfter = MessagePack.encode(
                .map([.init(.string("window_focused"), .map([.init(.string("window_id"), .int(20))]))]))

            #expect(LocalMachServer.sendEvent(to: subscriberPort, payload: validBefore) == KERN_SUCCESS)
            #expect(LocalMachServer.sendNonComplexFrame(to: subscriberPort) == KERN_SUCCESS)
            #expect(LocalMachServer.sendEvent(to: subscriberPort, payload: invalidMsgPack) == KERN_SUCCESS)
            #expect(LocalMachServer.sendEvent(to: subscriberPort, payload: wrongShape) == KERN_SUCCESS)
            #expect(LocalMachServer.sendEvent(to: subscriberPort, payload: nonStringTag) == KERN_SUCCESS)
            #expect(LocalMachServer.sendEvent(to: subscriberPort, payload: validAfter) == KERN_SUCCESS)
            // Clean EOF via MACH_NOTIFY_NO_SENDERS must not emit a decode error.
            mach_port_deallocate(mach_task_self_, subscriberPort)
        }

        var decoded: [MiriDockEngineEvent] = []
        for await event in stream {
            decoded.append(event)
        }
        await producer.value

        #expect(decoded == [.windowFocused(windowId: 10), .windowFocused(windowId: 20)])
        let errors = reported.withLock { $0 }
        #expect(
            errors == [
                .decodingFailed("Expected complex Mach message"),
                .decodingFailed("Invalid MessagePack event: unsupportedFormat(193)"),
                .decodingFailed("Unexpected StateEvent wire shape"),
                .decodingFailed("Non-string StateEvent tag"),
            ])
    }

    @Test(.timeLimit(.minutes(1))) func streamsCLISubscribeEventsDirectlyOverMachAndThrowsOnDisconnect() async throws {
        let server = try LocalMachServer()
        let reported = Mutex<[EngineClientError]>([])
        let transport = MachEngineTransport(fixedServicePort: server.sendPort) { error in
            reported.withLock { $0.append(error) }
        }
        let stream = transport.openCLISubscribeStream()

        let producer = Task.detached {
            guard let req = server.receive(timeoutMs: 2_000), let subscriberPort = req.carriedPort else {
                Issue.record("Expected Subscribe request carrying subscriber send right")
                return
            }
            #expect(req.payload == PaneruWire.subscribePayload)

            let hold = MessagePack.encode(
                .map([
                    .init(
                        .string("cheat_sheet_hold"),
                        .map([
                            .init(.string("visible"), .bool(true)),
                            .init(.string("shift"), .bool(false)),
                            .init(.string("command"), .bool(false)),
                        ]))
                ]))
            let bad = Data([0xC1])
            let focused = MessagePack.encode(
                .map([
                    .init(
                        .string("window_focused"),
                        .map([
                            .init(.string("window_id"), .int(101)),
                            .init(.string("bundle_id"), .string("com.apple.Safari")),
                            .init(.string("title"), .string("Docs")),
                        ]))
                ]))
            let titleChanged = MessagePack.encode(
                .map([
                    .init(
                        .string("window_title_changed"),
                        .map([
                            .init(.string("window_id"), .int(101)),
                            .init(.string("title"), .string("Updated")),
                        ]))
                ]))
            #expect(LocalMachServer.sendEvent(to: subscriberPort, payload: hold) == KERN_SUCCESS)
            #expect(LocalMachServer.sendEvent(to: subscriberPort, payload: bad) == KERN_SUCCESS)
            #expect(LocalMachServer.sendEvent(to: subscriberPort, payload: focused) == KERN_SUCCESS)
            #expect(LocalMachServer.sendEvent(to: subscriberPort, payload: titleChanged) == KERN_SUCCESS)
            mach_port_deallocate(mach_task_self_, subscriberPort)
        }

        var decoded: [EngineSubscribeEvent] = []
        var disconnectError: EngineClientError?
        do {
            for try await event in stream {
                decoded.append(event)
            }
        } catch let error as EngineClientError {
            disconnectError = error
        }
        await producer.value

        #expect(
            decoded == [
                .windowFocused(windowId: 101, bundleId: "com.apple.Safari", title: "Docs"),
                .windowTitleChanged(windowId: 101, title: "Updated"),
            ])
        #expect(disconnectError == .transportFailed("Miri stopped managing windows."))
        #expect(reported.withLock { $0 } == [.decodingFailed("Invalid MessagePack event: unsupportedFormat(193)")])
    }

    @Test func reportsUnavailableBootstrapServiceCleanly() async {
        let client = EngineClient(
            transport: MachEngineTransport(serviceName: "io.github.samanyudas.miri.nonexistent.\(UUID().uuidString)"),
            requestTimeout: .milliseconds(250))
        do {
            _ = try await client.queryState()
            Issue.record("Expected transportFailed for nonexistent Mach service")
        } catch let error as EngineClientError {
            guard case .transportFailed = error else {
                Issue.record("Expected transportFailed, got \(error)")
                return
            }
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }
}
