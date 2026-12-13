import FoundationModels
import OttoCore

/// Apple's on-device model, used only when the Mac can't be reached. Text only,
/// no tools, no memory; each answer is a fresh session.
enum OfflineBrain {
  static var isAvailable: Bool {
    if case .available = SystemLanguageModel.default.availability { return true }
    return false
  }

  static func answer(_ question: String, lang: Lang) async throws -> String {
    let language = lang.pack.englishName
    let session = LanguageModelSession(instructions: """
      You are Otto, a voice assistant heard through glasses. Answer in \(language), in one to three short \
      spoken sentences, no lists or markdown. You can't see anything and have no internet right now; \
      if the question needs either, say so briefly.
      """)
    return try await session.respond(to: question).content
  }
}
