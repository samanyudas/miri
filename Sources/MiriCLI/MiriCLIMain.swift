import Darwin
import Dispatch
import Foundation
import MiriCore

@main
struct MiriCLIMain {
    static func main() async {
        signal(SIGPIPE, SIG_IGN)
        let bundleInfo = MiriCLIBundleInfo.resolveCurrent()
        let arguments = Array(CommandLine.arguments.dropFirst())

        let runTask = Task {
            await MiriCLI.run(
                arguments: arguments,
                bundleInfo: bundleInfo,
                streamStdout: { chunk in
                    writeAll(fd: STDOUT_FILENO, text: chunk)
                })
        }

        let signalSources = installCancellationSignals(for: runTask)
        let result = await runTask.value
        for source in signalSources {
            source.cancel()
        }

        _ = writeAll(fd: STDOUT_FILENO, text: result.stdout)
        _ = writeAll(fd: STDERR_FILENO, text: result.stderr)
        Darwin.exit(result.exitCode)
    }

    private static func installCancellationSignals(for task: Task<MiriCLIResult, Never>) -> [any DispatchSourceSignal] {
        let queue = DispatchQueue(label: "io.github.samanyudas.miri.cli-signals")
        var sources: [any DispatchSourceSignal] = []
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: queue)
            source.setEventHandler {
                task.cancel()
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
