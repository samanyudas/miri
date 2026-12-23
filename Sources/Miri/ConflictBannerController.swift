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
    private static let margin: CGFloat = 14
    private static let dismissDuration: TimeInterval = 0.22

    private var panel: FloatingHUDPanel?
    private var dismissTask: Task<Void, Never>?

    func show(
        _ notice: ConflictBannerNotice,
        reduceMotion: Bool,
        onAction: @escaping @MainActor () -> Void
    ) {
        close(animated: false)
        let view = ConflictBannerView(
            notice: notice,
            onAction: { [weak self] in
                self?.close(animated: !reduceMotion)
                onAction()
            },
            onDismiss: { [weak self] in
                self?.close(animated: !reduceMotion)
            })
        let hostingView = FirstMouseHostingView(rootView: view)
        hostingView.sizingOptions = []
        let fitting = hostingView.fittingSize
        let size = NSSize(width: max(fitting.width, 320), height: max(fitting.height, 64))
        hostingView.frame = NSRect(origin: .zero, size: size)

        let panel = FloatingHUDPanel(
            contentRect: NSRect(origin: .zero, size: size),
            level: .floating,
            isFloatingPanel: true,
            hasShadow: true,
            collectionBehavior: [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle])
        panel.contentView = hostingView
        if let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            let origin = NSPoint(
                x: visible.maxX - size.width - Self.margin,
                y: visible.maxY - size.height - Self.margin)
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

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Palette.orange)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.rowTitle.weight(.semibold))
                    .foregroundStyle(Palette.primaryText)
                Text(message)
                    .font(.detail)
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 270, alignment: .leading)

            Button(actionTitle, action: onAction)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.secondaryText)
                    .frame(width: 22, height: 22)
                    .background(Palette.chip, in: Circle())
            }
            .buttonStyle(.plain)
            .help(String(localized: "Dismiss notice"))
            .accessibilityLabel(String(localized: "Dismiss notice"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 440, alignment: .leading)
        .modifier(ConflictBannerSurfaceModifier())
    }
}

private struct ConflictBannerSurfaceModifier: ViewModifier {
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
