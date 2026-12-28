import AppKit
import Darwin
import Dispatch
import Foundation
import MiriCore
import Synchronization

@main
struct MiriCLIMain {
    static func main() async {
        signal(SIGPIPE, SIG_IGN)
        let bundleInfo = MiriCLIBundleInfo.resolveCurrent()
        let arguments = Array(CommandLine.arguments.dropFirst())
        let isSubscribe: Bool =
            if case .subscribe = try? MiriCLI.parse(arguments: arguments) {
                true
            } else {
                false
            }

        let runTask = Task {
            await MiriCLI.run(
                arguments: arguments,
                bundleInfo: bundleInfo,
                reduceMotion: { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
                isAppRunning: { bundleID in
                    NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                        .contains { !$0.isTerminated }
                },
                streamStdout: { chunk in
                    writeAll(fd: STDOUT_FILENO, text: chunk)
                })
        }

        let signalSources = isSubscribe ? installSubscribeSignals(for: runTask) : []
        let result = await runTask.value
        for source in signalSources {
            source.cancel()
        }

        _ = writeAll(fd: STDOUT_FILENO, text: result.stdout)
        _ = writeAll(fd: STDERR_FILENO, text: result.stderr)
        Darwin.exit(result.exitCode)
    }

    /// Installs graceful cancellation only for `miri subscribe`, with a second-signal and 250 ms fallback
    /// so Ctrl-C or SIGTERM still terminates promptly even when a downstream stdout pipe is stalled.
    private static func installSubscribeSignals(
        for task: Task<MiriCLIResult, Never>
    ) -> [any DispatchSourceSignal] {
        let queue = DispatchQueue(label: "io.github.samanyudas.miri.cli-signals")
        let received = Mutex(false)
        var sources: [any DispatchSourceSignal] = []
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: queue)
            source.setEventHandler {
                let alreadySignalled = received.withLock { flag -> Bool in
                    let prev = flag
                    flag = true
                    return prev
                }
                if alreadySignalled {
                    Darwin._exit(0)
                }
                task.cancel()
                queue.asyncAfter(deadline: .now() + .milliseconds(250)) {
                    Darwin._exit(0)
                }
            }
            source.resume()
            sources.append(source)
        }
        return sources
    }

    @discardableResult
    private static func writeAll(fd: Int32, text: String) -> Bool {
        guard !text.isEmpty else { return true }
        let bytes = Array(text.utf8)
        return bytes.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return true }
            var written = 0
            while written < buffer.count {
                let count = Darwin.write(fd, base.advanced(by: written), buffer.count - written)
                if count > 0 {
                    written += count
                } else if count < 0, errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
    }
}
