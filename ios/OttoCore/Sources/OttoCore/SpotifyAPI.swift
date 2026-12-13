import CryptoKit
import Foundation

/// The pure parts of signing in to Spotify and pausing it. PKCE, so there is no secret.
public enum SpotifyAPI {
  public static let callbackScheme = "ottomusic"
  public static let redirectURI = "ottomusic://spotify"
  public static let scopes = "user-read-playback-state user-modify-playback-state"

  public struct Token: Decodable, Sendable {
    public let accessToken: String
    public let expiresIn: Int
    public let refreshToken: String?

    enum CodingKeys: String, CodingKey {
      case accessToken = "access_token", expiresIn = "expires_in", refreshToken = "refresh_token"
    }
  }

  /// What `GET /v1/me/player` says; it answers with no body at all when nothing is active.
  public struct Playback: Decodable, Sendable {
    public struct Device: Decodable, Sendable { public let id: String? }
    public let isPlaying: Bool
    public let device: Device?

    enum CodingKeys: String, CodingKey { case isPlaying = "is_playing", device }
  }

  public static func newVerifier() -> String {
    var random = SystemRandomNumberGenerator()
    return base64URL(Data((0..<48).map { _ in UInt8.random(in: .min ... .max, using: &random) }))
  }

  public static func challenge(for verifier: String) -> String {
    base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
  }

  public static func authorizeURL(clientID: String, challenge: String, state: String) -> URL {
    var url = URLComponents(string: "https://accounts.spotify.com/authorize")!
    url.queryItems = [
      .init(name: "response_type", value: "code"),
      .init(name: "client_id", value: clientID),
      .init(name: "scope", value: scopes),
      .init(name: "redirect_uri", value: redirectURI),
      .init(name: "code_challenge_method", value: "S256"),
      .init(name: "code_challenge", value: challenge),
      .init(name: "state", value: state),
    ]
    return url.url!
  }

  /// The code from the sign-in callback, only if it answers our own request.
  public static func code(from callback: URL, state: String) -> String? {
    let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
    guard items.first(where: { $0.name == "state" })?.value == state else { return nil }
    return items.first { $0.name == "code" }?.value
  }

  /// An `application/x-www-form-urlencoded` body.
  public static func form(_ fields: [String: String]) -> Data {
    let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    let escape = { (s: String) in s.addingPercentEncoding(withAllowedCharacters: plain) ?? "" }
    return Data(fields.sorted { $0.key < $1.key }.map { "\(escape($0.key))=\(escape($0.value))" }.joined(separator: "&").utf8)
  }

  private static func base64URL(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }
}
