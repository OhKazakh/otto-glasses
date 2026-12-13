import Foundation

// Otto protocol v1, phone side. Source of truth: bridge/src/shared/protocol.ts and docs/protocol.md.

public enum Wire {
  public static let protocolVersion = 1

  public static func encode(_ message: some Encodable) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return String(decoding: try encoder.encode(message), as: UTF8.self)
  }

  /// Ask ids: `[A-Za-z0-9_-]{1,64}`.
  public static func newId() -> String {
    "a" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(15).lowercased()
  }
}

// MARK: Phone -> gateway

public struct HelloMessage: Encodable, Sendable {
  public let type = "hello"
  public let token: String
  public let device: String
  public let appVersion: String?
  public let `protocol` = Wire.protocolVersion

  public init(token: String, device: String, appVersion: String?) {
    self.token = token
    self.device = String(device.prefix(64))
    self.appVersion = appVersion
  }
}

public struct WireImage: Codable, Sendable, Equatable {
  public let mime: String
  public let data: String
  public let w: Int
  public let h: Int

  public init(jpeg: Data, width: Int, height: Int) {
    mime = "image/jpeg"
    data = jpeg.base64EncodedString()
    w = width
    h = height
  }
}

public enum WireSource: String, Codable, Sendable { case glasses, phone }

public struct WireContext: Codable, Sendable, Equatable {
  public let time: String
  public let timezone: String
  public let location: String?
  public let mode: String
  public let battery: Double?
  public let source: WireSource
  /// Calendar and reminders, only when the question is about the schedule (see AgendaIntent).
  public let agenda: [String]?
  /// Forecast for the wearer's area, only when the question is about the weather (see WeatherIntent).
  public let weather: [String]?

  public init(now: Date = Date(), timeZone: TimeZone = .current, location: String? = nil,
              mode: String = "normal", battery: Double? = nil, source: WireSource, agenda: [String]? = nil,
              weather: [String]? = nil) {
    let f = ISO8601DateFormatter()
    f.timeZone = timeZone
    f.formatOptions = [.withInternetDateTime]
    time = f.string(from: now)
    timezone = timeZone.identifier
    self.location = location
    self.mode = mode
    self.battery = battery.map { min(100, max(0, $0)) }
    self.source = source
    self.agenda = agenda.map { Array($0.prefix(20).map { String($0.prefix(200)) }) }
    self.weather = weather.map { Array($0.prefix(10).map { String($0.prefix(200)) }) }
  }
}

public struct AskMessage: Encodable, Sendable {
  public let type = "ask"
  public let id: String
  public let text: String
  public let lang: String
  public let image: WireImage?
  public let context: WireContext
  public let timings: [String: Int]?

  public init(id: String = Wire.newId(), text: String, lang: Lang, image: WireImage? = nil,
              context: WireContext, timings: [String: Int]? = nil) {
    self.id = id
    self.text = String(text.prefix(4000))
    self.lang = lang.rawValue
    self.image = image
    self.context = context
    self.timings = timings
  }
}

public struct VerdictMessage: Encodable, Sendable {
  public enum Behavior: String, Encodable, Sendable { case allow, deny }
  public enum Via: String, Encodable, Sendable { case voice, nod, tap }

  public let type = "verdict"
  public let requestId: String
  public let behavior: Behavior
  public let via: Via

  enum CodingKeys: String, CodingKey {
    case type, behavior, via
    case requestId = "request_id"
  }

  public init(requestId: String, behavior: Behavior, via: Via) {
    self.requestId = requestId
    self.behavior = behavior
    self.via = via
  }
}

public struct ActionResultMessage: Encodable, Sendable {
  public let type = "action_result"
  public let id: String
  public let actionIndex: Int
  public let ok: Bool
  public let detail: String?

  enum CodingKeys: String, CodingKey {
    case type, id, ok, detail
    case actionIndex = "action_index"
  }

  public init(id: String, actionIndex: Int, ok: Bool, detail: String?) {
    self.id = id
    self.actionIndex = actionIndex
    self.ok = ok
    self.detail = detail.map { String($0.prefix(500)) }
  }
}

public struct PingMessage: Encodable, Sendable {
  public let type = "ping"
  public init() {}
}

// MARK: Gateway -> phone

public struct ReplyAction: Decodable, Sendable, Equatable {
  public let type: String
  public let params: [String: JSONValue]?
  public let confirm: Bool?

  public init(type: String, params: [String: JSONValue]? = nil, confirm: Bool? = nil) {
    self.type = type
    self.params = params
    self.confirm = confirm
  }
}

public struct Reply: Decodable, Sendable, Equatable {
  public let id: String
  public let speak: String
  public let lang: Lang
  public let card: String?
  public let actions: [ReplyAction]?

  public init(id: String, speak: String, lang: Lang, card: String? = nil, actions: [ReplyAction]? = nil) {
    self.id = id
    self.speak = speak
    self.lang = lang
    self.card = card
    self.actions = actions
  }
}

public struct Approval: Decodable, Sendable, Equatable {
  public let requestId: String
  public let toolName: String
  public let description: String
  public let inputPreview: String?

  enum CodingKeys: String, CodingKey {
    case requestId = "request_id"
    case toolName = "tool_name"
    case description
    case inputPreview = "input_preview"
  }

  /// An email's recipient and subject, from the call's own arguments.
  public var email: String? {
    guard let preview = inputPreview,
          let args = try? JSONDecoder().decode([String: JSONValue].self, from: Data(preview.utf8)),
          let to = args["to"]?.string, let subject = args["subject"]?.string else { return nil }
    return "\(to): \(subject)"
  }

  /// For the screen: what the call would do, not only the tool's description.
  public var detail: String {
    email ?? [description, inputPreview ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
  }
}

/// What Otto keeps on the Mac: counts and sizes, never contents.
public struct StorageInfo: Decodable, Sendable, Equatable {
  public struct Item: Decodable, Sendable, Equatable, Identifiable {
    public let name: String
    public let kind: String
    public let count: Int
    public let bytes: Int
    public var id: String { name }
  }

  public let items: [Item]
  public let visualTtlHours: Int
  public let deleted: Int?

  enum CodingKeys: String, CodingKey {
    case items, deleted
    case visualTtlHours = "visual_ttl_hours"
  }
}

/// Phone -> Mac: list storage, or delete all of it after the wearer confirmed on the phone.
public struct StorageRequest: Encodable, Sendable {
  public let type: String
  public let what: String?
  public let confirmed: Bool?

  public static let list = StorageRequest(type: "storage", what: nil, confirmed: nil)
  public static let deleteAll = StorageRequest(type: "storage_delete", what: "all", confirmed: true)
}

public enum Inbound: Sendable, Equatable {
  case helloOK(brainUp: Bool)
  case brain(up: Bool)
  case ack(id: String)
  case reply(Reply)
  case approval(Approval)
  case approvalClosed(requestId: String)
  case error(id: String?, code: String, message: String)
  case pong
  case storage(StorageInfo)
  case unknown(String)

  private struct Head: Decodable { let type: String }
  private struct HelloOK: Decodable { let brain: String }
  private struct Brain: Decodable { let state: String }
  private struct Ack: Decodable { let id: String }
  private struct Closed: Decodable { let request_id: String }
  private struct Err: Decodable { let id: String?; let code: String; let message: String }

  public static func decode(_ text: String) throws -> Inbound {
    let data = Data(text.utf8)
    let d = JSONDecoder()
    let type = try d.decode(Head.self, from: data).type
    switch type {
    case "hello_ok": return .helloOK(brainUp: try d.decode(HelloOK.self, from: data).brain == "up")
    case "brain": return .brain(up: try d.decode(Brain.self, from: data).state == "up")
    case "ack":
      return .ack(id: try d.decode(Ack.self, from: data).id)
    case "reply": return .reply(try d.decode(Reply.self, from: data))
    case "approval": return .approval(try d.decode(Approval.self, from: data))
    case "approval_closed": return .approvalClosed(requestId: try d.decode(Closed.self, from: data).request_id)
    case "error":
      let e = try d.decode(Err.self, from: data)
      return .error(id: e.id, code: e.code, message: e.message)
    case "pong": return .pong
    case "storage_info": return .storage(try d.decode(StorageInfo.self, from: data))
    default: return .unknown(type)
    }
  }
}

extension Lang: Codable {}
