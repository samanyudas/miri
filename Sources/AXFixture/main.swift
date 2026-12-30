import AppKit

// Options:
//   --ready-file <path>      writes the process ID to <path> once the window shows
//   --label <text>           adds <text> to the window title and text, so evidence names each fixture
//   --resizable              lets the window resize, so the engine tiles it in a column instead of floating it
//   --activate               brings the fixture to the front, as when a person opens an app
//   --min-height <pt>        refuses a frame shorter than <pt> points, as an app with a minimum height does
//   --max-width <pt>         refuses a frame wider than <pt> points, as an app with a maximum width does
//   --width <pt>             opens <pt> points wide, as an app that remembers a size from a larger display does
//   --display <id>           opens at the top left of display <id>, a CGDirectDisplayID, instead of centered
//   --resize-delay-ms <ms>   delays applying size changes by <ms> ms asynchronously without blocking AppKit
//   --partial-apply          applies window move changes while keeping the original window size (paneru#252)
//   --windows <n>            opens <n> windows in the same fixture app process and bundle ID (default 1)
struct Options {
    var readyFile: String?
    var label: String?
    var resizable = false
    var activate = false
    var minHeight: Double?
    var maxWidth: Double?
    var width: Double?
    var display: UInt32?
    var resizeDelayMs = 0
    var partialApply = false
    var windows = 1

    init(_ arguments: [String]) {
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            switch argument {
            case "--ready-file": readyFile = rest.popFirst()
            case "--label": label = rest.popFirst()
            case "--resizable": resizable = true
            case "--activate": activate = true
            case "--min-height": minHeight = Self.requirePositiveDouble(rest.popFirst(), option: argument)
            case "--max-width": maxWidth = Self.requirePositiveDouble(rest.popFirst(), option: argument)
            case "--width": width = Self.requirePositiveDouble(rest.popFirst(), option: argument)
            case "--display":
                guard let raw = rest.popFirst(), let value = UInt32(raw) else {
                    Self.failUsage("invalid --display value")
                }
                display = value
            case "--resize-delay-ms":
                guard let raw = rest.popFirst(), let value = Int(raw), value >= 0 else {
                    Self.failUsage("invalid --resize-delay-ms value")
                }
                resizeDelayMs = value
            case "--partial-apply": partialApply = true
            case "--windows":
                guard let raw = rest.popFirst(), let value = Int(raw), value >= 1 else {
                    Self.failUsage("invalid --windows value")
                }
                windows = value
            default:
                Self.failUsage("unknown option \(argument)")
            }
        }
    }

    private static func requirePositiveDouble(_ raw: String?, option: String) -> Double {
        guard let raw, let value = Double(raw), value > 0 else {
            failUsage("invalid \(option) value")
        }
        return value
    }

    private static func failUsage(_ message: String) -> Never {
        FileHandle.standardError.write(Data("AXFixture: \(message)\n".utf8))
        exit(2)
    }
}

/// Window subclass that can reproduce slow async resizes (`--resize-delay-ms`) or partial AX frame writes
/// (`--partial-apply`, where position moves take effect while the original size stays fixed).
final class FixtureWindow: NSWindow {
    var partialApply = false
    var resizeDelayMs = 0
    private var interceptingFrames = false
    private var applyingInternalFrame = false
    private var lockedSize = NSSize.zero
    private var pendingResizeTarget: NSSize?
    private var pendingResizeTask: Task<Void, Never>?

    func enableFrameModes() {
        lockedSize = frame.size
        interceptingFrames = partialApply || resizeDelayMs > 0
    }

    override func close() {
        pendingResizeTask?.cancel()
        pendingResizeTask = nil
        pendingResizeTarget = nil
        super.close()
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        guard interceptingFrames, !applyingInternalFrame else {
            super.setFrame(frameRect, display: flag)
            return
        }
        let current = frame
        if partialApply {
            let kept = framePreservingTopLeft(from: frameRect, size: lockedSize)
            applySuperFrame(kept, display: flag)
            return
        }
        let clamped = clampedSize(frameRect.size)
        let sizeChanged =
            abs(clamped.width - current.width) > 0.5 || abs(clamped.height - current.height) > 0.5
        if resizeDelayMs > 0 {
            if sizeChanged {
                let movedOnly = framePreservingTopLeft(from: frameRect, size: current.size)
                if abs(movedOnly.origin.x - current.origin.x) > 0.5
                    || abs(movedOnly.origin.y - current.origin.y) > 0.5
                {
                    applySuperFrame(movedOnly, display: flag)
                }
                scheduleDelayedResize(to: clamped, display: flag)
                return
            }
            pendingResizeTask?.cancel()
            pendingResizeTask = nil
            pendingResizeTarget = nil
            let movedOnly = framePreservingTopLeft(from: frameRect, size: clamped)
            applySuperFrame(movedOnly, display: flag)
            return
        }
        super.setFrame(frameRect, display: flag)
    }

    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool, animate animateFlag: Bool) {
        guard interceptingFrames, !applyingInternalFrame else {
            super.setFrame(frameRect, display: displayFlag, animate: animateFlag)
            return
        }
        setFrame(frameRect, display: displayFlag)
    }

    private func clampedSize(_ size: NSSize) -> NSSize {
        let minW = minSize.width
        let minH = minSize.height
        let maxW = maxSize.width
        let maxH = maxSize.height
        let width = min(max(size.width, minW), maxW > 0 ? maxW : size.width)
        let height = min(max(size.height, minH), maxH > 0 ? maxH : size.height)
        return NSSize(width: width, height: height)
    }

    private func framePreservingTopLeft(from requested: NSRect, size: NSSize) -> NSRect {
        NSRect(x: requested.minX, y: requested.maxY - size.height, width: size.width, height: size.height)
    }

    private func applySuperFrame(_ rect: NSRect, display flag: Bool) {
        applyingInternalFrame = true
        defer { applyingInternalFrame = false }
        super.setFrame(rect, display: flag)
    }

    private func scheduleDelayedResize(to targetSize: NSSize, display flag: Bool) {
        if pendingResizeTask != nil,
            let pending = pendingResizeTarget,
            abs(pending.width - targetSize.width) <= 0.5,
            abs(pending.height - targetSize.height) <= 0.5
        {
            // Keep the original deadline when the engine retries the same target size before the delay expires.
            return
        }
        pendingResizeTask?.cancel()
        pendingResizeTarget = targetSize
        let delayMs = resizeDelayMs
        pendingResizeTask = Task { [weak self] in
            // Delay: simulate a slow app applying a resize asynchronously without wedging the AppKit main loop.
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, let self else { return }
            self.pendingResizeTask = nil
            self.pendingResizeTarget = nil
            let current = self.frame
            let target = self.framePreservingTopLeft(from: current, size: targetSize)
            self.applySuperFrame(target, display: flag)
        }
    }
}

final class FixtureDelegate: NSObject, NSApplicationDelegate {
    private let options = Options(Array(CommandLine.arguments.dropFirst()))
    private var windows: [FixtureWindow] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let style: NSWindow.StyleMask =
            options.resizable
            ? [.titled, .closable, .miniaturizable, .resizable] : [.titled, .closable, .miniaturizable]
        let requestedWidth = options.width ?? 380
        let initialWidth = options.maxWidth.map { min(requestedWidth, $0) } ?? requestedWidth
        let baseSuffix = options.label.map { " - \($0)" } ?? ""
        var modes: [String] = []
        if options.partialApply { modes.append("partial-apply") }
        if options.resizeDelayMs > 0 { modes.append("resize-delay=\(options.resizeDelayMs)ms") }
        if let maxWidth = options.maxWidth { modes.append("max-width=\(Int(maxWidth))pt") }
        let modeNote = modes.isEmpty ? "" : " Modes: \(modes.joined(separator: ", "))."

        for index in 1...options.windows {
            let window = FixtureWindow(
                contentRect: NSRect(x: 0, y: 0, width: initialWidth, height: 140), styleMask: style,
                backing: .buffered, defer: false
            )
            let suffix = options.windows > 1 ? "\(baseSuffix) #\(index)" : baseSuffix
            window.title = "Miri harmless Accessibility fixture" + suffix
            // A wrapping label stays readable when the engine tiles the window into a narrow column.
            window.contentView = NSTextField(
                wrappingLabelWithString:
                    "Test fixture\(suffix). Selftests may read or move this window. Process ID \(getpid()).\(modeNote)")
            if let minHeight = options.minHeight {
                window.minSize = NSSize(width: window.minSize.width, height: minHeight)
            }
            if let maxWidth = options.maxWidth {
                window.maxSize = NSSize(width: maxWidth, height: window.maxSize.height)
            }
            if let screen = options.display.flatMap(Self.screen) {
                let offset = CGFloat(index - 1) * 32
                window.setFrameTopLeftPoint(
                    NSPoint(x: screen.visibleFrame.minX + offset, y: screen.visibleFrame.maxY - offset))
            } else {
                window.center()
                if index > 1 {
                    let offset = CGFloat(index - 1) * 32
                    window.setFrameOrigin(NSPoint(x: window.frame.origin.x + offset, y: window.frame.origin.y - offset))
                }
            }
            window.partialApply = options.partialApply
            window.resizeDelayMs = options.resizeDelayMs
            window.makeKeyAndOrderFront(nil)
            window.enableFrameModes()
            windows.append(window)
        }
        if options.activate { NSApplication.shared.activate() }
        if let path = options.readyFile {
            do {
                try Data(String(getpid()).utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
            } catch { exit(1) }
        }
    }

    private static func screen(_ display: UInt32) -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display
        }
    }
}

let application = NSApplication.shared
let delegate = FixtureDelegate()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()
