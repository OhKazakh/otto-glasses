import Foundation
import OttoCore
import MWDATCamera
import MWDATCore
import MWDATInputs
import Observation
import UIKit

@Observable
@MainActor
final class AppModel {
  let glasses: GlassesService
  let audio = AudioService()
  let speech = SpeechService()
  let bridge = BridgeClient()
  let gate = CameraGate()
  let battery = BatteryMeter()
  let spotify = SpotifyControl()
  @ObservationIgnored private let live = LiveStatus()
  @ObservationIgnored private var ticker: Task<Void, Never>?
  @ObservationIgnored private(set) var conversation: Conversation!
  @ObservationIgnored private let phoneCamera = PhoneCamera()

  var mode: DeviceMode { didSet { UserDefaults.standard.set(mode.rawValue, forKey: "otto.mode"); restartWake() } }
  var audioOut: AudioOut { didSet { UserDefaults.standard.set(audioOut.rawValue, forKey: "otto.audioOut") } }
  var lang: Lang { didSet { UserDefaults.standard.set(lang.rawValue, forKey: "otto.lang"); restartWake() } }
  /// "Hey Otto" listening. Keeps the mic open (and the app alive) while on.
  var wakeOn: Bool { didSet { UserDefaults.standard.set(wakeOn, forKey: "otto.wake"); restartWake() } }
  /// Extra phrase; the default "Hey Otto" (and its ru/ko forms) always works.
  var wakePhrase: String { didSet { UserDefaults.standard.set(wakePhrase, forKey: "otto.wakePhrase") } }
  /// Glasses mode: wake word on the iPhone's mic, so music on the glasses stays normal.
  var wakeOnPhoneMic: Bool {
    didSet {
      UserDefaults.standard.set(wakeOnPhoneMic, forKey: "otto.wakeOnPhoneMic")
      audio.wakeOnPhoneMic = wakeOnPhoneMic
      restartWake()
    }
  }
  /// Nod for yes, shake for no, while Otto waits for an answer (glasses only, DAT Motion beta).
  var nodOn: Bool { didSet { UserDefaults.standard.set(nodOn, forKey: "otto.nod"); updateNodWatch() } }
  var nodAxis: Int { didSet { UserDefaults.standard.set(nodAxis, forKey: "otto.nodAxis"); restartNodWatch() } }
  var shakeAxis: Int { didSet { UserDefaults.standard.set(shakeAxis, forKey: "otto.shakeAxis"); restartNodWatch() } }
  /// Last gesture seen, for the screen.
  private(set) var lastGesture: String?
  /// "Test nod" runs motion for a while with nothing waiting, to check the axes.
  private(set) var nodTestUntil: Date?
  var photoPath: GlassesPhotoPath = .photo
  var photoResolution: PhotoResolution = .medium
  /// Bigger sizes take minutes over Bluetooth and get shrunk to 720p anyway.
  static let resolutions: [PhotoResolution] = [.small, .medium]

  private(set) var cameraOff: Bool
  private(set) var isCapturing = false
  /// The last photo, in memory only. Never saved.
  private(set) var lastPhoto: UIImage?
  private(set) var lastUpload: UploadImage?
  private(set) var measurements: [PhotoMeasurement] = []
  var message: String?

  init(wearables: any WearablesInterface) {
    glasses = GlassesService(wearables: wearables)
    let d = UserDefaults.standard
    mode = DeviceMode(rawValue: d.string(forKey: "otto.mode") ?? "") ?? .glasses
    audioOut = AudioOut(rawValue: d.string(forKey: "otto.audioOut") ?? "") ?? .a2dp
    lang = Lang(rawValue: d.string(forKey: "otto.lang") ?? "") ?? .en
    wakeOn = d.bool(forKey: "otto.wake") && !WakeListener.lastStartCrashed
    if WakeListener.lastStartCrashed {
      d.set(false, forKey: WakeListener.startingKey)
      d.set(false, forKey: "otto.wake")
      message = "Wake word was turned off: opening the mic stopped the app last time."
    }
    wakePhrase = d.string(forKey: "otto.wakePhrase") ?? WakePhrase.defaultPhrase
    wakeOnPhoneMic = d.bool(forKey: "otto.wakeOnPhoneMic")
    nodOn = d.object(forKey: "otto.nod") as? Bool ?? true
    nodAxis = d.object(forKey: "otto.nodAxis") as? Int ?? 1
    shakeAxis = d.object(forKey: "otto.shakeAxis") as? Int ?? 0
    cameraOff = gate.isOff
    glasses.onCapturePress = { [weak self] press in self?.capturePressed(press) }
    audio.glassesName = { [weak glasses] in glasses?.deviceName }
    audio.onTurn = { [weak spotify] active in spotify?.turn(active: active) }
    audio.wakeOnPhoneMic = wakeOnPhoneMic
    conversation = Conversation(
      audio: audio, speech: speech, bridge: bridge,
      settings: { [unowned self] in .init(mode: mode, out: audioOut, lang: lang) },
      capture: { [unowned self] detail in try await capturePhoto(detail: detail) },
      cameraOff: { [unowned self] in cameraOff },
      setCamera: { [unowned self] off in setCamera(off: off) })
    if bridge.hasToken { bridge.connect() }
    // The wake word starts in becameActive(): iOS refuses to start the mic from the background
    // (prewarm, or a launch while the phone is locked).
    watchLive()
    ticker = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(60))
        self?.minuteTick()
      }
    }
  }

  // MARK: Nod to confirm

  /// Motion runs only while something waits for a yes or no.
  func updateNodWatch() {
    let testing = nodTestUntil.map { $0 > Date() } ?? false
    let want = (testing || nodOn && conversation.awaitingYesNo) && mode == .glasses
      && glasses.registration == .registered && glasses.hasActiveDevice
    if want && !glasses.watchingNods {
      Task {
        await glasses.startNodWatch(nodAxis: nodAxis, shakeAxis: shakeAxis) { [weak self] g in
          self?.gestured(g)
        }
      }
    } else if !want && glasses.watchingNods {
      glasses.stopNodWatch()
    }
  }

  private func restartNodWatch() {
    glasses.stopNodWatch()
    updateNodWatch()
  }

  func testNods() {
    nodTestUntil = Date().addingTimeInterval(30)
    updateNodWatch()
    Task {
      try? await Task.sleep(for: .seconds(31))
      nodTestUntil = nil
      updateNodWatch()
    }
  }

  private func gestured(_ g: HeadGestureDetector.Gesture) {
    lastGesture = "\(g == .nod ? "Nod (yes)" : "Shake (no)") at \(Date().formatted(date: .omitted, time: .standard))"
    // A nod also counts during the hands-free reply window; holding the button to talk doesn't.
    guard conversation.awaitingYesNo, conversation.phase != .listening || conversation.handsFree else { return }
    Task { await conversation.gesture(yes: g == .nod) }
  }

  // MARK: Live Activity and battery

  var liveProblem: String? { live.problem }

  /// Re-runs whenever anything the lock screen shows changes.
  private func watchLive() {
    withObservationTracking {
      _ = liveState()
      _ = conversation.awaitingYesNo
      _ = glasses.hasActiveDevice
    } onChange: { [weak self] in
      Task { @MainActor in
        guard let self else { return }
        self.updateNodWatch()
        self.followGlasses()
        await self.pushLive()
        self.watchLive()
      }
    }
    Task { await pushLive() }
  }

  func pushLive() async {
    conversation.actions.dropFinishedTimers()
    await live.show(liveState(), phoneOnly: mode == .phone)
  }

  private func minuteTick() {
    battery.sample()
    conversation.actions.dropFinishedTimers()
    Task { await pushLive() }
  }

  /// What the lock screen shows; nil when there's nothing worth a Live Activity.
  private func liveState() -> LiveStatus.State? {
    let talk = conversation!
    let now = Date()
    let timer = talk.actions.timers.first { $0.end > now }
    guard wakeOn && !waitingForGlasses || timer != nil else { return nil }
    let status: LiveStatus.State.Status = switch talk.phase {
    case .listening: .listening
    case .thinking: .thinking
    case .speaking: .speaking
    case .idle:
      switch talk.wake.state {
      case .down: .micDown
      case .off: .idle
      default: .waiting
      }
    }
    let line = (talk.card ?? talk.answer).trimmingCharacters(in: .whitespacesAndNewlines)
    return .init(status: status, line: line.isEmpty ? nil : String(line.prefix(120)),
                 timerEnd: timer?.end, timerLabel: timer?.label, cameraOff: cameraOff)
  }

  // MARK: Wake word

  /// In glasses mode Otto only listens while the glasses are connected.
  var waitingForGlasses: Bool { wakeOn && mode == .glasses && !glasses.hasActiveDevice }

  @ObservationIgnored private var hadGlasses = false
  @ObservationIgnored private var glassesGone: Task<Void, Never>?

  /// Stops listening when the glasses disconnect, and starts again when they're back.
  private func followGlasses() {
    guard glasses.hasActiveDevice != hadGlasses else { return }
    hadGlasses = glasses.hasActiveDevice
    glassesGone?.cancel()
    if waitingForGlasses {
      // A moment's drop shouldn't close the mic: iOS may not let it reopen from the background.
      glassesGone = Task { [weak self] in
        try? await Task.sleep(for: .seconds(5))
        guard !Task.isCancelled, let self, waitingForGlasses else { return }
        restartWake()
      }
    } else if wakeOn, conversation.wake.state == .off, UIApplication.shared.applicationState != .background {
      restartWake()
    }
  }

  /// The app came to the front: start (or restart) the wake word if it should be on, and show
  /// the Live Activity. Both can only start from the front.
  func becameActive() {
    switch conversation.wake.state {
    case .off where wakeOn: restartWake()
    case .down: reopenMic()
    case .waiting where !audio.micRunning: reopenMic()
    default: break
    }
    conversation.weather.refresh()
    Task { await pushLive() }
  }

  /// Right after music stops the glasses mic can take a moment, so try a few times.
  private func reopenMic() {
    restartWake()
    Task { [weak self] in
      for _ in 0..<2 {
        try? await Task.sleep(for: .seconds(2))
        guard let self, UIApplication.shared.applicationState == .active,
              case .down = conversation.wake.state else { return }
        restartWake()
      }
    }
  }

  func restartWake() {
    battery.set(setup: "\(mode.label), wake \(wakeOn ? "on" : "off")")
    guard let conversation else { return }
    let on = wakeOn && !waitingForGlasses, phrase = wakePhrase
    Task { await conversation.setWake(on: on, phrase: phrase) }
  }

  // MARK: Camera off / on

  func setCamera(off: Bool) {
    gate.set(off: off)
    cameraOff = off
    if off {
      glasses.releaseCamera()
      lastPhoto = nil
      lastUpload = nil
    }
  }

  /// Voice path for later phases; works on any recognized utterance.
  @discardableResult
  func handleCameraCommand(_ utterance: String) -> Bool {
    guard let cmd = CameraCommandParser.parse(utterance) else { return false }
    setCamera(off: cmd == .off)
    return true
  }

  // MARK: Photo

  func takePhoto() async {
    guard !isCapturing else { return }
    message = nil
    do { try gate.check() } catch {
      message = error.description
      return
    }
    isCapturing = true
    defer { isCapturing = false }
    do {
      _ = try await capturePhoto()
    } catch is CaptureBlocked {
      return
    } catch {
      message = "\(error)"
    }
  }

  /// A photo for a question: camera-off checked before and after, shrunk to ≤720p (larger for small print), in memory only.
  func capturePhoto(detail: Bool = false) async throws -> UploadImage {
    try gate.check()
    let (upload, m) = try await capture(detail: detail)
    lastUpload = upload
    lastPhoto = UIImage(data: upload.jpeg)
    measurements.insert(m, at: 0)
    if measurements.count > 30 { measurements.removeLast() }
    return upload
  }

  private func capture(detail: Bool = false) async throws -> (UploadImage, PhotoMeasurement) {
    let source: String, path: String, warm: Bool
    var timer: StageTimer
    let raw: Data
    switch mode {
    case .glasses:
      let resolution = detail ? .large : photoResolution
      let shot = try await glasses.takePhoto(path: photoPath, resolution: resolution)
      let label = shot.path == .photo ? "photo-\(resolution.rawValue)" : shot.path.rawValue
      (raw, timer, warm, source, path) = (shot.data, shot.timer, shot.warm, "glasses", label)
    case .phone:
      let shot = try await phoneCamera.takePhoto()
      (raw, timer, warm, source, path) = (shot.data, shot.timer, false, "phone", "phone")
    }
    // "Camera off" may have been said while the capture was in flight.
    try gate.check()
    let upload = try ImageShrinker.prepare(raw, detail: detail)
    timer.mark("shrink")
    let m = PhotoMeasurement(source: source, path: path, warm: warm, stages: timer.timings,
                             totalMs: timer.stages.filter { !Self.notes.contains($0.name) }.map(\.ms).reduce(0, +),
                             bytes: upload.jpeg.count, width: upload.width, height: upload.height)
    return (upload, m)
  }

  /// Timer entries that are counts, not durations.
  private static let notes: Set = ["retries", "raw_kb"]

  func clearMeasurements() { measurements = [] }

  /// CSV of the photo timings, for pasting into docs/latency.md.
  var measurementsCSV: String {
    let stageNames = ["session", "camera_start", "stream_start", "exposure", "capture", "shrink", "retries", "raw_kb"]
    var rows = ["source,path,warm,total_ms," + stageNames.joined(separator: ",") + ",bytes,width,height"]
    for m in measurements.reversed() {
      let stages = stageNames.map { m.stages[$0].map(String.init) ?? "" }.joined(separator: ",")
      rows.append("\(m.source),\(m.path),\(m.warm),\(m.totalMs),\(stages),\(m.bytes),\(m.width),\(m.height)")
    }
    return rows.joined(separator: "\n")
  }

  // MARK: Glasses capture button

  /// Only the double press calls Otto; a short press and a hold stay photo and video.
  private func capturePressed(_ press: CapturePressType) {
    guard case .doublePress = press else { return }
    Task { await conversation.toggle() }
  }
}
