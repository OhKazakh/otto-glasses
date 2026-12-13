import Foundation
import Testing
@testable import OttoCore

@Suite struct WireTests {
  private func json(_ s: String) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any])
  }

  @Test func helloMatchesTheProtocol() throws {
    let j = try json(Wire.encode(HelloMessage(token: "t".padding(toLength: 20, withPad: "x", startingAt: 0),
                                              device: "iPhone", appVersion: "0.3.0")))
    #expect(j["type"] as? String == "hello")
    #expect(j["appVersion"] as? String == "0.3.0")
    #expect(j["protocol"] as? Int == 1)
  }

  @Test func askUsesSnakeCaseAndOmitsNoImage() throws {
    let ctx = WireContext(now: Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "Asia/Tokyo")!,
                          battery: 120, source: .glasses)
    let ask = AskMessage(id: "a1", text: "what is this?", lang: .en, context: ctx, timings: ["stt": 400])
    let j = try json(Wire.encode(ask))
    #expect(j["type"] as? String == "ask")
    #expect(j["image"] == nil)
    let c = try #require(j["context"] as? [String: Any])
    #expect(c["time"] as? String == "1970-01-01T09:00:00+09:00")
    #expect(c["timezone"] as? String == "Asia/Tokyo")
    #expect(c["battery"] as? Double == 100)
    #expect(c["source"] as? String == "glasses")
    #expect((j["timings"] as? [String: Int])?["stt"] == 400)
  }

  @Test func imageIsBase64() throws {
    let img = WireImage(jpeg: Data([0xFF, 0xD8, 0xFF]), width: 1280, height: 720)
    #expect(img.data == "/9j/")
    #expect(img.mime == "image/jpeg")
  }

  @Test func verdictUsesRequestId() throws {
    let j = try json(Wire.encode(VerdictMessage(requestId: "abcde", behavior: .allow, via: .voice)))
    #expect(j["request_id"] as? String == "abcde")
    #expect(j["behavior"] as? String == "allow")
    #expect(j["via"] as? String == "voice")
  }

  @Test func idsAreValid() {
    let id = Wire.newId()
    #expect(id.count <= 64)
    #expect(id.allSatisfy { $0.isLetter || $0.isNumber })
  }

  @Test func decodesEveryInboundType() throws {
    #expect(try Inbound.decode(#"{"type":"hello_ok","protocol":1,"brain":"up"}"#) == .helloOK(brainUp: true))
    #expect(try Inbound.decode(#"{"type":"brain","state":"down"}"#) == .brain(up: false))
    #expect(try Inbound.decode(#"{"type":"ack","id":"a1","received_at":1}"#) == .ack(id: "a1"))
    #expect(try Inbound.decode(#"{"type":"reply","id":"a1","speak":"Hi","lang":"ru","actions":[{"type":"timer.start","params":{"s":5},"confirm":false}]}"#)
      == .reply(Reply(id: "a1", speak: "Hi", lang: .ru, actions: [ReplyAction(type: "timer.start", params: ["s": .number(5)], confirm: false)])))
    let approval = try Inbound.decode(#"{"type":"approval","request_id":"abcde","tool_name":"Write","description":"Write a file","input_preview":"{}"}"#)
    guard case .approval(let a) = approval else { Issue.record("not an approval"); return }
    #expect(a.requestId == "abcde")
    #expect(a.toolName == "Write")
    #expect(try Inbound.decode(#"{"type":"approval_closed","request_id":"abcde"}"#) == .approvalClosed(requestId: "abcde"))
    #expect(try Inbound.decode(#"{"type":"error","id":"a1","code":"brain_offline","message":"x"}"#)
      == .error(id: "a1", code: "brain_offline", message: "x"))
    #expect(try Inbound.decode(#"{"type":"pong"}"#) == .pong)
    #expect(try Inbound.decode(#"{"type":"future"}"#) == .unknown("future"))
  }

  @Test func badJsonThrows() {
    #expect(throws: (any Error).self) { try Inbound.decode("nope") }
  }
}

@Suite struct PhraseTests {
  @Test(arguments: [
    "What is this?", "Hey, what's that thing", "Read this for me", "what does it say",
    "что это такое", "Прочитай, пожалуйста", "что тут написано?",
    "이게 뭐야?", "이거 읽어 줘", "번역해 줘",
    "Remember this, my keys are here", "Any allergens?", "Any allergies", "Look at the table and see if I have any combinations",
    "Remember my cards in my hand", "Remember I parked here", "price per 100 grams?", "알레르기 있어?",
  ])
  func photoQuestions(_ q: String) { #expect(PhotoIntent.needsPhoto(q)) }

  @Test(arguments: [
    "What time is it", "Remember that my locker is number 42", "Remember my exam is this Friday",
    "Remind me to call mom at five", "how tall is Everest",
    "какая погода завтра", "поставь таймер на пять минут", "오늘 날씨 어때", "",
  ])
  func otherQuestions(_ q: String) { #expect(!PhotoIntent.needsPhoto(q)) }

  @Test func labelsGetADetailedPhoto() {
    #expect(PhotoIntent.needsDetail("Any allergies?"))
    #expect(PhotoIntent.needsDetail("price per 100 grams"))
    #expect(!PhotoIntent.needsDetail("what is this"))
    #expect(!PhotoIntent.needsDetail(AboutMe.message("Allergies: peanuts")))
  }

  @Test func profileTakesNoPhoto() {
    #expect(!PhotoIntent.needsPhoto(AboutMe.message("How I like answers: tell me the price per item")))
  }

  @Test func yesNo() {
    #expect(YesNo.parse("Yes") == .yes)
    #expect(YesNo.parse("yeah, go ahead") == .yes)
    #expect(YesNo.parse("yes please") == .yes)
    #expect(YesNo.parse("yes, send it") == .yes)
    #expect(YesNo.parse("pode ser") == .yes)
    // Starting with a yes word isn't a yes.
    for heard in ["okay wait", "ok not now", "sure, not yet", "okay cancel that", "да нет"] {
      #expect(YesNo.parse(heard) != .yes, "\(heard)")
    }
    #expect(YesNo.parse("No.") == .no)
    #expect(YesNo.parse("don't") == .no)
    #expect(YesNo.parse("Да") == .yes)
    #expect(YesNo.parse("нет, не надо") == .no)
    #expect(YesNo.parse("네") == .yes)
    #expect(YesNo.parse("아니요") == .no)
    #expect(YesNo.parse("no I meant the other one please") == nil)
    #expect(YesNo.parse("what is this") == nil)
    #expect(YesNo.parse("") == nil)
    #expect(Confirmation("yes", permissionOpen: true, writePending: true) == .permission(.yes))
    #expect(Confirmation("yes", permissionOpen: false, writePending: true) == .write(.yes))
    #expect(Confirmation("no", permissionOpen: false, writePending: true) == .write(.no))
    #expect(Confirmation("yes", permissionOpen: false, writePending: false) == .none)
    #expect(Confirmation("okay wait", permissionOpen: true, writePending: true) == .none)
  }
}

@Suite struct TurnTests {
  @Test func backoffGrowsAndCaps() {
    var b = Backoff()
    let delays = (0..<7).map { _ in b.next() }
    #expect(delays == [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(15), .seconds(15), .seconds(15)])
    b.reset()
    #expect(b.next() == .seconds(1))
  }

  @Test func csvHasNoText() {
    let t = TurnMeasurement(id: "a1", source: "glasses", hasImage: true, outcome: "ok",
                            stages: ["stt": 300, "brain": 2500], totalMs: 4100)
    let csv = TurnMeasurement.csv([t])
    #expect(csv == "id,source,image,outcome,total_ms,stt,capture,wait_photo,upload,brain,tts\na1,glasses,true,ok,4100,300,,,,2500,")
  }
}
