@preconcurrency import AVFoundation
import OttoCore
import Observation
@preconcurrency import Speech

/// On-device speech to text (en, ru, ko). Audio comes from AudioService's tap and
/// never leaves the phone; nothing is stored.
@Observable
@MainActor
final class SpeechService {
  private(set) var partial = ""
  private(set) var isRunning = false

  @ObservationIgnored private var task: SFSpeechRecognitionTask?
  @ObservationIgnored private var request: RequestBox?
  @ObservationIgnored private var finalText: CheckedContinuation<String, Never>?
  /// Called on the main actor with every partial transcript.
  @ObservationIgnored var onPartial: ((String) -> Void)?
  /// Called when recognition ends by itself (final result or error) and nobody is waiting in `finish`.
  @ObservationIgnored var onEnded: (() -> Void)?
  /// Each start gets a number, so late callbacks from a cancelled task are ignored.
  @ObservationIgnored private var generation = 0

  /// Nonisolated: Speech calls the completion on its own queue.
  nonisolated static func authorize() async -> Bool {
    if SFSpeechRecognizer.authorizationStatus() == .authorized { return true }
    return await withCheckedContinuation { cont in
      SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
    }
  }

  /// Starts recognition; feed audio with the returned sink.
  func start(lang: Lang, hints: [String] = []) async throws -> @Sendable (AVAudioPCMBuffer) -> Void {
    cancel()
    guard await Self.authorize() else { throw GlassesError("Allow Speech Recognition for Otto in Settings.") }
    guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: lang.voiceLocale)), recognizer.isAvailable else {
      throw GlassesError("Speech recognition for \(lang.voiceLocale) isn't available.")
    }
    guard recognizer.supportsOnDeviceRecognition else {
      throw GlassesError("On-device speech for \(lang.voiceLocale) isn't installed. Add it in Settings → General → Keyboard → Dictation Languages.")
    }
    let req = SFSpeechAudioBufferRecognitionRequest()
    req.requiresOnDeviceRecognition = true
    req.shouldReportPartialResults = true
    req.addsPunctuation = true
    req.taskHint = .search
    if !hints.isEmpty { req.contextualStrings = hints }
    let box = RequestBox(req)
    request = box
    partial = ""
    isRunning = true
    generation += 1
    let gen = generation
    task = recognizer.recognitionTask(with: req, resultHandler: Self.handler { [weak self] text, isFinal in
      Task { @MainActor in self?.update(text, isFinal: isFinal, gen: gen) }
    })
    return { buffer in box.append(buffer) }
  }

  /// Stops listening and returns the final transcript (or the last partial after `timeout`).
  func finish(timeout: Duration = .seconds(2)) async -> String {
    guard isRunning else { return partial }
    request?.end()
    let text = await withCheckedContinuation { cont in
      finalText = cont
      Task { [weak self] in
        try? await Task.sleep(for: timeout)
        self?.resolve()
      }
    }
    task = nil
    request = nil
    isRunning = false
    return text
  }

  func cancel() {
    generation += 1
    task?.cancel()
    task = nil
    request = nil
    isRunning = false
    resolve()
  }

  private func update(_ text: String?, isFinal: Bool, gen: Int) {
    guard gen == generation else { return }
    if let text, !text.isEmpty {
      partial = text
      onPartial?(text)
    }
    guard isFinal else { return }
    if finalText != nil { resolve() } else if isRunning {
      task = nil
      request = nil
      isRunning = false
      onEnded?()
    }
  }

  private func resolve() {
    finalText?.resume(returning: partial)
    finalText = nil
  }

  /// Built outside the main actor: Speech calls this on its own queue.
  private nonisolated static func handler(
    _ forward: @escaping @Sendable (String?, Bool) -> Void
  ) -> (SFSpeechRecognitionResult?, (any Error)?) -> Void {
    { result, error in
      if let result {
        forward(result.bestTranscription.formattedString, result.isFinal)
      } else if error != nil {
        forward(nil, true)
      }
    }
  }
}

/// The request is fed from the audio thread; SFSpeechAudioBufferRecognitionRequest is thread safe.
private final class RequestBox: @unchecked Sendable {
  private let request: SFSpeechAudioBufferRecognitionRequest
  init(_ request: SFSpeechAudioBufferRecognitionRequest) { self.request = request }
  func append(_ buffer: AVAudioPCMBuffer) { request.append(buffer) }
  func end() { request.endAudio() }
}
