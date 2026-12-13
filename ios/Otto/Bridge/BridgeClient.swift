import Foundation
import OttoCore
import Observation
import UIKit

enum BridgeError: Error, CustomStringConvertible, Equatable {
  case notPaired
  case notConnected
  case brainOffline
  case timeout
  case lost
  case server(code: String, message: String)

  var description: String {
    switch self {
    case .notPaired: "Otto isn't paired with the Mac yet."
    case .notConnected: "Not connected to the Mac."
    case .brainOffline: "The Mac is up but Otto's brain isn't running."
    case .timeout: "The Mac isn't answering."
    case .lost: "Lost the connection to the Mac."
    case .server(let code, let message): "Mac: \(code) (\(message))"
    }
  }
}

/// WebSocket link to the Mac gateway (protocol v1). Reconnects on its own while
/// enabled. The token goes in the first message, never in the URL.
@Observable
@MainActor
final class BridgeClient {
  enum Link: Equatable {
    case off, connecting, connected
    case failed(String)
  }

  struct Answer {
    let reply: Reply
    let uploadMs: Int?
    let brainMs: Int
  }

  private(set) var link: Link = .off
  private(set) var brainUp = false
  private(set) var approval: Approval?
  /// Last storage listing from the Mac.
  private(set) var storage: StorageInfo?
  var host: String { didSet { UserDefaults.standard.set(host, forKey: Self.hostKey) } }
  private(set) var hasToken: Bool

  /// A new approval to read out to the wearer.
  @ObservationIgnored var onApproval: ((Approval) -> Void)?

  static let port = 8790
  private static let hostKey = "otto.bridgeHost"
  private static let tokenAccount = "bridgeToken"

  @ObservationIgnored private var socket: URLSessionWebSocketTask?
  @ObservationIgnored private var loop: Task<Void, Never>?
  @ObservationIgnored private var pending: [String: Pending] = [:]
  @ObservationIgnored private let clock = ContinuousClock()

  private struct Pending {
    let cont: CheckedContinuation<Answer, any Error>
    let sentAt: ContinuousClock.Instant
    var ackAt: ContinuousClock.Instant?
  }

  init() {
    #if targetEnvironment(simulator)
    let fallback = "127.0.0.1"
    #else
    let fallback = ""
    #endif
    host = UserDefaults.standard.string(forKey: Self.hostKey) ?? fallback
    hasToken = Keychain.read(Self.tokenAccount) != nil
  }

  var isConnected: Bool { link == .connected }

  func pair(host: String, token: String) {
    self.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
    let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
    if !t.isEmpty { Keychain.write(Self.tokenAccount, t) }
    hasToken = Keychain.read(Self.tokenAccount) != nil
    connect()
  }

  func forget() {
    disconnect()
    Keychain.write(Self.tokenAccount, nil)
    hasToken = false
  }

  // MARK: Connection

  func connect() {
    disconnect()
    guard !host.isEmpty, let token = Keychain.read(Self.tokenAccount) else {
      link = .failed(BridgeError.notPaired.description)
      return
    }
    loop = Task { [weak self] in
      var backoff = Backoff()
      while !Task.isCancelled {
        guard let self else { return }
        let reason = await self.runOnce(token: token, backoff: &backoff)
        guard !Task.isCancelled else { return }
        self.link = .failed(reason)
        try? await Task.sleep(for: backoff.next())
      }
    }
  }

  func disconnect() {
    loop?.cancel()
    loop = nil
    socket?.cancel(with: .goingAway, reason: nil)
    socket = nil
    link = .off
    brainUp = false
    approval = nil
    failAll(.lost)
  }

  /// One connection: hello, then messages until it drops. Returns why it ended.
  private func runOnce(token: String, backoff: inout Backoff) async -> String {
    // "mac.tailnet.ts.net" (a bare 100.x IP is blocked by ATS on the device), or "host:8791" for a test gateway.
    let address = host.contains(":") ? host : "\(host):\(Self.port)"
    guard let url = URL(string: "ws://\(address)/ws") else { return "Bad Mac address." }
    link = .connecting
    let ws = URLSession.shared.webSocketTask(with: url)
    ws.maximumMessageSize = 4 * 1024 * 1024
    socket = ws
    ws.resume()
    defer {
      ws.cancel(with: .goingAway, reason: nil)
      if socket === ws { socket = nil }
      brainUp = false
      approval = nil
      failAll(.lost)
    }
    do {
      let hello = HelloMessage(token: token, device: UIDevice.current.name,
                               appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
      try await ws.send(.string(Wire.encode(hello)))
      let pinger = Task { [weak ws] in
        while !Task.isCancelled {
          try? await Task.sleep(for: .seconds(20))
          if let s = try? Wire.encode(PingMessage()) { try? await ws?.send(.string(s)) }
        }
      }
      defer { pinger.cancel() }
      while !Task.isCancelled {
        let message = try await ws.receive()
        guard case .string(let text) = message, let inbound = try? Inbound.decode(text) else { continue }
        if case .helloOK = inbound { backoff.reset() }
        if let stop = handle(inbound) { return stop }
      }
      return "Stopped."
    } catch {
      return "Can't reach the Mac at \(host): \(error.localizedDescription)"
    }
  }

  /// Returns a reason when the connection must end.
  private func handle(_ inbound: Inbound) -> String? {
    switch inbound {
    case .helloOK(let up):
      link = .connected
      brainUp = up
    case .brain(let up):
      brainUp = up
    case .ack(let id):
      pending[id]?.ackAt = clock.now
    case .reply(let reply):
      guard let p = pending.removeValue(forKey: reply.id) else { return nil }
      let now = clock.now
      p.cont.resume(returning: Answer(reply: reply,
                                      uploadMs: p.ackAt.map { StageTimer.ms($0 - p.sentAt) },
                                      brainMs: StageTimer.ms(now - (p.ackAt ?? p.sentAt))))
    case .approval(let a):
      approval = a
      onApproval?(a)
    case .approvalClosed(let id):
      if approval?.requestId == id { approval = nil }
    case .error(let id, let code, let message):
      if code == "unauthorized" { return "The Mac refused the pairing token." }
      let error: BridgeError = code == "brain_offline" ? .brainOffline : .server(code: code, message: message)
      if let id, let p = pending.removeValue(forKey: id) { p.cont.resume(throwing: error) }
    case .storage(let info):
      storage = info
    case .pong, .unknown:
      break
    }
    return nil
  }

  private func failAll(_ error: BridgeError) {
    let all = pending
    pending = [:]
    for p in all.values { p.cont.resume(throwing: error) }
  }

  // MARK: Asking

  /// The Mac gives other brains 90 s, and a permission waits for the wearer inside this time too.
  func ask(_ message: AskMessage, timeout: Duration = .seconds(100)) async throws -> Answer {
    guard hasToken else { throw BridgeError.notPaired }
    guard link == .connected, let ws = socket else { throw BridgeError.notConnected }
    let text = try Wire.encode(message)
    let id = message.id
    return try await withCheckedThrowingContinuation { cont in
      pending[id] = Pending(cont: cont, sentAt: clock.now)
      Task { [weak self] in
        do { try await ws.send(.string(text)) } catch {
          self?.pending.removeValue(forKey: id)?.cont.resume(throwing: BridgeError.lost)
          return
        }
        try? await Task.sleep(for: timeout)
        self?.pending.removeValue(forKey: id)?.cont.resume(throwing: BridgeError.timeout)
      }
    }
  }

  /// Asks the Mac what it keeps; the answer lands in `storage`.
  func refreshStorage() {
    send(.list)
  }

  /// Deletes everything Otto keeps on the Mac. Only call after the wearer confirmed.
  func deleteAllStorage() {
    send(.deleteAll)
  }

  private func send(_ request: StorageRequest) {
    guard let ws = socket, let s = try? Wire.encode(request) else { return }
    Task { try? await ws.send(.string(s)) }
  }

  /// Tells the Mac how an action went (logged there; the brain doesn't wait for it).
  func report(_ result: ActionResultMessage) {
    guard let ws = socket, let s = try? Wire.encode(result) else { return }
    Task { try? await ws.send(.string(s)) }
  }

  func answer(_ approval: Approval, allow: Bool, via: VerdictMessage.Via) {
    guard let ws = socket else { return }
    let verdict = VerdictMessage(requestId: approval.requestId, behavior: allow ? .allow : .deny, via: via)
    if self.approval?.requestId == approval.requestId { self.approval = nil }
    Task { if let s = try? Wire.encode(verdict) { try? await ws.send(.string(s)) } }
  }
}
