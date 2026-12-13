import Contacts
import EventKit
import OttoCore
import Observation
import UIKit
import UserNotifications

/// Runs the brain's actions on the phone. Writes only ever get here after a spoken or tapped yes
/// (see Conversation); this type doesn't decide, it just does.
@Observable
@MainActor
final class PhoneActions {
  struct RunningTimer: Equatable {
    let id: String
    let end: Date
    let label: String?
  }

  /// Timers set from here that haven't gone off yet (soonest first). Lost if the app is killed;
  /// the notification still fires.
  private(set) var timers: [RunningTimer] = []

  enum Failure: Error, CustomStringConvertible {
    case noAccess(String), failed(String)
    var description: String {
      switch self {
      case .noAccess(let what): "No access to \(what). Allow it in Settings, Otto."
      case .failed(let why): why
      }
    }
  }

  @ObservationIgnored private let events = EKEventStore()
  @ObservationIgnored private let contacts = CNContactStore()
  @ObservationIgnored private var alerts: TimerAlerts!

  init(onTimer: @escaping @MainActor (String?) -> Void) {
    alerts = TimerAlerts { [weak self] id, label in
      self?.timers.removeAll { $0.id == id }
      onTimer(label)
    }
    UNUserNotificationCenter.current().delegate = alerts
  }

  /// Returns a short detail for the action result.
  func run(_ action: PhoneAction) async throws -> String {
    switch action {
    case .reminder(let title, let due):
      guard try await events.requestFullAccessToReminders() else { throw Failure.noAccess("Reminders") }
      let r = EKReminder(eventStore: events)
      r.title = title
      r.calendar = events.defaultCalendarForNewReminders()
      if let due {
        r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
        r.addAlarm(EKAlarm(absoluteDate: due))
      }
      try events.save(r, commit: true)
      return "reminder added"

    case .calendar(let title, let start, let end, let location, let url):
      guard try await events.requestWriteOnlyAccessToEvents() else { throw Failure.noAccess("Calendar") }
      let e = EKEvent(eventStore: events)
      e.title = title
      e.startDate = start
      e.endDate = end
      e.location = location
      e.url = url
      e.calendar = events.defaultCalendarForNewEvents
      try events.save(e, span: .thisEvent)
      return "event added"

    case .contact(let name, let phone, let email, let company):
      guard try await contacts.requestAccess(for: .contacts) else { throw Failure.noAccess("Contacts") }
      let c = CNMutableContact()
      c.givenName = name
      if let phone { c.phoneNumbers = [CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: phone))] }
      if let email { c.emailAddresses = [CNLabeledValue(label: CNLabelHome, value: email as NSString)] }
      if let company { c.organizationName = company }
      let save = CNSaveRequest()
      save.add(c, toContainerWithIdentifier: nil)
      try contacts.execute(save)
      return "contact saved"

    case .timer(let seconds, let label):
      let center = UNUserNotificationCenter.current()
      guard try await center.requestAuthorization(options: [.alert, .sound]) else { throw Failure.noAccess("notifications") }
      let content = UNMutableNotificationContent()
      content.title = label.map { "Timer: \($0)" } ?? "Timer"
      content.body = "Time's up."
      content.sound = .default
      if let label { content.userInfo = ["label": label] }
      let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(seconds), repeats: false)
      let id = "timer-\(UUID().uuidString)"
      try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
      dropFinishedTimers()
      timers.append(RunningTimer(id: id, end: Date().addingTimeInterval(TimeInterval(seconds)), label: label))
      timers.sort { $0.end < $1.end }
      return "timer set for \(seconds) s"

    case .map(let query):
      var parts = URLComponents(string: "maps://")!
      parts.queryItems = [URLQueryItem(name: "q", value: query)]
      guard let url = parts.url, await UIApplication.shared.open(url) else { throw Failure.failed("Couldn't open Maps.") }
      return "maps opened"

    case .photoRequest:
      return "next question takes a photo"
    }
  }

  // MARK: Reading (sent only when the question is about the schedule)

  /// Events in the next `hours` and open reminders that are overdue or due by then.
  /// Asks for full calendar access the first time.
  func agenda(hours: Int = 48) async -> [String] {
    var lines: [String] = []
    let now = Date()
    let until = now.addingTimeInterval(TimeInterval(hours) * 3600)
    if (try? await events.requestFullAccessToEvents()) == true {
      let start = Calendar.current.startOfDay(for: now)
      let found = events.events(matching: events.predicateForEvents(withStart: start, end: until, calendars: nil))
        .filter { $0.endDate > now }
        .sorted { $0.startDate < $1.startDate }
        .prefix(12)
      lines += found.map {
        AgendaLine.event(title: $0.title ?? "(no title)", start: $0.startDate, end: $0.endDate,
                         allDay: $0.isAllDay, location: $0.location)
      }
    } else {
      lines.append("(Calendar access isn't allowed for Otto.)")
    }
    if (try? await events.requestFullAccessToReminders()) == true {
      let reminders = await Self.fetchReminders(StoreBox(store: events), until: until)
      lines += reminders.prefix(8).map { AgendaLine.reminder(title: $0.title, due: $0.due) }
    } else {
      lines.append("(Reminders access isn't allowed for Otto.)")
    }
    return lines
  }

  private struct FoundReminder: Sendable {
    let title: String
    let due: Date?
  }

  /// EKEventStore is thread safe for fetches; the box only gets it past the checker.
  private struct StoreBox: @unchecked Sendable { let store: EKEventStore }

  /// Built outside the main actor: EventKit calls back on its own queue.
  private nonisolated static func fetchReminders(_ box: StoreBox, until: Date) async -> [FoundReminder] {
    let store = box.store
    let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: until, calendars: nil)
    return await withCheckedContinuation { cont in
      store.fetchReminders(matching: predicate) { found in
        let list = (found ?? [])
          .map { FoundReminder(title: $0.title ?? "(no title)", due: $0.dueDateComponents?.date) }
          .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
        cont.resume(returning: list)
      }
    }
  }

  /// Timers that went off while the app was in the background never reach `willPresent`.
  func dropFinishedTimers() {
    let now = Date()
    if timers.contains(where: { $0.end <= now }) { timers.removeAll { $0.end <= now } }
  }
}

/// Shows timer notifications while the app is open too, and tells Otto so it can say it.
final class TimerAlerts: NSObject, UNUserNotificationCenterDelegate, Sendable {
  private let onFire: @MainActor (String, String?) -> Void

  init(onFire: @escaping @MainActor (String, String?) -> Void) {
    self.onFire = onFire
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
    async -> UNNotificationPresentationOptions
  {
    let request = notification.request
    guard request.identifier.hasPrefix("timer-") else { return [.banner, .sound, .list] }
    let label = request.content.userInfo["label"] as? String
    await onFire(request.identifier, label)
    return [.banner, .sound, .list]
  }
}
