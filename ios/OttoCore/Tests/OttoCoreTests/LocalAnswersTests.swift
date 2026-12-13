import Foundation
import Testing
@testable import OttoCore

@Suite struct LocalAnswersTests {
  @Test(arguments: ["What time is it?", "what's the time", "What time is it now, Otto?", "Который час?", "지금 몇 시야?", "몇시야"])
  func timeQuestions(_ q: String) { #expect(ClockIntent.parse(q) == .time) }

  @Test(arguments: ["What's the date?", "What day is it today?", "Какое сегодня число?", "오늘 며칠이야?"])
  func dateQuestions(_ q: String) { #expect(ClockIntent.parse(q) == .date) }

  @Test(arguments: ["What time is my meeting?", "what time does the store close", "is it time to go", "what's the weather"])
  func notLocal(_ q: String) { #expect(ClockIntent.parse(q) == nil) }

  @Test func answers() {
    let tz = TimeZone(identifier: "Asia/Tokyo")!
    let now = ISO8601DateFormatter().date(from: "2026-12-06T04:26:00+09:00")!
    #expect(ClockIntent.time.answer(lang: .en, now: now, timeZone: tz) == "It's 4:26 AM.")
    #expect(ClockIntent.time.answer(lang: .ru, now: now, timeZone: tz) == "Сейчас 4:26.")
    #expect(ClockIntent.time.answer(lang: .ko, now: now, timeZone: tz) == "지금 오전 4시 26분이에요.")
    #expect(ClockIntent.date.answer(lang: .en, now: now, timeZone: tz) == "It's Sunday, December 6.")
    #expect(ClockIntent.date.answer(lang: .ru, now: now, timeZone: tz) == "Сегодня воскресенье, 6 декабря.")
    #expect(ClockIntent.date.answer(lang: .ko, now: now, timeZone: tz) == "오늘은 12월 6일 일요일이에요.")
  }
}

@Suite struct WeatherTests {
  @Test(arguments: ["What's the weather?", "Do I need an umbrella?", "Is it going to rain later?", "Какая погода?", "오늘 날씨 어때?", "how cold is it outside"])
  func weatherQuestions(_ q: String) { #expect(WeatherIntent.needsWeather(q)) }

  @Test(arguments: ["What time is my train?", "explain the brain", "what's this", "Сколько стоит?"])
  func notWeather(_ q: String) { #expect(!WeatherIntent.needsWeather(q)) }

  @Test func urlRoundsLocation() {
    let u = WeatherIntent.url(latitude: 37.56661, longitude: 126.97832).absoluteString
    #expect(u.contains("latitude=37.6") && u.contains("longitude=127.0"))
  }

  @Test func lines() throws {
    let json = """
    {"current":{"time":"2026-12-06T04:30","temperature_2m":-1.4,"apparent_temperature":-5.2,"precipitation":0,"weather_code":0,"wind_speed_10m":7.9},
     "hourly":{"time":["2026-12-06T04:00","2026-12-06T05:00","2026-12-06T06:00","2026-12-06T07:00","2026-12-06T08:00","2026-12-06T09:00","2026-12-06T10:00"],
       "temperature_2m":[-1,-1.5,-2,-2,-1,1,3],"precipitation_probability":[0,0,0,30,0,0,null],"weather_code":[0,0,1,61,2,3,3]},
     "daily":{"time":["2026-12-06","2026-12-07"],"weather_code":[3,61],"temperature_2m_max":[5.2,7],"temperature_2m_min":[-3.1,1],
       "precipitation_probability_max":[10,80],"sunrise":["2026-12-06T07:31","2026-12-07T07:32"],"sunset":["2026-12-06T17:14","2026-12-07T17:14"]}}
    """
    let lines = try JSONDecoder().decode(OpenMeteo.self, from: Data(json.utf8)).lines
    #expect(lines[0] == "Now 04:30: -1°C, feels -5°C, clear, wind 8 km/h")
    #expect(lines[1] == "Next hours: 07:00 -2°C light rain, rain chance 30%; 10:00 3°C overcast")
    #expect(lines[2] == "Today: -3°C to 5°C, overcast, rain chance 10%, sunrise 07:31, sunset 17:14")
    #expect(lines[3] == "Tomorrow: 1°C to 7°C, light rain, rain chance 80%, sunrise 07:32, sunset 17:14")
  }
}
