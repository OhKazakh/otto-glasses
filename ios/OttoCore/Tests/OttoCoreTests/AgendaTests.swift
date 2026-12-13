import Foundation
import Testing
@testable import OttoCore

struct AgendaTests {
  @Test(arguments: [
    "What's on my schedule tomorrow?", "Do I have any meetings today?", "what's next",
    "Какие у меня встречи завтра?", "Что у меня сегодня?", "내일 일정 뭐야?", "오늘 약속 있어?",
  ])
  func scheduleQuestions(_ q: String) {
    #expect(AgendaIntent.needsAgenda(q))
  }

  @Test(arguments: ["What is this?", "How much is this per gram?", "Что это за знак?", "이거 뭐야?", "Remember my locker is 42"])
  func otherQuestions(_ q: String) {
    #expect(!AgendaIntent.needsAgenda(q))
  }

  @Test func lines() {
    let tz = TimeZone(identifier: "Asia/Tokyo")!
    let start = ISO8601DateFormatter().date(from: "2026-12-06T01:00:00Z")!  // 10:00 JST
    let line = AgendaLine.event(title: "Gym", start: start, end: start.addingTimeInterval(3600), allDay: false,
                                location: "Library", timeZone: tz)
    #expect(line == "Sun 6 Dec 10:00–11:00 Gym @ Library")
    #expect(AgendaLine.event(title: "Trip", start: start, end: start, allDay: true, location: nil, timeZone: tz) == "Sun 6 Dec all day Trip")
    #expect(AgendaLine.reminder(title: "Call mom", due: start, timeZone: tz) == "Reminder: Call mom (due Sun 6 Dec 10:00)")
    #expect(AgendaLine.reminder(title: "Buy milk", due: nil) == "Reminder: Buy milk")
  }

  @Test func contextEncodesAgendaOnlyWhenSet() throws {
    let plain = try JSONEncoder().encode(WireContext(source: .phone))
    #expect(!String(decoding: plain, as: UTF8.self).contains("agenda"))
    let with = try JSONEncoder().encode(WireContext(source: .phone, agenda: ["a"]))
    #expect(String(decoding: with, as: UTF8.self).contains("\"agenda\":[\"a\"]"))
  }
}

struct StorageWireTests {
  @Test func decodesStorageInfo() throws {
    let text = #"{"type":"storage_info","items":[{"name":"saved.md","kind":"notes","count":3,"bytes":120},{"name":"photos","kind":"photos","count":1,"bytes":90000}],"visual_ttl_hours":24,"deleted":4}"#
    guard case .storage(let info) = try Inbound.decode(text) else { Issue.record("not storage"); return }
    #expect(info.items.map(\.name) == ["saved.md", "photos"])
    #expect(info.visualTtlHours == 24)
    #expect(info.deleted == 4)
  }

  @Test func deleteRequestCarriesConfirmation() throws {
    #expect(try Wire.encode(StorageRequest.deleteAll) == #"{"confirmed":true,"type":"storage_delete","what":"all"}"#)
    #expect(try Wire.encode(StorageRequest.list) == #"{"type":"storage"}"#)
  }
}
