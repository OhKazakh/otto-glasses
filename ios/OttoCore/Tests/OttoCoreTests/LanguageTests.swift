import Foundation
import Testing
@testable import OttoCore

@Suite struct LanguageTests {
  struct Sample: Sendable {
    let lang: Lang, wake: String, rest: String, photo: String, weather: String, agenda: String
    let yes: String, no: String, cameraOff: String, time: String
  }

  static let samples: [Sample] = [
    .init(lang: .es, wake: "Oye Otto, ¿qué es esto?", rest: "qué es esto?", photo: "¿Qué es esto?",
          weather: "¿Necesito paraguas?", agenda: "¿Tengo alguna reunión hoy?", yes: "Sí", no: "No",
          cameraOff: "Apaga la cámara", time: "¿Qué hora es?"),
    .init(lang: .fr, wake: "Salut Otto, c'est quoi ?", rest: "c'est quoi ?", photo: "Qu'est-ce que c'est ?",
          weather: "Il pleut demain ?", agenda: "J'ai une réunion aujourd'hui ?", yes: "Oui", no: "Non",
          cameraOff: "Coupe la caméra", time: "Quelle heure est-il ?"),
    .init(lang: .de, wake: "Hallo Otto, was ist das?", rest: "was ist das?", photo: "Was ist das?",
          weather: "Wie wird das Wetter?", agenda: "Habe ich heute einen Termin?", yes: "Ja", no: "Nein",
          cameraOff: "Kamera aus", time: "Wie spät ist es?"),
    .init(lang: .pt, wake: "Oi Otto, o que é isto?", rest: "o que é isto?", photo: "O que é isto?",
          weather: "Vai ter chuva amanhã?", agenda: "Tenho alguma reunião hoje?", yes: "Sim", no: "Não",
          cameraOff: "Desligue a câmera", time: "Que horas são?"),
    .init(lang: .it, wake: "Ciao Otto, cosa vedi?", rest: "cosa vedi?", photo: "Cosa vedi?",
          weather: "Serve l'ombrello?", agenda: "Ho una riunione oggi?", yes: "Sì", no: "No",
          cameraOff: "Spegni la fotocamera", time: "Che ore sono?"),
    .init(lang: .ja, wake: "ヘイオットー、これは何？", rest: "これは何？", photo: "これは何？",
          weather: "今日の天気は？", agenda: "今日の予定は？", yes: "はい", no: "いいえ",
          cameraOff: "オットー、カメラオフ", time: "今何時？"),
  ]

  @Test(arguments: samples) func understands(_ s: Sample) {
    #expect(WakePhrase(custom: "hey otto", lang: s.lang).find(in: s.wake) == .init(rest: s.rest))
    #expect(PhotoIntent.needsPhoto(s.photo))
    #expect(WeatherIntent.needsWeather(s.weather))
    #expect(AgendaIntent.needsAgenda(s.agenda))
    #expect(YesNo.parse(s.yes) == .yes)
    #expect(YesNo.parse(s.no) == .no)
    #expect(CameraCommandParser.parse(s.cameraOff) == .off)
    #expect(ClockIntent.parse(s.time) == .time)
  }

  @Test(arguments: Lang.allCases) func everyLanguageIsComplete(_ lang: Lang) {
    let p = lang.pack
    for list in [p.wakePhrases, p.nameSpellings, p.photo, p.yes, p.no, p.stopWords, p.cameraOffCommands,
                 p.cameraOnCommands, p.timeQuestions, p.dateQuestions, p.agenda, p.sendEndings] {
      #expect(!list.isEmpty)
    }
    #expect(!(p.weatherWords + p.weatherStems).isEmpty)
    for line in [p.namedTimerLine, p.approvalLine, p.reminderLine, p.calendarLine, p.contactLine,
                 p.timeLine, p.dateLine] {
      #expect(line.contains("{}"))
    }
    #expect(!ClockIntent.time.answer(lang: lang).contains("{}"))
  }

  /// Words from one language mustn't fire on longer words in another.
  @Test func wholeWordsStayWhole() {
    #expect(!AgendaIntent.needsAgenda("How do you determine that?"))
    #expect(!WeatherIntent.needsWeather("Can you upgrade it?"))
    #expect(!PhotoIntent.needsPhoto("What time is it"))
  }
}
