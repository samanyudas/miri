import AppKit
import MiriCore
import SwiftUI

/// Opens Miri's windows. AppKit owns them, so the menu bar, a Dock reopen, and code all open the same window.
final class WindowPresenter: NSObject, NSWindowDelegate {
    enum Kind: String {
        case licenseGate
        case settings
        case diagnostics
        case initialSetup
    }

    let model: AppModel
    lazy var windowPicker = WindowPicker(model: model)
    private var windows: [Kind: NSWindow] = [:]
    private var resizeObservers: [NSObjectProtocol] = []

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    isolated deinit {
        for observer in resizeObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func show(_ kind: Kind) {
        let target: Kind = model.isLicenseBlockingStart ? .licenseGate : kind
        let wasVisible = windows[target]?.isVisible ?? false
        if target == .licenseGate && (!wasVisible || model.licensePricing.isOffline) {
            model.licensePricing.refresh()
        }
        let window = windows[target] ?? makeWindow(target)
        windows[target] = window
        // A closed window keeps its frame on the display it was last on, so open it on the display in use.
        if !window.isVisible, let screen = NSScreen.main, window.screen != screen {
            let area = screen.visibleFrame
            window.setFrameOrigin(
                NSPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
        }
        // An already-open window can sit partly off-screen, and makeKeyAndOrderFront alone leaves it clipped.
        if let screen = window.screen ?? NSScreen.main {
            let fitted = WindowPlacement.fitted(window.frame, in: screen.visibleFrame)
            if fitted != window.frame {
                window.setFrame(fitted, display: window.isVisible)
            }
        }
        // The plain activate() asks the frontmost app to yield. After a choice in Miri's menu bar menu, macOS did not
        // activate Miri: the window showed, but the app in front kept the keyboard. This call activates Miri even
        // while another app is active.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func showSettings(_ page: SettingsTab) {
        model.settingsPage = page
        show(.settings)
    }

    func openLicenseDeepLinkURLs(_ urls: [URL]) {
        model.licenseDeepLink.handle(
            urls: urls,
            license: model.license,
            openSurface: { [weak self] surface in
                switch surface {
                case .licenseGate:
                    self?.show(.licenseGate)
                case .licenseSettings:
                    self?.showSettings(.license)
                }
            },
            onActivationSucceeded: { [weak self] in
                self?.presentAfterDeepLinkActivation()
            }
        )
    }

    func presentAfterDeepLinkActivation() {
        windows[.licenseGate]?.close()
        if model.needsInitialSetup {
            model.recommendStripGesture()
            show(.initialSetup)
        } else {
            showSettings(.license)
        }
    }

    func close(_ kind: Kind) {
        finishInitialSetupIfNeeded(for: kind)
        windows[kind]?.close()
    }

    func applyLicenseGate(_ state: LicenseGateState) {
        switch state {
        case .blocked:
            model.licenseDeepLink.clearNotice()
            model.licenseDeepLink.cancelReplacement()
            windowPicker.close()
            for kind in [Kind.settings, .diagnostics, .initialSetup] {
                windows[kind]?.close()
            }
            show(.licenseGate)
        case .allowed:
            windows[.licenseGate]?.close()
            if model.needsInitialSetup {
                model.recommendStripGesture()
                show(.initialSetup)
            }
        }
    }

    // AppKit calls this only for user-initiated closes, not programmatic close() or app termination.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === windows[.initialSetup] {
            finishInitialSetupIfNeeded(for: .initialSetup)
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === windows[.licenseGate] {
            model.licensePricing.cancel()
        }
    }

    private func finishInitialSetupIfNeeded(for kind: Kind) {
        if kind == .initialSetup, !model.isLicenseBlockingStart {
            model.finishInitialSetup()
        }
    }

    private struct Descriptor {
        let title: String
        let designSize: NSSize?
        let resizable: Bool
    }

    private func descriptor(for kind: Kind) -> Descriptor {
        switch kind {
        case .licenseGate:
            Descriptor(title: String(localized: "Activate Miri"), designSize: nil, resizable: false)
        case .settings:
            Descriptor(
                title: String(localized: "Miri Settings"), designSize: NSSize(width: 880, height: 640),
                resizable: true)
        case .diagnostics:
            Descriptor(
                title: String(localized: "Diagnostics Report"), designSize: NSSize(width: 640, height: 540),
                resizable: true)
        case .initialSetup:
            Descriptor(title: String(localized: "Set Up Miri"), designSize: nil, resizable: false)
        }
    }

    @ViewBuilder private func content(for kind: Kind) -> some View {
        switch kind {
        case .licenseGate:
            LicenseGateView(
                license: model.license,
                pricing: model.licensePricing,
                deepLink: model.licenseDeepLink
            )
        case .settings: SettingsView(model: model)
        case .diagnostics: DiagnosticsView(model: model)
        case .initialSetup: InitialSetupView(model: model)
        }
    }

    private func makeWindow(_ kind: Kind) -> NSWindow {
        let spec = descriptor(for: kind)
        let rootView = content(for: kind).environment(\.presenter, self)
        let host: NSViewController
        if let designSize = spec.designSize {
            // The window never gets smaller than the design, which its pages are laid out for.
            // It has no maximum size: a maximum stops the animation when the title bar's double-click fills the display.
            // The hosting controller sets the window's minimum size from the view's, and replaces any minimum set on
            // the window itself. It adds the title bar's height to the view's, as the content runs under the title bar.
            let titleBar = NSWindow.frameRect(forContentRect: .zero, styleMask: .titled).height
            let limited = rootView.frame(minWidth: designSize.width, minHeight: designSize.height - titleBar)
            let controller = NSHostingController(rootView: limited)
            controller.sizingOptions = [.minSize]
            host = controller
        } else {
            let controller = NSHostingController(rootView: rootView)
            controller.sizingOptions = [.preferredContentSize]
            host = controller
        }
        let window = NSWindow(contentViewController: host)
        window.title = spec.title
        window.styleMask = [.titled, .closable, .miniaturizable]
        // AppKit restores a saved size only on a resizable window, so these become resizable before the restore.
        if spec.resizable { window.styleMask.insert(.resizable) }
        window.isReleasedWhenClosed = false
        // macOS keeps a closed window on its last desktop, and showing it again would switch the display back there.
        window.collectionBehavior.insert(.moveToActiveSpace)
        // Miri's windows stay above other apps' windows, like Picture-in-Picture, so a window that scrolls into view
        // or takes focus never covers them. The engine floats them, which keeps them out of the strip but not on top.
        window.level = .floating
        // The content runs under the title bar, so the window buttons sit on it, as in the design.
        // This comes before the restore: added after it, AppKit keeps the content size, and the saved frame
        // lost the 32-point title bar at every launch.
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        let autosaveName = "\(AppIdentity.windowAutosavePrefix)\(kind.rawValue)"
        window.setFrameAutosaveName(autosaveName)
        let restored = window.setFrameUsingName(autosaveName)
        if !restored { window.center() }
        if let designSize = spec.designSize {
            // A new window opens at the design's size, and a reopened one keeps the size the user chose, at least the
            // design's. Both keep their top-left corner.
            var frame = window.frame
            if !restored {
                frame.origin.y += frame.height - designSize.height
                frame.size = designSize
            }
            window.setFrame(WindowPlacement.enforcingMinimum(frame, minimum: designSize), display: false)
            enforceMinimumSize(designSize, on: window)
        }
        if kind == .initialSetup || kind == .licenseGate {
            window.delegate = self
        }
        return window
    }

    /// Resizes `window` back to at least `minimum` after any resize, including Accessibility resizes from other tools.
    private func enforceMinimumSize(_ minimum: NSSize, on window: NSWindow) {
        let observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: window, queue: .main
        ) { [weak window] _ in
            MainActor.assumeIsolated {
                guard let window else { return }
                let limited = WindowPlacement.enforcingMinimum(window.frame, minimum: minimum)
                if limited != window.frame { window.setFrame(limited, display: true) }
            }
        }
        resizeObservers.append(observer)
    }
}

extension EnvironmentValues {
    @Entry var presenter: WindowPresenter?
}
