import Foundation

/// Reconnect delays: 1, 2, 4, 8, then 15 s.
public struct Backoff: Sendable {
  public private(set) var attempt = 0
  public init() {}
  public mutating func next() -> Duration {
    defer { attempt += 1 }
    return .seconds(min(15, 1 << min(attempt, 4)))
  }
  public mutating func reset() { attempt = 0 }
}

/// One question and answer, timings only (no question or answer text is kept).
public struct TurnMeasurement: Sendable, Identifiable, Equatable {
  public let id: String
  public let at: Date
  public let source: String
  public let hasImage: Bool
  public let outcome: String
  public let stages: [String: Int]
  public let totalMs: Int

  public static let stageNames = ["stt", "capture", "wait_photo", "upload", "brain", "tts"]

  public init(id: String, at: Date = Date(), source: String, hasImage: Bool, outcome: String,
              stages: [String: Int], totalMs: Int) {
    self.id = id
    self.at = at
    self.source = source
    self.hasImage = hasImage
    self.outcome = outcome
    self.stages = stages
    self.totalMs = totalMs
  }

  public static func csv(_ turns: [TurnMeasurement]) -> String {
    var rows = ["id,source,image,outcome,total_ms," + stageNames.joined(separator: ",")]
    for t in turns {
      let stages = stageNames.map { t.stages[$0].map(String.init) ?? "" }.joined(separator: ",")
      rows.append("\(t.id),\(t.source),\(t.hasImage),\(t.outcome),\(t.totalMs),\(stages)")
    }
    return rows.joined(separator: "\n")
  }
}
