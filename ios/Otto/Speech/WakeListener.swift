@preconcurrency import AVFoundation
import OttoCore
import Observation

/// "Hey Otto": the mic stays open, on-device speech recognition runs in short
/// segments, and whatever follows the phrase becomes the question. Nothing heard
/// is stored; text that isn't a question is dropped when the segment restarts.
@Observable
@MainActor
final class WakeListener {
  enum State: Equatable {
    case off
    /// Listening for the phrase.
    case waiting
    /// Phrase heard (or a reply is expected); collecting the question.
    case question
    /// A turn is running; audio is dropped.
    case paused
    /// The mic couldn't start or was stopped by iOS; retried on the next route change.
    case down(String)
  }

  private(set) var state: State = .off
  /// Last thing the recognizer heard while waiting, for checking the phrase. Screen only.
  private(set) var lastHeard = ""
  private(set) var wakes = 0

  /// Phrase heard (`true`) or a reply window opened (`false`).
  @ObservationIgnored var onWake: ((Bool) -> Void)?
  @ObservationIgnored var onPartial: ((String) -> Void)?
  /// The question and ms from the last word to the text being ready. Returns whether
  /// Otto now expects a reply (asked something), so no phrase is needed for it.
  @ObservationIgnored var onQuestion: ((String, Int) async -> Bool)?
  @ObservationIgnored var onGiveUp: (() -> Void)?

  @ObservationIgnored private let audio: AudioService
  @ObservationIgnored private let speech = SpeechService()
  @ObservationIgnored private let feed = SinkSwitch()
  @ObservationIgnored private let clock = ContinuousClock()
  @ObservationIgnored private var end = EndOfQuestion()
  @ObservationIgnored private var phrase = WakePhrase(custom: "", lang: .en)
  @ObservationIgnored private var lang: Lang = .en
  @ObservationIgnored private var lastStart: (mode: DeviceMode, lang: Lang, phrase: String)?
  @ObservationIgnored private var poll: Task<Void, Never>?
  @ObservationIgnored private var segmentStart = ContinuousClock.now
  @ObservationIgnored private var wakeAt = ContinuousClock.now
  @ObservationIgnored private var lastWordAt = ContinuousClock.now
  @ObservationIgnored private var lastText = ""
  @ObservationIgnored private var rest = ""
  /// Hold-to-ask: ends on release, not on silence.
  @ObservationIgnored private var manual = false
  /// Started by the phrase (vs. a reply window, where any speech counts).
  @ObservationIgnored private var byPhrase = true
  @ObservationIgnored private var finishing = false
  /// The phrase was heard in the current recognition segment (so its text starts before the question).
  @ObservationIgnored private var phraseInSegment = false
  /// Listening over Otto's own voice, only for "stop" or the phrase.
  @ObservationIgnored private var overhearing = false
  /// This question cut Otto off, so a late "stop" just means be quiet.
  @ObservationIgnored private var interrupted = false
  /// Question words from earlier segments, when recognition restarted mid-question.
  @ObservationIgnored private var carried = ""

  /// Recognition restarts this often while waiting, so transcripts stay short.
  static let segmentLength: Duration = .seconds(45)
  /// How long to wait for a reply without the phrase after Otto asks something.
  static let replyWindow: Duration = .seconds(6)

  var isOn: Bool { state != .off }

  static let startingKey = "otto.wakeStarting"

  /// True if the last start never finished (the app died while opening the mic).
  static var lastStartCrashed: Bool { UserDefaults.standard.bool(forKey: startingKey) }

  init(audio: AudioService) {
    self.audio = audio
    speech.onPartial = { [weak self] text in self?.heard(text) }
    speech.onEnded = { [weak self] in self?.segmentEnded() }
    audio.onContinuousProblem = { [weak self] problem in self?.micProblem(problem) }
  }

  // MARK: On / off

  func start(mode: DeviceMode, lang: Lang, phrase custom: String) async {
    stop()
    lastStart = (mode, lang, custom)
    self.lang = lang
    phrase = WakePhrase(custom: custom, lang: lang)
    state = .paused
    // Set until the mic is up: if starting it kills the app, the next launch leaves wake mode off.
    UserDefaults.standard.set(true, forKey: Self.startingKey)
    defer { UserDefaults.standard.set(false, forKey: Self.startingKey) }
    do {
      let feed = self.feed
      try await audio.startContinuous(mode: mode) { buffer in feed.send(buffer) }
      try await beginSegment()
      state = .waiting
    } catch {
      speech.cancel()
      audio.stopContinuous()
      state = .down("\(error)")
      return
    }
    poll = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(150))
        await self?.tick()
      }
    }
  }

  /// Reopens a mic that iOS stopped (music, a call). Usually only works with Otto in front.
  func revive() async {
    guard case .down = state, let last = lastStart else { return }
    await start(mode: last.mode, lang: last.lang, phrase: last.phrase)
  }

  func stop() {
    poll?.cancel()
    poll = nil
    speech.cancel()
    feed.set(nil)
    audio.stopContinuous()
    state = .off
    overhearing = false
    lastHeard = ""
  }

  // MARK: Turns

  /// Called while Otto thinks or speaks; stops recognition so it doesn't hear itself.
  func pause() {
    guard state == .waiting || state == .question else { return }
    speech.cancel()
    feed.set(nil)
    state = .paused
  }

  /// Waits for Otto to finish, listening for "stop" or the phrase meanwhile.
  /// False if the wearer cut in, so the caller leaves things as they now are.
  private func listenOverSpeech() async -> Bool {
    guard audio.isSpeaking else { return true }
    overhearing = true
    try? await beginSegment()
    while overhearing, state == .paused, audio.isSpeaking {
      try? await Task.sleep(for: .milliseconds(100))
    }
    guard overhearing else { return false }
    overhearing = false
    speech.cancel()
    feed.set(nil)
    return true
  }

  private func overheard(_ text: String) {
    guard let cut = BargeIn.check(heard: text, saying: audio.saying, phrase: phrase) else { return }
    overhearing = false
    audio.stopSpeaking()
    switch cut {
    case .stop:
      NSLog("[Otto wake] stopped by voice")
      Task { try? await restartWaiting() }
    case .wake(let after):
      NSLog("[Otto wake] interrupted by the phrase")
      wakes += 1
      phraseInSegment = true
      openQuestion(byPhrase: true)
      interrupted = true
      onWake?(true)
      update(rest: after)
      if after.isEmpty { Task { try? await beginSegment() } }
    }
  }

  /// After a turn. Waits for Otto to stop talking, then listens again.
  func resume(expectReply: Bool) async {
    guard state == .paused else { return }
    guard await listenOverSpeech() else { return }
    await audio.waitUntilSilent()
    guard state == .paused else { return }
    do { try await beginSegment() } catch {
      state = .down("\(error)")
      return
    }
    if expectReply {
      openQuestion(byPhrase: false)
      onWake?(false)
    } else {
      state = .waiting
    }
  }

  /// Hold to ask while wake mode is on: same mic, ends on release.
  func beginManual() async -> Bool {
    switch state {
    case .waiting, .question: break
    case .paused:
      overhearing = false
      do { try await beginSegment() } catch { return false }
    case .off, .down: return false
    }
    openQuestion(byPhrase: false)
    manual = true
    return true
  }

  func endManual() async {
    guard state == .question, manual else { return }
    await finishQuestion()
  }

  // MARK: Recognition

  private func beginSegment() async throws {
    feed.set(nil)
    phraseInSegment = false
    let sink = try await speech.start(lang: lang, hints: phrase.hints)
    segmentStart = clock.now
    lastText = ""
    feed.set(sink)
  }

  private func openQuestion(byPhrase: Bool) {
    state = .question
    self.byPhrase = byPhrase
    manual = false
    interrupted = false
    rest = ""
    carried = ""
    wakeAt = clock.now
    lastWordAt = clock.now
  }

  private func heard(_ text: String) {
    if text != lastText {
      lastText = text
      lastWordAt = clock.now
    }
    switch state {
    case .waiting:
      lastHeard = String(text.suffix(80))
      guard let hit = phrase.find(in: text) else { return }
      wakes += 1
      phraseInSegment = true
      NSLog("[Otto wake] phrase heard, %d chars after it", hit.rest.count)
      openQuestion(byPhrase: true)
      onWake?(true)
      update(rest: hit.rest)
      // Nothing after the phrase yet (they wait for the chime): give the question a fresh
      // transcript. In a long segment the recognizer keeps rewriting earlier words, and once
      // "Hey Otto" stops matching, the words after it were lost.
      if hit.rest.isEmpty {
        Task { try? await beginSegment() }
      }
    case .question:
      // After a new segment the phrase isn't in the text any more: all of it is the question.
      let found = phrase.find(in: text)?.rest
      update(rest: (byPhrase && phraseInSegment) ? (found ?? rest) : Self.join(carried, found ?? text))
    case .paused where overhearing:
      overheard(text)
    default:
      break
    }
  }

  private func update(rest new: String) {
    guard new != rest else { return }
    rest = new
    if !new.isEmpty { onPartial?(new) }
  }

  private func tick() async {
    let now = clock.now
    switch state {
    case .waiting:
      if now - segmentStart > Self.segmentLength { try? await restartWaiting() }
    case .question where !manual && !finishing:
      var rules = end
      if !byPhrase { rules.afterNothing = Self.replyWindow }
      switch rules.check(rest: rest, sinceLastWord: now - lastWordAt, sinceWake: now - wakeAt) {
      case .wait: break
      case .done: await finishQuestion()
      case .giveUp:
        NSLog("[Otto wake] gave up: nothing heard after the phrase")
        try? await restartWaiting()
        onGiveUp?()
      }
    default:
      break
    }
  }

  private func restartWaiting() async throws {
    state = .waiting
    lastHeard = ""
    try await beginSegment()
  }

  private func finishQuestion() async {
    finishing = true
    defer { finishing = false }
    feed.set(nil)
    state = .paused
    let wasManual = manual
    manual = false
    let start = clock.now
    let final = await speech.finish(timeout: .milliseconds(500))
    let found = phrase.find(in: final)?.rest
    var text = (byPhrase && !wasManual && phraseInSegment) ? (found ?? rest) : Self.join(carried, found ?? final)
    if text.trimmingCharacters(in: .whitespaces).isEmpty { text = rest }
    NSLog("[Otto wake] question done, %d chars", text.count)
    if interrupted, BargeIn.isStop(text) {
      try? await restartWaiting()
      onGiveUp?()
      return
    }
    let ms = StageTimer.ms(clock.now - start + (wasManual ? .zero : end.afterWords))
    let expectReply = await onQuestion?(text, ms) ?? false
    await resume(expectReply: expectReply)
  }

  /// Recognition ended on its own (long silence or an error).
  private func segmentEnded() {
    switch state {
    case .waiting:
      Task { try? await restartWaiting() }
    case .question where !finishing:
      // Usually the pause after "Hey Otto" (waiting for the chime). Keep the question open in a
      // new segment; the tick gives up if nothing comes.
      NSLog("[Otto wake] segment ended during question, rest %d chars, manual %d", rest.count, manual ? 1 : 0)
      if manual || rest.isEmpty || end.isNote(rest) {
        carried = rest
        Task { try? await beginSegment() }
      } else {
        Task { await finishQuestion() }
      }
    case .paused where overhearing:
      Task { try? await beginSegment() }
    default:
      break
    }
  }

  private func micProblem(_ problem: String?) {
    guard state != .off else { return }
    if let problem {
      speech.cancel()
      feed.set(nil)
      state = .down(problem)
    } else if state == .question, !finishing {
      NSLog("[Otto wake] mic restarted during question")
      carried = rest
      Task { try? await beginSegment() }
    } else if state == .waiting || { if case .down = state { true } else { false } }() {
      // Mic came back, maybe in a new format: start a fresh segment.
      Task {
        state = .paused
        do { try await restartWaiting() } catch { state = .down("\(error)") }
      }
    }
  }
}

extension WakeListener {
  static func join(_ a: String, _ b: String) -> String {
    [a, b].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
  }
}

/// Where the mic's buffers go right now; nil drops them. Called on the audio thread.
final class SinkSwitch: @unchecked Sendable {
  private var sink: (@Sendable (AVAudioPCMBuffer) -> Void)?
  private let lock = NSLock()

  func set(_ sink: (@Sendable (AVAudioPCMBuffer) -> Void)?) { lock.withLock { self.sink = sink } }

  func send(_ buffer: AVAudioPCMBuffer) {
    let sink = lock.withLock { self.sink }
    sink?(buffer)
  }
}
