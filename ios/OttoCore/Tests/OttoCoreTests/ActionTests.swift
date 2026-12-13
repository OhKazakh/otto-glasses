import Foundation
import Testing
@testable import OttoCore

@Suite struct ActionTests {
  let tokyo = TimeZone(identifier: "Asia/Tokyo")!

  func reply(_ json: String) throws -> Reply {
    guard case .reply(let r) = try Inbound.decode(json) else { throw PhoneAction.ParseError.missing("reply") }
    return r
  }

  @Test func decodesParamsOfAnyShape() throws {
    let r = try reply(#"{"type":"reply","id":"a1","speak":"Sure.","lang":"en","actions":[{"type":"timer.start","params":{"seconds":300,"label":"tea","x":[1,{"y":null}],"z":true},"confirm":false}]}"#)
    let a = try #require(r.actions?.first)
    #expect(a.params?["seconds"] == .number(300))
    #expect(try PhoneAction.parse(a) == .timer(seconds: 300, label: "tea"))
  }

  @Test func reminderWithAndWithoutDue() throws {
    let due = try PhoneAction.parse(ReplyAction(type: "reminder.add", params: ["title": .string("Call mom"), "due": .string("2026-12-06T09:00:00+09:00")]), timeZone: tokyo)
    guard case .reminder("Call mom", let d?) = due else { Issue.record("\(due)"); return }
    #expect(d == ISO8601DateFormatter().date(from: "2026-12-06T00:00:00Z"))
    #expect(try PhoneAction.parse(ReplyAction(type: "reminder.add", params: ["title": .string("Milk")])) == .reminder(title: "Milk", due: nil))
  }

  @Test func datesWithoutOffsetUseTheWearersZone() throws {
    let d = try #require(WireDate.parse("2026-12-06T09:00", timeZone: tokyo))
    #expect(d == ISO8601DateFormatter().date(from: "2026-12-06T00:00:00Z"))
    #expect(WireDate.parse("2026-12-06T09:00:00.500Z", timeZone: tokyo) != nil)
    #expect(WireDate.parse("tomorrow", timeZone: tokyo) == nil)
  }

  @Test func calendarDefaultsToOneHourAndRejectsBackwardsEnd() throws {
    let a = try PhoneAction.parse(ReplyAction(type: "calendar.add", params: [
      "title": .string("Dentist"), "start": .string("2026-12-07T15:00:00+09:00"), "location": .string("Clinic"),
      "url": .string("javascript:alert(1)"),
    ]))
    guard case .calendar("Dentist", let start, let end, "Clinic", nil) = a else { Issue.record("\(a)"); return }
    #expect(end.timeIntervalSince(start) == 3600)
    #expect(throws: PhoneAction.ParseError.badValue("end")) {
      try PhoneAction.parse(ReplyAction(type: "calendar.add", params: [
        "title": .string("X"), "start": .string("2026-12-07T15:00:00Z"), "end": .string("2026-12-07T14:00:00Z"),
      ]))
    }
    #expect(throws: PhoneAction.ParseError.missing("start")) {
      try PhoneAction.parse(ReplyAction(type: "calendar.add", params: ["title": .string("X")]))
    }
  }

  @Test func rejectsMissingAndBadValues() {
    #expect(throws: PhoneAction.ParseError.missing("title")) { try PhoneAction.parse(ReplyAction(type: "reminder.add", params: ["title": .string("  ")])) }
    #expect(throws: PhoneAction.ParseError.badDate("due")) { try PhoneAction.parse(ReplyAction(type: "reminder.add", params: ["title": .string("a"), "due": .string("soon")])) }
    #expect(throws: PhoneAction.ParseError.badValue("seconds")) { try PhoneAction.parse(ReplyAction(type: "timer.start", params: ["seconds": .number(0)])) }
    #expect(throws: PhoneAction.ParseError.badValue("email")) { try PhoneAction.parse(ReplyAction(type: "contact.add", params: ["name": .string("Jin"), "email": .string("nope")])) }
    #expect(throws: PhoneAction.ParseError.unknownType("email.send")) { try PhoneAction.parse(ReplyAction(type: "email.send")) }
  }

  @Test func writesAlwaysNeedConfirmEvenIfTheBrainSaysNo() throws {
    let r = try PhoneAction.parse(ReplyAction(type: "contact.add", params: ["name": .string("Jin"), "phone": .string("010-1234-5678")], confirm: false))
    #expect(r.needsConfirm)
    #expect(!PhoneAction.timer(seconds: 60, label: nil).needsConfirm)
    #expect(!PhoneAction.map(query: "cafe").needsConfirm)
  }

  @Test func readBackSaysTheActualValues() throws {
    let a = PhoneAction.contact(name: "Jin", phone: "010-1234-5678", email: nil, company: nil)
    #expect(a.readBack(.en) == "Save contact: Jin, 010-1234-5678. Yes or no?")
    #expect(a.readBack(.ru).hasPrefix("Сохранить контакт: Jin"))
    #expect(PhoneAction.reminder(title: "Milk", due: nil).readBack(.en) == "Add a reminder: Milk. Yes or no?")
    let due = PhoneAction.reminder(title: "Milk", due: Date(timeIntervalSince1970: 0)).readBack(.en, timeZone: tokyo)
    #expect(due.hasPrefix("Add a reminder: Milk, ") && due.contains("1970"))
  }

  @Test func encodesActionResult() throws {
    let s = try Wire.encode(ActionResultMessage(id: "a1", actionIndex: 2, ok: false, detail: "no access"))
    #expect(s == #"{"action_index":2,"detail":"no access","id":"a1","ok":false,"type":"action_result"}"#)
  }
}

@Test func emailApprovalShowsWhoAndWhat() {
  let approval = { (preview: String?) in
    Approval(requestId: "abcde", toolName: "gmail_send_draft", description: "Send a draft", inputPreview: preview)
  }
  let whole = approval(#"{"draft_id":"r-1","to":"anna@example.com","subject":"Lunch"}"#)
  #expect(whole.email == "anna@example.com: Lunch")
  #expect(whole.detail == "anna@example.com: Lunch")
  // Cut off by Claude Code: show what there is.
  let cut = approval(#"{"draft_id":"r-1","to":"anna@exa"#)
  #expect(cut.email == nil)
  #expect(cut.detail.contains("anna@exa"))
  #expect(approval(nil).detail == "Send a draft")
}

@Test func aHugeNumberFromTheBrainDoesNotCrash() throws {
  let action = ReplyAction(type: "map.open", params: ["query": .number(1e300)])
  #expect(try PhoneAction.parse(action) == .map(query: "1e+300"))
}
