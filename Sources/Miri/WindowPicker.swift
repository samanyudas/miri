import AppKit
import Carbon.HIToolbox
import MiriCore
import Observation
import SwiftUI

/// A panel that can take keyboard input while the current app stays active.
final class WindowPicker: NSObject, NSWindowDelegate {
    private let model: AppModel
    private var panel: PickerPanel?

    init(model: AppModel) {
        self.model = model
    }

    func show() {
        if panel != nil {
            close()
            return
        }
        guard case .running(let pid) = model.engineState else { return }
        let panel = PickerPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 376),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.title = String(localized: "Find a Window")
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        panel.delegate = self
        panel.cancel = { [weak self] in self?.close() }
        let session = PickerSession(client: model.engineClient) { [weak self] window in
            self?.focus(window, enginePid: pid)
        }
        panel.moveSelection = { session.moveSelection(by: $0) }
        panel.submit = { session.submit() }

        // A nonactivating panel can be key while another app is active. Name its AppKit field explicitly so
        // it can begin editing without waiting for SwiftUI's focus state to follow app activation.
        let field = NSTextField(string: "")
        let prompt = String(localized: "Search window titles or app names")
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        field.font = .preferredFont(forTextStyle: .title3)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.cell?.sendsActionOnEndEditing = false
        field.delegate = session

        let results = NSHostingView(rootView: WindowPickerView(session: session))
        guard let content = panel.contentView else { return }
        for view in [field, results] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            field.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            field.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            results.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 16),
            results.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            results.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            results.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        panel.initialFirstResponder = field
        if let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            panel.setFrameOrigin(
                NSPoint(x: area.midX - panel.frame.width / 2, y: area.midY - panel.frame.height / 2))
        } else {
            panel.center()
        }
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === panel { close() }
    }

    private func close() {
        let panel = self.panel
        self.panel = nil
        panel?.orderOut(nil)
    }

    private func focus(_ window: WindowSearch.Window, enginePid: Int32) {
        close()
        guard model.engineState == .running(pid: enginePid) else { return }
        let client = model.engineClient
        let log = model.log
        Task {
            do {
                try await client.focusWindow(id: window.id)
            } catch {
                log.append(Data("Miri: picker focusWindow(\(window.id)) failed: \(error.localizedDescription)\n".utf8))
            }
        }
    }

    private final class PickerPanel: NSPanel {
        var cancel: () -> Void = {}
        var moveSelection: (Int) -> Void = { _ in }
        var submit: () -> Void = {}

        override func cancelOperation(_ sender: Any?) { cancel() }

        override func sendEvent(_ event: NSEvent) {
            // The search field's editor consumes navigation keys. Let it keep them while an input method composes text.
            if event.type == .keyDown,
                event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty,
                (firstResponder as? NSTextView)?.hasMarkedText() != true
            {
                switch Int(event.keyCode) {
                case kVK_UpArrow: moveSelection(-1)
                case kVK_DownArrow: moveSelection(1)
                case kVK_Return, kVK_ANSI_KeypadEnter: submit()
                case kVK_Escape: cancel()
                default: super.sendEvent(event)
                }
            } else {
                super.sendEvent(event)
            }
        }
    }
}

@Observable private final class PickerSession: NSObject, NSTextFieldDelegate {
    let client: EngineClient
    let select: (WindowSearch.Window) -> Void

    var query = "" {
        didSet {
            selection = 0
            results = search?.matching(query) ?? []
        }
    }
    private(set) var results: [WindowSearch.Window] = []
    private(set) var selection = 0
    private(set) var loading = true
    private(set) var failed = false
    private var search: WindowSearch?

    var selectedWindow: WindowSearch.Window? {
        results.indices.contains(selection) ? results[selection] : nil
    }

    init(client: EngineClient, select: @escaping (WindowSearch.Window) -> Void) {
        self.client = client
        self.select = select
    }

    func load() async {
        if let state = try? await client.queryState(), !Task.isCancelled {
            search = WindowSearch(state: state, excludingBundle: Bundle.main.bundleIdentifier)
        }
        results = search?.matching(query) ?? []
        loading = false
        failed = search == nil
    }

    func moveSelection(by step: Int) {
        guard !results.isEmpty else { return }
        selection = min(max(selection + step, 0), results.count - 1)
    }

    func controlTextDidChange(_ notification: Notification) {
        if let field = notification.object as? NSTextField { query = field.stringValue }
    }

    func submit() {
        if let selectedWindow { select(selectedWindow) }
    }
}

private struct WindowPickerView: View {
    let session: PickerSession

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            if session.results.isEmpty {
                status
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(session.results) { window in
                                Button {
                                    session.select(window)
                                } label: {
                                    row(window, selected: window.id == session.selectedWindow?.id)
                                }
                                .buttonStyle(.plain)
                                .id(window.id)
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: session.selectedWindow?.id) {
                        if let id = session.selectedWindow?.id { proxy.scrollTo(id) }
                    }
                }
            }
        }
        .task { await session.load() }
    }

    @ViewBuilder private var status: some View {
        if session.failed {
            Text("Couldn’t load windows. Open Find a Window to try again.")
        } else if session.loading {
            ProgressView()
                .controlSize(.small)
        } else if session.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text("No open windows")
        } else {
            Text("No matching windows")
        }
    }

    private func row(_ window: WindowSearch.Window, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(window.title.isEmpty ? String(localized: "Untitled window") : window.title)
                .font(.body)
                .lineLimit(1)
            Text(window.appName)
                .font(.callout)
                .foregroundStyle(Palette.secondaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Palette.accentTint : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
