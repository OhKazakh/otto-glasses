import Testing
@testable import OttoCore

@Suite struct WakeTests {
  @Test(arguments: [
    ("Hey Otto what is this", "what is this"),
    ("Hey, Otto! What's the time?", "What's the time?"),
    ("blah blah hey oto read this", "read this"),
    ("Hey Otto", ""),
    ("hey otto never mind hey Otto what's this", "what's this"),
    ("Hey oh to what time is it?", "what time is it?"),
    ("hey, ought to, set a timer", "set a timer"),
    ("Hey auto what's this", "what's this"),
  ])
  func english(_ text: String, _ rest: String) {
    #expect(WakePhrase(custom: "Hey Otto", lang: .en).find(in: text) == .init(rest: rest))
  }

  @Test func otherLanguagesAndNoMatch() {
    #expect(WakePhrase(custom: "hey otto", lang: .ru).find(in: "Эй, Отто, что это?") == .init(rest: "что это?"))
    #expect(WakePhrase(custom: "hey otto", lang: .ko).find(in: "오토야 이게 뭐야") == .init(rest: "이게 뭐야"))
    #expect(WakePhrase(custom: "hey otto", lang: .en).find(in: "Otto went to the shop") == nil)
    #expect(WakePhrase(custom: "hey otto", lang: .en).find(in: "hey there") == nil)
  }

  @Test func twoWordNameNeedsTheGreeting() {
    let w = WakePhrase(custom: "Hey Otto", lang: .en)
    #expect(w.find(in: "ought to set a timer") == nil)
    #expect(w.find(in: "hey oh") == nil)
    #expect(w.hints.contains("Otto"))
  }

  @Test func customPhraseReplacesDefaults() {
    let w = WakePhrase(custom: "Okay Jarvis", lang: .en)
    #expect(w.find(in: "okay jarvis lights") == .init(rest: "lights"))
    #expect(w.find(in: "hey otto lights") == nil)
  }

  @Test func endOfQuestion() {
    let e = EndOfQuestion()
    #expect(e.check(rest: "what is", sinceLastWord: .milliseconds(500), sinceWake: .seconds(2)) == .wait)
    #expect(e.check(rest: "what is this", sinceLastWord: .milliseconds(1400), sinceWake: .seconds(3)) == .done)
    #expect(e.check(rest: "", sinceLastWord: .seconds(2), sinceWake: .seconds(2)) == .wait)
    #expect(e.check(rest: "", sinceLastWord: .seconds(4), sinceWake: .seconds(4)) == .giveUp)
    #expect(e.check(rest: "long", sinceLastWord: .zero, sinceWake: .seconds(30)) == .done)
    #expect(e.check(rest: "Remember this", sinceLastWord: .seconds(2), sinceWake: .seconds(3)) == .wait)
    #expect(e.check(rest: "Remember this", sinceLastWord: .seconds(3), sinceWake: .seconds(4)) == .done)
    #expect(e.check(rest: "remember this my guy", sinceLastWord: .milliseconds(1400), sinceWake: .seconds(3)) == .wait)
    #expect(e.check(rest: "remember this my keys are here", sinceLastWord: .seconds(2), sinceWake: .seconds(4)) == .done)
  }
}
