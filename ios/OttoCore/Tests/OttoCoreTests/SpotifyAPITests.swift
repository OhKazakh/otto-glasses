import Foundation
import Testing
@testable import OttoCore

@Suite struct SpotifyAPITests {
  @Test func challengeMatchesTheRFCExample() {
    #expect(SpotifyAPI.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
  }

  @Test func verifierIsLongAndURLSafe() {
    let v = SpotifyAPI.newVerifier()
    #expect(v.count == 64)
    #expect(v.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
    #expect(v != SpotifyAPI.newVerifier())
  }

  @Test func codeNeedsTheSameState() {
    let url = URL(string: "ottomusic://spotify?code=abc&state=s1")!
    #expect(SpotifyAPI.code(from: url, state: "s1") == "abc")
    #expect(SpotifyAPI.code(from: url, state: "other") == nil)
    #expect(SpotifyAPI.code(from: URL(string: "ottomusic://spotify?error=access_denied&state=s1")!, state: "s1") == nil)
  }

  @Test func formEscapesValues() {
    let body = String(decoding: SpotifyAPI.form(["b": "x y&z", "a": "ottomusic://spotify"]), as: UTF8.self)
    #expect(body == "a=ottomusic%3A%2F%2Fspotify&b=x%20y%26z")
  }

  @Test func readsPlayback() throws {
    let json = #"{"is_playing":true,"device":{"id":"d1","name":"iPhone"},"item":null}"#
    let p = try JSONDecoder().decode(SpotifyAPI.Playback.self, from: Data(json.utf8))
    #expect(p.isPlaying && p.device?.id == "d1")
  }
}
