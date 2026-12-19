import Darwin
import Foundation

/// Calls `onChange` after the file is written, replaced, or deleted. It reopens the file after atomic replacement.
final class ConfigurationWatcher {
    private let url: URL
    private let onChange: () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var pendingReload: Task<Void, Never>?
    private var pendingReplace = false

    init(url: URL, onChange: @escaping () -> Void) {
        self.url = url
        self.onChange = onChange
        watch()
    }

    isolated deinit {
        pendingReload?.cancel()
        source?.cancel()
    }

    private func watch() {
        source?.cancel()
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else {
            pendingReload?.cancel()
            pendingReload = Task { [weak self] in
                // Poll: wait for a deleted configuration file to reappear before reinstalling the vnode watcher.
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                self?.watch()
            }
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            if !source.data.isDisjoint(with: [.delete, .rename]) {
                self.pendingReplace = true
            }
            self.pendingReload?.cancel()
            self.pendingReload = Task { [weak self] in
                // Delay: debounce atomic config.toml writes so the writer finishes before Miri reads it.
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self else { return }
                let replaced = self.pendingReplace
                self.pendingReplace = false
                if replaced { self.watch() }
                self.onChange()
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }
}
