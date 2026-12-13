/// The brain's "Send it?" read-back, so a nod or shake can answer it like a spoken yes or no.
/// Sending still needs the separate approval after that.
public enum SendQuestion {
  private static let endings = Lang.all(\.sendEndings)

  public static func matches(_ reply: String) -> Bool {
    let r = reply.trimmingCharacters(in: .whitespaces)
    guard r.hasSuffix("?") || r.hasSuffix("？") else { return false }
    let t = normalize(reply)
    return endings.contains { t.hasSuffix($0) }
  }

  public static func answer(yes: Bool, lang: Lang) -> String {
    yes ? lang.pack.sendYes : lang.pack.sendNo
  }
}
