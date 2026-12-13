/// The wearer's profile: a prompt to produce it, and the message that saves it.
/// The brain writes it to its memory files; nothing personal lives in this repo.
public enum AboutMe {
  /// Lowercased and without punctuation, as `normalize` leaves it.
  static let header = "remember about me"

  public static func message(_ profile: String) -> String { "Remember about me:\n" + profile }

  /// Same text as docs/about-me-prompt.md.
  public static let prompt = #"""
  Write a short profile of me for my personal assistant to remember. Use only what I've told you or you already know about me, and leave out anything you're not sure of. Reply with the profile only, one fact per line as "Label: value", under 30 lines. Use these labels where they apply:
  Call me:
  Languages:
  Home city:
  Allergies:
  Foods I avoid:
  Diet:
  Daily routine:
  Work or study:
  People (name and relation):
  How I like answers:
  Never include passwords, ID, passport, bank or card numbers.
  """#
}
