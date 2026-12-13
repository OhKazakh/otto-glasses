import Foundation

/// Does the question need the calendar? Only then does the phone read it and send it.
public enum AgendaIntent {
  public static func needsAgenda(_ text: String) -> Bool {
    let t = text.lowercased().replacingOccurrences(of: "’", with: "'")
    return Lang.allCases.contains { mentions(t, $0.pack.agenda, wholeWords: $0.pack.wholeWords) }
  }
}

/// One line per event or reminder, short enough for the brain.
public enum AgendaLine {
  public static func event(title: String, start: Date, end: Date, allDay: Bool, location: String?,
                           timeZone: TimeZone = .current) -> String {
    let day = dayString(start, timeZone)
    var line = allDay ? "\(day) all day \(title)" : "\(day) \(time(start, timeZone))–\(time(end, timeZone)) \(title)"
    if let location, !location.isEmpty { line += " @ \(location.prefix(60))" }
    return String(line.prefix(200))
  }

  public static func reminder(title: String, due: Date?, timeZone: TimeZone = .current) -> String {
    let when = due.map { " (due \(dayString($0, timeZone)) \(time($0, timeZone)))" } ?? ""
    return String("Reminder: \(title)\(when)".prefix(200))
  }

  static func dayString(_ d: Date, _ tz: TimeZone) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = tz
    f.dateFormat = "EEE d MMM"
    return f.string(from: d)
  }

  static func time(_ d: Date, _ tz: TimeZone) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = tz
    f.dateFormat = "HH:mm"
    return f.string(from: d)
  }
}
