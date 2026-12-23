import Foundation
import OttoCore
import Observation

/// One question at a time: listen, maybe take a photo, ask the Mac, speak the answer.
/// What was heard and answered is shown on screen and kept only until the next question.
@Observable
@MainActor
final class Conversation {
  enum Phase: Equatable { case idle, listening, thinking, speaking }

  private(set) var phase: Phase = .idle {
    didSet { if phase != oldValue { audio.setTurn(active: phase != .idle) } }
  }
  /// Listening without a button held (after the wake phrase, or in the reply window).
  private(set) var handsFree = false
  private(set) var heard = "" { didSet { done = nil } }
  private(set) var answer = ""
  private(set) var card: String?
  private(set) var note: String?
  /// What just succeeded after a yes, until the next question.
  private(set) var done: String?
  private(set) var photoInFlight = false
  private(set) var turns: [TurnMeasurement] = []
  /// Writes from the brain waiting for a yes, first one is being asked about.
  private(set) var pending: [Proposal] = []

  struct Proposal: Identifiable {
    let id = UUID()
    let replyId: String
    let index: Int
    let action: PhoneAction
    let lang: Lang
    let at: Date
  }

  struct Settings {
    let mode: DeviceMode
    let out: AudioOut
    let lang: Lang
  }

  /// "Hey Otto" listening, when it's on.
  let wake: WakeListener
  @ObservationIgnored private let audio: AudioService
  @ObservationIgnored private let speech: SpeechService
  @ObservationIgnored private let bridge: BridgeClient
  @ObservationIgnored private let settings: () -> Settings
  /// The flag asks for a larger photo, for small print.
  @ObservationIgnored private let capture: (Bool) async throws -> UploadImage
  @ObservationIgnored private let cameraOff: () -> Bool
  @ObservationIgnored private let setCamera: (Bool) -> Void

  @ObservationIgnored private var wanted = false
  @ObservationIgnored private var photo: Task<(UploadImage, Int)?, Never>?
  @ObservationIgnored private let clock = ContinuousClock()
  @ObservationIgnored private(set) var actions: PhoneActions!
  @ObservationIgnored let weather = WeatherService()
  /// The brain asked for another photo: the next question takes one even without a photo phrase.
  @ObservationIgnored private var photoNextUntil = Date.distantPast
  /// An older request is stale: the wearer moved on, so don't photograph an unrelated question.
  private static let photoRequestTTL: TimeInterval = 45
  private static let proposalTTL: TimeInterval = 120

  init(audio: AudioService, speech: SpeechService, bridge: BridgeClient,
       settings: @escaping () -> Settings, capture: @escaping (Bool) async throws -> UploadImage,
       cameraOff: @escaping () -> Bool, setCamera: @escaping (Bool) -> Void) {
    self.audio = audio
    self.speech = speech
    wake = WakeListener(audio: audio)
    self.bridge = bridge
    self.settings = settings
    self.capture = capture
    self.cameraOff = cameraOff
    self.setCamera = setCamera
    speech.onPartial = { [weak self] text in self?.partialHeard(text) }
    bridge.onApproval = { [weak self] approval in self?.readOut(approval) }
    actions = PhoneActions(onTimer: { [weak self] label in self?.timerDone(label) })
    wake.onWake = { [weak self] byPhrase in self?.woke(byPhrase: byPhrase) }
    wake.onPartial = { [weak self] text in self?.partialHeard(text) }
    wake.onGiveUp = { [weak self] in self?.gaveUp() }
    wake.onQuestion = { [weak self] text, ms in
      guard let self else { return false }
      await handle(text, sttMs: ms)
      return expectsReply
    }
  }

  // MARK: Wake word

  func setWake(on: Bool, phrase: String) async {
    if on {
      let s = settings()
      await wake.start(mode: s.mode, lang: s.lang, phrase: phrase)
    } else {
      wake.stop()
      if phase == .listening { phase = .idle }
    }
  }

  private func woke(byPhrase: Bool) {
    audio.stopSpeaking()
    if byPhrase {
      audio.chime()
      cancelPhoto()
      heard = ""
      answer = ""
      card = nil
      note = nil
    }
    handsFree = true
    phase = .listening
  }

  private func gaveUp() {
    guard phase == .listening else { return }
    cancelPhoto()
    heard = ""
    phase = .idle
  }

  /// Otto just asked something, so the next words are an answer and need no phrase.
  private var expectsReply: Bool {
    !pending.isEmpty || bridge.approval != nil || answer.trimmingCharacters(in: .whitespaces).hasSuffix("?")
  }

  // MARK: Push to talk

  func pressed() async {
    guard phase != .listening else { return }
    wanted = true
    let s = settings()
    audio.stopSpeaking()
    cancelPhoto()
    heard = ""
    answer = ""
    card = nil
    note = nil
    handsFree = false
    phase = .listening
    if wake.isOn {
      // The mic is already open: the wake listener takes the question until release.
      await wake.revive()
      if await wake.beginManual() {
        if !wanted { await released() }
        return
      }
      phase = .idle
      note = "The mic isn't available. Open Otto to bring it back."
      return
    }
    do {
      let sink = try await speech.start(lang: s.lang)
      try await audio.startListening(mode: s.mode, out: s.out, sink: sink)
    } catch {
      speech.cancel()
      audio.stopListening()
      phase = .idle
      note = "\(error)"
      return
    }
    if !wanted { await released() }
  }

  func released() async {
    wanted = false
    guard phase == .listening else { return }
    if wake.isOn {
      await wake.endManual()
      return
    }
    guard audio.isListening else { return }
    let start = clock.now
    audio.stopListening()
    let text = await speech.finish()
    await handle(text, sttMs: StageTimer.ms(clock.now - start))
  }

  /// Double press on the glasses' capture button: the first starts, the next sends.
  func toggle() async {
    if phase == .listening { await released() } else { await pressed() }
  }

  func ask(typed text: String) async {
    // An approval arrives while its question is still waiting, so answers are allowed then.
    guard phase == .idle || phase == .speaking || bridge.approval != nil else { return }
    audio.stopSpeaking()
    cancelPhoto()
    card = nil
    note = nil
    answer = ""
    wake.pause()
    await handle(text, sttMs: nil)
    await wake.resume(expectReply: expectsReply)
  }

  // MARK: Photo

  /// Starts the photo as soon as a partial transcript asks for one, so the slow
  /// glasses capture overlaps the rest of the question.
  private func partialHeard(_ text: String) {
    guard phase == .listening else { return }
    heard = text
    if PhotoIntent.needsPhoto(text) { startPhoto(detail: PhotoIntent.needsDetail(text)) }
  }

  private func startPhoto(detail: Bool) {
    guard photo == nil, !cameraOff() else { return }
    photoInFlight = true
    let start = clock.now
    let capture = self.capture
    photo = Task { [weak self] in
      do {
        let image = try await capture(detail)
        return (image, StageTimer.ms(ContinuousClock.now - start))
      } catch {
        if !(error is CancellationError) { self?.note = "Photo: \(error)" }
        return nil
      }
    }
  }

  private func cancelPhoto() {
    photo?.cancel()
    photo = nil
    photoInFlight = false
  }

  // MARK: Turn

  private func handle(_ raw: String, sttMs: Int?) async {
    let s = settings()
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    heard = text
    if !text.isEmpty { noteSendQuestion() }
    guard !text.isEmpty else {
      cancelPhoto()
      phase = .idle
      note = "Didn't catch that."
      return
    }

    // Handled on the phone, never sent to the Mac.
    if let command = CameraCommandParser.parse(text) {
      cancelPhoto()
      setCamera(command == .off)
      await say(command == .off ? Lines.cameraOff : Lines.cameraOn, s)
      return
    }
    dropStaleProposals()
    switch Confirmation(text, permissionOpen: bridge.approval != nil, writePending: !pending.isEmpty) {
    case .permission(let yn):
      guard let approval = bridge.approval else { break }
      cancelPhoto()
      bridge.answer(approval, allow: yn == .yes, via: .voice)
      await say(yn == .yes ? Lines.allowed : Lines.denied, s)
      return
    case .write(let yn):
      cancelPhoto()
      await decide(yes: yn == .yes)
      return
    case .none:
      break
    }
    // Moving on to a new question drops proposals nobody answered.
    if !pending.isEmpty {
      for p in pending { report(p, ok: false, "not confirmed") }
      pending = []
    }

    let turnStart = clock.now
    var stages: [String: Int] = [:]
    if let sttMs { stages["stt"] = sttMs }

    // Time and date: answered here at once, nothing goes to the Mac.
    if let clockQuestion = ClockIntent.parse(text) {
      cancelPhoto()
      card = nil
      let line = clockQuestion.answer(lang: s.lang)
      answer = line
      stages["tts"] = await say(line, lang: s.lang, s)
      turns.insert(TurnMeasurement(id: Wire.newId(), source: s.mode.rawValue, hasImage: false, outcome: "local",
                                   stages: stages, totalMs: StageTimer.ms(clock.now - turnStart) + (sttMs ?? 0)), at: 0)
      return
    }
    let wantsPhoto = Date() < photoNextUntil || PhotoIntent.needsPhoto(text)
    photoNextUntil = .distantPast
    if wantsPhoto { startPhoto(detail: PhotoIntent.needsDetail(text)) } else { cancelPhoto() }
    if wantsPhoto && cameraOff() { note = "Camera is off, so I asked without a photo." }
    phase = .thinking

    var image: WireImage?
    if let photo {
      let waitStart = clock.now
      let result = await photo.value
      stages["wait_photo"] = StageTimer.ms(clock.now - waitStart)
      if let result, !cameraOff() {
        image = WireImage(jpeg: result.0.jpeg, width: result.0.width, height: result.0.height)
        stages["capture"] = result.1
      }
      self.photo = nil
      photoInFlight = false
    }

    // The calendar goes along only when the question is about it.
    var agenda: [String]?
    if AgendaIntent.needsAgenda(text) {
      let agendaStart = clock.now
      agenda = await actions.agenda()
      stages["agenda"] = StageTimer.ms(clock.now - agendaStart)
    }

    // The forecast goes along only for weather questions (rough location, Open-Meteo).
    var weather: [String]?
    if WeatherIntent.needsWeather(text) {
      let weatherStart = clock.now
      weather = await self.weather.lines()
      stages["weather"] = StageTimer.ms(clock.now - weatherStart)
    }

    let id = Wire.newId()
    let message = AskMessage(id: id, text: text, lang: s.lang, image: image,
                             context: WireContext(source: s.mode == .glasses ? .glasses : .phone,
                                                  agenda: agenda, weather: weather),
                             timings: stages)
    var outcome = "ok"
    do {
      let reply = try await bridge.ask(message)
      stages["upload"] = reply.uploadMs
      stages["brain"] = reply.brainMs
      await micFree()
      answer = reply.reply.speak
      card = reply.reply.card
      noteSendQuestion(reply.reply)
      stages["tts"] = await say(reply.reply.speak, lang: reply.reply.lang, s)
      await take(reply.reply, s)
    } catch let error as BridgeError {
      outcome = error == .brainOffline ? "brain_offline" : "no_mac"
      await micFree()
      stages["tts"] = await offline(text, reason: error, s)
    } catch {
      outcome = "error"
      note = "\(error)"
      if phase == .thinking { phase = .idle }
    }
    let total = StageTimer.ms(clock.now - turnStart) + (sttMs ?? 0)
    turns.insert(TurnMeasurement(id: id, source: s.mode.rawValue, hasImage: image != nil, outcome: outcome,
                                 stages: stages, totalMs: total), at: 0)
    if turns.count > 50 { turns.removeLast() }
  }

  /// An older answer waits while the wearer is recording the next question, instead of talking
  /// over it. Capped at a little over the longest question, in case the mic never closes.
  private func micFree() async {
    for _ in 0..<400 where phase == .listening {
      try? await Task.sleep(for: .milliseconds(100))
    }
  }

  // MARK: Actions

  /// Runs what needs no yes, queues writes and asks about the first one.
  private func take(_ reply: Reply, _ s: Settings) async {
    guard let list = reply.actions, !list.isEmpty else { return }
    var problems: [String] = []
    for (i, raw) in list.enumerated() {
      let action: PhoneAction
      do { action = try PhoneAction.parse(raw) } catch {
        problems.append("\(raw.type): \(error)")
        bridge.report(ActionResultMessage(id: reply.id, actionIndex: i, ok: false, detail: "\(error)"))
        continue
      }
      if action.needsConfirm {
        pending.append(Proposal(replyId: reply.id, index: i, action: action, lang: reply.lang, at: Date()))
        continue
      }
      if case .photoRequest = action, !cameraOff() { photoNextUntil = Date() + Self.photoRequestTTL }
      do {
        let detail = try await actions.run(action)
        bridge.report(ActionResultMessage(id: reply.id, actionIndex: i, ok: true, detail: detail))
      } catch {
        problems.append("\(error)")
        bridge.report(ActionResultMessage(id: reply.id, actionIndex: i, ok: false, detail: "\(error)"))
      }
    }
    if !problems.isEmpty { note = problems.joined(separator: "\n") }
    await askAboutNext()
  }

  private func askAboutNext() async {
    guard let p = pending.first else { return }
    await say(p.action.readBack(p.lang), lang: p.lang, settings())
  }

  /// Something is waiting for a yes or no (a write from the brain or a permission).
  var awaitingYesNo: Bool { !pending.isEmpty || bridge.approval != nil || sendQuestion != nil }

  /// The language of the "Send it?" Otto just asked, while a nod can still answer it.
  private(set) var sendQuestion: Lang?
  @ObservationIgnored private var sendQuestionExpiry: Task<Void, Never>?

  private func noteSendQuestion(_ reply: Reply? = nil) {
    sendQuestionExpiry?.cancel()
    sendQuestion = reply.flatMap { SendQuestion.matches($0.speak) ? $0.lang : nil }
    guard sendQuestion != nil else { return }
    sendQuestionExpiry = Task { [weak self] in
      try? await Task.sleep(for: .seconds(30))
      if !Task.isCancelled { self?.sendQuestion = nil }
    }
  }

  /// A nod or head shake on the glasses: answers the permission first, then a write.
  func gesture(yes: Bool) async {
    let s = settings()
    if let approval = bridge.approval {
      wake.pause()
      bridge.answer(approval, allow: yes, via: .nod)
      await say(yes ? Lines.allowed : Lines.denied, s)
      await wake.resume(expectReply: expectsReply)
    } else if !pending.isEmpty {
      await decideTapped(yes: yes)
    } else if let lang = sendQuestion {
      noteSendQuestion()
      wake.pause()
      await handle(SendQuestion.answer(yes: yes, lang: lang), sttMs: nil)
      await wake.resume(expectReply: expectsReply)
    }
  }

  /// The Yes/No buttons.
  func decideTapped(yes: Bool) async {
    wake.pause()
    await decide(yes: yes)
    await wake.resume(expectReply: expectsReply)
  }

  /// A yes or no for the first proposal, by voice or by tap.
  private func decide(yes: Bool) async {
    dropStaleProposals()
    guard !pending.isEmpty else { return }
    let p = pending.removeFirst()
    let s = settings()
    audio.stopSpeaking()
    done = nil
    if yes {
      do {
        report(p, ok: true, try await actions.run(p.action))
        done = Lines.done[p.lang]
        await say(Lines.done, s)
      } catch {
        report(p, ok: false, "\(error)")
        note = "\(error)"
        await say(Lines.failed, s)
      }
    } else {
      report(p, ok: false, "declined")
      await say(Lines.skipped, s)
    }
    await askAboutNext()
  }

  private func dropStaleProposals() {
    let now = Date()
    pending.removeAll { p in
      guard now.timeIntervalSince(p.at) > Self.proposalTTL else { return false }
      report(p, ok: false, "expired")
      return true
    }
  }

  private func report(_ p: Proposal, ok: Bool, _ detail: String) {
    bridge.report(ActionResultMessage(id: p.replyId, actionIndex: p.index, ok: ok, detail: detail))
  }

  /// Timer notifications arrive here while the app is open; say it through the glasses or phone.
  private func timerDone(_ label: String?) {
    guard phase != .listening else { return }
    let s = settings()
    let line = Lines.timerDone(label, s.lang)
    Task { [audio] in _ = try? await audio.speak(line, lang: s.lang, mode: s.mode, out: s.out) }
  }

  /// No Mac: answer with the on-device model if there is one.
  private func offline(_ text: String, reason: BridgeError, _ s: Settings) async -> Int? {
    guard OfflineBrain.isAvailable else {
      note = reason.description
      return await say(Lines.noMac, s)
    }
    do {
      let reply = try await OfflineBrain.answer(text, lang: s.lang)
      answer = reply
      note = "Offline answer. \(reason.description)"
      return await say(reply, lang: s.lang, s)
    } catch {
      note = "\(reason.description) Offline model: \(error)"
      return await say(Lines.noMac, s)
    }
  }

  // MARK: Speaking

  /// A fixed line said by the phone itself, shown as Otto's answer too.
  @discardableResult
  private func say(_ line: [Lang: String], _ s: Settings) async -> Int? {
    let text = line[s.lang] ?? line[.en]!
    answer = text
    return await say(text, lang: s.lang, s)
  }

  @discardableResult
  private func say(_ text: String, lang: Lang, _ s: Settings) async -> Int? {
    phase = .speaking
    defer { if phase == .speaking { phase = .idle } }
    do { return try await audio.speak(text, lang: lang, mode: s.mode, out: s.out) } catch {
      note = "Speak: \(error)"
      return nil
    }
  }

  /// The approval arrives while its question is still waiting, so this speaks
  /// without touching `phase`; the turn ends when the reply comes.
  private func readOut(_ approval: Approval) {
    guard phase != .listening else { return }
    let s = settings()
    let line = Lines.approval(String((approval.email ?? approval.description).prefix(200)), s.lang)
    Task { [audio, wake] in
      _ = try? await audio.speak(line, lang: s.lang, mode: s.mode, out: s.out)
      // The turn is still waiting for this answer, so listen for it without the phrase.
      await wake.resume(expectReply: true)
    }
  }
}

enum Lines {
  private static func every(_ line: KeyPath<LanguagePack, String>) -> [Lang: String] {
    Dictionary(uniqueKeysWithValues: Lang.allCases.map { ($0, $0.pack[keyPath: line]) })
  }

  static let cameraOff = every(\.cameraOffLine)
  static let cameraOn = every(\.cameraOnLine)
  static let allowed = every(\.allowedLine)
  static let denied = every(\.deniedLine)
  static let noMac = every(\.noMacLine)
  static let done = every(\.doneLine)
  static let failed = every(\.failedLine)
  static let skipped = every(\.skippedLine)

  static func timerDone(_ label: String?, _ lang: Lang) -> String {
    label.map { lang.pack.namedTimerLine.replacing("{}", with: $0) } ?? lang.pack.timerLine
  }

  static func approval(_ what: String, _ lang: Lang) -> String {
    lang.pack.approvalLine.replacing("{}", with: what)
  }
}
