import Foundation

public enum SpeechAudio {
  /// Sentence by sentence, so the first can play while the next is generated.
  public static func sentences(_ text: String) -> [String] {
    var out: [String] = []
    text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { s, _, _, _ in
      let t = (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      if t.contains(where: { $0.isLetter || $0.isNumber }) { out.append(t) }
    }
    return out
  }

  /// Mono 16-bit WAV.
  public static func wav(_ samples: [Float], sampleRate: Int) -> Data {
    var data = Data(capacity: 44 + samples.count * 2)
    func text(_ s: String) { data.append(contentsOf: s.utf8) }
    func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { data.append(contentsOf: $0) } }
    func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { data.append(contentsOf: $0) } }
    text("RIFF"); u32(36 + samples.count * 2); text("WAVE")
    text("fmt "); u32(16); u16(1); u16(1); u32(sampleRate); u32(sampleRate * 2); u16(2); u16(16)
    text("data"); u32(samples.count * 2)
    for s in samples {
      withUnsafeBytes(of: Int16(max(-1, min(1, s)) * 32767).littleEndian) { data.append(contentsOf: $0) }
    }
    return data
  }
}
