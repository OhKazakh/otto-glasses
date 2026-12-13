import Foundation
import SherpaOnnx

/// Supertonic 3 (int8) through sherpa-onnx, generated on this device's CPU.
public actor SupertonicVoice {
  public struct Failed: Error {}

  /// Speakers 0-4 are female, 5-9 male. 6 is the one picked by ear.
  private static let speaker = 6

  private let folder: URL
  private var tts: SherpaOnnxOfflineTtsWrapper?

  public init(folder: URL) { self.folder = folder }

  /// Loads the model once; takes a moment, so call it before it is needed.
  @discardableResult
  public func load() throws -> Bool {
    if tts != nil { return true }
    let path = { (name: String) in self.folder.appendingPathComponent(name).path }
    let files = ["duration_predictor.int8.onnx", "text_encoder.int8.onnx", "vector_estimator.int8.onnx",
                 "vocoder.int8.onnx", "tts.json", "unicode_indexer.bin", "voice.bin"]
    // sherpa-onnx crashes on a missing file, so check first.
    guard files.allSatisfy({ FileManager.default.fileExists(atPath: path($0)) }) else { throw Failed() }
    let model = sherpaOnnxOfflineTtsModelConfig(
      numThreads: 2,
      supertonic: sherpaOnnxOfflineTtsSupertonicModelConfig(
        durationPredictor: path(files[0]), textEncoder: path(files[1]), vectorEstimator: path(files[2]),
        vocoder: path(files[3]), ttsJson: path(files[4]), unicodeIndexer: path(files[5]), voiceStyle: path(files[6])))
    var config = sherpaOnnxOfflineTtsConfig(model: model)
    let wrapper = SherpaOnnxOfflineTtsWrapper(config: &config)
    guard wrapper.tts != nil else { throw Failed() }
    tts = wrapper
    return true
  }

  /// `language` is a two-letter code such as "en" or "ja".
  public func generate(_ text: String, language: String) throws -> (samples: [Float], sampleRate: Int) {
    try load()
    guard let tts else { throw Failed() }
    let config = SherpaOnnxGenerationConfigSwift(speed: 1.05, sid: Self.speaker, numSteps: 8, extra: ["lang": language])
    let audio = tts.generateWithConfig(text: text, config: config, callback: nil, arg: nil)
    guard audio.audio != nil, audio.n > 0 else { throw Failed() }
    return (audio.samples, Int(audio.sampleRate))
  }
}
