import Foundation

/// Frames a sampling loop (thumbnails, faces, screen text) couldn't grab or run Vision on. Counted,
/// so the caller says how many were skipped and why instead of passing fewer results off as all
/// of them, and fails when none could be read, since an empty result would read as "nothing there".
public struct UnreadFrames {
  public private(set) var count = 0
  public private(set) var firstError: Error?

  public init() {}

  public mutating func add(_ error: Error) {
    count += 1
    if firstError == nil { firstError = error }
  }

  /// Throws the first error when every one of `total` frames failed.
  public func throwIfAllFailed(of total: Int) throws {
    if total > 0, count >= total, let firstError { throw firstError }
  }

  /// "WARNING: couldn't read 3 of 40 camera frames (first: ...); fewer thumbnails to pick from",
  /// or nil when nothing was skipped.
  public func warning(of total: Int, _ what: String, _ consequence: String) -> String? {
    guard count > 0 else { return nil }
    let reason = firstError.map { " (first: \($0.localizedDescription))" } ?? ""
    return "WARNING: couldn't read \(count) of \(total) \(what)\(reason); \(consequence)"
  }
}
