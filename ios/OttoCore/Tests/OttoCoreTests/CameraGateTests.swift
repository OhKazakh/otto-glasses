import Foundation
import Testing
@testable import OttoCore

@Suite struct CameraGateTests {
  func freshDefaults() -> UserDefaults {
    let name = "otto.test.\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
  }

  @Test func onByDefault() {
    let gate = CameraGate(defaults: freshDefaults())
    #expect(gate.allowsCapture)
    #expect(throws: Never.self) { try gate.check() }
  }

  @Test func offBlocksCaptureAndSurvivesRestart() {
    let d = freshDefaults()
    CameraGate(defaults: d).set(off: true)
    let reopened = CameraGate(defaults: d)
    #expect(!reopened.allowsCapture)
    #expect(throws: CaptureBlocked.self) { try reopened.check() }
    reopened.set(off: false)
    #expect(CameraGate(defaults: d).allowsCapture)
  }

  @Test(arguments: [
    ("Camera off", CameraCommand.off), ("camera off.", .off), ("Hey Otto, camera off", .off),
    ("turn off the camera please", .off), ("Выключи камеру", .off), ("отто камера выкл", .off),
    ("카메라 꺼", .off), ("Camera on!", .on), ("Включи камеру", .on), ("카메라 켜줘", .on),
  ])
  func recognizesCommands(text: String, expected: CameraCommand) {
    #expect(CameraCommandParser.parse(text) == expected)
  }

  @Test(arguments: ["is the camera on?", "what's on the camera", "camera", "turn off the lights", "", "camera offline"])
  func ignoresOtherSentences(text: String) {
    #expect(CameraCommandParser.parse(text) == nil)
  }
}
