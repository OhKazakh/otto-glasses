import Foundation

/// How long the glasses were worn today, counted from samples taken while the app runs.
public struct WearTime: Codable, Sendable, Equatable {
  /// A longer silence means the app wasn't running, so that stretch isn't counted.
  public static let longestGap: TimeInterval = 90

  public private(set) var seconds: TimeInterval = 0
  private var day: Date = .distantPast
  private var last: Date?
  private var worn = false

  public init() {}

  /// Call on every change and every half minute or so.
  public mutating func sample(worn now: Bool, at date: Date, calendar: Calendar = .current) {
    let today = calendar.startOfDay(for: date)
    if today != day {
      day = today
      seconds = 0
      last = last.map { max($0, today) }
    }
    if worn, let last {
      let gap = date.timeIntervalSince(last)
      if gap > 0, gap <= Self.longestGap { seconds += gap }
    }
    worn = now
    last = date
  }

  public var text: String {
    let minutes = Int(seconds) / 60
    return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
  }
}
