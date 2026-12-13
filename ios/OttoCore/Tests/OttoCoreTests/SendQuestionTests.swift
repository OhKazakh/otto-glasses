import Testing

@testable import OttoCore

@Suite struct SendQuestionTests {
  @Test func onlyTheReadBack() {
    #expect(SendQuestion.matches("To you, saying \"hi\". Send it?"))
    #expect(SendQuestion.matches("Кому: вам. Отправить?"))
    #expect(!SendQuestion.matches("Which day should I send it?  Monday?"))
    #expect(!SendQuestion.matches("Sent, I did send it."))
  }
}
