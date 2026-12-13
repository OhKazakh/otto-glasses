import Foundation

/// What the wearer said over Otto's own voice. The mic also picks up what Otto is
/// saying, so words from his current line never count.
public enum BargeIn: Equatable, Sendable {
  case stop
  case wake(rest: String)

  static let stopWords = Set(Lang.all(\.stopWords))

  public static func isStop(_ text: String) -> Bool { stopWords.contains(normalize(text)) }

  public static func check(heard: String, saying: String, phrase: WakePhrase) -> BargeIn? {
    if let hit = phrase.find(in: heard), phrase.find(in: saying) == nil {
      return isStop(hit.rest) ? .stop : .wake(rest: hit.rest)
    }
    let own = Set(normalize(saying).split(separator: " ").map(String.init))
    let said = normalize(heard).split(separator: " ").map(String.init)
    return said.contains { stopWords.contains($0) && !own.contains($0) } ? .stop : nil
  }
}
