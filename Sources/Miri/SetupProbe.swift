import AppKit
import ApplicationServices
import Darwin
import IOKit
import MiriCore
import Synchronization

/// One-shot signal bridging `Process.terminationHandler` into Swift concurrency without polling.
private nonisolated final class ProcessExitSignal: Sendable {
    private struct State {
        var exited = false
        var continuation: CheckedContinuation<Void, Never>?
    }

    private let state = Mutex(State())

    func signal() {
        let continuation = state.withLock { state -> CheckedContinuation<Void, Never>? in
            state.exited = true
            let pending = state.continuation
            state.continuation = nil
            return pending
        }
        continuation?.resume()
    }

    func wait() async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let shouldResumeNow = state.withLock { state -> Bool in
                    if state.exited { return true }
                    state.continuation = continuation
                    return false
                }
                if shouldResumeNow { continuation.resume() }
            }
        } onCancel: {
            signal()
        }
    }
}

/// Shared CLI contract for the out-of-process Accessibility trust probe launched by `SetupProbe`.
nonisolated enum TrustProbeContract {
    static let flag = "--accessibility-trust-probe"
    static let directoryPrefix = "miri-trust-"
    static let fileName = "trusted"
    static let trustedPayload = "1"
    static let untrustedPayload = "0"
}

/// Reads macOS permissions and preferences for setup checks, and hosts small AppKit system helpers.
/// It never writes preferences.
enum SetupProbe {
    /// Prompts macOS to register Miri in Accessibility and show its Privacy & Security notification when untrusted.
    @discardableResult
    static func promptAccessibilityTrust() -> Bool {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// Reads Accessibility trust without prompting.
    static var accessibilityTrusted: Bool { AXIsProcessTrusted() }

    static var hasCompetingManager: Bool {
        !runningCompetingManagers.isEmpty
    }

    static var runningCompetingManagers: [String] {
        let bundles = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return SetupChecker.runningCompetingManagers(
            runningBundleIdentifiers: bundles,
            runningProcessNames: runningCompetingProcessNames())
    }

    /// Background process-name check for competing window managers (both CLI tools like `yabai`/`paneru` and
    /// `LSUIElement` menu-bar apps like `Amethyst` that do not emit `didLaunchApplicationNotification`) without
    /// touching `NSWorkspace.shared.runningApplications` or blocking `@MainActor`.
    @concurrent
    static func detectCompetingCLIProcesses() async -> [String] {
        SetupChecker.runningCompetingManagers(
            runningBundleIdentifiers: [],
            runningProcessNames: runningCompetingProcessNames())
    }

    /// Runs `process` and awaits its exit via `terminationHandler`, returning `true` if it finished before `timeout`.
    /// Kills and reaps the child if `timeout` elapses or the current task is cancelled.
    @concurrent
    static func runAndWait(_ process: Process, timeout: Duration) async throws -> Bool {
        let exitSignal = ProcessExitSignal()
        process.terminationHandler = { _ in exitSignal.signal() }
        try process.run()
        let finished = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                await exitSignal.wait()
                return true
            }
            group.addTask {
                // Timer: bounded timeout for child process exit.
                try? await Task.sleep(for: timeout)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first && !Task.isCancelled
        }
        if !finished, process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
        process.waitUntilExit()
        return finished
    }

    /// Checks Accessibility trust from a fresh Launch Services instance of this bundle so macOS 27's live-process TCC
    /// revocation cache cannot mask a subsequent re-grant. Returns `nil` outside a packaged `.app` bundle or on error.
    @concurrent
    static func probeAccessibilityTrustOutOfProcess(bundleURL: URL = Bundle.main.bundleURL) async -> Bool? {
        guard bundleURL.pathExtension == "app" else { return nil }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "\(TrustProbeContract.directoryPrefix)\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            return nil
        }
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent(TrustProbeContract.fileName)
        guard FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        let waitFlag = "-W"  // Not interface text
        process.arguments = [
            "-n", "-g", waitFlag, bundleURL.path, "--args", TrustProbeContract.flag, output.path,
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let finished: Bool
        do {
            finished = try await runAndWait(process, timeout: .seconds(5))
        } catch {
            return nil
        }
        guard finished, process.terminationStatus == 0,
            let raw = try? String(contentsOf: output, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        else { return nil }
        switch raw {
        case TrustProbeContract.trustedPayload: return true
        case TrustProbeContract.untrustedPayload: return false
        default: return nil
        }
    }

    /// Schedules Launch Services to reopen this `.app` bundle as soon as `pid` exits, giving macOS a fresh process token.
    static func relaunchCurrentApp(bundleURL: URL = Bundle.main.bundleURL, pid: pid_t = getpid()) -> Bool {
        guard bundleURL.pathExtension == "app" else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        let relaunchScript = [
            "pid=$1; bundle=$2; i=0;",  // Not interface text
            "while kill -0 \"$pid\" 2>/dev/null && [ \"$i\" -lt 100 ];",  // Not interface text
            "do sleep 0.05; i=$((i + 1)); done;",  // Not interface text
            "if ! kill -0 \"$pid\" 2>/dev/null; then /usr/bin/open -n -g \"$bundle\"; fi",  // Not interface text
        ].joined(separator: " ")
        process.arguments = ["-c", relaunchScript, "_", String(pid), bundleURL.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            return true
        } catch {
            return false
        }
    }

    /// Reads Screen Recording permission without prompting. Only turning a switch on prompts.
    static var screenRecordingGranted: Bool { CGPreflightScreenCaptureAccess() }

    static func requestScreenRecording() -> Bool { CGRequestScreenCaptureAccess() }

    /// Reveals `url` in Finder and brings Finder to the front even when invoked from the menu bar while inactive.
    static func revealInFinder(_ url: URL) {
        let reveal: @MainActor () -> Void = {
            NSApp.yieldActivation(toApplicationWithBundleIdentifier: "com.apple.finder")
            NSWorkspace.shared.activateFileViewerSelecting([url])
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder")
                .first?.activate(from: .current, options: [])
        }
        if NSApp.isActive {
            reveal()
            return
        }
        // Clicking a menu bar item while another app is frontmost leaves Miri inactive, so Finder cannot take focus
        // under cooperative activation. Activate Miri first, then hand activation to Finder once Miri is active.
        final class ActivationHandoff {
            var revealed = false
            var observer: NSObjectProtocol?
        }
        let handoff = ActivationHandoff()
        let finish: @MainActor () -> Void = {
            guard !handoff.revealed else { return }
            handoff.revealed = true
            if let observer = handoff.observer { NotificationCenter.default.removeObserver(observer) }
            handoff.observer = nil
            reveal()
        }
        handoff.observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: NSApp, queue: .main
        ) { _ in
            MainActor.assumeIsolated { finish() }
        }
        NSApp.activate(ignoringOtherApps: true)
        // Delay: fallback timeout if activation notification does not arrive before switching apps.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { finish() }
    }

    private static var simulateUnreadableSetup: Bool {
        SetupInspectionOverride.isUnreadableEnabled(
            bundleIdentifier: Bundle.main.bundleIdentifier,
            argumentDomain: UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain))
    }

    /// Whether a built-in trackpad or Apple Magic Trackpad is connected.
    /// Matches Apple's trackpad IOKit drivers (`AppleMultitouchTrackpadHIDEventDriver` for built-in trackpads and
    /// Magic Trackpad 2/3 over USB or Bluetooth, and `BNBTrackpadDevice` for Magic Trackpad 1) while excluding
    /// Magic Mouse (`AppleMultitouchMouseHIDEventDriver`, `BNBMouseDevice`) and standard mice.
    static var hasConnectedTrackpad: Bool {
        // Not interface text: IOKit service class names.
        for serviceClass in ["AppleMultitouchTrackpadHIDEventDriver", "BNBTrackpadDevice"] {
            guard let matching = IOServiceMatching(serviceClass) else { continue }
            let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
            if service != 0 {
                IOObjectRelease(service)
                return true
            }
        }
        return false
    }

    static func observeTrackpadGestures() -> GestureSettingsSnapshot {
        let trackpad = "com.apple.AppleMultitouchTrackpad"
        // Reloads the cached trackpad values, so a change made in System Settings while Miri runs is seen.
        // It writes nothing, because Miri never sets a value in that domain.
        CFPreferencesAppSynchronize(trackpad as CFString)
        let snapshot = GestureSettingsSnapshot(
            threeFingerSwipe: preference("TrackpadThreeFingerHorizSwipeGesture", domain: trackpad)?.intValue,
            fourFingerSwipe: preference("TrackpadFourFingerHorizSwipeGesture", domain: trackpad)?.intValue,
            threeFingerDrag: preference("TrackpadThreeFingerDrag", domain: trackpad).map(\.boolValue),
            threeFingerVerticalSwipe: preference("TrackpadThreeFingerVertSwipeGesture", domain: trackpad)?.intValue,
            fourFingerVerticalSwipe: preference("TrackpadFourFingerVertSwipeGesture", domain: trackpad)?.intValue)
        return simulateUnreadableSetup ? SetupInspectionOverride.applyingUnreadable(snapshot) : snapshot
    }

    static func observe() -> SetupObservation {
        let workspace = NSWorkspace.shared
        let gestures = observeTrackpadGestures()
        let observation = SetupObservation(
            accessibilityTrusted: AXIsProcessTrusted(),
            spansDisplays: preference("spans-displays", domain: "com.apple.spaces").map(\.boolValue)
                ?? (domainExists("com.apple.spaces") ? false : nil),
            stageManager: preference("GloballyEnabled", domain: "com.apple.WindowManager").map(\.boolValue),
            threeFingerSwipe: gestures.threeFingerSwipe,
            fourFingerSwipe: gestures.fourFingerSwipe,
            threeFingerDrag: gestures.threeFingerDrag,
            edgeTiling: tilingPreference("EnableTilingByEdgeDrag"),
            menuBarTiling: tilingPreference("EnableTopTilingByEdgeDrag"),
            optionDragTiling: tilingPreference("EnableTilingOptionAccelerator"),
            hasTrackpad: hasConnectedTrackpad,
            runningBundleIdentifiers: Set(workspace.runningApplications.compactMap(\.bundleIdentifier)),
            runningProcessNames: processNames(),
            macOSMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
            macOSMinorVersion: ProcessInfo.processInfo.operatingSystemVersion.minorVersion,
            threeFingerVerticalSwipe: gestures.threeFingerVerticalSwipe,
            fourFingerVerticalSwipe: gestures.fourFingerVerticalSwipe)
        return simulateUnreadableSetup ? SetupInspectionOverride.applyingUnreadable(observation) : observation
    }

    private static func preference(_ key: String, domain: String) -> NSNumber? {
        CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? NSNumber
    }

    /// macOS turns each tiling option on by default and stores a value only after the user changes it,
    /// so an absent value means on.
    private static func tilingPreference(_ key: String) -> Bool {
        preference(key, domain: "com.apple.WindowManager")?.boolValue ?? true
    }

    /// `spans-displays` is absent until the user changes the setting, and absent means separate Spaces are on.
    private static func domainExists(_ domain: String) -> Bool {
        (CFPreferencesCopyKeyList(domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String])
            .map { !$0.isEmpty } ?? false
    }

    /// Pre-encoded UTF-8 byte tables for known competing WM process names so periodic scans allocate nothing when clear.
    private nonisolated static let competingProcessNameBytes: [(name: String, bytes: [UInt8])] =
        SetupChecker.competingProcessNames.sorted().map { ($0, Array($0.utf8)) }

    /// Matches only known competing window manager process names directly against raw `proc_name` bytes,
    /// avoiding ~600 `String` heap allocations per scan.
    nonisolated static func runningCompetingProcessNames() -> Set<String> {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        let selfPid = getpid()
        let targets = competingProcessNameBytes
        var matched = Set<String>()
        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
        for pid in pids.prefix(Int(max(0, filled))) where pid > 0 && pid != selfPid {
            let length = buffer.withUnsafeMutableBytes { raw in
                Int(proc_name(pid, raw.baseAddress, UInt32(raw.count)))
            }
            guard length > 0 else { continue }
            for target in targets where target.bytes.count == length {
                if buffer.prefix(length).elementsEqual(target.bytes) {
                    matched.insert(target.name)
                    break
                }
            }
        }
        return matched
    }

    /// The names of the current user's processes, so command-line window managers are found too.
    private static func processNames() -> Set<String> {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var names = Set<String>()
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        for pid in pids.prefix(Int(max(0, filled))) where pid > 0 && pid != getpid() {
            let length = Int(proc_name(pid, &buffer, UInt32(buffer.count)))
            guard length > 0 else { continue }
            names.insert(String(decoding: buffer.prefix(length).map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
        return names
    }
}
