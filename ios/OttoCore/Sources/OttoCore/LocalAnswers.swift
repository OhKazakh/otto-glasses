import Foundation

/// "What time is it?" and "what's the date?" are answered on the phone, never sent to the Mac.
/// Matching is strict (the whole question), so "what time is my meeting" still goes to the brain.
public enum ClockIntent: Sendable, Equatable {
  case time, date

  static let timeQuestions = Set(Lang.all(\.timeQuestions))
  static let dateQuestions = Set(Lang.all(\.dateQuestions))
  private static let fillers = (["오토야"] + Lang.allCases.map { $0.pack.assistant.lowercased() } + Lang.all(\.fillers))
    .sorted { $0.count > $1.count }

  public static func parse(_ text: String) -> ClockIntent? {
    let key = squash(text)
    if timeQuestions.contains(where: { squash($0) == key }) { return .time }
    if dateQuestions.contains(where: { squash($0) == key }) { return .date }
    return nil
  }

  /// Lowercased, no punctuation or spaces, minus polite filler.
  static func squash(_ s: String) -> String {
    var t = s.lowercased().replacingOccurrences(of: "’", with: "'")
    for filler in fillers {
      t = t.replacingOccurrences(of: filler, with: " ")
    }
    return String(t.unicodeScalars.filter { CharacterSet.letters.union(.decimalDigits).contains($0) }.map(Character.init))
  }

  public func answer(lang: Lang, now: Date = Date(), timeZone: TimeZone = .current) -> String {
    let pack = lang.pack
    let f = DateFormatter()
    f.timeZone = timeZone
    f.locale = Locale(identifier: lang.voiceLocale)
    f.dateFormat = self == .time ? pack.timeFormat : pack.dateFormat
    return (self == .time ? pack.timeLine : pack.dateLine).replacing("{}", with: f.string(from: now))
  }
}
