import Foundation
import Testing
@testable import OttoCore

@Suite struct StageTimerTests {
  @Test func measuresStagesInOrder() async throws {
    var t = StageTimer()
    try await Task.sleep(for: .milliseconds(30))
    t.mark("session")
    try await Task.sleep(for: .milliseconds(20))
    t.mark("capture")
    #expect(t.stages.map(\.name) == ["session", "capture"])
    #expect(t.timings["session"]! >= 25)
    #expect(t.timings["capture"]! >= 15)
    #expect(t.totalMs >= t.timings.values.reduce(0, +))
  }

  @Test func durationToMilliseconds() {
    #expect(StageTimer.ms(.milliseconds(1234)) == 1234)
    #expect(StageTimer.ms(.seconds(2)) == 2000)
    #expect(StageTimer.ms(.microseconds(1999)) == 1)
  }
}

@Suite struct StageTimerAbsorbTests {
  @Test func absorbAppendsInnerStages() async throws {
    var outer = StageTimer()
    outer.mark("session")
    var inner = StageTimer()
    try await Task.sleep(for: .milliseconds(10))
    inner.mark("capture")
    outer.absorb(inner)
    outer.note("retries", 1)
    #expect(outer.stages.map(\.name) == ["session", "capture", "retries"])
    #expect(outer.timings["retries"] == 1)
  }
}
