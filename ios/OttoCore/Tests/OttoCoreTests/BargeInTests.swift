import Testing

@testable import OttoCore

@Suite struct BargeInTests {
  let phrase = WakePhrase(custom: "", lang: .en)

  func check(_ heard: String, saying: String = "It is sunny and ten degrees.") -> BargeIn? {
    BargeIn.check(heard: heard, saying: saying, phrase: phrase)
  }

  @Test func stopAndWake() {
    #expect(check("it is sunny stop") == .stop)
    #expect(check("Hey Otto, stop") == .stop)
    #expect(check("sunny hey Otto what time is it") == .wake(rest: "what time is it"))
  }

  @Test func ignoresOttosOwnWords() {
    #expect(check("it is sunny and ten") == nil)
    #expect(check("the bus stop", saying: "Walk to the bus stop.") == nil)
    #expect(check("say hey Otto", saying: "Just say hey Otto.") == nil)
  }
}
