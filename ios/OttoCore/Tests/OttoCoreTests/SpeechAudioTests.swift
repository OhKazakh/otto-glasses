import Foundation
import Testing
@testable import OttoCore

@Suite struct SpeechAudioTests {
  @Test func splitsSentencesInAllThreeLanguages() {
    #expect(SpeechAudio.sentences("It's 3:15 now. You have a call!  ") == ["It's 3:15 now.", "You have a call!"])
    #expect(SpeechAudio.sentences("Сейчас три. Кофе успеете?") == ["Сейчас три.", "Кофе успеете?"])
    #expect(SpeechAudio.sentences("지금 세 시예요. 시간 있어요.").count == 2)
  }

  @Test func dropsTextWithNothingToSay() {
    #expect(SpeechAudio.sentences("").isEmpty)
    #expect(SpeechAudio.sentences(" … ").isEmpty)
  }

  @Test func writesAWavHeaderAndClipsSamples() {
    let data = SpeechAudio.wav([0, 2, -2], sampleRate: 44100)
    #expect(data.count == 50)
    #expect(String(decoding: data.prefix(4), as: UTF8.self) == "RIFF")
    #expect(Array(data.suffix(6)) == [0, 0, 0xFF, 0x7F, 0x01, 0x80])
  }
}
