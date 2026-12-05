import AppKit
import CoreGraphics
import MiriCore
import SwiftUI

/// Docks a sleek, non-activating floating instruction bar above System Settings while the user changes a
/// permission or macOS setting, auto-hiding whenever System Settings opens a modal sheet or security prompt
/// and closing automatically once the setting is resolved or System Settings closes.
final class SettingsGuideController {
    private static let settingsBundleID = "com.apple.systempreferences"
    private static let pollInterval: TimeInterval = 0.25
    private static let coldLaunchTimeout: TimeInterval = 10

    private var panel: SettingsGuidePanel?
    private var pollTimer: Timer?
    private var moveObserver: NSObjectProtocol?
    private var startedAt = Date.distantPast
    private var sawSettingsWindow = false
    private var userMoved = false
    private var preferBottom = false
    private var placingProgrammatically = false
    private var isResolved: (() -> Bool)?

    func show(
        target: SettingsGuideTarget, macOSMajorVersion: Int, macOSMinorVersion: Int,
        isResolved: @escaping () -> Bool
    ) {
        close()
        let content = SettingsGuideContent.make(
            for: target, macOSMajorVersion: macOSMajorVersion, macOSMinorVersion: macOSMinorVersion)
        let bundleURL = Bundle.main.bundleURL.standardizedFileURL
        let canDragApp = content.dragTileSupported && bundleURL.pathExtension.lowercased() == "app"

        let view = SettingsGuideView(
            content: content,
            bundleURL: canDragApp ? bundleURL : nil,
            onDismiss: { [weak self] in self?.close() })
        let hostingView = NSHostingView(rootView: view)
        hostingView.sizingOptions = []
        let fitting = hostingView.fittingSize
        let size = NSSize(width: max(fitting.width, 320), height: max(fitting.height, 56))
        hostingView.frame = NSRect(origin: .zero, size: size)

        let panel = SettingsGuidePanel(contentRect: NSRect(origin: .zero, size: size))
        panel.contentView = hostingView

        self.panel = panel
        self.isResolved = isResolved
        startedAt = Date()
        sawSettingsWindow = false
        userMoved = false
        preferBottom = canDragApp

        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.placingProgrammatically else { return }
                self.userMoved = true
            }
        }

        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
        poll()
    }

    func close() {
        pollTimer?.invalidate()
        pollTimer = nil
        if let moveObserver {
            NotificationCenter.default.removeObserver(moveObserver)
            self.moveObserver = nil
        }
        panel?.orderOut(nil)
        panel = nil
        isResolved = nil
        sawSettingsWindow = false
        userMoved = false
        preferBottom = false
    }

    private func poll() {
        guard let panel else { return }

        if isResolved?() == true {
            close()
            return
        }

        let analysis = Self.inspectOnScreenWindows()
        guard let settingsFrame = analysis.settingsFrame else {
            if sawSettingsWindow || Date().timeIntervalSince(startedAt) > Self.coldLaunchTimeout {
                close()
            }
            return
        }

        sawSettingsWindow = true

        if analysis.hasBlockingSheetOrPrompt {
            if panel.isVisible { panel.orderOut(nil) }
            return
        }

        if !userMoved {
            let screen =
                NSScreen.screens.first { $0.frame.intersects(settingsFrame) }
                ?? NSScreen.main
                ?? NSScreen.screens.first
            if let visible = screen?.visibleFrame {
                let origin = SettingsGuidePlacement.origin(
                    settings: settingsFrame, visible: visible, panel: panel.frame.size, preferBottom: preferBottom)
                if panel.frame.origin != origin {
                    placingProgrammatically = true
                    panel.setFrameOrigin(origin)
                    placingProgrammatically = false
                }
            }
        }

        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    private static func inspectOnScreenWindows() -> GuideWindowAnalysis {
        let settingsPIDs = Set(
            NSRunningApplication.runningApplications(withBundleIdentifier: settingsBundleID)
                .map(\.processIdentifier))
        guard !settingsPIDs.isEmpty else {
            return GuideWindowAnalysis(settingsFrame: nil, hasBlockingSheetOrPrompt: false)
        }
        guard
            let rawList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]],
            let mainMaxY = NSScreen.screens.first?.frame.maxY
        else {
            return GuideWindowAnalysis(settingsFrame: nil, hasBlockingSheetOrPrompt: false)
        }

        let snapshots: [GuideWindowSnapshot] = rawList.compactMap { entry in
            guard
                let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.int32Value,
                let alpha = (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue,
                let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                let cgRect = CGRect(dictionaryRepresentation: boundsDict)
            else { return nil }
            let owner = entry[kCGWindowOwnerName as String] as? String ?? ""
            let appKitRect = CGRect(
                x: cgRect.minX,
                y: mainMaxY - cgRect.maxY,
                width: cgRect.width,
                height: cgRect.height)
            return GuideWindowSnapshot(
                pid: pid,
                layer: layer,
                alpha: alpha,
                frame: appKitRect,
                ownerName: owner,
                isSettingsOwner: settingsPIDs.contains(pid))
        }

        return SettingsGuidePlacement.analyzeWindows(
            snapshots,
            ownPID: getpid(),
            modalLayer: Int32(CGWindowLevelForKey(.modalPanelWindow)))
    }
}

private final class SettingsGuidePanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct SettingsGuideView: View {
    let content: SettingsGuideContent
    let bundleURL: URL?
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if let bundleURL {
                MiriDragTile(bundleURL: bundleURL)
                    .frame(width: 112, height: 36)
            } else {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 30, height: 30)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(content.title)
                    .font(.rowTitle.weight(.semibold))
                    .foregroundStyle(Palette.primaryText)
                Text(content.instruction)
                    .font(.detail)
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 360, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.secondaryText)
                    .frame(width: 24, height: 24)
                    .background(Palette.chip, in: Circle())
            }
            .buttonStyle(.plain)
            .help("Dismiss guide")
            .accessibilityLabel("Dismiss guide")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: bundleURL != nil ? 496 : 440, alignment: .leading)
        .modifier(GuideSurfaceModifier())
    }
}

private struct GuideSurfaceModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        if reduceTransparency {
            content
                .background(Palette.content, in: shape)
                .overlay(shape.strokeBorder(Palette.fieldRing, lineWidth: 1.5))
        } else if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular, in: shape)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(Palette.groupRing, lineWidth: 1))
        }
    }
}

private struct MiriDragTile: NSViewRepresentable {
    let bundleURL: URL

    func makeNSView(context: Context) -> MiriDragTileView {
        MiriDragTileView(bundleURL: bundleURL)
    }

    func updateNSView(_ nsView: MiriDragTileView, context: Context) {}
}

private final class MiriDragTileView: NSView, NSDraggingSource {
    private let bundleURL: URL
    private let appName: String
    private let appIcon: NSImage

    init(bundleURL: URL) {
        self.bundleURL = bundleURL
        let rawName = FileManager.default.displayName(atPath: bundleURL.path)
        appName = rawName.hasSuffix(".app") ? String(rawName.dropLast(4)) : rawName
        appIcon = NSWorkspace.shared.icon(forFile: bundleURL.path)
        super.init(frame: NSRect(x: 0, y: 0, width: 112, height: 36))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSColor.controlBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 1
        path.stroke()

        appIcon.draw(in: NSRect(x: 6, y: 6, width: 24, height: 24))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
        ]
        (appName as NSString).draw(
            in: NSRect(x: 34, y: 10, width: bounds.width - 40, height: 18), withAttributes: attributes)
    }

    override func mouseDown(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: bundleURL as NSURL)
        let image = NSImage(size: bounds.size)
        image.lockFocus()
        draw(bounds)
        image.unlockFocus()
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(
        _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }
}
