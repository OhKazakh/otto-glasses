import Foundation

/// Finds the wake phrase in a running transcript. Word-based, so "Hey, Otto!" and
/// "hey oto" match, and the words after it become the question (punctuation kept).
public struct WakePhrase: Sendable, Equatable {
  public static let defaultPhrase = "hey otto"

  /// Ways speech-to-text spells the name.
  static let nameSpellings = Set(Lang.all(\.nameSpellings))

  /// Two-word mishearings of the name.
  static let nameTwoWords = Set(Lang.allCases.flatMap { $0.pack.nameTwoWords })

  let phrases: [[String]]
  private let unspaced: Bool

  public init(custom: String, lang: Lang) {
    let mine = normalize(custom)
    var list = mine.isEmpty ? [] : [mine]
    // Extra phrases in the selected language, used when the custom phrase is the default one.
    if mine.isEmpty || mine == Self.defaultPhrase { list += lang.pack.wakePhrases }
    unspaced = lang.pack.unspaced
    phrases = Array(Set(list)).map { $0.split(separator: " ").map(String.init) }.sorted { $0.count > $1.count }
  }

  /// Puts spaces around the phrase in languages written without them.
  private func spaced(_ transcript: String) -> String {
    guard unspaced else { return transcript }
    var t = transcript.replacingOccurrences(of: "、", with: " ").replacingOccurrences(of: "。", with: " ")
    for phrase in phrases where phrase.count == 1 {
      t = t.replacingOccurrences(of: phrase[0], with: " \(phrase[0]) ")
    }
    return t
  }

  public struct Hit: Sendable, Equatable {
    /// What follows the phrase, as transcribed.
    public let rest: String
  }

  /// The last occurrence wins, so a second "hey Otto" restarts the question.
  public func find(in transcript: String) -> Hit? {
    let raw = spaced(transcript).split(whereSeparator: \.isWhitespace).map(String.init)
    let words = raw.map { normalize($0) }
    var best: Int?
    for phrase in phrases {
      for start in words.indices {
        if let end = Self.match(phrase, in: words, at: start) { best = max(best ?? -1, end) }
      }
    }
    guard let end = best else { return nil }
    // Drop the comma or "!" left over from the phrase, keep the question's own "?".
    let joined = raw[end...].joined(separator: " ")
    let skip = CharacterSet.whitespaces.union(.punctuationCharacters)
    let rest = String(joined.unicodeScalars.drop(while: skip.contains))
    return Hit(rest: rest)
  }

  /// Where the phrase ends if it starts at `start`. The name slot may take one or two words.
  static func match(_ phrase: [String], in words: [String], at start: Int) -> Int? {
    var i = start
    for p in phrase {
      guard i < words.count else { return nil }
      let w = words[i]
      if w == p || (nameSpellings.contains(w) && nameSpellings.contains(p)) {
        i += 1
      } else if nameSpellings.contains(p), i + 1 < words.count, nameTwoWords.contains("\(w) \(words[i + 1])") {
        i += 2
      } else {
        return nil
      }
    }
    return i
  }

  /// Words to bias the recognizer toward, so the name is written as a name.
  public var hints: [String] {
    var out = ["Otto", "Hey Otto"] + Lang.allCases.map { $0.pack.assistant }
    for p in phrases { out.append(p.joined(separator: " ")) }
    return Array(Set(out)).sorted()
  }
}

/// When a question spoken after the wake phrase is over: a pause after some words,
/// or a longer pause if nothing came after the phrase.
public struct EndOfQuestion: Sendable {
  public var afterWords: Duration = .milliseconds(1000)
  public var afterNothing: Duration = .seconds(4)
  /// "Remember this …" is the start of a sentence: the wearer looks at the thing, then says more.
  public var afterLeadIn: Duration = .seconds(3)
  /// The rest of such a note is dictated slowly, so it gets longer pauses too.
  public var insideNote: Duration = .seconds(2)
  public var longest: Duration = .seconds(30)

  private static let leadIns = Lang.all(\.leadIns)

  public init() {}

  public func isLeadIn(_ rest: String) -> Bool {
    let t = normalize(rest)
    return Self.leadIns.contains { t.hasSuffix($0) }
  }

  public enum Verdict: Equatable, Sendable { case wait, done, giveUp }

  public func isNote(_ rest: String) -> Bool {
    let t = normalize(rest)
    return Lang.all(\.remember).contains { t.contains($0) }
  }

  public func check(rest: String, sinceLastWord: Duration, sinceWake: Duration) -> Verdict {
    if sinceWake >= longest { return rest.isEmpty ? .giveUp : .done }
    if rest.isEmpty { return sinceLastWord >= afterNothing ? .giveUp : .wait }
    let pause = isLeadIn(rest) ? afterLeadIn : isNote(rest) ? insideNote : afterWords
    return sinceLastWord >= pause ? .done : .wait
  }
}
