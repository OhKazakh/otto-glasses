import Foundation
import Testing

@testable import OttoCore

@Suite struct WearTimeTests {
  var utc: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
  }
  let start = Date(timeIntervalSince1970: 1_800_000_000 - 1_800_000_000.truncatingRemainder(dividingBy: 86400) + 3600)

  @Test func countsOnlyWhileWornAndRunning() {
    var w = WearTime()
    w.sample(worn: true, at: start, calendar: utc)
    w.sample(worn: true, at: start + 30, calendar: utc)
    w.sample(worn: false, at: start + 60, calendar: utc)
    w.sample(worn: true, at: start + 90, calendar: utc)
    #expect(w.seconds == 60)
    w.sample(worn: true, at: start + 3600, calendar: utc)  // app wasn't running
    #expect(w.seconds == 60)
  }

  @Test func startsOverEachDay() {
    var w = WearTime()
    w.sample(worn: true, at: start, calendar: utc)
    w.sample(worn: true, at: start + 60, calendar: utc)
    w.sample(worn: true, at: start + 86400, calendar: utc)
    #expect(w.seconds == 0)
    #expect(w.text == "0 min")
  }
}
