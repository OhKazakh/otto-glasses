import Foundation

/// The languages Otto speaks. Everything that differs between them is in this file.
///
/// To add one: add a case here, write its `LanguagePack` below, and add its code to
/// `Lang` in `bridge/src/shared/protocol.ts` and the list in `bridge/src/gateway/page.html`.
public enum Lang: String, CaseIterable, Sendable, Identifiable {
  case en, ru, ko, es, fr, de, pt, it, ja
  public var id: String { rawValue }

  public var pack: LanguagePack {
    switch self {
    case .en: .english
    case .ru: .russian
    case .ko: .korean
    case .es: .spanish
    case .fr: .french
    case .de: .german
    case .pt: .portuguese
    case .it: .italian
    case .ja: .japanese
    }
  }

  public var voiceLocale: String { pack.voiceLocale }
  public var testSentence: String { pack.testSentence }

  /// One list from every language: speech may arrive in a language other than the selected one.
  static func all(_ field: KeyPath<LanguagePack, [String]>) -> [String] {
    allCases.flatMap { $0.pack[keyPath: field] }
  }
}

/// Phrases are lowercase. `{}` in a spoken line is replaced by the value.
public struct LanguagePack: Sendable {
  public let displayName: String
  public let englishName: String
  public let voiceLocale: String
  /// The assistant's name as this language's speech recognizer writes it.
  public let assistant: String
  /// Match photo, calendar and weather phrases as whole words, not inside longer ones.
  var wholeWords = false
  /// Written without spaces between words.
  var unspaced = false
  /// Find "here" and "this" inside words, for languages that attach particles.
  var cuesAnywhere = false
  public let testSentence: String

  // Listening
  let wakePhrases: [String]
  /// Ways speech-to-text spells the name.
  let nameSpellings: [String]
  var nameTwoWords: [String] = []
  /// Words that make a question need a photo.
  let photo: [String]
  /// Small print: worth a larger photo.
  let photoDetail: [String]
  let remember: [String]
  /// "Remember this …": the rest of the sentence is still coming.
  let leadIns: [String]
  /// "here", "this": the note is about something in view.
  let cues: [String]
  let yes: [String]
  let no: [String]
  let stopWords: [String]
  let cameraOffCommands: [String]
  let cameraOnCommands: [String]
  /// Polite words ignored around a command.
  let fillers: [String]
  let timeQuestions: [String]
  let dateQuestions: [String]
  let agenda: [String]
  /// Matched as whole words.
  var weatherWords: [String] = []
  /// Matched anywhere, for stems and languages without spaces.
  var weatherStems: [String] = []
  /// The brain ends an email read-back with one of these (see brain/CLAUDE.md).
  let sendEndings: [String]

  // Speaking
  let timeFormat: String
  let timeLine: String
  let dateFormat: String
  let dateLine: String
  let sendYes: String
  let sendNo: String
  public let cameraOffLine: String
  public let cameraOnLine: String
  public let allowedLine: String
  public let deniedLine: String
  public let noMacLine: String
  public let doneLine: String
  public let failedLine: String
  public let skippedLine: String
  public let timerLine: String
  public let namedTimerLine: String
  public let approvalLine: String
  let reminderLine: String
  let calendarLine: String
  let contactLine: String
  let yesOrNo: String
}

extension LanguagePack {
  static let english = LanguagePack(
    displayName: "English", englishName: "English", voiceLocale: "en-US", assistant: "Otto",
    testSentence: "Hi, I'm Otto. If you can hear this through your glasses, audio works.",
    wakePhrases: ["hey otto", "hi otto", "okay otto", "ok otto"],
    nameSpellings: ["otto", "oto", "otto's", "ottoh", "auto", "otter"],
    nameTwoWords: ["oh to", "ought to", "oh toe", "o to"],
    photo: [
      "what is this", "what's this", "whats this", "what is that", "what's that", "whats that",
      "what are these", "what are those", "what am i looking at", "what do you see", "what can you see",
      "look at this", "look at that", "look at the", "my cards", "on the table", "take a look", "have a look",
      "read this", "read that", "read it for me", "what does this say", "what does it say", "what does that say",
      "what's written", "translate this", "translate that", "how much is this", "how much does this cost",
      "what color is", "what colour is", "describe what", "describe this", "in front of me", "can you see",
      "is this ripe", "can i eat this", "how do i use this", "which one is", "what kind of", "what brand",
      "take a photo", "take a picture", "remember this", "this sign", "this menu", "this label", "this plant",
      "this dish", "this building", "this screen", "allergen", "any allerg", "ingredients in this",
      "price per", "per 100 g", "per hundred g", "which is cheaper", "is it worth",
    ],
    photoDetail: ["allergen", "any allerg", "ingredient", "small print", "this label", "price per", "per 100 g"],
    remember: ["remember"],
    leadIns: ["remember this", "remember that"],
    cues: ["this", "these", "here", "in my hand", "i put", "i left"],
    yes: ["yes", "yeah", "yep", "yup", "sure", "ok", "okay", "do it", "go ahead", "allow", "confirm", "please do", "send it"],
    no: ["no", "nope", "nah", "don't", "dont", "do not", "cancel", "stop", "deny", "never mind", "nevermind"],
    stopWords: ["stop"],
    cameraOffCommands: ["camera off", "turn off the camera", "turn the camera off", "turn camera off",
                        "stop the camera", "no camera"],
    cameraOnCommands: ["camera on", "turn on the camera", "turn the camera on", "turn camera on"],
    fillers: ["please", "thanks", "thank you"],
    timeQuestions: [
      "what time is it", "what's the time", "what is the time", "tell me the time", "time", "what time is it now",
      "what time is it right now", "do you know what time it is", "the time",
    ],
    dateQuestions: [
      "what's the date", "what is the date", "what date is it", "what day is it", "what's today's date",
      "what is today's date", "today's date", "what day is today", "what's the date today",
      "what is the date today", "what day is it today", "what's today",
    ],
    agenda: [
      "schedule", "calendar", "agenda", "meeting", "appointment", "reminder", "reminders", "busy", "free time",
      "what's next", "whats next", "what do i have", "do i have anything", "plans", "planned", "to do", "todo",
      "when is my", "what time is my", "event",
    ],
    weatherWords: [
      "weather", "temperature", "rain", "raining", "rainy", "umbrella", "snow", "snowing", "forecast",
      "degrees", "sunny", "windy", "cold", "hot", "warm", "jacket", "coat", "humid", "storm",
    ],
    sendEndings: ["send it"],
    timeFormat: "h:mm a", timeLine: "It's {}.", dateFormat: "EEEE, MMMM d", dateLine: "It's {}.",
    sendYes: "Yes, send it", sendNo: "No, don't send it",
    cameraOffLine: "Camera off.", cameraOnLine: "Camera on.",
    allowedLine: "OK, go ahead.", deniedLine: "OK, cancelled.", noMacLine: "I can't reach the Mac right now.",
    doneLine: "Done.", failedLine: "That didn't work.", skippedLine: "OK, skipped.",
    timerLine: "Timer done.", namedTimerLine: "Timer done: {}.", approvalLine: "Otto wants to: {}. Yes or no?",
    reminderLine: "Add a reminder: {}.", calendarLine: "Add to calendar: {}.", contactLine: "Save contact: {}.",
    yesOrNo: "Yes or no?")

  static let russian = LanguagePack(
    displayName: "Русский", englishName: "Russian", voiceLocale: "ru-RU", assistant: "Отто",
    testSentence: "Привет, я Отто. Если ты слышишь это в очках, звук работает.",
    wakePhrases: ["эй отто", "хей отто", "привет отто", "hey otto"],
    nameSpellings: ["отто", "ото", "отто'"],
    photo: [
      "что это", "что такое это", "что я вижу", "на что я смотрю", "что ты видишь", "посмотри", "глянь",
      "прочитай", "прочти", "что тут написано", "что здесь написано", "что написано", "переведи это",
      "сколько это стоит", "какого цвета", "опиши", "передо мной", "сфотографируй", "сделай фото",
      "запомни это", "аллерген", "что в составе", "какой состав", "за 100 грамм",
    ],
    photoDetail: ["аллерген", "состав"],
    remember: ["запомни"],
    leadIns: ["запомни это", "запомни что"],
    cues: ["это", "эти", "тут", "здесь", "в руке"],
    yes: ["да", "ага", "давай", "конечно", "подтверждаю", "разрешаю", "угу", "отправь", "отправляй"],
    no: ["нет", "не надо", "не нужно", "отмена", "отменить", "стоп", "запрещаю"],
    stopWords: ["стоп", "хватит"],
    cameraOffCommands: ["камера выкл", "камеру выключи", "выключи камеру", "камера выключена", "выключить камеру"],
    cameraOnCommands: ["камера вкл", "камеру включи", "включи камеру", "камера включена", "включить камеру"],
    fillers: ["пожалуйста"],
    timeQuestions: ["который час", "сколько времени", "сколько сейчас времени", "который сейчас час", "время",
                    "сколько время"],
    dateQuestions: ["какое сегодня число", "какой сегодня день", "какое число", "какая сегодня дата",
                    "какой сегодня день недели", "какое число сегодня", "какой день недели"],
    agenda: ["расписан", "календар", "встреч", "напомин", "занят", "планы", "запланир", "дела", "что у меня",
             "во сколько у меня", "когда у меня"],
    weatherStems: ["погод", "температур", "дожд", "зонт", "снег", "прогноз", "холодно", "жарко", "градус",
                   "ветрен", "куртк"],
    sendEndings: ["отправить"],
    timeFormat: "H:mm", timeLine: "Сейчас {}.", dateFormat: "EEEE, d MMMM", dateLine: "Сегодня {}.",
    sendYes: "Да, отправь", sendNo: "Нет, не отправляй",
    cameraOffLine: "Камера выключена.", cameraOnLine: "Камера включена.",
    allowedLine: "Хорошо, делаю.", deniedLine: "Хорошо, отменил.", noMacLine: "Не могу связаться с Маком.",
    doneLine: "Готово.", failedLine: "Не получилось.", skippedLine: "Хорошо, пропускаю.",
    timerLine: "Время вышло.", namedTimerLine: "Таймер: {}, время вышло.", approvalLine: "Отто хочет: {}. Да или нет?",
    reminderLine: "Добавить напоминание: {}.", calendarLine: "Добавить в календарь: {}.",
    contactLine: "Сохранить контакт: {}.", yesOrNo: "Да или нет?")

  static let korean = LanguagePack(
    displayName: "한국어", englishName: "Korean", voiceLocale: "ko-KR", assistant: "오토",
    cuesAnywhere: true, testSentence: "안녕하세요, 저는 오토예요. 안경에서 이 소리가 들리면 오디오가 작동하는 거예요.",
    wakePhrases: ["헤이 오토", "오토야", "hey otto"],
    nameSpellings: ["오토", "오토야"],
    photo: [
      "이게 뭐", "이거 뭐", "이건 뭐", "저게 뭐", "저거 뭐", "저건 뭐", "뭐가 보여", "봐 줘", "봐줘", "보여 줘",
      "읽어", "뭐라고 써", "뭐라고 적", "번역해", "이거 얼마", "이게 얼마", "무슨 색", "설명해", "내 앞에",
      "사진 찍어", "이거 기억", "알레르기", "성분", "그램당", "g당",
    ],
    photoDetail: ["성분", "알레르기"],
    remember: ["기억"],
    leadIns: ["이거 기억해", "이거 기억해 줘"],
    cues: ["이거", "이것", "여기", "손에"],
    yes: ["네", "예", "응", "어", "좋아", "그래", "해 줘", "해줘", "허용", "보내 주세요", "보내 줘", "보내줘", "보내"],
    no: ["아니", "아니요", "아니오", "아뇨", "취소", "하지 마", "하지마", "안 돼", "안돼"],
    stopWords: ["그만", "멈춰"],
    cameraOffCommands: ["카메라 꺼", "카메라 끄기", "카메라 꺼줘", "카메라 오프"],
    cameraOnCommands: ["카메라 켜", "카메라 켜기", "카메라 켜줘", "카메라 온"],
    fillers: [],
    timeQuestions: ["몇 시야", "지금 몇 시야", "몇 시예요", "지금 몇 시예요", "몇 시지", "지금 몇 시지", "시간 알려줘",
                    "지금 몇 시"],
    dateQuestions: ["오늘 며칠이야", "오늘 며칠", "며칠이야", "오늘 무슨 요일이야", "오늘 날짜", "오늘 날짜 알려줘",
                    "무슨 요일이야", "오늘 며칠이에요", "오늘 무슨 요일이에요"],
    agenda: ["일정", "캘린더", "달력", "약속", "미팅", "회의", "리마인더", "미리 알림", "할 일", "스케줄", "바빠", "뭐 있"],
    weatherStems: ["날씨", "기온", "비 와", "비와", "비 올", "비올", "우산", "눈 와", "눈와", "예보", "추워", "추울", "더워",
                   "더울", "몇 도"],
    sendEndings: ["보낼까요"],
    timeFormat: "a h시 m분", timeLine: "지금 {}이에요.", dateFormat: "M월 d일 EEEE", dateLine: "오늘은 {}이에요.",
    sendYes: "네, 보내 주세요", sendNo: "아니요, 보내지 마세요",
    cameraOffLine: "카메라 껐어요.", cameraOnLine: "카메라 켰어요.",
    allowedLine: "네, 진행할게요.", deniedLine: "네, 취소했어요.", noMacLine: "지금 맥에 연결할 수 없어요.",
    doneLine: "완료했어요.", failedLine: "안 됐어요.", skippedLine: "네, 안 할게요.",
    timerLine: "타이머 끝났어요.", namedTimerLine: "{} 타이머 끝났어요.", approvalLine: "오토가 이걸 하려고 해요: {}. 할까요?",
    reminderLine: "미리 알림 추가: {}.", calendarLine: "캘린더에 추가: {}.", contactLine: "연락처 저장: {}.",
    yesOrNo: "할까요?")

  static let spanish = LanguagePack(
    displayName: "Español", englishName: "Spanish", voiceLocale: "es-ES", assistant: "Otto", wholeWords: true,
    testSentence: "Hola, soy Otto. Si oyes esto en las gafas, el audio funciona.",
    wakePhrases: ["oye otto", "hola otto", "hey otto"],
    nameSpellings: ["otto", "oto"],
    photo: [
      "qué es esto", "que es esto", "qué es eso", "qué estoy mirando", "qué ves", "mira esto", "lee esto",
      "qué dice", "qué pone", "traduce esto", "cuánto cuesta esto", "de qué color", "describe esto",
      "delante de mí", "haz una foto", "toma una foto", "saca una foto", "recuerda esto", "esta etiqueta",
      "este menú", "este cartel", "este plato", "este edificio", "esta planta", "esta pantalla",
      "puedo comer esto", "cómo se usa esto", "qué marca", "alérgeno", "alérgenos", "ingredientes de esto",
      "precio por", "por cien gramos", "vale la pena",
    ],
    photoDetail: ["alérgeno", "alérgenos", "ingredientes", "letra pequeña", "esta etiqueta", "precio por"],
    remember: ["recuerda"],
    leadIns: ["recuerda esto", "recuerda que"],
    cues: ["esto", "aquí", "en mi mano"],
    yes: ["sí", "si", "claro", "vale", "hazlo", "adelante", "confirmo", "envíalo"],
    no: ["no", "cancela", "cancelar", "déjalo", "detente"],
    stopWords: ["detente", "basta", "silencio"],
    cameraOffCommands: ["apaga la cámara", "cámara apagada", "desactiva la cámara"],
    cameraOnCommands: ["enciende la cámara", "cámara encendida", "activa la cámara"],
    fillers: ["por favor"],
    timeQuestions: ["qué hora es", "que hora es", "dime la hora", "qué hora tienes"],
    dateQuestions: ["qué día es hoy", "qué fecha es hoy", "cuál es la fecha", "a qué día estamos"],
    agenda: ["agenda", "horario", "calendario", "reunión", "reuniones", "cita", "citas", "recordatorio",
             "recordatorios", "ocupado", "ocupada", "planes", "qué tengo", "que tengo", "evento", "eventos"],
    weatherWords: ["qué tiempo", "tiempo hace", "clima", "temperatura", "lluvia", "llover", "lloverá", "llueve",
                   "paraguas", "nieve", "nevar", "pronóstico", "grados", "calor", "frío", "chaqueta", "abrigo",
                   "tormenta"],
    sendEndings: ["lo envío"],
    timeFormat: "H:mm", timeLine: "La hora es {}.", dateFormat: "EEEE, d 'de' MMMM", dateLine: "Hoy es {}.",
    sendYes: "Sí, envíalo", sendNo: "No, no lo envíes",
    cameraOffLine: "Cámara apagada.", cameraOnLine: "Cámara encendida.",
    allowedLine: "Vale, adelante.", deniedLine: "Vale, cancelado.", noMacLine: "Ahora no puedo conectar con el Mac.",
    doneLine: "Hecho.", failedLine: "No ha funcionado.", skippedLine: "Vale, lo omito.",
    timerLine: "Se acabó el temporizador.", namedTimerLine: "Se acabó el temporizador: {}.",
    approvalLine: "Otto quiere: {}. ¿Sí o no?",
    reminderLine: "Añadir un recordatorio: {}.", calendarLine: "Añadir al calendario: {}.",
    contactLine: "Guardar contacto: {}.", yesOrNo: "¿Sí o no?")

  static let french = LanguagePack(
    displayName: "Français", englishName: "French", voiceLocale: "fr-FR", assistant: "Otto", wholeWords: true,
    testSentence: "Salut, c'est Otto. Si tu entends ceci dans les lunettes, le son fonctionne.",
    wakePhrases: ["salut otto", "hé otto", "dis otto", "hey otto"],
    nameSpellings: ["otto", "oto"],
    photo: [
      "qu'est-ce que c'est", "c'est quoi", "qu'est-ce que je regarde", "qu'est-ce que tu vois", "regarde ça",
      "regarde ceci", "lis ça", "lis ceci", "qu'est-ce qui est écrit", "traduis ça", "combien ça coûte",
      "de quelle couleur", "décris", "devant moi", "prends une photo", "retiens ça", "souviens-toi de ça",
      "cette étiquette", "ce menu", "ce panneau", "ce plat", "ce bâtiment", "cette plante", "cet écran",
      "je peux manger ça", "comment ça s'utilise", "quelle marque", "allergène", "allergènes", "prix au kilo",
      "prix pour cent grammes", "ça vaut le coup",
    ],
    photoDetail: ["allergène", "allergènes", "ingrédients", "petits caractères", "cette étiquette", "prix au kilo"],
    remember: ["retiens", "souviens-toi", "rappelle-toi"],
    leadIns: ["retiens ça", "retiens que", "souviens-toi de ça", "souviens-toi que"],
    cues: ["ça", "ceci", "ici", "dans ma main"],
    yes: ["oui", "ouais", "d'accord", "vas-y", "bien sûr", "envoie-le", "envoie"],
    no: ["non", "annule", "annuler", "arrête", "laisse tomber"],
    stopWords: ["arrête", "silence", "tais-toi"],
    cameraOffCommands: ["coupe la caméra", "éteins la caméra", "caméra éteinte", "désactive la caméra"],
    cameraOnCommands: ["active la caméra", "allume la caméra", "caméra allumée", "réactive la caméra"],
    fillers: ["s'il te plaît", "s'il vous plaît"],
    timeQuestions: ["quelle heure est-il", "il est quelle heure", "quelle heure il est", "donne-moi l'heure"],
    dateQuestions: ["quelle est la date", "quel jour sommes-nous", "on est quel jour", "quel jour on est",
                    "la date d'aujourd'hui"],
    agenda: ["agenda", "emploi du temps", "calendrier", "planning", "réunion", "réunions", "rendez-vous", "rappel",
             "rappels", "occupé", "occupée", "prévu", "qu'est-ce que j'ai", "à faire", "événement"],
    weatherWords: ["météo", "quel temps", "température", "pluie", "pleuvoir", "pleut", "parapluie", "neige",
                   "neiger", "prévisions", "degrés", "chaud", "froid", "veste", "manteau", "orage"],
    sendEndings: ["je l'envoie"],
    timeFormat: "HH:mm", timeLine: "Il est {}.", dateFormat: "EEEE d MMMM", dateLine: "Nous sommes {}.",
    sendYes: "Oui, envoie-le", sendNo: "Non, ne l'envoie pas",
    cameraOffLine: "Caméra coupée.", cameraOnLine: "Caméra activée.",
    allowedLine: "D'accord, je le fais.", deniedLine: "D'accord, annulé.",
    noMacLine: "Je n'arrive pas à joindre le Mac.",
    doneLine: "C'est fait.", failedLine: "Ça n'a pas marché.", skippedLine: "D'accord, je passe.",
    timerLine: "Minuteur terminé.", namedTimerLine: "Minuteur terminé : {}.",
    approvalLine: "Otto veut : {}. Oui ou non ?",
    reminderLine: "Ajouter un rappel : {}.", calendarLine: "Ajouter au calendrier : {}.",
    contactLine: "Enregistrer le contact : {}.", yesOrNo: "Oui ou non ?")

  static let german = LanguagePack(
    displayName: "Deutsch", englishName: "German", voiceLocale: "de-DE", assistant: "Otto", wholeWords: true,
    testSentence: "Hallo, ich bin Otto. Wenn du das in der Brille hörst, funktioniert der Ton.",
    wakePhrases: ["hey otto", "hallo otto", "hi otto"],
    nameSpellings: ["otto", "oto"],
    photo: [
      "was ist das", "was sehe ich", "was siehst du", "schau dir das an", "sieh dir das an", "schau mal",
      "lies das", "was steht da", "was steht hier", "übersetze das", "übersetz das", "wie viel kostet das",
      "was kostet das", "welche farbe", "beschreibe", "vor mir", "mach ein foto", "mach ein bild",
      "merk dir das", "dieses etikett", "diese speisekarte", "dieses schild", "dieses gericht",
      "dieses gebäude", "diese pflanze", "dieser bildschirm", "kann ich das essen", "wie benutze ich das",
      "welche marke", "allergen", "allergene", "preis pro", "pro 100 gramm", "lohnt sich das",
    ],
    photoDetail: ["allergen", "allergene", "zutaten", "kleingedruckte", "dieses etikett", "preis pro"],
    remember: ["merk dir", "merke dir", "erinnere dich"],
    leadIns: ["merk dir das", "merke dir das", "merk dir dass"],
    cues: ["das hier", "hier", "in meiner hand"],
    yes: ["ja", "jawohl", "klar", "mach das", "mach es", "erlauben", "bestätigen", "senden", "sende es"],
    no: ["nein", "nee", "nicht", "abbrechen", "lass es", "stopp"],
    stopWords: ["stopp", "halt", "ruhe", "aufhören"],
    cameraOffCommands: ["kamera aus", "kamera ausschalten", "schalte die kamera aus", "mach die kamera aus"],
    cameraOnCommands: ["kamera an", "kamera einschalten", "schalte die kamera ein", "mach die kamera an"],
    fillers: ["bitte"],
    timeQuestions: ["wie spät ist es", "wie viel uhr ist es", "wieviel uhr ist es", "uhrzeit"],
    dateQuestions: ["welches datum ist heute", "welcher tag ist heute", "der wievielte ist heute",
                    "welchen tag haben wir"],
    agenda: ["termin", "termine", "kalender", "zeitplan", "besprechung", "meeting", "verabredung", "erinnerung",
             "erinnerungen", "beschäftigt", "pläne", "geplant", "was habe ich", "was steht an", "zu tun"],
    weatherWords: ["wetter", "temperatur", "regen", "regnen", "regnet", "regenschirm", "schnee", "schneit",
                   "vorhersage", "grad", "warm", "kalt", "heiß", "jacke", "mantel", "sturm", "gewitter"],
    sendEndings: ["es senden"],
    timeFormat: "H:mm", timeLine: "Es ist {} Uhr.", dateFormat: "EEEE, d. MMMM", dateLine: "Heute ist {}.",
    sendYes: "Ja, senden", sendNo: "Nein, nicht senden",
    cameraOffLine: "Kamera aus.", cameraOnLine: "Kamera an.",
    allowedLine: "Okay, ich mache das.", deniedLine: "Okay, abgebrochen.",
    noMacLine: "Ich erreiche den Mac gerade nicht.",
    doneLine: "Erledigt.", failedLine: "Das hat nicht geklappt.", skippedLine: "Okay, übersprungen.",
    timerLine: "Der Timer ist abgelaufen.", namedTimerLine: "Der Timer ist abgelaufen: {}.",
    approvalLine: "Otto möchte: {}. Ja oder nein?",
    reminderLine: "Erinnerung hinzufügen: {}.", calendarLine: "In den Kalender eintragen: {}.",
    contactLine: "Kontakt speichern: {}.", yesOrNo: "Ja oder nein?")

  static let portuguese = LanguagePack(
    displayName: "Português", englishName: "Portuguese", voiceLocale: "pt-BR", assistant: "Otto", wholeWords: true,
    testSentence: "Oi, eu sou o Otto. Se você ouve isto nos óculos, o áudio está funcionando.",
    wakePhrases: ["ei otto", "oi otto", "olá otto", "hey otto"],
    nameSpellings: ["otto", "oto"],
    photo: [
      "o que é isto", "o que é isso", "o que estou olhando", "o que você vê", "olha isto", "olha isso",
      "veja isto", "leia isto", "leia isso", "o que está escrito", "traduza isto", "traduz isso",
      "quanto custa isto", "quanto custa isso", "que cor é", "descreva", "na minha frente", "tire uma foto",
      "tira uma foto", "lembre disto", "lembra disso", "este rótulo", "este cardápio", "esta placa",
      "este prato", "este prédio", "esta planta", "esta tela", "posso comer isso", "como se usa isso",
      "que marca", "alérgeno", "alérgenos", "preço por", "por 100 gramas", "vale a pena",
    ],
    photoDetail: ["alérgeno", "alérgenos", "ingredientes", "letras miúdas", "este rótulo", "preço por"],
    remember: ["lembre", "lembra", "memorize"],
    leadIns: ["lembre disto", "lembra disso", "lembre que", "lembra que"],
    cues: ["isto", "isso", "disto", "disso", "aqui", "na minha mão"],
    yes: ["sim", "claro", "pode", "pode ser", "faça", "confirmo", "envie", "envia", "pode enviar"],
    no: ["não", "nao", "cancela", "cancelar", "deixa", "pare"],
    stopWords: ["pare", "parar", "chega", "silêncio"],
    cameraOffCommands: ["desligar a câmera", "desligue a câmera", "desliga a câmera", "câmera desligada"],
    cameraOnCommands: ["ligar a câmera", "ligue a câmera", "liga a câmera", "câmera ligada"],
    fillers: ["por favor"],
    timeQuestions: ["que horas são", "que hora é", "que horas são agora"],
    dateQuestions: ["que dia é hoje", "que data é hoje", "qual é a data", "qual a data de hoje"],
    agenda: ["agenda", "calendário", "horário", "reunião", "reuniões", "compromisso", "compromissos", "consulta",
             "lembrete", "lembretes", "ocupado", "ocupada", "planos", "o que eu tenho", "o que tenho", "evento",
             "eventos"],
    weatherWords: ["como está o tempo", "previsão do tempo", "clima", "temperatura", "chuva", "chover",
                   "chovendo", "guarda-chuva", "neve", "nevar", "graus", "calor", "frio", "casaco", "jaqueta",
                   "tempestade"],
    sendEndings: ["posso enviar"],
    timeFormat: "H:mm", timeLine: "O horário é {}.", dateFormat: "EEEE, d 'de' MMMM", dateLine: "Hoje é {}.",
    sendYes: "Sim, envie", sendNo: "Não envie",
    cameraOffLine: "Câmera desligada.", cameraOnLine: "Câmera ligada.",
    allowedLine: "Certo, vou fazer.", deniedLine: "Certo, cancelado.",
    noMacLine: "Não consigo falar com o Mac agora.",
    doneLine: "Pronto.", failedLine: "Não funcionou.", skippedLine: "Certo, pulei.",
    timerLine: "O timer terminou.", namedTimerLine: "O timer terminou: {}.",
    approvalLine: "O Otto quer: {}. Sim ou não?",
    reminderLine: "Adicionar um lembrete: {}.", calendarLine: "Adicionar ao calendário: {}.",
    contactLine: "Salvar contato: {}.", yesOrNo: "Sim ou não?")

  static let italian = LanguagePack(
    displayName: "Italiano", englishName: "Italian", voiceLocale: "it-IT", assistant: "Otto", wholeWords: true,
    testSentence: "Ciao, sono Otto. Se senti questo negli occhiali, l'audio funziona.",
    wakePhrases: ["ehi otto", "ciao otto", "hey otto"],
    nameSpellings: ["otto", "oto"],
    photo: [
      "che cos'è questo", "cos'è questo", "cos'è quello", "cosa sto guardando", "cosa vedi", "guarda questo",
      "guarda qui", "leggi questo", "cosa c'è scritto", "traduci questo", "quanto costa questo",
      "di che colore", "descrivi", "davanti a me", "fai una foto", "scatta una foto", "ricorda questo",
      "ricordati questo", "questa etichetta", "questo menù", "questo menu", "questo cartello",
      "questo piatto", "questo edificio", "questa pianta", "questo schermo", "posso mangiare questo",
      "come si usa questo", "che marca", "allergene", "allergeni", "prezzo al chilo", "per cento grammi",
      "ne vale la pena",
    ],
    photoDetail: ["allergene", "allergeni", "ingredienti", "scritte piccole", "questa etichetta", "prezzo al chilo"],
    remember: ["ricorda", "ricordati", "memorizza"],
    leadIns: ["ricorda questo", "ricordati questo", "ricorda che", "ricordati che"],
    cues: ["qui", "qua", "in mano"],
    yes: ["sì", "si", "certo", "va bene", "fallo", "confermo", "consenti", "invialo", "invia"],
    no: ["no", "annulla", "lascia perdere", "fermati", "non farlo"],
    stopWords: ["basta", "fermati", "silenzio"],
    cameraOffCommands: ["spegni la fotocamera", "spegni la telecamera", "fotocamera spenta"],
    cameraOnCommands: ["accendi la fotocamera", "accendi la telecamera", "fotocamera accesa"],
    fillers: ["per favore"],
    timeQuestions: ["che ore sono", "che ora è", "dimmi l'ora"],
    dateQuestions: ["che giorno è oggi", "che data è oggi", "quanti ne abbiamo oggi", "qual è la data di oggi"],
    agenda: ["agenda", "calendario", "orario", "riunione", "riunioni", "appuntamento", "appuntamenti",
             "promemoria", "impegnato", "impegnata", "impegni", "programmi", "cosa ho", "che cosa ho", "da fare",
             "evento", "eventi"],
    weatherWords: ["meteo", "che tempo fa", "temperatura", "pioggia", "piovere", "piove", "ombrello", "neve",
                   "nevicare", "previsioni", "gradi", "caldo", "freddo", "giacca", "cappotto", "temporale"],
    sendEndings: ["lo invio"],
    timeFormat: "HH:mm", timeLine: "L'orario è {}.", dateFormat: "EEEE d MMMM", dateLine: "Oggi è {}.",
    sendYes: "Sì, invialo", sendNo: "No, non inviarlo",
    cameraOffLine: "Fotocamera spenta.", cameraOnLine: "Fotocamera accesa.",
    allowedLine: "Va bene, procedo.", deniedLine: "Va bene, annullato.",
    noMacLine: "Non riesco a raggiungere il Mac.",
    doneLine: "Fatto.", failedLine: "Non ha funzionato.", skippedLine: "Va bene, salto.",
    timerLine: "Timer scaduto.", namedTimerLine: "Timer scaduto: {}.", approvalLine: "Otto vuole: {}. Sì o no?",
    reminderLine: "Aggiungere un promemoria: {}.", calendarLine: "Aggiungere al calendario: {}.",
    contactLine: "Salvare il contatto: {}.", yesOrNo: "Sì o no?")

  static let japanese = LanguagePack(
    displayName: "日本語", englishName: "Japanese", voiceLocale: "ja-JP", assistant: "オットー", unspaced: true,
    cuesAnywhere: true,
    testSentence: "こんにちは、オットーです。メガネからこの音が聞こえれば、音声は正常です。",
    wakePhrases: ["ヘイ オットー", "ヘイオットー", "ねえ オットー", "ねえオットー", "hey otto"],
    nameSpellings: ["オットー", "オット", "おっとー", "夫"],
    photo: [
      "これは何", "これ何", "これなに", "これはなに", "それは何", "何が見える", "何を見て", "これを見て", "これ見て",
      "読んで", "何て書いて", "なんて書いて", "翻訳して", "これいくら", "これはいくら", "何色", "説明して", "目の前",
      "写真を撮って", "写真撮って", "これ覚えて", "これを覚えて", "このラベル", "このメニュー", "この看板",
      "この料理", "この建物", "この植物", "この画面", "食べられる", "どう使う", "どのブランド", "アレルゲン",
      "アレルギー", "原材料", "グラムあたり", "買う価値",
    ],
    photoDetail: ["アレルゲン", "アレルギー", "原材料", "このラベル", "グラムあたり"],
    remember: ["覚えて"],
    leadIns: ["これ覚えて", "これを覚えて", "覚えておいて"],
    cues: ["これ", "ここ", "手に"],
    yes: ["はい", "うん", "ええ", "いいよ", "お願い", "お願いします", "はいお願いします", "許可", "はい送ってください", "送ってください", "送って"],
    no: ["いいえ", "いや", "だめ", "やめて", "キャンセル", "やめとく", "違う"],
    stopWords: ["ストップ", "やめて", "止めて", "静かに"],
    cameraOffCommands: ["カメラオフ", "カメラを切って", "カメラを消して", "カメラ停止"],
    cameraOnCommands: ["カメラオン", "カメラをつけて", "カメラを入れて", "カメラ再開"],
    fillers: ["ください"],
    timeQuestions: ["今何時", "いま何時", "何時", "今何時ですか", "何時ですか"],
    dateQuestions: ["今日は何日", "今日何日", "今日は何曜日", "今日の日付"],
    agenda: ["予定", "カレンダー", "スケジュール", "会議", "打ち合わせ", "ミーティング", "約束", "リマインダー",
             "忙しい", "やること"],
    weatherStems: ["天気", "気温", "雨", "傘", "雪", "予報", "暑い", "寒い", "何度"],
    sendEndings: ["送りますか"],
    timeFormat: "H時m分", timeLine: "今は{}です。", dateFormat: "M月d日 EEEE", dateLine: "今日は{}です。",
    sendYes: "はい、送ってください", sendNo: "いいえ、送らないでください",
    cameraOffLine: "カメラをオフにしました。", cameraOnLine: "カメラをオンにしました。",
    allowedLine: "はい、実行します。", deniedLine: "はい、キャンセルしました。", noMacLine: "今Macに接続できません。",
    doneLine: "完了しました。", failedLine: "うまくいきませんでした。", skippedLine: "はい、やめておきます。",
    timerLine: "タイマーが終わりました。", namedTimerLine: "{}のタイマーが終わりました。",
    approvalLine: "オットーが実行しようとしています：{}。いいですか？",
    reminderLine: "リマインダーを追加：{}。", calendarLine: "カレンダーに追加：{}。", contactLine: "連絡先を保存：{}。",
    yesOrNo: "いいですか？")
}
