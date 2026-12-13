import Foundation

/// Any JSON value, for the free-form `params` of a reply action.
public enum JSONValue: Decodable, Sendable, Equatable {
  case string(String), number(Double), bool(Bool), null
  case array([JSONValue]), object([String: JSONValue])

  public init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() { self = .null }
    else if let b = try? c.decode(Bool.self) { self = .bool(b) }
    else if let n = try? c.decode(Double.self) { self = .number(n) }
    else if let s = try? c.decode(String.self) { self = .string(s) }
    else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
    else { self = .object(try c.decode([String: JSONValue].self)) }
  }

  var string: String? {
    switch self {
    case .string(let s): let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t
    // Int() traps on a huge number, so only convert what fits exactly.
    case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n)
    default: return nil
    }
  }

  var number: Double? {
    switch self {
    case .number(let n): n
    case .string(let s): Double(s.trimmingCharacters(in: .whitespaces))
    default: nil
    }
  }
}

/// An action from the brain, checked and typed. Built only from what the brain sent;
/// anything malformed is rejected rather than guessed.
public enum PhoneAction: Sendable, Equatable {
  case reminder(title: String, due: Date?)
  case calendar(title: String, start: Date, end: Date, location: String?, url: URL?)
  case contact(name: String, phone: String?, email: String?, company: String?)
  case timer(seconds: Int, label: String?)
  case map(query: String)
  case photoRequest(reason: String?)

  public enum ParseError: Error, Equatable, CustomStringConvertible {
    case unknownType(String), missing(String), badDate(String), badValue(String)
    public var description: String {
      switch self {
      case .unknownType(let t): "unknown action \(t)"
      case .missing(let f): "missing \(f)"
      case .badDate(let f): "bad date in \(f)"
      case .badValue(let f): "bad value in \(f)"
      }
    }
  }

  /// Writes to the wearer's data always wait for a spoken yes, whatever the brain asked for.
  public var needsConfirm: Bool {
    switch self {
    case .reminder, .calendar, .contact: true
    case .timer, .map, .photoRequest: false
    }
  }

  public static func parse(_ a: ReplyAction, timeZone: TimeZone = .current) throws -> PhoneAction {
    let p = a.params ?? [:]
    func text(_ k: String, max: Int = 200) -> String? { p[k]?.string.map { String($0.prefix(max)) } }
    func required(_ k: String) throws -> String {
      guard let v = text(k) else { throw ParseError.missing(k) }
      return v
    }
    func date(_ k: String) throws -> Date? {
      guard let raw = p[k]?.string else { return nil }
      guard let d = WireDate.parse(raw, timeZone: timeZone) else { throw ParseError.badDate(k) }
      return d
    }

    switch a.type {
    case "reminder.add":
      return .reminder(title: try required("title"), due: try date("due"))
    case "calendar.add":
      let title = try required("title")
      guard let start = try date("start") else { throw ParseError.missing("start") }
      let end = try date("end") ?? start.addingTimeInterval(3600)
      guard end > start else { throw ParseError.badValue("end") }
      let url = text("url", max: 500).flatMap(URL.init(string:)).flatMap { ["http", "https"].contains($0.scheme) ? $0 : nil }
      return .calendar(title: title, start: start, end: end, location: text("location"), url: url)
    case "contact.add":
      let phone = text("phone", max: 40)
      let email = text("email", max: 120)
      if let phone, phone.filter(\.isNumber).count < 3 { throw ParseError.badValue("phone") }
      if let email, !email.contains("@") { throw ParseError.badValue("email") }
      return .contact(name: try required("name"), phone: phone, email: email, company: text("company"))
    case "timer.start":
      guard let s = p["seconds"]?.number else { throw ParseError.missing("seconds") }
      guard s >= 1, s <= 24 * 3600 else { throw ParseError.badValue("seconds") }
      return .timer(seconds: Int(s.rounded()), label: text("label", max: 80))
    case "map.open":
      return .map(query: try required("query"))
    case "photo.request":
      return .photoRequest(reason: text("reason"))
    default:
      throw ParseError.unknownType(a.type)
    }
  }

  /// What the phone says before running a write: the actual values, not the brain's words.
  public func readBack(_ lang: Lang, timeZone: TimeZone = .current) -> String {
    let when = { (d: Date) in WireDate.spoken(d, lang: lang, timeZone: timeZone) }
    let pack = lang.pack
    func line(_ template: String, _ value: String) -> String { template.replacing("{}", with: value) + " " + pack.yesOrNo }
    switch self {
    case .reminder(let title, let due):
      return line(pack.reminderLine, title + (due.map { ", " + when($0) } ?? ""))
    case .calendar(let title, let start, _, let location, _):
      return line(pack.calendarLine, "\(title), \(when(start))" + (location.map { ", \($0)" } ?? ""))
    case .contact(let name, let phone, let email, _):
      return line(pack.contactLine, ([name] + [phone, email].compactMap { $0 }).joined(separator: ", "))
    case .timer, .map, .photoRequest:
      return ""
    }
  }
}

/// Dates from the brain: ISO 8601, with or without seconds, with or without an offset
/// (no offset = the wearer's time zone).
public enum WireDate {
  public static func parse(_ raw: String, timeZone: TimeZone) -> Date? {
    let s = raw.trimmingCharacters(in: .whitespaces)
    let iso = ISO8601DateFormatter()
    for opts: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds]] {
      iso.formatOptions = opts
      if let d = iso.date(from: s) { return d }
    }
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = timeZone
    for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
      f.dateFormat = format
      if let d = f.date(from: s) { return d }
    }
    return nil
  }

  /// "Tomorrow at 9:00 AM", "завтра, 9:00", "내일 오전 9:00".
  public static func spoken(_ date: Date, lang: Lang, timeZone: TimeZone) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: lang.rawValue)
    f.timeZone = timeZone
    f.doesRelativeDateFormatting = true
    f.dateStyle = .medium
    f.timeStyle = .short
    return f.string(from: date)
  }
}
