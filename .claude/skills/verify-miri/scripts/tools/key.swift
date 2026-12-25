// Posts one key press (down then up) or a timed modifier hold (flagsChanged down then up) at the HID event tap,
// where Miri and its engine read shortcuts.
// Usage:
//   key <virtual key code> <flags hex>
//   key --hold-flags <flags hex> <hold ms> [--then-flags <flags hex> <then ms>]
// The flags must include the side-specific modifier bits (left Control 0x1, left Option 0x20, left Shift 0x2,
// left Command 0x8), or the engine does not match the chord. `verify-miri key` computes them from a chord or modifier list.
import CoreGraphics
import Foundation

func postFlags(_ flags: UInt64, virtualKey: UInt16, source: CGEventSource?) {
    guard let event = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: flags != 0) else {
        exit(1)
    }
    event.type = .flagsChanged
    event.flags = CGEventFlags(rawValue: flags)
    event.post(tap: .cghidEventTap)
}

func modifierKeyCode(for flags: UInt64) -> UInt16 {
    if (flags & 0x80000) != 0 { return 58 }  // Option
    if (flags & 0x40000) != 0 { return 59 }  // Control
    if (flags & 0x20000) != 0 { return 56 }  // Shift
    return 55  // Command
}

let arguments = CommandLine.arguments
let source = CGEventSource(stateID: .hidSystemState)

if arguments.count >= 4, arguments[1] == "--hold-flags" {
    guard let flags = UInt64(arguments[2], radix: 16), let holdMs = Int(arguments[3]), holdMs >= 0 else {
        FileHandle.standardError.write(
            Data("usage: key --hold-flags <flags hex> <hold ms> [--then-flags <flags hex> <then ms>]\n".utf8))
        exit(2)
    }
    var thenSpec: (flags: UInt64, ms: Int)?
    if arguments.count == 7, arguments[4] == "--then-flags" {
        guard let nextFlags = UInt64(arguments[5], radix: 16), let nextMs = Int(arguments[6]), nextMs >= 0 else {
            FileHandle.standardError.write(
                Data("usage: key --hold-flags <flags hex> <hold ms> [--then-flags <flags hex> <then ms>]\n".utf8))
            exit(2)
        }
        thenSpec = (nextFlags, nextMs)
    } else if arguments.count != 4 {
        FileHandle.standardError.write(
            Data("usage: key --hold-flags <flags hex> <hold ms> [--then-flags <flags hex> <then ms>]\n".utf8))
        exit(2)
    }

    let keyCode = modifierKeyCode(for: flags)
    let stopSem = DispatchSemaphore(value: 0)
    let signalSources = [SIGINT, SIGTERM].map { sig in
        signal(sig, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: sig, queue: .global())
        src.setEventHandler { stopSem.signal() }
        src.resume()
        return src
    }
    postFlags(flags, virtualKey: keyCode, source: source)
    var interrupted = false
    if holdMs > 0, stopSem.wait(timeout: .now() + .milliseconds(holdMs)) == .success {
        interrupted = true
    }
    if !interrupted, let thenSpec {
        postFlags(thenSpec.flags, virtualKey: modifierKeyCode(for: thenSpec.flags), source: source)
        if thenSpec.ms > 0, stopSem.wait(timeout: .now() + .milliseconds(thenSpec.ms)) == .success {
            interrupted = true
        }
    }
    postFlags(0, virtualKey: keyCode, source: source)
    signalSources.forEach { $0.cancel() }
    if interrupted {
        exit(130)
    }
    if let thenSpec {
        print(
            "held flags 0x\(String(flags, radix: 16)) for \(holdMs) ms then 0x\(String(thenSpec.flags, radix: 16)) for \(thenSpec.ms) ms at \(Date().timeIntervalSince1970)"
        )
    } else {
        print("held flags 0x\(String(flags, radix: 16)) for \(holdMs) ms at \(Date().timeIntervalSince1970)")
    }
    exit(0)
}

guard arguments.count == 3, let code = UInt16(arguments[1]), let flags = UInt64(arguments[2], radix: 16) else {
    FileHandle.standardError.write(
        Data("usage: key <virtual key code> <flags hex> | key --hold-flags <flags hex> <hold ms>\n".utf8))
    exit(2)
}
for down in [true, false] {
    guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { exit(1) }
    event.flags = CGEventFlags(rawValue: flags)
    event.post(tap: .cghidEventTap)
    usleep(30_000)
}
// Release the modifiers, as a keyboard does when the keys come up. Without this, the HID state keeps reporting
// them as held, and the next synthetic click inherits them: a leftover Command and Option made a click Hide Others.
postFlags(0, virtualKey: 55, source: source)
print("posted key \(code) flags 0x\(String(flags, radix: 16)) at \(Date().timeIntervalSince1970)")
