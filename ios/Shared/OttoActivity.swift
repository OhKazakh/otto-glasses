import ActivityKit
import Foundation

/// Lock screen and Dynamic Island. Shared by the app and the widget extension.
/// Free Apple ID: no push, so it only changes while the app runs (wake mode keeps it running).
struct OttoActivityAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    enum Status: String, Codable, Hashable {
      case idle, waiting, listening, thinking, speaking, micDown
    }

    var status: Status
    /// The last answer or card, short.
    var line: String?
    var timerEnd: Date?
    var timerLabel: String?
    var cameraOff: Bool
  }

  var phoneOnly: Bool
}

extension OttoActivityAttributes.ContentState.Status {
  var title: String {
    switch self {
    case .idle: "Otto"
    case .waiting: "Listening for Hey Otto"
    case .listening: "Listening"
    case .thinking: "Thinking"
    case .speaking: "Speaking"
    case .micDown: "Mic paused"
    }
  }

  var symbol: String {
    switch self {
    case .idle: "sparkles"
    case .waiting: "ear"
    case .listening: "waveform"
    case .thinking: "ellipsis"
    case .speaking: "speaker.wave.2.fill"
    case .micDown: "mic.slash"
    }
  }
}
