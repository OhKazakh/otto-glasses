import Foundation

/// Measures named stages in milliseconds, matching the protocol's `timings` field.
/// Uses a monotonic clock, so wall-clock changes don't skew numbers.
public struct StageTimer: Sendable {
  private let clock = ContinuousClock()
  private var last: ContinuousClock.Instant
  private let start: ContinuousClock.Instant
  public private(set) var stages: [(name: String, ms: Int)] = []

  public init() {
    start = clock.now
    last = start
  }

  /// Closes the current stage under `name` and starts the next one.
  public mutating func mark(_ name: String) {
    let now = clock.now
    stages.append((name, Self.ms(now - last)))
    last = now
  }

  /// Appends another timer's stages (e.g. from a retried attempt) and restarts the clock here.
  public mutating func absorb(_ other: StageTimer) {
    stages.append(contentsOf: other.stages)
    last = clock.now
  }

  /// Records a count or other number alongside the stages.
  public mutating func note(_ name: String, _ value: Int) {
    stages.append((name, value))
  }

  public var totalMs: Int { Self.ms(clock.now - start) }

  public var timings: [String: Int] {
    Dictionary(stages.map { ($0.name, $0.ms) }, uniquingKeysWith: +)
  }

  public static func ms(_ d: Duration) -> Int {
    let (s, attos) = d.components
    return Int(s) * 1000 + Int(attos / 1_000_000_000_000_000)
  }
}

/// One photo measurement, kept in memory only (never written to disk).
public struct PhotoMeasurement: Sendable, Identifiable, Equatable {
  public let id = UUID()
  public let source: String
  public let path: String
  public let warm: Bool
  public let stages: [String: Int]
  public let totalMs: Int
  public let bytes: Int
  public let width: Int
  public let height: Int
  public let at: Date

  public init(source: String, path: String, warm: Bool, stages: [String: Int], totalMs: Int,
              bytes: Int, width: Int, height: Int, at: Date = Date()) {
    self.source = source
    self.path = path
    self.warm = warm
    self.stages = stages
    self.totalMs = totalMs
    self.bytes = bytes
    self.width = width
    self.height = height
    self.at = at
  }

  public static func == (a: Self, b: Self) -> Bool { a.id == b.id }
}
