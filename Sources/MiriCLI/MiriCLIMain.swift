import Darwin
import Foundation
import MiriCore

@main
struct MiriCLIMain {
    static func main() async {
        signal(SIGPIPE, SIG_IGN)
        let bundleInfo = MiriCLIBundleInfo.resolveCurrent()
        let result = await MiriCLI.run(
            arguments: Array(CommandLine.arguments.dropFirst()),
            bundleInfo: bundleInfo)
        writeAll(fd: STDOUT_FILENO, text: result.stdout)
        writeAll(fd: STDERR_FILENO, text: result.stderr)
        Darwin.exit(result.exitCode)
    }

    private static func writeAll(fd: Int32, text: String) {
        guard !text.isEmpty else { return }
        let bytes = Array(text.utf8)
        bytes.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            var written = 0
            while written < buffer.count {
                let count = Darwin.write(fd, base.advanced(by: written), buffer.count - written)
                if count > 0 {
                    written += count
                } else if count < 0, errno == EINTR {
                    continue
                } else {
                    break
                }
            }
        }
    }
}
