@preconcurrency import AVFoundation
import OttoCore
import Observation

/// Audio routing, speech output and the mic.
///
/// Glasses mode: output is A2DP (good quality) by default. Listening needs the
/// glasses mic, which is HFP, and while HFP is open all glasses output is call
/// quality. Phone mode: built-in mic and speaker, glasses ignored.
///
/// With the wake word off, other apps' audio is lowered for a turn. With it on,
/// music keeps its volume beside the iPhone's mic and pauses Otto beside the glasses'.
@Observable
@MainActor
final class AudioService {
  private(set) var routeText = ""
  private(set) var inputText = ""
  private(set) var isListening = false
  private(set) var level: Float = 0
  private(set) var lastSpeak: String?
  var lastError: String?

  @ObservationIgnored private let speaker = Speaker()
  @ObservationIgnored private var engine: AVAudioEngine?
  @ObservationIgnored private var routeObserver: (any NSObjectProtocol)?
  @ObservationIgnored private var observers: [any NSObjectProtocol] = []
  /// Wake mode: the mic stays open in one long session, and replies use the same session.
  private(set) var isContinuous = false
  @ObservationIgnored private var continuous: (mode: DeviceMode, sink: @Sendable (AVAudioPCMBuffer) -> Void)?
  @ObservationIgnored private var chimePlayer: AVAudioPlayerNode?
  @ObservationIgnored private var engineObserver: (any NSObjectProtocol)?
  /// Told when the continuous mic stops for good or comes back (nil = running).
  @ObservationIgnored var onContinuousProblem: ((String?) -> Void)?
  /// Glasses mode: listen for the phrase with the iPhone's mic and never open the glasses'
  /// call channel, so music on them stays full quality and keeps playing.
  @ObservationIgnored var wakeOnPhoneMic = false
  /// A question is being heard, thought about or answered.
  @ObservationIgnored private var turnActive = false
  @ObservationIgnored private var release: Task<Void, Never>?
  /// Told when a turn starts, and when it's over and Otto has stopped talking.
  @ObservationIgnored var onTurn: ((Bool) -> Void)?
  /// The glasses' name from DAT, to find their mic among other Bluetooth headsets.
  @ObservationIgnored var glassesName: (@MainActor () -> String?)?

  /// Longest a single question can be.
  static let maxSeconds = 30.0

  init() {
    routeObserver = NotificationCenter.default.addObserver(
      forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
    ) { [weak self] note in
      let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
      Task { @MainActor in self?.routeChanged(reason) }
    }
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
      let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
      Task { @MainActor in self?.interrupted(began: type == .began) }
    })
    observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
      Task { @MainActor in self?.restartContinuous(why: "audio services reset") }
    })
    refreshRoute()
    NaturalVoice.shared.prewarm()
  }

  // MARK: Routing

  enum Purpose { case speak, listen }

  /// Sets the session for the mode; returns how long the switch took (ms).
  @discardableResult
  func configure(mode: DeviceMode, out: AudioOut, purpose: Purpose, duck: Bool = false) throws -> Int {
    let clock = ContinuousClock()
    let start = clock.now
    let s = AVAudioSession.sharedInstance()
    let extra: AVAudioSession.CategoryOptions = duck ? .duckOthers : []
    let phoneMic = mode == .glasses && purpose == .listen && wakeOnPhoneMic
    switch (mode, purpose, out) {
    case (.glasses, .speak, .a2dp):
      try s.setCategory(.playback, mode: .spokenAudio, options: extra)
    case (.glasses, .listen, _) where phoneMic:
      try s.setCategory(.playAndRecord, mode: .default, options: Self.sharedMicOptions.union(extra))
    case (.glasses, _, _):
      try s.setCategory(.playAndRecord, mode: .default, options: extra.union(.allowBluetoothHFP))
    case (.phone, _, _):
      try s.setCategory(.playAndRecord, mode: .default, options: extra.union([.defaultToSpeaker, .allowBluetoothA2DP]))
    }
    try s.setActive(true)
    if purpose == .listen || (mode == .glasses && out == .hfp) || mode == .phone {
      if let input = try pickInput(s, mode: phoneMic ? .phone : mode) {
        try s.setPreferredInput(input)
      } else if mode == .glasses && purpose == .listen && !phoneMic {
        throw GlassesError("The glasses mic isn't available. Are the glasses connected to this phone over Bluetooth?")
      }
    }
    refreshRoute()
    return StageTimer.ms(clock.now - start)
  }

  /// Glasses: the HFP mic that is the glasses (not AirPods). Phone: the built-in mic.
  private func pickInput(_ s: AVAudioSession, mode: DeviceMode) throws -> AVAudioSessionPortDescription? {
    let inputs = s.availableInputs ?? []
    guard mode == .glasses else { return inputs.first { $0.portType == .builtInMic } }
    let hfp = inputs.filter { $0.portType == .bluetoothHFP }
    if hfp.isEmpty { return nil }
    guard let i = MicPicker.pick(hfp.map(\.portName), glassesName: glassesName?()) else {
      throw GlassesError("Several Bluetooth mics (\(hfp.map(\.portName).joined(separator: ", "))); can't tell which is the glasses. Disconnect the others.")
    }
    return hfp[i]
  }

  func refreshRoute() {
    let route = AVAudioSession.sharedInstance().currentRoute
    routeText = route.outputs.map { "\($0.portName) (\(Self.short($0.portType)))" }.joined(separator: ", ")
    inputText = route.inputs.map { "\($0.portName) (\(Self.short($0.portType)))" }.joined(separator: ", ")
  }

  private static func short(_ port: AVAudioSession.Port) -> String {
    switch port {
    case .bluetoothA2DP: "A2DP"
    case .bluetoothHFP: "HFP"
    case .bluetoothLE: "BLE"
    case .builtInSpeaker: "speaker"
    case .builtInReceiver: "receiver"
    case .builtInMic: "phone mic"
    case .headphones: "headphones"
    default: port.rawValue
    }
  }

  // MARK: Speech out

  func speakTest(lang: Lang, mode: DeviceMode, out: AudioOut) async {
    do {
      let ms = try await speak(lang.testSentence, lang: lang, mode: mode, out: out)
      let voice = NaturalVoice.shared.isSpeaking ? "Otto's voice" : "Apple voice"
      lastSpeak = "\(voice) started after \(ms) ms (incl. route switch), via \(routeText)"
    } catch {
      lastError = "Speak: \(error.localizedDescription)"
    }
  }

  /// Speaks `text`; returns ms until the voice actually started (route switch included).
  @discardableResult
  func speak(_ text: String, lang: Lang, mode: DeviceMode, out: AudioOut) async throws -> Int {
    saying = text
    let clock = ContinuousClock()
    let start = clock.now
    // In wake mode the session already plays and records; switching to A2DP would close the mic.
    if !isContinuous { try configure(mode: mode, out: out, purpose: .speak, duck: true) }
    _ = await speaker.speak(text, locale: lang.voiceLocale)
    // Said outside a turn (a timer): let the music back up afterwards.
    if !turnActive { releaseWhenSilent() }
    return StageTimer.ms(clock.now - start)
  }

  func stopSpeaking() { speaker.stop() }
  var isSpeaking: Bool { speaker.isSpeaking }
  /// The line being (or last) spoken, so the wake listener can tell it from the wearer.
  private(set) var saying = ""

  /// Returns once the speaker has finished (plus a short tail, so the mic doesn't catch the end).
  func waitUntilSilent() async {
    while speaker.isSpeaking { try? await Task.sleep(for: .milliseconds(100)) }
    try? await Task.sleep(for: .milliseconds(250))
  }

  // MARK: Mic

  /// Opens the mic for the mode and sends every buffer to `sink` (on the audio thread).
  /// Nothing is recorded or kept here.
  func startListening(mode: DeviceMode, out: AudioOut,
                      sink: @escaping @Sendable (AVAudioPCMBuffer) -> Void) async throws {
    guard !isListening, !isContinuous else { return }
    guard await AVAudioApplication.requestRecordPermission() else {
      throw GlassesError("Allow the microphone for Otto in Settings.")
    }
    speaker.stop()
    try configure(mode: mode, out: out, purpose: .listen, duck: true)
    let engine = AVAudioEngine()
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0 else { throw GlassesError("No microphone input.") }
    input.installTap(onBus: 0, bufferSize: 1024, format: format,
                     block: Self.tap(maxFrames: AVAudioFramePosition(format.sampleRate * Self.maxSeconds), sink: sink) { [weak self] rms in
                       Task { @MainActor in self?.level = rms }
                     })
    try engine.start()
    self.engine = engine
    isListening = true
  }

  func stopListening() {
    guard !isContinuous else { return }
    engine?.inputNode.removeTap(onBus: 0)
    engine?.stop()
    engine = nil
    isListening = false
    level = 0
  }

  // MARK: Other apps' audio

  /// With the wake word off, music is lowered for a turn and comes back once Otto has
  /// stopped talking. With the wake mic open the session is never changed: adding the
  /// lowering there was refused from the background, or stopped the music and muted Otto.
  func setTurn(active: Bool) {
    turnActive = active
    release?.cancel()
    if active { onTurn?(true) } else { releaseWhenSilent() }
  }

  private func releaseWhenSilent() {
    release?.cancel()
    release = Task { [weak self] in
      var quiet = 0
      while quiet < 6 {
        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        guard let self, !turnActive else { return }
        quiet = speaker.isSpeaking ? 0 : quiet + 1
      }
      self?.releaseSession()
      self?.onTurn?(false)
    }
  }

  /// Deactivating is what brings paused or lowered music back.
  private func releaseSession() {
    guard !isContinuous, !isListening else { return }
    do { try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    catch { NSLog("[Otto audio] release failed: %@", "\(error)") }
  }

  // MARK: Continuous mic (wake mode)

  /// Opens the mic until `stopContinuous`, with no length cap. Keeps the app alive
  /// in the background (audio background mode). Survives calls, Siri and route changes.
  func startContinuous(mode: DeviceMode, sink: @escaping @Sendable (AVAudioPCMBuffer) -> Void) async throws {
    guard await AVAudioApplication.requestRecordPermission() else {
      throw GlassesError("Allow the microphone for Otto in Settings.")
    }
    stopListening()
    stopContinuous()
    continuous = (mode, sink)
    isContinuous = true
    try startEngine()
  }

  func stopContinuous() {
    guard isContinuous else { return }
    continuous = nil
    isContinuous = false
    tearDownEngine()
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }

  private func startEngine() throws {
    guard let c = continuous else { return }
    tearDownEngine()
    if sharesMic(c.mode) {
      try configureSharedMic()
    } else {
      // .hfp: the glasses mic only works over HFP, so replies go that way too.
      try configure(mode: c.mode, out: .hfp, purpose: .listen)
    }
    let engine = AVAudioEngine()
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0 else { throw GlassesError("No microphone input.") }
    input.installTap(onBus: 0, bufferSize: 1024, format: format,
                     block: Self.tap(maxFrames: .max, sink: c.sink) { [weak self] rms in
                       Task { @MainActor in self?.level = rms }
                     })
    let player = AVAudioPlayerNode()
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: Self.chimeFormat)
    engineObserver = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in self?.restartContinuous(why: "audio route changed") }
    }
    try engine.start()
    // Start the chime player now (it plays silence until a chime is scheduled), so the first
    // chime doesn't change the engine's setup in the middle of a question.
    player.play()
    self.engine = engine
    chimePlayer = player
    isListening = true
    let route = AVAudioSession.sharedInstance().currentRoute
    NSLog("[Otto audio] mic open: in %@, out %@", route.inputs.map(\.portName).joined(separator: ","),
          route.outputs.map { "\($0.portName) \(Self.short($0.portType))" }.joined(separator: ","))
    onContinuousProblem?(nil)
  }

  /// Music can keep playing beside the iPhone's own mic, not beside the glasses' mic.
  private func sharesMic(_ mode: DeviceMode) -> Bool { mode == .phone || wakeOnPhoneMic }

  private static let sharedMicOptions: AVAudioSession.CategoryOptions = [.mixWithOthers, .allowBluetoothA2DP, .defaultToSpeaker]

  /// Shares audio with other apps; output to headphones or glasses over A2DP, input from the iPhone.
  private func configureSharedMic() throws {
    let s = AVAudioSession.sharedInstance()
    let options = Self.sharedMicOptions
    // Only set on a change: iOS can refuse this from the background.
    if s.category != .playAndRecord || s.categoryOptions != options {
      try s.setCategory(.playAndRecord, mode: .default, options: options)
    }
    try s.setActive(true)
    if let mic = try pickInput(s, mode: .phone) { try s.setPreferredInput(mic) }
    refreshRoute()
  }

  private func tearDownEngine() {
    if let engineObserver { NotificationCenter.default.removeObserver(engineObserver) }
    engineObserver = nil
    if let engine {
      engine.inputNode.removeTap(onBus: 0)
      engine.stop()
    }
    engine = nil
    chimePlayer = nil
    isListening = false
    level = 0
  }

  /// False when iOS stopped the continuous mic without telling us.
  var micRunning: Bool { engine?.isRunning == true }

  /// Tries to bring the continuous mic back; if it can't, reports why and waits for the next route change.
  func restartContinuous(why: String) {
    guard isContinuous else { return }
    do { try startEngine() } catch {
      tearDownEngine()
      onContinuousProblem?("Mic stopped (\(why)): \(error.localizedDescription)")
    }
  }

  private func interrupted(began: Bool) {
    guard isContinuous else { return }
    if began {
      tearDownEngine()
      onContinuousProblem?("Mic paused by a call or another app.")
    } else {
      restartContinuous(why: "after interruption")
    }
  }

  private func routeChanged(_ reason: AVAudioSession.RouteChangeReason?) {
    refreshRoute()
    // A headset (the glasses) came back while the mic was down.
    if isContinuous, engine == nil, reason == .newDeviceAvailable { restartContinuous(why: "new device") }
  }

  /// A short two-note chime through whatever the session plays to (glasses or phone).
  func chime() {
    guard let player = chimePlayer, let engine, engine.isRunning else { return }
    player.scheduleBuffer(Self.chimeBuffer, at: nil)
    player.play()
  }

  private static let chimeFormat = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
  private static let chimeBuffer: AVAudioPCMBuffer = {
    let rate = 44100.0
    let notes: [(Double, Double)] = [(880, 0.07), (1320, 0.09)]
    let frames = AVAudioFrameCount(notes.reduce(0) { $0 + $1.1 } * rate)
    let buf = AVAudioPCMBuffer(pcmFormat: chimeFormat, frameCapacity: frames)!
    buf.frameLength = frames
    let data = buf.floatChannelData![0]
    var i = 0
    for (freq, len) in notes {
      let n = Int(len * rate)
      for k in 0..<n {
        let fade = min(1, Double(k) / 200, Double(n - k) / 400)
        data[i] = Float(sin(2 * .pi * freq * Double(k) / rate) * 0.25 * fade)
        i += 1
      }
    }
    return buf
  }()

  /// Built outside the main actor: the tap runs on the audio thread, and a closure
  /// written inside a @MainActor method would trap there.
  private nonisolated static func tap(
    maxFrames: AVAudioFramePosition, sink: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
    level: @escaping @Sendable (Float) -> Void
  ) -> AVAudioNodeTapBlock {
    let counter = FrameCounter()
    return { buffer, _ in
      guard counter.add(AVAudioFramePosition(buffer.frameLength)) <= maxFrames else { return }
      sink(buffer)
      level(buffer.rms)
    }
  }
}

private final class FrameCounter: @unchecked Sendable {
  private var total: AVAudioFramePosition = 0
  private let lock = NSLock()
  func add(_ n: AVAudioFramePosition) -> AVAudioFramePosition { lock.withLock { total += n; return total } }
}

private extension AVAudioPCMBuffer {
  var rms: Float {
    guard let data = floatChannelData?[0], frameLength > 0 else { return 0 }
    var sum: Float = 0
    for i in 0..<Int(frameLength) { sum += data[i] * data[i] }
    return min(1, (sum / Float(frameLength)).squareRoot() * 4)
  }
}

/// On-device TTS through the app's audio session.
final class Speaker: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
  private let synth = AVSpeechSynthesizer()
  private var started: CheckedContinuation<Void, Never>?

  override init() {
    super.init()
    synth.delegate = self
    synth.usesApplicationAudioSession = true
  }

  /// Returns milliseconds until speech actually started.
  @MainActor
  func speak(_ text: String, locale: String) async -> Int {
    let clock = ContinuousClock()
    let begin = clock.now
    synth.stopSpeaking(at: .immediate)
    if let lang = Lang.allCases.first(where: { $0.voiceLocale == locale }),
       await NaturalVoice.shared.speak(text, lang: lang) {
      return StageTimer.ms(clock.now - begin)
    }
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = Self.bestVoice(locale)
    await withCheckedContinuation { cont in
      started?.resume() // an earlier line that never started would wait for ever
      started = cont
      synth.speak(utterance)
    }
    return StageTimer.ms(clock.now - begin)
  }

  @MainActor
  func stop() {
    NaturalVoice.shared.stop()
    synth.stopSpeaking(at: .immediate)
  }

  @MainActor
  var isSpeaking: Bool { synth.isSpeaking || NaturalVoice.shared.isSpeaking }

  /// The voice picked in settings, else a premium or enhanced one if downloaded, else the default.
  static func bestVoice(_ locale: String) -> AVSpeechSynthesisVoice? {
    if let id = UserDefaults.standard.string(forKey: voiceKey(locale)),
       let picked = AVSpeechSynthesisVoice(identifier: id) { return picked }
    let voices = voices(locale)
    return voices.first { $0.quality != .default } ?? AVSpeechSynthesisVoice(language: locale)
  }

  static func voiceKey(_ locale: String) -> String { "otto.voice.\(locale)" }

  /// Voices installed for the language, best quality first. Siri voices aren't offered to apps.
  static func voices(_ locale: String) -> [AVSpeechSynthesisVoice] {
    AVSpeechSynthesisVoice.speechVoices()
      .filter { $0.language == locale && !$0.voiceTraits.contains(.isNoveltyVoice) }
      .sorted { ($0.quality.rawValue, $1.name) > ($1.quality.rawValue, $0.name) }
  }

  static func label(_ v: AVSpeechSynthesisVoice) -> String {
    switch v.quality {
    case .premium: "\(v.name) (Premium)"
    case .enhanced: "\(v.name) (Enhanced)"
    default: v.name
    }
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
    resumeStarted()
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    resumeStarted()
  }

  private func resumeStarted() {
    Task { @MainActor in
      self.started?.resume()
      self.started = nil
    }
  }
}
