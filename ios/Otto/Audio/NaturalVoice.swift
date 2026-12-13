import AVFoundation
import OttoCore
import OttoVoice

/// Otto's own voice, generated on the phone. Apple's voice is used when it is
/// switched off or fails.
@MainActor
final class NaturalVoice {
  static let shared = NaturalVoice()
  static let settingKey = "otto.naturalVoice"
  static var isOn: Bool { UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true }

  private let engine = Bundle.main.url(forResource: "supertonic", withExtension: nil).map(SupertonicVoice.init)
  private var player: AVAudioPlayer?
  private var rest: Task<Void, Never>?
  /// Changes on every new reply and on stop, so late audio from an old one is dropped.
  private var turn = 0
  private(set) var isSpeaking = false

  /// Loads the model ahead of the first reply.
  func prewarm() {
    guard Self.isOn, let engine else { return }
    Task.detached { try? await engine.load() }
  }

  /// Returns once the first sentence is playing; false if this voice can't say it.
  func speak(_ text: String, lang: Lang) async -> Bool {
    stop()
    guard Self.isOn, let engine else { return false }
    var sentences = SpeechAudio.sentences(text)
    guard !sentences.isEmpty else { return false }
    let mine = turn
    isSpeaking = true
    let first = await Self.wav(engine, sentences.removeFirst(), lang)
    // Stopped or replaced while generating: nothing to fall back to.
    guard mine == turn else { return true }
    guard let first, play(first) else {
      isSpeaking = false
      return false
    }
    rest = Task {
      for sentence in sentences {
        async let next = Self.wav(engine, sentence, lang)
        await finishPlaying()
        guard let data = await next, mine == turn, play(data) else { break }
      }
      await finishPlaying()
      if mine == turn { isSpeaking = false }
    }
    return true
  }

  func stop() {
    turn += 1
    rest?.cancel()
    rest = nil
    player?.stop()
    player = nil
    isSpeaking = false
  }

  private func play(_ data: Data) -> Bool {
    player = try? AVAudioPlayer(data: data)
    return player?.play() ?? false
  }

  private func finishPlaying() async {
    while player?.isPlaying == true, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
  }

  private nonisolated static func wav(_ engine: SupertonicVoice, _ text: String, _ lang: Lang) async -> Data? {
    guard let audio = try? await engine.generate(text, language: lang.rawValue) else { return nil }
    return SpeechAudio.wav(audio.samples, sampleRate: audio.sampleRate)
  }
}
