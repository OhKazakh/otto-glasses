import AuthenticationServices
import Foundation
import OttoCore
import Observation
import UIKit

/// Pauses Spotify while you talk with Otto and plays it again after. iOS can't do
/// this for an app in the background, so Spotify is asked directly (Premium only).
/// Only playback is read and changed; nothing about what's playing is kept.
@Observable
@MainActor
final class SpotifyControl: NSObject {
  /// From the user's own app on developer.spotify.com. Not a secret.
  var clientID: String {
    didSet { UserDefaults.standard.set(clientID.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.clientKey) }
  }
  private(set) var connected: Bool
  /// What last happened, for the settings screen.
  private(set) var status: String?

  @ObservationIgnored private var access: (token: String, until: Date)?
  /// The device Otto paused, so only that is played again.
  @ObservationIgnored private var paused: String?
  /// Pauses and plays run one after another, so a play never overtakes its pause.
  @ObservationIgnored private var queue: Task<Void, Never>?
  @ObservationIgnored private var signIn: ASWebAuthenticationSession?

  private static let clientKey = "otto.spotify.clientId"
  private static let refreshAccount = "spotify.refresh"

  override init() {
    clientID = UserDefaults.standard.string(forKey: Self.clientKey) ?? ""
    connected = Keychain.read(Self.refreshAccount) != nil
    super.init()
  }

  func turn(active: Bool) {
    guard connected else { return }
    let previous = queue
    queue = Task {
      await previous?.value
      do {
        if active { try await pause() } else { try await resume() }
      } catch {
        note("Couldn't \(active ? "pause" : "resume") Spotify: \(error.localizedDescription)")
      }
    }
  }

  private func pause() async throws {
    guard paused == nil else { return }
    let (data, code) = try await api("GET", "me/player")
    guard code == 200, let state = try? JSONDecoder().decode(SpotifyAPI.Playback.self, from: data),
          state.isPlaying, let device = state.device?.id else { return }
    try await command("me/player/pause", device)
    paused = device
    note("Paused Spotify")
  }

  /// Spotify sometimes answers the play with a passing 502, so it gets a few tries;
  /// the last one asks Spotify to hand playback back to the same device.
  private func resume() async throws {
    guard let device = paused else { return }
    defer { paused = nil }
    for (attempt, delay) in [0, 0.7, 1.5].enumerated() {
      try await Task.sleep(for: .seconds(delay))
      // A failed answer doesn't always mean a failed play.
      if attempt > 0, try await playing() { return note("Resumed Spotify") }
      do {
        if attempt < 2 {
          try await command("me/player/play", device)
        } else {
          let body = try JSONSerialization.data(withJSONObject: ["device_ids": [device], "play": true])
          _ = try await api("PUT", "me/player", body: body)
        }
        return note("Resumed Spotify")
      } catch let failure as Failure where attempt < 2 && (failure.code == 404 || failure.code >= 500) {
        NSLog("[Otto spotify] play attempt %d got %d, trying again", attempt + 1, failure.code)
      }
    }
  }

  private func playing() async throws -> Bool {
    let (data, code) = try await api("GET", "me/player")
    return code == 200 && (try? JSONDecoder().decode(SpotifyAPI.Playback.self, from: data))?.isPlaying == true
  }

  private func command(_ path: String, _ device: String) async throws {
    let (data, code) = try await api("PUT", path, query: [URLQueryItem(name: "device_id", value: device)])
    guard (200..<300).contains(code) else { throw Failure(code, data) }
  }

  private func api(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> (Data, Int) {
    var url = URLComponents(string: "https://api.spotify.com/v1/\(path)")!
    if !query.isEmpty { url.queryItems = query }
    var request = URLRequest(url: url.url!, timeoutInterval: 5)
    request.httpMethod = method
    request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
    if let body {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = body
    }
    let (data, response) = try await URLSession.shared.data(for: request)
    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
    if code == 401 { access = nil }
    if code >= 400 { throw Failure(code, data) }
    return (data, code)
  }

  private func token() async throws -> String {
    if let access, access.until > Date() { return access.token }
    guard let refresh = Keychain.read(Self.refreshAccount) else { throw Failure("Connect Spotify again.") }
    do {
      return try await exchange(["grant_type": "refresh_token", "refresh_token": refresh])
    } catch let failure as Failure where failure.code == 400 {
      disconnect()
      throw Failure("Spotify signed Otto out. Connect it again.")
    }
  }

  private func exchange(_ fields: [String: String]) async throws -> String {
    var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!, timeoutInterval: 8)
    request.httpMethod = "POST"
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = SpotifyAPI.form(fields.merging(["client_id": clientID]) { a, _ in a })
    let (data, response) = try await URLSession.shared.data(for: request)
    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard code == 200 else { throw Failure(code, data) }
    let token = try JSONDecoder().decode(SpotifyAPI.Token.self, from: data)
    if let next = token.refreshToken { Keychain.write(Self.refreshAccount, next) }
    access = (token.accessToken, Date().addingTimeInterval(TimeInterval(token.expiresIn - 60)))
    return token.accessToken
  }

  // MARK: Sign-in

  func connect() {
    let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !id.isEmpty else { return note("Paste the Client ID first.") }
    clientID = id
    let verifier = SpotifyAPI.newVerifier(), state = UUID().uuidString
    let url = SpotifyAPI.authorizeURL(clientID: id, challenge: SpotifyAPI.challenge(for: verifier), state: state)
    let session = ASWebAuthenticationSession(url: url, callback: .customScheme(SpotifyAPI.callbackScheme)) { @Sendable [weak self] callback, error in
      Task { @MainActor in await self?.finish(callback, error, verifier: verifier, state: state) }
    }
    session.presentationContextProvider = self
    signIn = session
    if !session.start() { note("Couldn't open the Spotify sign-in.") }
  }

  private func finish(_ callback: URL?, _ error: (any Error)?, verifier: String, state: String) async {
    signIn = nil
    guard let callback, let code = SpotifyAPI.code(from: callback, state: state) else {
      return note(error.map { "Sign-in stopped: \($0.localizedDescription)" } ?? "Spotify didn't allow it.")
    }
    do {
      _ = try await exchange(["grant_type": "authorization_code", "code": code,
                              "redirect_uri": SpotifyAPI.redirectURI, "code_verifier": verifier])
      connected = true
      note("Connected")
    } catch {
      note("Sign-in failed: \(error.localizedDescription)")
    }
  }

  func disconnect() {
    Keychain.write(Self.refreshAccount, nil)
    access = nil
    paused = nil
    connected = false
    note("Disconnected")
  }

  private func note(_ text: String) {
    status = text
    NSLog("[Otto spotify] %@", text)
  }

  private struct Failure: LocalizedError {
    let code: Int
    let errorDescription: String?

    init(_ message: String) { (code, errorDescription) = (0, message) }

    /// Spotify's own words, which say why (no Premium, not allowed, no active player).
    init(_ code: Int, _ body: Data) {
      self.code = code
      let text = String(decoding: body.prefix(200), as: UTF8.self)
      errorDescription = "Spotify \(code): \(text)"
    }
  }
}

extension SpotifyControl: ASWebAuthenticationPresentationContextProviding {
  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!
    return scene.keyWindow ?? ASPresentationAnchor(windowScene: scene)
  }
}
