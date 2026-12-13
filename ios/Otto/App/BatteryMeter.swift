import Foundation
import Observation
import UIKit

/// Battery drain per setup ("Glasses, wake on", "Phone, wake off"…), measured while
/// unplugged. iOS reports the level in 1% steps on recent iPhones (5% on some), so
/// runs shorter than ~20 minutes are rough.
@Observable
@MainActor
final class BatteryMeter {
  struct Run: Codable, Identifiable, Equatable {
    var id = UUID()
    let setup: String
    let start: Date
    var end: Date
    let startLevel: Float
    var endLevel: Float

    var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
    var dropped: Float { (startLevel - endLevel) * 100 }
    /// Percent per hour, once there's enough to say anything.
    var perHour: Double? {
      let hours = end.timeIntervalSince(start) / 3600
      guard hours >= 1.0 / 6, dropped >= 0 else { return nil }
      return Double(dropped) / hours
    }
  }

  private(set) var current: Run?
  private(set) var history: [Run] = []
  private(set) var charging = false
  @ObservationIgnored private var setup = ""
  @ObservationIgnored private var observers: [any NSObjectProtocol] = []
  private static let key = "otto.batteryRuns"

  init() {
    UIDevice.current.isBatteryMonitoringEnabled = true
    if let data = UserDefaults.standard.data(forKey: Self.key),
       let runs = try? JSONDecoder().decode([Run].self, from: data) {
      history = runs
    }
    let center = NotificationCenter.default
    for name in [UIDevice.batteryLevelDidChangeNotification, UIDevice.batteryStateDidChangeNotification] {
      observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        Task { @MainActor in self?.sample() }
      })
    }
  }

  /// Call whenever the setup changes; closes the current run and starts a new one.
  func set(setup: String) {
    guard setup != self.setup else { return }
    self.setup = setup
    close()
    sample()
  }

  /// Also called from a timer while the app runs, so `end` stays current.
  func sample() {
    let device = UIDevice.current
    let level = device.batteryLevel
    charging = device.batteryState == .charging || device.batteryState == .full
    guard level >= 0 else { return }  // simulator / unknown
    if charging {
      close()
      return
    }
    if current == nil {
      current = Run(setup: setup, start: Date(), end: Date(), startLevel: level, endLevel: level)
    } else {
      current?.end = Date()
      current?.endLevel = level
    }
  }

  private func close() {
    guard let run = current else { return }
    current = nil
    guard run.minutes >= 10 else { return }
    history.insert(run, at: 0)
    if history.count > 20 { history.removeLast() }
    if let data = try? JSONEncoder().encode(history) { UserDefaults.standard.set(data, forKey: Self.key) }
  }

  func clearHistory() {
    history = []
    UserDefaults.standard.removeObject(forKey: Self.key)
  }
}
