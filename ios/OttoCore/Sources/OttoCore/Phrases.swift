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

  static let yesPhrases = Lang.all(\.yes)
  static let noPhrases = Lang.all(\.no)

  /// Only short answers count, so "no, I meant the other one" isn't taken as a verdict
  /// but "no" and "yes please" are.
  public static func parse(_ text: String) -> YesNo? {
    let t = normalize(text)
    guard !t.isEmpty, t.split(separator: " ").count <= 3 else { return nil }
    func starts(_ p: String) -> Bool { t == p || t.hasPrefix(p + " ") }
    // "no" first: "don't" must not read as yes, and nothing here starts with a yes word.
    if noPhrases.contains(where: starts) { return .no }
    if yesPhrases.contains(where: starts) { return .yes }
    return nil
  }
}
