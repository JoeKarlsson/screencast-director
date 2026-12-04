import DirectorCore
import Foundation

/// Runs Claude Code headless (`claude -p`) in a project folder to edit its plan.json.
enum Claude {
  /// GUI apps don't get the shell's PATH, so ask a login shell where `claude` is, then try the
  /// installers' usual folders (a PATH set in .zshrc never reaches a non-interactive shell).
  /// `-claudePath <file>` points it elsewhere, so the smoke test can run a stand-in Claude.
  static let executable: URL? = {
    if let path = AppPreferences.defaults.string(forKey: "claudePath") { return URL(fileURLWithPath: path) }
    return loginShellClaude() ?? ["~/.local/bin/claude", "~/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
      .map { URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath) }
      .first { FileManager.default.isExecutableFile(atPath: $0.path) }
  }()

  private static func loginShellClaude() -> URL? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
    p.arguments = ["-lc", "command -v claude"]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    try? p.run()
    p.waitUntilExit()
    let path = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return path.isEmpty ? nil : URL(fileURLWithPath: path)
  }

  /// The bundled `director` CLI (Contents/MacOS/director), or the one next to a `swift run` build.
  static var director: URL {
    Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("director")
  }

  static var editPrompt: String {
    if let url = Bundle.main.url(forResource: "edit-prompt", withExtension: "md"), let s = try? String(contentsOf: url, encoding: .utf8) {
      return s
    }
    // Debug builds run from macos/.build: read the source copy.
    let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/edit-prompt.md")
    return (try? String(contentsOf: src, encoding: .utf8)) ?? ""
  }

  /// How an edit ended: Claude Code's exit status, the end of what it wrote to stderr (why it
  /// stopped, when it fails before saying anything: not signed in, rate limited, a crash), and the
  /// session it ran in, for the next ask to resume.
  struct Outcome {
    var status: Int32
    var errors: String
    var session: String?
  }

  /// Claude processes still running, so quitting the app can stop them instead of leaving them
  /// editing a plan in the background.
  private static let running = RunningProcesses()

  static func stopAll() { running.terminateAll() }

  /// Runs the edit, reporting steps and text as it goes, continuing session `resume` when given.
  /// Cancelling the calling task stops Claude.
  static func edit(project: URL, instruction: String, resume: String?, onEvent: @escaping @Sendable (ClaudeEdit.Event) -> Void) async throws -> Outcome {
    guard let claude = executable else {
      throw NSError(
        domain: "Claude", code: 1, userInfo: [NSLocalizedDescriptionKey: "Claude Code isn't installed (no `claude` on your PATH)."])
    }
    // Quoted, since the app's path has spaces. Claude quotes the path in the command it runs, and
    // the allow rules below match the command's text, so the rules and the prompt use this same form.
    let dir = "'\(director.path)'"
    let system = editPrompt.replacingOccurrences(of: "{{DIRECTOR}}", with: dir)
    let planURL = project.appendingPathComponent("plan.json")
    let before = try? Plan.load(planURL)
    let p = Process()
    p.executableURL = claude
    p.currentDirectoryURL = project
    // SD_ONLY_PROJECT makes director refuse any other folder, since the allow rules match a prefix
    // ("profile ." also matches "profile ../other"). ClaudeEdit.arguments says what else it may run.
    p.environment = ProcessInfo.processInfo.environment.merging(["SD_ONLY_PROJECT": project.path]) { $1 }
    p.arguments = ClaudeEdit.arguments(instruction: instruction, systemPrompt: system, director: dir, resume: resume)
    let pipe = Pipe()
    p.standardOutput = pipe
    let errPipe = Pipe()
    p.standardError = errPipe
    // stream-json is one JSON object per line; a read can end mid-line, so keep the remainder.
    let buffer = LineBuffer()
    let session = SessionID()
    pipe.fileHandleForReading.readabilityHandler = { h in
      let data = h.availableData
      guard !data.isEmpty else { return }
      for line in buffer.append(data) {
        if let id = ClaudeEdit.sessionID(line) { session.set(id) }
        for e in ClaudeEdit.events(line, director: dir) { onEvent(e) }
      }
    }
    let errors = TailBuffer(limit: 4000)
    errPipe.fileHandleForReading.readabilityHandler = { h in errors.append(h.availableData) }
    // Watch for the exit before starting, so a Claude that exits at once is still noticed.
    let exited = ExitSignal()
    p.terminationHandler = { _ in exited.fire() }
    try p.run()
    running.add(p)
    defer { running.remove(p) }
    await withTaskCancellationHandler {
      await exited.wait()
    } onCancel: {
      p.terminate()
    }
    pipe.fileHandleForReading.readabilityHandler = nil
    errPipe.fileHandleForReading.readabilityHandler = nil
    errors.append(errPipe.fileHandleForReading.readDataToEndOfFile())
    // Put back any file path Claude pointed outside the project (a prompt-injected transcript
    // could ask for that); the app's file poll then picks up the corrected plan.
    if let before, let after = try? Plan.load(planURL) {
      let (safe, reverted) = PathSafety.sanitize(after, previous: before, project: project)
      if !reverted.isEmpty {
        do {
          try safe.write(to: planURL)
          onEvent(.text("Kept the previous \(reverted.joined(separator: ", ")): the edit pointed outside the project folder."))
        } catch {
          onEvent(.text("WARNING: couldn't undo an edit that pointed outside the project folder (\(reverted.joined(separator: ", "))): \(error.localizedDescription)"))
        }
      }
    }
    return Outcome(status: p.terminationStatus, errors: errors.text, session: session.id)
  }
}

/// The session id a running edit reported, written from the output handler's thread.
final class SessionID: @unchecked Sendable {
  private let lock = NSLock()
  private var value: String?

  func set(_ id: String) {
    lock.lock()
    value = id
    lock.unlock()
  }

  var id: String? {
    lock.lock()
    defer { lock.unlock() }
    return value
  }
}

final class RunningProcesses: @unchecked Sendable {
  private let lock = NSLock()
  private var all: [ObjectIdentifier: Process] = [:]

  func add(_ p: Process) {
    lock.lock()
    all[ObjectIdentifier(p)] = p
    lock.unlock()
  }

  func remove(_ p: Process) {
    lock.lock()
    all[ObjectIdentifier(p)] = nil
    lock.unlock()
  }

  func terminateAll() {
    lock.lock()
    let list = Array(all.values)
    lock.unlock()
    for p in list where p.isRunning { p.terminate() }
  }
}

/// Splits streamed bytes into complete lines.
final class LineBuffer: @unchecked Sendable {
  private var pending = Data()
  private let lock = NSLock()

  func append(_ data: Data) -> [String] {
    lock.lock()
    defer { lock.unlock() }
    pending.append(data)
    var lines: [String] = []
    while let nl = pending.firstIndex(of: 0x0A) {
      lines.append(String(decoding: pending[pending.startIndex..<nl], as: UTF8.self))
      pending.removeSubrange(pending.startIndex...nl)
    }
    return lines
  }
}
