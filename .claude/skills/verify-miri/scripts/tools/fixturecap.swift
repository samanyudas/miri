// Captures one display with only the listed windows in the picture, so PR evidence never shows other apps.
//
//   fixturecap still <out.png> <display id> [--pid-layers <pid>:<l1,l2>] [--pid-title <pid>:<layer>:<title>] [--allowed-display-pids <p1,p2>] [--allowed-display-windows <w1,w2>] [--engine-bin <path> --mach-service <svc> --exclude-bundle <id>] [--dock-guard-dir <dir> --dock-guard-token <tok>] [<window id>...]
//   fixturecap record <out.mov> <max seconds> <display id> [--pid-layers <pid>:<l1,l2>] [--pid-title <pid>:<layer>:<title>] [--allowed-display-pids <p1,p2>] [--allowed-display-windows <w1,w2>] [--engine-bin <path> --mach-service <svc> --exclude-bundle <id>] [--dock-guard-dir <dir> --dock-guard-token <tok>] [<window id>...]
//   fixturecap sync-dock-guard
//   fixturecap notice-still <out.png> <window id>
//   fixturecap cheat-sheet-still <out.png> <pid> <window id>
//   fixturecap menu-bar-still <out.png> <x> <y> <w> <h>
//   fixturecap menu-bar-record <out.mov> <max seconds> <x> <y> <w> <h>
//
// ScreenCaptureKit draws only the included windows over a plain background: no wallpaper, no menu bar, no
// cursor, and no other app, even where another window covers a listed one. When `--pid-layers` is passed
// (for example `<test_pid>:1001,1002` for Miri Dock and Stack Picker), only windows owned by that PID at
// those exact layers are dynamically tracked during a recording, using pure inclusion filters (never
// `excludingApplications`) so desktop wallpaper, system Dock, and newly launched apps can never leak in.
// When `--allowed-display-pids` / `--allowed-display-windows` / `--engine-bin` are passed (always set by
// `verify-miri` for `--dock`), `fixturecap` verifies both on-screen display windows and the engine's entire
// strip (including off-screen columns) via `miri-engine subscribe` + `query state`, discarding the recording
// immediately on any foreign window or unverified strip change.
// A recording stops at SIGINT or SIGTERM, or after <max seconds>.
import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import UniformTypeIdentifiers

/// The plain grey behind the windows. `SCStreamConfiguration` does not retain its color, so it lives here.
let background = CGColor(gray: 0.93, alpha: 1)
let menuBarBackground = CGColor(gray: 0.16, alpha: 1)
let ignoredSystemBundles: Set<String> = [
  "com.apple.dock",
  "com.apple.WindowServer",
  "com.apple.Wallpaper",
  "com.apple.controlcenter",
  "com.apple.notificationcenterui",
  "com.apple.SystemUIServer",
]

struct PidLayerFilter {
  let pid: pid_t
  let layers: Set<Int>

  func matches(_ window: SCWindow) -> Bool {
    guard let owner = window.owningApplication else { return false }
    return owner.processID == pid && layers.contains(window.windowLayer)
  }
}

struct PidTitleFilter {
  let pid: pid_t
  let layer: Int
  let title: String

  func matches(_ window: SCWindow) -> Bool {
    guard let owner = window.owningApplication else { return false }
    return owner.processID == pid
      && window.windowLayer == layer
      && (window.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") == title
  }
}

struct EngineStripGuard {
  let engineBin: String
  let machService: String
  let excludeBundle: String
}

struct DockRenderGuard {
  let supportDir: URL
  let token: String

  var allowlistURL: URL { supportDir.appendingPathComponent("verify-dock-allowlist.txt") }
  var ackURL: URL { supportDir.appendingPathComponent("verify-dock-ack.txt") }
  var taintURL: URL { supportDir.appendingPathComponent("verify-dock-tainted.txt") }

  func readTaint() -> String? {
    guard let raw = try? String(contentsOf: taintURL, encoding: .utf8) else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? "Dock render guard reported a non-fixture window" : trimmed
  }

  /// Verifies both that no taint was recorded and that this capture still owns the active allowlist token.
  func verifyIntact() -> String? {
    if let taint = readTaint() { return taint }
    guard let raw = try? String(contentsOf: allowlistURL, encoding: .utf8) else {
      return "Dock render guard allowlist disappeared during capture"
    }
    let prefix = "token="
    let activeToken = raw.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .first { $0.hasPrefix(prefix) }
      .map { String($0.dropFirst(prefix.count)) }
    guard activeToken == token else {
      return "Dock render guard token was replaced during capture"
    }
    return nil
  }
}

struct ParsedWindowArgs {
  let windowIDs: [UInt32]
  let pidLayers: PidLayerFilter?
  let pidTitle: PidTitleFilter?
  let allowedDisplayPIDs: Set<pid_t>?
  let allowedDisplayWindows: Set<UInt32>
  let engineGuard: EngineStripGuard?
  let dockGuard: DockRenderGuard?
}

let dockGuardSyncNotification = Notification.Name("io.github.samanyudas.miri.dev.verifyDockGuardSync")

func postDockGuardSyncNotification() {
  DistributedNotificationCenter.default().postNotificationName(
    dockGuardSyncNotification,
    object: nil,
    userInfo: nil,
    deliverImmediately: true
  )
}

func awaitDockGuardSync(_ guardSpec: DockRenderGuard, timeoutSeconds: Double = 2.0) async {
  postDockGuardSyncNotification()
  let deadline = Date().addingTimeInterval(timeoutSeconds)
  var reposted = false
  let repostAt = Date().addingTimeInterval(0.4)
  while Date() < deadline {
    if let taint = guardSpec.readTaint() {
      fail(taint)
    }
    if let ack = try? String(contentsOf: guardSpec.ackURL, encoding: .utf8),
      ack.trimmingCharacters(in: .whitespacesAndNewlines) == guardSpec.token
    {
      if let taint = guardSpec.readTaint() {
        fail(taint)
      }
      return
    }
    if !reposted && Date() >= repostAt {
      reposted = true
      postDockGuardSyncNotification()
    }
    try? await Task.sleep(for: .milliseconds(25))
  }
  fail("Miri Developer did not acknowledge the Dock capture allowlist within \(timeoutSeconds)s")
}

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("fixturecap: \(message)\n".utf8))
  exit(1)
}

func double(_ text: String) -> Double {
  guard let value = Double(text) else { fail("not a number: \(text)") }
  return value
}

func number(_ text: String) -> UInt32 {
  guard let value = UInt32(text) else { fail("not a number: \(text)") }
  return value
}

func parsePidLayers(_ spec: String) -> PidLayerFilter {
  let parts = spec.split(separator: ":", maxSplits: 1)
  guard parts.count == 2, let pid = pid_t(parts[0]) else {
    fail("invalid --pid-layers spec \(spec); expected <pid>:<layer1,layer2>")
  }
  let layers = parts[1].split(separator: ",").compactMap { Int($0) }
  guard !layers.isEmpty else {
    fail("invalid --pid-layers spec \(spec); expected at least one layer")
  }
  return PidLayerFilter(pid: pid, layers: Set(layers))
}

func parsePidTitle(_ spec: String) -> PidTitleFilter {
  let parts = spec.split(separator: ":", maxSplits: 2)
  guard parts.count == 3, let pid = pid_t(parts[0]), let layer = Int(parts[1]), !parts[2].isEmpty else {
    fail("invalid --pid-title spec \(spec); expected <pid>:<layer>:<title>")
  }
  return PidTitleFilter(pid: pid, layer: layer, title: String(parts[2]))
}

func parseAllowedPIDs(_ spec: String) -> Set<pid_t> {
  let pids = spec.split(separator: ",").compactMap { pid_t($0) }.filter { $0 > 0 }
  guard !pids.isEmpty else {
    fail("invalid --allowed-display-pids spec \(spec); expected comma-separated positive PIDs")
  }
  return Set(pids)
}

func parseAllowedWindows(_ spec: String) -> Set<UInt32> {
  if spec.isEmpty { return [] }
  let wids = spec.split(separator: ",").compactMap { UInt32($0) }
  return Set(wids)
}

func parseWindowArgs(_ args: ArraySlice<String>) -> ParsedWindowArgs {
  var windowIDs: [UInt32] = []
  var pidLayers: PidLayerFilter?
  var pidTitle: PidTitleFilter?
  var allowedDisplayPIDs: Set<pid_t>?
  var allowedDisplayWindows: Set<UInt32> = []
  var engineBin: String?
  var machService: String?
  var excludeBundle = "io.github.samanyudas.miri.dev"
  var dockGuardDir: String?
  var dockGuardToken: String?
  var index = args.startIndex
  while index < args.endIndex {
    let token = args[index]
    func nextValue(_ flag: String) -> String {
      let next = args.index(after: index)
      guard next < args.endIndex else { fail("\(flag) requires a value") }
      index = args.index(after: next)
      return args[next]
    }
    switch token {
    case "--pid-layers":
      pidLayers = parsePidLayers(nextValue(token))
    case "--pid-title":
      pidTitle = parsePidTitle(nextValue(token))
    case "--allowed-display-pids":
      allowedDisplayPIDs = parseAllowedPIDs(nextValue(token))
    case "--allowed-display-windows":
      allowedDisplayWindows = parseAllowedWindows(nextValue(token))
    case "--engine-bin":
      engineBin = nextValue(token)
    case "--mach-service":
      machService = nextValue(token)
    case "--exclude-bundle":
      excludeBundle = nextValue(token)
    case "--dock-guard-dir":
      dockGuardDir = nextValue(token)
    case "--dock-guard-token":
      dockGuardToken = nextValue(token)
    default:
      windowIDs.append(number(token))
      index = args.index(after: index)
    }
  }
  let guardSpec: EngineStripGuard?
  if let engineBin, let machService {
    guardSpec = EngineStripGuard(engineBin: engineBin, machService: machService, excludeBundle: excludeBundle)
  } else if engineBin != nil || machService != nil {
    fail("--engine-bin and --mach-service must be passed together")
  } else {
    guardSpec = nil
  }
  let dockGuard: DockRenderGuard?
  if let dockGuardDir, let dockGuardToken {
    dockGuard = DockRenderGuard(supportDir: URL(fileURLWithPath: dockGuardDir), token: dockGuardToken)
  } else if dockGuardDir != nil || dockGuardToken != nil {
    fail("--dock-guard-dir and --dock-guard-token must be passed together")
  } else {
    dockGuard = nil
  }
  return ParsedWindowArgs(
    windowIDs: windowIDs,
    pidLayers: pidLayers,
    pidTitle: pidTitle,
    allowedDisplayPIDs: allowedDisplayPIDs,
    allowedDisplayWindows: allowedDisplayWindows,
    engineGuard: guardSpec,
    dockGuard: dockGuard
  )
}

func foreignOnScreenWindows(
  in content: SCShareableContent,
  on display: SCDisplay,
  allowedPIDs: Set<pid_t>,
  allowedWindows: Set<UInt32>
) -> [SCWindow] {
  content.windows.filter { window in
    guard window.isOnScreen, window.windowLayer == 0 else { return false }
    guard window.frame.width > 1, window.frame.height > 1 else { return false }
    guard window.frame.intersects(display.frame) else { return false }
    if allowedWindows.contains(window.windowID) { return false }
    guard let owner = window.owningApplication else { return false }
    if allowedPIDs.contains(owner.processID) { return false }
    if ignoredSystemBundles.contains(owner.bundleIdentifier) { return false }
    return true
  }
}

func describeForeign(_ windows: [SCWindow]) -> String {
  windows.prefix(3).map { win in
    let name = win.owningApplication?.applicationName ?? "unknown"
    let pid = win.owningApplication?.processID ?? 0
    return "\(name) (pid \(pid), window \(win.windowID))"
  }.joined(separator: ", ")
}

final class PipeDataBox: @unchecked Sendable {
  var data = Data()
}

enum ProcessRunResult {
  case exited(Int32, Data, Data)
  case timedOut
  case launchFailed(String)
}

/// Runs a subprocess while draining stdout and stderr concurrently (preventing pipe-buffer deadlocks)
/// and enforces a hard wall-clock deadline.
func runProcessWithTimeout(
  executableURL: URL,
  arguments: [String],
  environment: [String: String],
  timeoutSeconds: Double
) -> ProcessRunResult {
  let proc = Process()
  proc.executableURL = executableURL
  proc.arguments = arguments
  proc.environment = environment
  let outPipe = Pipe()
  let errPipe = Pipe()
  proc.standardOutput = outPipe
  proc.standardError = errPipe

  let deadline = DispatchTime.now() + timeoutSeconds
  let exitSem = DispatchSemaphore(value: 0)
  proc.terminationHandler = { _ in exitSem.signal() }

  do {
    try proc.run()
  } catch {
    return .launchFailed("\(error)")
  }

  let readGroup = DispatchGroup()
  let outBox = PipeDataBox()
  let errBox = PipeDataBox()
  let outHandle = outPipe.fileHandleForReading
  let errHandle = errPipe.fileHandleForReading

  readGroup.enter()
  DispatchQueue.global(qos: .userInitiated).async {
    outBox.data = outHandle.readDataToEndOfFile()
    readGroup.leave()
  }
  readGroup.enter()
  DispatchQueue.global(qos: .userInitiated).async {
    errBox.data = errHandle.readDataToEndOfFile()
    readGroup.leave()
  }

  if exitSem.wait(timeout: deadline) == .timedOut {
    if proc.isRunning { proc.terminate() }
    if exitSem.wait(timeout: .now() + 0.5) == .timedOut, proc.isRunning {
      kill(proc.processIdentifier, SIGKILL)
      _ = exitSem.wait(timeout: .now() + 0.5)
    }
    _ = readGroup.wait(timeout: .now() + 0.5)
    return .timedOut
  }
  if readGroup.wait(timeout: deadline) == .timedOut {
    return .timedOut
  }
  return .exited(proc.terminationStatus, outBox.data, errBox.data)
}

/// Checks the engine's full strip state (including off-screen columns) on `displayID`.
/// Returns an error description if any non-allowed window sits on the strip or if the query fails.
func checkEngineStrip(
  guardSpec: EngineStripGuard,
  displayID: UInt32,
  allowedWindows: Set<UInt32>,
  timeoutSeconds: Double = 3.0
) -> String? {
  var env = ProcessInfo.processInfo.environment
  env["PANERU_MACH_SERVICE"] = guardSpec.machService
  let result = runProcessWithTimeout(
    executableURL: URL(fileURLWithPath: guardSpec.engineBin),
    arguments: ["query", "state"],
    environment: env,
    timeoutSeconds: timeoutSeconds
  )
  let outData: Data
  switch result {
  case .launchFailed(let err):
    return "unverified strip state: could not run engine query (\(err))"
  case .timedOut:
    return "unverified strip state: engine query timed out after \(timeoutSeconds)s"
  case .exited(let status, let stdout, let stderr):
    guard status == 0 else {
      let errText = String(data: stderr, encoding: .utf8) ?? ""
      return "unverified strip state: engine query exited \(status) \(errText.trimmingCharacters(in: .whitespacesAndNewlines))"
    }
    outData = stdout
  }
  guard let root = try? JSONSerialization.jsonObject(with: outData) as? [String: Any] else {
    return "unverified strip state: engine query returned invalid JSON"
  }
  let active = root["active"] as? [String: Any]
  let activeDisplay = (active?["display_id"] as? NSNumber)?.uint32Value
  let workspaces = root["virtual_workspaces"] as? [[String: Any]] ?? []
  var candidates: [[String: Any]] = []
  for ws in workspaces {
    guard (ws["shown"] as? Bool) == true else { continue }
    let windows = ws["windows"] as? [[String: Any]] ?? []
    var counts: [UInt32: Int] = [:]
    for w in windows {
      if let d = (w["display_id"] as? NSNumber)?.uint32Value {
        counts[d, default: 0] += 1
      }
    }
    let wsDisplay = counts.max(by: { $0.value < $1.value })?.key
    if wsDisplay == displayID || ((ws["active"] as? Bool) == true && activeDisplay == displayID) {
      candidates.append(ws)
    }
  }
  if candidates.isEmpty, let activeWS = workspaces.first(where: { ($0["active"] as? Bool) == true }) {
    candidates.append(activeWS)
  }
  var foreign: [String] = []
  for ws in candidates {
    for win in (ws["windows"] as? [[String: Any]] ?? []) {
      guard let wid = (win["window_id"] as? NSNumber)?.uint32Value else { continue }
      if allowedWindows.contains(wid) { continue }
      let bundle = win["bundle_id"] as? String ?? ""
      if bundle == guardSpec.excludeBundle { continue }
      if (win["floating"] as? Bool) == true,
        let wDisplay = (win["display_id"] as? NSNumber)?.uint32Value,
        wDisplay != displayID
      {
        continue
      }
      let app = (win["app_name"] as? String) ?? (bundle.isEmpty ? "unknown" : bundle)
      foreign.append("\(app) (window \(wid))")
    }
  }
  if !foreign.isEmpty {
    return "non-fixture window(s) on engine strip for display \(displayID): \(foreign.prefix(3).joined(separator: ", "))"
  }
  return nil
}

func selectWindows(
  from content: SCShareableContent,
  explicitIDs: [UInt32],
  pidLayers: PidLayerFilter?,
  pidTitle: PidTitleFilter? = nil,
  requireAllExplicit: Bool
) -> [SCWindow] {
  let explicitSet = Set(explicitIDs)
  let explicitWindows = content.windows.filter { explicitSet.contains($0.windowID) }
  if requireAllExplicit {
    let missing = explicitSet.subtracting(explicitWindows.map(\.windowID))
    if !missing.isEmpty { fail("no window \(missing.sorted())") }
  }
  var seen = Set(explicitWindows.map(\.windowID))
  var combined = explicitWindows
  if let pidLayers {
    for window in content.windows where pidLayers.matches(window) {
      if seen.insert(window.windowID).inserted {
        combined.append(window)
      }
    }
  }
  if let pidTitle {
    for window in content.windows where pidTitle.matches(window) {
      if seen.insert(window.windowID).inserted {
        combined.append(window)
      }
    }
  }
  return combined
}

/// Pure inclusion filter: admits ONLY `windows` (empty inclusion admits zero desktop/Dock/app content).
func makeContentFilter(display: SCDisplay, windows: [SCWindow]) -> SCContentFilter {
  SCContentFilter(display: display, including: windows)
}

func filter(
  display displayID: UInt32,
  parsed: ParsedWindowArgs,
  allowEmptyDynamic: Bool
) async throws -> (SCContentFilter, SCStreamConfiguration, Set<UInt32>) {
  let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
  guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
    fail("no display \(displayID); displays are \(content.displays.map(\.displayID))")
  }
  if let allowedPIDs = parsed.allowedDisplayPIDs {
    let foreign = foreignOnScreenWindows(
      in: content, on: display, allowedPIDs: allowedPIDs, allowedWindows: parsed.allowedDisplayWindows
    )
    if !foreign.isEmpty {
      fail("non-fixture window(s) on display \(displayID): \(describeForeign(foreign))")
    }
  }
  if let guardSpec = parsed.engineGuard {
    if let err = checkEngineStrip(
      guardSpec: guardSpec, displayID: displayID, allowedWindows: parsed.allowedDisplayWindows
    ) {
      fail(err)
    }
  }
  let windows = selectWindows(
    from: content,
    explicitIDs: parsed.windowIDs,
    pidLayers: parsed.pidLayers,
    pidTitle: parsed.pidTitle,
    requireAllExplicit: true
  )
  if windows.isEmpty && !(allowEmptyDynamic && (parsed.pidLayers != nil || parsed.pidTitle != nil)) {
    fail("no matching windows to capture on display \(displayID)")
  }
  let contentFilter = makeContentFilter(display: display, windows: windows)
  let config = SCStreamConfiguration()
  let scale = Int(contentFilter.pointPixelScale)
  config.width = display.width * scale
  config.height = display.height * scale
  config.showsCursor = false
  config.backgroundColor = background
  config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
  return (contentFilter, config, Set(windows.map(\.windowID)))
}

func menuBarFilter(rect: CGRect) async throws -> (SCContentFilter, SCStreamConfiguration) {
  let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
  guard let display = content.displays.first(where: { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) }) ?? content.displays.first else {
    fail("no display for menu bar rect \(rect)")
  }
  let others = content.applications.filter { $0.bundleIdentifier != "io.github.samanyudas.miri.dev" }
  let filter = SCContentFilter(display: display, excludingApplications: others, exceptingWindows: [])
  // Inset horizontally by 3 pt so neighboring menu bar icons never clip into the frame edge.
  let clipped = rect.insetBy(dx: min(3, rect.width / 6), dy: 0)
  let config = SCStreamConfiguration()
  config.sourceRect = CGRect(
    x: clipped.minX - display.frame.minX,
    y: clipped.minY - display.frame.minY,
    width: clipped.width,
    height: clipped.height
  )
  config.scalesToFit = true
  config.width = 240
  config.height = max(120, Int((240.0 * clipped.height / clipped.width).rounded()) & ~1)
  config.showsCursor = false
  config.backgroundColor = menuBarBackground
  config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
  return (filter, config)
}

/// One window alone over the plain grey, cropped to it with room for its shadow.
func noticeFilter(windowID: UInt32, expectedPID: pid_t? = nil, margin: CGFloat = 24) async throws -> (SCContentFilter, SCStreamConfiguration) {
  let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
  guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
    fail("window \(windowID) is not on screen")
  }
  if let expectedPID, window.owningApplication?.processID != expectedPID {
    fail("window \(windowID) is not owned by pid \(expectedPID)")
  }
  let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
  guard let display = content.displays.first(where: { $0.frame.contains(center) }) else {
    fail("window \(windowID) is on no display")
  }
  let filter = makeContentFilter(display: display, windows: [window])
  let rect = window.frame.insetBy(dx: -margin, dy: -margin).intersection(display.frame)
  let config = SCStreamConfiguration()
  config.sourceRect = rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
  let scale = CGFloat(filter.pointPixelScale)
  config.width = Int(rect.width * scale)
  config.height = Int(rect.height * scale)
  config.showsCursor = false
  config.backgroundColor = background
  return (filter, config)
}

/// Reports when the recording file is complete.
final class Recorder: NSObject, SCRecordingOutputDelegate {
  let finished: AsyncStream<Void>
  private let done: AsyncStream<Void>.Continuation

  override init() {
    (finished, done) = AsyncStream.makeStream(of: Void.self)
  }

  func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) { done.yield() }

  func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
    FileHandle.standardError.write(Data("fixturecap: recording failed: \(error)\n".utf8))
    done.yield()
  }
}

actor TaintState {
  private(set) var reason: String?
  private(set) var stopping = false

  func mark(_ message: String) {
    if reason == nil { reason = message }
  }

  func beginStop() {
    stopping = true
  }

  func isStopping() -> Bool {
    stopping
  }
}

// The macOS 27 SDK picks the completion-handler forms of these calls even under `await`, so wrap them.
extension SCStream {
  func start() async throws {
    try await withCheckedThrowingContinuation { (resume: CheckedContinuation<Void, any Error>) in
      startCapture { error in error.map { resume.resume(throwing: $0) } ?? resume.resume() }
    }
  }

  func stop() async throws {
    try await withCheckedThrowingContinuation { (resume: CheckedContinuation<Void, any Error>) in
      stopCapture { error in error.map { resume.resume(throwing: $0) } ?? resume.resume() }
    }
  }

  func updateFilter(_ filter: SCContentFilter) async throws {
    try await withCheckedThrowingContinuation { (resume: CheckedContinuation<Void, any Error>) in
      updateContentFilter(filter) { error in error.map { resume.resume(throwing: $0) } ?? resume.resume() }
    }
  }
}

/// Returns at SIGINT, SIGTERM, an early abort signal, or after `seconds`, whichever comes first.
func waitForStop(seconds: Double, abortStream: AsyncStream<Void>? = nil) async {
  let (events, event) = AsyncStream.makeStream(of: Void.self)
  let sources = [SIGINT, SIGTERM].map { number in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
    source.setEventHandler { event.yield() }
    source.resume()
    return source
  }
  let timer = Task {
    try? await Task.sleep(for: .seconds(seconds))
    event.yield()
  }
  let abortWatcher = abortStream.map { stream in
    Task {
      for await _ in stream {
        event.yield()
        break
      }
    }
  }
  for await _ in events { break }
  timer.cancel()
  abortWatcher?.cancel()
  sources.forEach { $0.cancel() }
}

let arguments = CommandLine.arguments
if arguments.count == 2 && arguments[1] == "sync-dock-guard" {
  postDockGuardSyncNotification()
  exit(0)
}
guard arguments.count >= 5 || (arguments.count == 4 && arguments[1] == "notice-still") else {
  fail("usage: fixturecap still <out.png> <display> [--pid-layers <pid>:<layers>] [--allowed-display-pids <pids>] [--allowed-display-windows <wids>] [<window>...] | record <out.mov> <seconds> <display> [...] | sync-dock-guard")
}
let out = URL(fileURLWithPath: arguments[2])

switch arguments[1] {
case "still":
  let displayID = number(arguments[3])
  let parsed = parseWindowArgs(arguments[4...])
  if let dockGuard = parsed.dockGuard {
    await awaitDockGuardSync(dockGuard)
  }
  let (contentFilter, config, _) = try await filter(
    display: displayID,
    parsed: parsed,
    allowEmptyDynamic: false
  )
  let image: CGImage = try await SCScreenshotManager.captureImage(contentFilter: contentFilter, configuration: config)
  if let dockGuard = parsed.dockGuard, let err = dockGuard.verifyIntact() {
    fail(err)
  }
  if let guardSpec = parsed.engineGuard,
    let err = checkEngineStrip(
      guardSpec: guardSpec, displayID: displayID, allowedWindows: parsed.allowedDisplayWindows
    )
  {
    fail(err)
  }
  guard let destination = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fail("cannot write \(out.path)")
  }
  CGImageDestinationAddImage(destination, image, nil)
  if !CGImageDestinationFinalize(destination) { fail("cannot write \(out.path)") }
  print(out.path)
case "record":
  guard arguments.count >= 6, let seconds = Double(arguments[3]) else {
    fail("record needs <out.mov> <seconds> <display> [--pid-layers <pid>:<layers>] [--allowed-display-pids <pids>] [--allowed-display-windows <wids>] [<window>...]")
  }
  let displayID = number(arguments[4])
  let parsed = parseWindowArgs(arguments[5...])
  if let dockGuard = parsed.dockGuard {
    await awaitDockGuardSync(dockGuard)
  }
  let (contentFilter, config, initialIDs) = try await filter(
    display: displayID,
    parsed: parsed,
    allowEmptyDynamic: true
  )
  let stream = SCStream(filter: contentFilter, configuration: config, delegate: nil)
  let recordingConfig = SCRecordingOutputConfiguration()
  recordingConfig.outputURL = out
  recordingConfig.outputFileType = .mov
  let recorder = Recorder()
  try stream.addRecordingOutput(SCRecordingOutput(configuration: recordingConfig, delegate: recorder))
  try await stream.start()
  print("recording \(out.path)")
  fflush(stdout)
  let (abortStream, abortContinuation) = AsyncStream.makeStream(of: Void.self)
  let taint = TaintState()
  var subscribeProc: Process?
  var subscribeTask: Task<Void, Never>?
  if let guardSpec = parsed.engineGuard {
    let sub = Process()
    sub.executableURL = URL(fileURLWithPath: guardSpec.engineBin)
    sub.arguments = ["subscribe"]
    var env = ProcessInfo.processInfo.environment
    env["PANERU_MACH_SERVICE"] = guardSpec.machService
    sub.environment = env
    let pipe = Pipe()
    sub.standardOutput = pipe
    sub.standardError = FileHandle.nullDevice
    do {
      try sub.run()
      subscribeProc = sub
      subscribeTask = Task.detached {
        let handle = pipe.fileHandleForReading
        var buffer = Data()
        while !Task.isCancelled {
          let chunk = handle.availableData
          if chunk.isEmpty { break }
          buffer.append(chunk)
          while let nl = buffer.firstIndex(of: 0x0A) {
            buffer.removeSubrange(...nl)
            if let dockGuard = parsed.dockGuard, let reason = dockGuard.verifyIntact() {
              await taint.mark(reason)
              abortContinuation.yield()
              return
            }
            if let err = checkEngineStrip(
              guardSpec: guardSpec, displayID: displayID, allowedWindows: parsed.allowedDisplayWindows
            ) {
              await taint.mark(err)
              abortContinuation.yield()
              return
            }
          }
        }
        if !(await taint.isStopping()) && !Task.isCancelled {
          await taint.mark("unverified strip state: engine subscribe stream ended during --dock recording")
          abortContinuation.yield()
        }
      }
    } catch {
      await taint.mark("unverified strip state: could not start engine subscribe (\(error))")
      abortContinuation.yield()
    }
  }
  var refreshTask: Task<Void, Never>?
  if parsed.pidLayers != nil || parsed.pidTitle != nil || parsed.allowedDisplayPIDs != nil || parsed.engineGuard != nil || parsed.dockGuard != nil {
    refreshTask = Task {
      var currentIDs = initialIDs
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(150))
        if Task.isCancelled { break }
        if let dockGuard = parsed.dockGuard, let reason = dockGuard.verifyIntact() {
          await taint.mark(reason)
          abortContinuation.yield()
          break
        }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
              let display = content.displays.first(where: { $0.displayID == displayID })
        else { continue }
        if let allowedPIDs = parsed.allowedDisplayPIDs {
          let foreign = foreignOnScreenWindows(
            in: content, on: display, allowedPIDs: allowedPIDs, allowedWindows: parsed.allowedDisplayWindows
          )
          if !foreign.isEmpty {
            await taint.mark("non-fixture window(s) appeared on display \(displayID) during recording: \(describeForeign(foreign))")
            _ = try? await stream.updateFilter(makeContentFilter(display: display, windows: []))
            abortContinuation.yield()
            break
          }
        }
        if let guardSpec = parsed.engineGuard {
          if let err = checkEngineStrip(
            guardSpec: guardSpec, displayID: displayID, allowedWindows: parsed.allowedDisplayWindows
          ) {
            await taint.mark(err)
            _ = try? await stream.updateFilter(makeContentFilter(display: display, windows: []))
            abortContinuation.yield()
            break
          }
        }
        if parsed.pidLayers != nil || parsed.pidTitle != nil {
          let matched = selectWindows(
            from: content,
            explicitIDs: parsed.windowIDs,
            pidLayers: parsed.pidLayers,
            pidTitle: parsed.pidTitle,
            requireAllExplicit: false
          )
          let nextIDs = Set(matched.map(\.windowID))
          if nextIDs != currentIDs {
            let nextFilter = makeContentFilter(display: display, windows: matched)
            if (try? await stream.updateFilter(nextFilter)) != nil {
              currentIDs = nextIDs
            }
          }
        }
      }
    }
  }
  await waitForStop(seconds: seconds, abortStream: abortStream)
  // Keep strip/render guards active until recording stops and finishes flushing all frames.
  try await stream.stop()
  for await _ in recorder.finished { break }
  await taint.beginStop()
  refreshTask?.cancel()
  subscribeTask?.cancel()
  if let sub = subscribeProc, sub.isRunning {
    sub.terminate()
  }
  await refreshTask?.value
  await subscribeTask?.value
  if let dockGuard = parsed.dockGuard, let reason = dockGuard.verifyIntact() {
    await taint.mark(reason)
  }
  if let guardSpec = parsed.engineGuard, await taint.reason == nil {
    if let err = checkEngineStrip(
      guardSpec: guardSpec, displayID: displayID, allowedWindows: parsed.allowedDisplayWindows
    ) {
      await taint.mark(err)
    }
  }
  if let reason = await taint.reason {
    try? FileManager.default.removeItem(at: out)
    fail(reason)
  }
  print(out.path)
case "notice-still":
  let (contentFilter, config) = try await noticeFilter(windowID: number(arguments[3]))
  let image: CGImage = try await SCScreenshotManager.captureImage(contentFilter: contentFilter, configuration: config)
  guard let destination = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fail("cannot write \(out.path)")
  }
  CGImageDestinationAddImage(destination, image, nil)
  if !CGImageDestinationFinalize(destination) { fail("cannot write \(out.path)") }
  print(out.path)
case "cheat-sheet-still":
  guard arguments.count == 5, let expectedPID = pid_t(arguments[3]) else {
    fail("cheat-sheet-still needs <out.png> <pid> <window id>")
  }
  let (contentFilter, config) = try await noticeFilter(windowID: number(arguments[4]), expectedPID: expectedPID, margin: 32)
  let image: CGImage = try await SCScreenshotManager.captureImage(contentFilter: contentFilter, configuration: config)
  guard let destination = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fail("cannot write \(out.path)")
  }
  CGImageDestinationAddImage(destination, image, nil)
  if !CGImageDestinationFinalize(destination) { fail("cannot write \(out.path)") }
  print(out.path)
case "menu-bar-still":
  guard arguments.count == 7 else { fail("menu-bar-still needs <out.png> <x> <y> <w> <h>") }
  let rect = CGRect(x: double(arguments[3]), y: double(arguments[4]), width: double(arguments[5]), height: double(arguments[6]))
  let (contentFilter, config) = try await menuBarFilter(rect: rect)
  let image: CGImage = try await SCScreenshotManager.captureImage(contentFilter: contentFilter, configuration: config)
  guard let destination = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fail("cannot write \(out.path)")
  }
  CGImageDestinationAddImage(destination, image, nil)
  if !CGImageDestinationFinalize(destination) { fail("cannot write \(out.path)") }
  print(out.path)
case "menu-bar-record":
  guard arguments.count == 8, let seconds = Double(arguments[3]) else { fail("menu-bar-record needs <out.mov> <seconds> <x> <y> <w> <h>") }
  let rect = CGRect(x: double(arguments[4]), y: double(arguments[5]), width: double(arguments[6]), height: double(arguments[7]))
  let (contentFilter, config) = try await menuBarFilter(rect: rect)
  let stream = SCStream(filter: contentFilter, configuration: config, delegate: nil)
  let recordingConfig = SCRecordingOutputConfiguration()
  recordingConfig.outputURL = out
  recordingConfig.outputFileType = .mov
  let recorder = Recorder()
  try stream.addRecordingOutput(SCRecordingOutput(configuration: recordingConfig, delegate: recorder))
  try await stream.start()
  print("recording \(out.path)")
  fflush(stdout)
  await waitForStop(seconds: seconds)
  try await stream.stop()
  for await _ in recorder.finished { break }
  print(out.path)
default:
  fail("unknown mode \(arguments[1])")
}
