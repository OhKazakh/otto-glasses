import Foundation

/// "Camera off" stops all capture until "camera on". The state survives app restarts.
public final class CameraGate: @unchecked Sendable {
  public static let defaultsKey = "otto.cameraOff"
  private let defaults: UserDefaults
  private let lock = NSLock()

  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  public var isOff: Bool {
    lock.withLock { defaults.bool(forKey: Self.defaultsKey) }
  }

  public var allowsCapture: Bool { !isOff }

  public func set(off: Bool) {
    lock.withLock { defaults.set(off, forKey: Self.defaultsKey) }
  }

  /// Throws if capture is blocked; call right before any camera use.
  public func check() throws(CaptureBlocked) {
    if isOff { throw CaptureBlocked() }
  }
}

public struct CaptureBlocked: Error, Equatable, CustomStringConvertible {
  public init() {}
  public var description: String { "Camera is off. Say \"camera on\" to use it again." }
}

public enum CameraCommand: Equatable, Sendable {
  case off, on
}

/// Recognizes "camera off/on" in every language, as a whole utterance
/// (an optional wake word and filler around it is fine), so "is the camera on?" doesn't match.
public enum CameraCommandParser {
  private static let offPhrases = Lang.all(\.cameraOffCommands).map(clean)
  private static let onPhrases = Lang.all(\.cameraOnCommands).map(clean)
  private static let fillers = (["hey otto"] + Lang.allCases.map { $0.pack.assistant.lowercased() } + Lang.all(\.fillers))
    .map(clean).sorted { $0.count > $1.count }

  private static func clean(_ text: String) -> String {
    text.lowercased()
      .replacingOccurrences(of: "、", with: " ")
      .components(separatedBy: CharacterSet.punctuationCharacters).joined()
      .split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  public static func parse(_ utterance: String) -> CameraCommand? {
    var text = clean(utterance)
    for filler in fillers {
      if text.hasPrefix(filler + " ") { text = String(text.dropFirst(filler.count + 1)) }
      if text.hasSuffix(" " + filler) { text = String(text.dropLast(filler.count + 1)) }
    }
    if offPhrases.contains(text) { return .off }
    if onPhrases.contains(text) { return .on }
    return nil
  }
}
