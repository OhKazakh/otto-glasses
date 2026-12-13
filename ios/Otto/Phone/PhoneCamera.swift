@preconcurrency import AVFoundation
import OttoCore

/// One photo from the iPhone's back camera. The capture session runs only for the
/// photo, then stops (no preview, no continuous capture).
final class PhoneCamera: NSObject, @unchecked Sendable, AVCapturePhotoCaptureDelegate {
  private let session = AVCaptureSession()
  private let output = AVCapturePhotoOutput()
  private let queue = DispatchQueue(label: "otto.phonecamera")
  private var device: AVCaptureDevice?
  private var configured = false
  private var pending: CheckedContinuation<Data, any Error>?

  struct Shot {
    let data: Data
    let timer: StageTimer
  }

  func takePhoto() async throws -> Shot {
    var timer = StageTimer()
    guard await AVCaptureDevice.requestAccess(for: .video) else {
      throw GlassesError("Allow camera access for Otto in Settings.")
    }
    try await run { try self.configureIfNeeded() }
    await run { self.session.startRunning() }
    timer.mark("camera_start")
    // Give auto exposure a moment so the first frame isn't dark.
    for _ in 0..<15 {
      guard device?.isAdjustingExposure == true else { break }
      try await Task.sleep(for: .milliseconds(40))
    }
    timer.mark("exposure")
    defer { queue.async { self.session.stopRunning() } }
    let data = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, any Error>) in
      queue.async {
        self.pending = cont
        let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        settings.photoQualityPrioritization = .speed
        self.output.capturePhoto(with: settings, delegate: self)
      }
    }
    timer.mark("capture")
    return Shot(data: data, timer: timer)
  }

  private func configureIfNeeded() throws {
    guard !configured else { return }
    guard let cam = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
      throw GlassesError("No back camera.")
    }
    let input = try AVCaptureDeviceInput(device: cam)
    session.beginConfiguration()
    session.sessionPreset = .photo
    guard session.canAddInput(input), session.canAddOutput(output) else {
      session.commitConfiguration()
      throw GlassesError("Couldn't set up the phone camera.")
    }
    session.addInput(input)
    session.addOutput(output)
    output.maxPhotoQualityPrioritization = .speed
    session.commitConfiguration()
    device = cam
    configured = true
  }

  private func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { cont in
      queue.async { cont.resume(with: Result { try work() }) }
    }
  }

  private func run(_ work: @escaping @Sendable () -> Void) async {
    await withCheckedContinuation { cont in
      queue.async { work(); cont.resume() }
    }
  }

  func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
    queue.async {
      guard let cont = self.pending else { return }
      self.pending = nil
      if let error { cont.resume(throwing: error); return }
      guard let data = photo.fileDataRepresentation() else {
        cont.resume(throwing: GlassesError("The phone camera returned no image."))
        return
      }
      cont.resume(returning: data)
    }
  }
}
