import AppKit
import MiriCore
import QuartzCore
import SwiftUI

/// What caused Miri to auto-stop mid-session and show the transient floating notice banner.
enum ConflictBannerNotice: Equatable {
    case competingManager(names: String)
    case externalWindowConflict
}

/// Shows a brief, non-activating floating banner near the top-right corner of the active screen when Miri
/// auto-stops mid-session because of a competing window manager or an external window-movement clash.
@MainActor final class ConflictBannerController {
    private static let autoDismissDelay: Duration = .seconds(5)
    private static let margin: CGFloat = 8
    private static let dismissDuration: TimeInterval = 0.22

    private var panel: FloatingHUDPanel?
    private var dismissTask: Task<Void, Never>?

    func show(
        _ notice: ConflictBannerNotice,
        reduceMotion: Bool,
        onAction: @escaping @MainActor () -> Void
    ) {
        close(animated: false)
        let panel = Self.makePanel(
            notice,
            onAction: { [weak self] in
                self?.close(animated: !reduceMotion)
                onAction()
            },
            onDismiss: { [weak self] in
                self?.close(animated: !reduceMotion)
            })
        if let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            let origin = NSPoint(
                x: visible.maxX - panel.frame.width - Self.margin,
                y: visible.maxY - panel.frame.height - Self.margin)
            panel.setFrameOrigin(origin)
        }
        panel.prepareToShow()
        panel.orderFrontRegardless()
        self.panel = panel

        dismissTask = Task { [weak self] in
            // Timer: auto-dismiss the transient conflict banner after 5 seconds.
            try? await Task.sleep(for: Self.autoDismissDelay)
            guard !Task.isCancelled, let self else { return }
            self.close(animated: !reduceMotion)
        }
    }

    static func makePanel(
        _ notice: ConflictBannerNotice, onAction: @escaping () -> Void, onDismiss: @escaping () -> Void
    ) -> FloatingHUDPanel {
        let hostingView = FirstMouseHostingView(
            rootView: ConflictBannerView(notice: notice, onAction: onAction, onDismiss: onDismiss))
        let panel = FloatingHUDPanel(
            contentRect: NSRect(origin: .zero, size: hostingView.sizeToContent()),
            level: .floating,
            isFloatingPanel: true,
            hasShadow: true,
            collectionBehavior: [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle])
        panel.contentView = hostingView
        return panel
    }

    func close(animated: Bool = false) {
        dismissTask?.cancel()
        dismissTask = nil
        guard let panel else { return }
        self.panel = nil
        panel.dismiss(
            animated: animated,
            duration: Self.dismissDuration,
            timingFunction: CAMediaTimingFunction(name: .easeOut))
    }

    isolated deinit {
        dismissTask?.cancel()
        panel?.orderOut(nil)
    }
}

private struct ConflictBannerView: View {
    let notice: ConflictBannerNotice
    let onAction: () -> Void
    let onDismiss: () -> Void
    @State private var hovered = false

    private var title: String {
        switch notice {
        case .competingManager(let names):
            String(localized: "Miri paused for \(names)")
        case .externalWindowConflict:
            String(localized: "Miri stopped to avoid a window clash")
        }
    }

    private var message: String {
        switch notice {
        case .competingManager(let names):
            String(localized: "Quit \(names) and Miri will resume automatically.")
        case .externalWindowConflict:
            String(localized: "Another app was moving windows at the same time.")
        }
    }

    private var actionTitle: String {
        switch notice {
        case .competingManager:
            String(localized: "Open Setup")
        case .externalWindowConflict:
            String(localized: "Restart Engine")
        }
    }

    /// Laid out as a macOS notification: the app icon, a title over its text, and a close button on hover.
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            MiriAppIcon(size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Palette.primaryText)
                Text(message)
                    .font(.body)
                    .foregroundStyle(Palette.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(actionTitle, action: onAction)
                .controlSize(.small)
                .fixedSize()
        }
        .padding(12)
        .frame(width: 426, alignment: .leading)
        .modifier(ConflictBannerSurfaceModifier())
        .overlay(alignment: .topLeading) {
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .background(.regularMaterial, in: .circle)
                    .overlay(Circle().strokeBorder(.separator, lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(String(localized: "Dismiss notice"))
            .accessibilityLabel(String(localized: "Dismiss notice"))
            .offset(x: -7, y: -7)
            .opacity(hovered ? 1 : 0)
        }
        // Room for the close button, which hangs over the corner.
        .padding(7)
        .onHover { hovered = $0 }
    }
}

private struct ConflictBannerSurfaceModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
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
