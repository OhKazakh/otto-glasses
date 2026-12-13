import Foundation
import OttoCore
import MWDATCamera
import MWDATCore
import MWDATInputs
import MWDATMotion
import Observation

struct GlassesError: Error, CustomStringConvertible {
  let description: String
  init(_ text: String) { description = text }
}

/// Talks to the glasses through DAT: registration, a device session opened on demand,
/// camera only for the moment a photo is taken, and the capture button as an input.
///
/// While a session is open the glasses keep the touchpad for themselves (tap pauses
/// the session, tap and hold stops it), so music controls stop working. That's why
/// the session closes after `idleTimeout` and is never reopened behind the wearer's back.
@Observable
@MainActor
final class GlassesService {
  private(set) var registration: RegistrationState
  private(set) var deviceName: String?
  private(set) var hasActiveDevice = false
  private(set) var batteryLevel: Int?
  private(set) var charging = false
  private(set) var donState: DonState = .unknown
  private(set) var wear = GlassesService.savedWear()
  private(set) var sessionState: DeviceSessionState = .idle
  private(set) var cameraPermission: PermissionStatus?
  private(set) var inputsState: InputsState = .inactive
  private(set) var photoProgress: Double?
  private(set) var needsGlassesAppUpdate = false
  private(set) var needsFirmwareUpdate = false
  /// Motion is streaming for nod / shake.
  private(set) var watchingNods = false
  /// The last swing the detector saw, to find out which axis is which on the device.
  private(set) var lastSwing: HeadGestureDetector.Swing?
  var lastError: String?

  static let idleTimeout: Duration = .seconds(60)

  /// Capture button presses (short press, hold, double press).
  @ObservationIgnored var onCapturePress: ((CapturePressType) -> Void)?

  @ObservationIgnored private let wearables: any WearablesInterface
  @ObservationIgnored private let selector: AutoDeviceSelector
  @ObservationIgnored private var session: DeviceSession?
  @ObservationIgnored private var camera: MWDATCamera.Camera?
  @ObservationIgnored private var inputs: Inputs?
  @ObservationIgnored private var inputsTasks: [Task<Void, Never>] = []
  @ObservationIgnored private var sessionTasks: [Task<Void, Never>] = []
  @ObservationIgnored private var tasks: [Task<Void, Never>] = []
  @ObservationIgnored private let waiter = PhotoWaiter()
  @ObservationIgnored private var deviceStateToken: (any AnyListenerToken)?
  private static let wearKey = "otto.wear"
  @ObservationIgnored private var idleStop: Task<Void, Never>?
  @ObservationIgnored private var motionTask: Task<Void, Never>?
  @ObservationIgnored private var motion: Motion?

  init(wearables: any WearablesInterface) {
    self.wearables = wearables
    self.selector = AutoDeviceSelector(wearables: wearables)
    self.registration = wearables.registrationState
    tasks.append(Task { [weak self] in
      for await state in wearables.registrationStateStream() {
        self?.registration = state
      }
    })
    tasks.append(Task { [weak self, selector] in
      for await id in selector.activeDeviceStream() {
        guard let self else { return }
        self.hasActiveDevice = id != nil
        let device = id.flatMap { wearables.deviceForIdentifier($0) }
        self.deviceName = device?.nameOrId()
        self.needsFirmwareUpdate = device?.compatibility() == .deviceUpdateRequired
        self.watch(device)
      }
    })
    tasks.append(Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(30))
        self?.sampleWear()
      }
    })
  }

  // MARK: Battery and wear

  private func watch(_ device: Device?) {
    if let old = deviceStateToken { Task { await old.cancel() } }
    deviceStateToken = device?.addDeviceStateListener { state in
      Task { @MainActor [weak self] in
        self?.update(battery: state.batteryLevel, charging: state.chargingState,
                     don: state.linkState == .connected ? state.donState : .unknown)
      }
    }
    let connected = device?.linkState == .connected
    update(battery: device?.batteryLevel, charging: device?.chargingState ?? .unknown,
           don: connected ? device?.donState ?? .unknown : .unknown)
  }

  private func update(battery: Int?, charging state: ChargingState, don: DonState) {
    batteryLevel = battery
    charging = state == .charging
    donState = don
    sampleWear()
  }

  private func sampleWear() {
    wear.sample(worn: donState == .donned, at: Date())
    UserDefaults.standard.set(try? JSONEncoder().encode(wear), forKey: Self.wearKey)
  }

  private static func savedWear() -> WearTime {
    UserDefaults.standard.data(forKey: wearKey)
      .flatMap { try? JSONDecoder().decode(WearTime.self, from: $0) } ?? WearTime()
  }

  // MARK: Registration

  func register() async {
    do { try await wearables.startRegistration() } catch { lastError = "\(error)" }
  }

  func unregister() async {
    stopSession()
    do { try await wearables.startUnregistration() } catch { lastError = "\(error)" }
  }

  /// Meta AI calls back into the app with a `otto://` URL.
  func handle(url: URL) async {
    guard URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
      .contains(where: { $0.name == "metaWearablesAction" }) == true else { return }
    do { _ = try await wearables.handleUrl(url) } catch { lastError = "\(error)" }
  }

  func openGlassesAppUpdate() async {
    do { try await wearables.openDATGlassesAppUpdate() } catch { lastError = "\(error)" }
  }

  func openFirmwareUpdate() async {
    do { try await wearables.openFirmwareUpdate() } catch { lastError = "\(error)" }
  }

  // MARK: Permission

  func refreshCameraPermission() async {
    guard registration == .registered else { return }
    cameraPermission = try? await wearables.checkPermissionStatus(.camera)
  }

  /// Opens the Meta AI app so the wearer can allow the camera.
  func requestCameraPermission() async {
    do { cameraPermission = try await wearables.requestPermission(.camera) } catch { lastError = "\(error)" }
  }

  // MARK: Session

  var isSessionLive: Bool { sessionState == .started || sessionState == .paused }

  /// Closes the session after a quiet minute, so the touchpad goes back to normal.
  private func scheduleIdleStop() {
    idleStop?.cancel()
    idleStop = Task { [weak self] in
      try? await Task.sleep(for: Self.idleTimeout)
      guard !Task.isCancelled, let self, self.camera == nil, !self.watchingNods else { return }
      self.stopSession()
    }
  }

  /// Returns once a session is started, creating one if needed.
  func ensureSession() async throws {
    try await openSession()
    scheduleIdleStop()
  }

  private func openSession() async throws {
    if let session {
      switch session.state {
      case .started: return
      case .paused:
        let (states, token) = stream(session.statePublisher)
        session.resume()
        try await waitFor(states, timeout: .seconds(10), what: "the session to resume") { $0 == .started }
        await token.cancel()
        return
      case .starting:
        let (states, token) = stream(session.statePublisher)
        if session.state != .started {
          try await waitFor(states, timeout: .seconds(15), what: "the session to start",
                            failure: { $0 == .stopped ? GlassesError("The session stopped.") : nil }) { $0 == .started }
        }
        await token.cancel()
        return
      default:
        self.session = nil
      }
    }
    guard registration == .registered else { throw GlassesError("Connect the glasses to Otto first.") }
    guard hasActiveDevice else { throw GlassesError("No glasses found. Put them on and open the hinges.") }

    let newSession: DeviceSession
    do { newSession = try wearables.createSession(deviceSelector: selector) } catch { throw sessionError(error) }
    session = newSession
    let states = newSession.stateStream()
    let errors = newSession.errorStream()
    observe(newSession, errors: errors)
    sessionState = .starting
    do { try newSession.start() } catch {
      session = nil
      sessionState = .idle
      throw sessionError(error)
    }
    try await waitFor(states, timeout: .seconds(15), what: "the glasses session",
                      failure: { $0 == .stopped ? GlassesError("The glasses ended the session.") : nil }) { $0 == .started }
    await refreshCameraPermission()
    attachInputs()
  }

  func stopSession() {
    stopNodWatch()
    idleStop?.cancel()
    idleStop = nil
    camera?.stop()
    camera = nil
    inputsTasks.forEach { $0.cancel() }
    inputs = nil
    session?.stop()
  }

  private func observe(_ session: DeviceSession, errors: AsyncStream<DeviceSessionError>) {
    let states = session.stateStream()
    sessionTasks.forEach { $0.cancel() }
    sessionTasks = [
      Task { [weak self] in
        for await state in states {
          guard let self, self.session === session else { return }
          self.sessionState = state
          if state == .stopped {
            self.sessionStopped()
            return
          }
        }
      },
      Task { [weak self] in
        for await error in errors {
          guard let self else { return }
          if error == .datAppOnTheGlassesUpdateRequired { self.needsGlassesAppUpdate = true }
          self.lastError = error.description
        }
      },
    ]
  }

  private func sessionStopped() {
    motionTask?.cancel()
    motionTask = nil
    motion = nil
    watchingNods = false
    camera = nil
    inputsTasks.forEach { $0.cancel() }
    inputs = nil
    inputsState = .inactive
    session = nil
    idleStop?.cancel()
    idleStop = nil
    // No automatic restart: tap and hold on the glasses stops the session on purpose.
  }

  private func sessionError(_ error: DeviceSessionError) -> GlassesError {
    if error == .datAppOnTheGlassesUpdateRequired { needsGlassesAppUpdate = true }
    return GlassesError(error.description)
  }

  // MARK: Inputs

  private func attachInputs() {
    guard inputs == nil, let session, session.state == .started else { return }
    do {
      guard let added = try session.addInputs(configuration: InputsConfiguration(sources: [.captureButton], consumeBack: false))
      else { return }
      inputs = added
      inputsState = added.state
      let events = added.events
      let (states, token) = stream(added.statePublisher)
      inputsTasks = [
        Task { [weak self] in
          for await event in events {
            if case .capture(let press, _, _) = event { self?.onCapturePress?(press) }
          }
        },
        Task { [weak self] in
          for await state in states { self?.inputsState = state }
          await token.cancel()
        },
      ]
    } catch {
      lastError = "Inputs: \(error.description)"
    }
  }

  // MARK: Nod and shake (DAT Motion, beta)

  /// Streams the gyroscope while a yes/no is waiting. Opens the session if needed
  /// (the touchpad is the glasses' own until it closes again).
  func startNodWatch(nodAxis: Int, shakeAxis: Int, onGesture: @escaping @MainActor (HeadGestureDetector.Gesture) -> Void) async {
    guard !watchingNods else { return }
    do {
      try await openSession()
      guard let session, let added = try session.addMotion(configuration: MotionConfiguration(samplingRate: .hz30)) else {
        lastError = "Motion isn't available on these glasses."
        return
      }
      motion = added
      watchingNods = true
      motionTask = Self.detect(added.samples, nodAxis: nodAxis, shakeAxis: shakeAxis,
                               swing: { [weak self] s in self?.lastSwing = s },
                               gesture: onGesture)
      added.start()
    } catch {
      lastError = "Motion: \(error)"
    }
  }

  func stopNodWatch() {
    guard watchingNods else { return }
    watchingNods = false
    motionTask?.cancel()
    motionTask = nil
    motion?.stop()
    motion = nil
    try? session?.removeMotion()
    scheduleIdleStop()
  }

  /// Runs off the main actor: 30 samples a second.
  private nonisolated static func detect(
    _ samples: AsyncStream<MotionSample>, nodAxis: Int, shakeAxis: Int,
    swing: @escaping @MainActor (HeadGestureDetector.Swing) -> Void,
    gesture: @escaping @MainActor (HeadGestureDetector.Gesture) -> Void
  ) -> Task<Void, Never> {
    Task.detached {
      var detector = HeadGestureDetector(nodAxis: nodAxis, shakeAxis: shakeAxis)
      var lastSwing: HeadGestureDetector.Swing?
      for await sample in samples {
        guard let g = sample.gyroscope else { continue }
        let found = detector.add(t: Double(sample.timestampNs) / 1e9, x: Double(g.x), y: Double(g.y), z: Double(g.z))
        if detector.lastSwing != lastSwing, let s = detector.lastSwing {
          lastSwing = s
          await swing(s)
        }
        if let found { await gesture(found) }
      }
    }
  }

  // MARK: Photo

  struct Shot {
    let data: Data
    let timer: StageTimer
    let warm: Bool
    let path: GlassesPhotoPath
  }

  /// Takes one photo. The camera is added for this photo only and removed after,
  /// so the privacy light is on only while capturing.
  func takePhoto(path: GlassesPhotoPath, resolution: PhotoResolution = .medium) async throws -> Shot {
    var timer = StageTimer()
    let requested = Date()
    let warm = session?.state == .started
    try await ensureSession()
    defer { scheduleIdleStop() }
    timer.mark("session")
    if cameraPermission != .granted { await refreshCameraPermission() }
    guard cameraPermission == .granted else {
      throw GlassesError("Allow the camera for Otto in the Meta AI app (tap \"Allow camera\").")
    }
    defer { releaseCamera() }
    let data: Data
    switch path {
    case .photo:
      let attempts = Counter()
      let (bytes, inner) = try await withRetry(retries: 1, shouldRetry: Self.retryable) { @MainActor in
        attempts.value += 1
        return try await self.standalonePhoto(resolution: resolution, notBefore: requested)
      }
      timer.absorb(inner)
      if attempts.value > 1 { timer.note("retries", attempts.value - 1) }
      timer.note("raw_kb", bytes.count / 1024)
      data = bytes
    case .streamFrame:
      let (bytes, inner) = try await streamFramePhoto()
      timer.absorb(inner)
      data = bytes
    }
    return Shot(data: data, timer: timer, warm: warm, path: path)
  }

  /// Stops any camera use right now (used by "camera off").
  func releaseCamera() {
    camera?.stop()
    camera = nil
    photoProgress = nil
  }

  nonisolated private static func retryable(_ error: any Error) -> Bool {
    if let e = error as? PhotoError {
      switch e {
      case .permissionDenied, .deviceHealthCritical, .deviceDisconnected: return false
      default: return true
      }
    }
    return !(error is CaptureBlocked)
  }

  private func addCamera(config: StreamConfiguration = StreamConfiguration()) throws -> MWDATCamera.Camera {
    releaseCamera()
    guard let session else { throw GlassesError("No glasses session.") }
    do {
      guard let cam = try session.addCamera(config: config) else { throw GlassesError("Couldn't add the camera.") }
      camera = cam
      return cam
    } catch let error as DeviceSessionError {
      throw sessionError(error)
    }
  }

  /// Bluetooth moves about 10 KB/s, so a medium photo (~290 KB) takes ~30 s.
  static let captureTimeout: Duration = .seconds(60)

  private func standalonePhoto(resolution: PhotoResolution, notBefore: Date) async throws -> (Data, StageTimer) {
    var timer = StageTimer()
    let cam = try addCamera()
    let photo = cam.photo
    let waiter = self.waiter
    let (states, stateToken) = stream(photo.statePublisher)
    let (errors, errorToken) = stream(photo.errorPublisher)
    let dataToken = photo.photoDataPublisher.listen { capture in
      Task { await waiter.deliver(capture.imageData, takenAt: capture.timestamp) }
    }
    let progressToken = photo.transferProgressPublisher.listen { progress in
      Task { @MainActor [weak self] in self?.photoProgress = progress.fraction }
    }
    let errorForward = Task {
      for await error in errors { await waiter.fail(error.description) }
    }
    defer {
      errorForward.cancel()
      Task { for t in [stateToken, errorToken, dataToken, progressToken] { await t.cancel() } }
    }

    photo.start()
    try await waitFor(states, timeout: .seconds(15), what: "the photo camera to start",
                      failure: { $0 == .stopped ? GlassesError("Photo camera stopped while starting.") : nil }) { $0 == .started }
    timer.mark("camera_start")
    let data = try await waiter.wait(timeout: Self.captureTimeout, notBefore: notBefore) {
      photo.capturePhoto(resolution: resolution, quality: .medium)
    }
    timer.mark("capture")
    photo.stop()
    return (data, timer)
  }

  /// Fallback: one frame from a short video stream. Needs Wi-Fi to the glasses,
  /// which needs the Hotspot entitlement (paid Apple account).
  private func streamFramePhoto() async throws -> (Data, StageTimer) {
    var timer = StageTimer()
    let cam = try addCamera(config: StreamConfiguration(videoCodec: .raw, resolution: .high, frameRate: 7))
    let video = cam.stream
    let waiter = self.waiter
    let (states, stateToken) = stream(video.statePublisher)
    let (errors, errorToken) = stream(video.errorPublisher)
    let dataToken = video.photoDataPublisher.listen { photo in
      Task { await waiter.deliver(photo.data) }
    }
    let errorForward = Task {
      for await error in errors { await waiter.fail(error.description) }
    }
    defer {
      errorForward.cancel()
      Task { for t in [stateToken, errorToken, dataToken] { await t.cancel() } }
    }
    video.start()
    try await waitFor(states, timeout: .seconds(15), what: "the video stream",
                      failure: { $0 == .stopped ? GlassesError("Stream stopped while starting (no Wi-Fi to the glasses?).") : nil }) {
      $0 == .streaming
    }
    timer.mark("stream_start")
    let data = try await waiter.wait(timeout: .seconds(10)) { video.capturePhoto(format: .jpeg) }
    timer.mark("capture")
    video.stop()
    return (data, timer)
  }
}

@MainActor private final class Counter { var value = 0 }
