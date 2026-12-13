import Foundation

/// Lowercased, punctuation removed, single spaces.
func normalize(_ text: String) -> String {
  text.lowercased()
    .replacingOccurrences(of: "’", with: "'")
    .components(separatedBy: CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'-")))
    .joined()
    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

/// Whether any phrase is in the text, either anywhere or only as whole words.
func mentions(_ text: String, _ phrases: [String], wholeWords: Bool) -> Bool {
  guard wholeWords else { return phrases.contains { text.contains($0) } }
  func padded(_ s: String) -> String { " " + normalize(s).replacingOccurrences(of: "'", with: " ") + " " }
  let words = padded(text)
  return phrases.contains { words.contains(padded($0)) }
}

/// Does a question need a photo? Rules only (no model call), run on partial
/// transcripts too so capture can start while the wearer is still talking.
/// When unsure it says no: a photo costs ~1,200 tokens and lights the privacy LED.
public enum PhotoIntent {
  /// Small print: worth a larger, slower photo.
  public static func needsDetail(_ text: String) -> Bool {
    let t = normalize(text)
    return needsPhoto(t) && Lang.allCases.contains { mentions(t, $0.pack.photoDetail, wholeWords: $0.pack.wholeWords) }
  }

  public static func needsPhoto(_ text: String) -> Bool {
    let t = normalize(text)
    // A pasted profile mentions allergies and food, but there's nothing to look at.
    guard !t.isEmpty, !t.hasPrefix(AboutMe.header) else { return false }
    return Lang.allCases.contains { mentions(t, $0.pack.photo, wholeWords: $0.pack.wholeWords) } || isVisualNote(t)
  }

  /// "Remember my keys are here", "remember the cards in my hand": a note about something
  /// in view. "Remember my locker is number 42" isn't.
  private static func isVisualNote(_ t: String) -> Bool {
    // "this Friday" is a time, not a thing to look at.
    let words = " " + t.replacing(/this (week|weekend|month|year|morning|afternoon|evening|[a-z]+day)/, with: "") + " "
    return Lang.allCases.contains { lang in
      let pack = lang.pack
      guard mentions(t, pack.remember, wholeWords: pack.wholeWords) else { return false }
      return pack.cues.contains { pack.cuesAnywhere ? words.contains($0) : words.contains(" \($0) ") }
    }
  }
}

public enum YesNo: Sendable, Equatable {
  case yes, no

  /// Longest first, so "pode ser" isn't read as "pode" and a leftover.
  static let yesPhrases = Lang.all(\.yes).sorted { $0.count > $1.count }
  static let noPhrases = Lang.all(\.no)
  private static let polite = Lang.all(\.fillers).map(normalize)

  /// Only short answers count, so "no, I meant the other one" isn't taken as a verdict.
  /// A "no" only has to start the answer. A "yes" must be the whole of it, apart from polite
  /// words, so "okay wait" and "да нет" approve nothing.
  public static func parse(_ text: String) -> YesNo? {
    let t = normalize(text)
    guard !t.isEmpty, t.split(separator: " ").count <= 3 else { return nil }
    if noPhrases.contains(where: { t == $0 || t.hasPrefix($0 + " ") }) { return .no }
    var rest = t + " "
    var agreed = false
    while !rest.isEmpty {
      if let p = yesPhrases.first(where: { rest.hasPrefix($0 + " ") }) {
        agreed = true
        rest.removeFirst(p.count + 1)
      } else if let p = polite.first(where: { rest.hasPrefix($0 + " ") }) {
        rest.removeFirst(p.count + 1)
      } else {
        return nil
      }
    }
    return agreed ? .yes : nil
  }
}

/// What a heard line answers. A permission the brain is waiting on comes before a write the
/// phone is offering; anything that isn't a clear yes or no is a new question.
public enum Confirmation: Equatable, Sendable {
  case permission(YesNo), write(YesNo), none

  public init(_ text: String, permissionOpen: Bool, writePending: Bool) {
    guard let answer = YesNo.parse(text), permissionOpen || writePending else {
      self = .none
      return
    }
    self = permissionOpen ? .permission(answer) : .write(answer)
  }
}
