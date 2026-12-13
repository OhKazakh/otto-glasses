import ActivityKit
import UIKit
import Foundation

/// Keeps one Live Activity in step with Otto. Can only be started while the app
/// is in front; updates work in the background while wake mode keeps the app alive.
@MainActor
final class LiveStatus {
  typealias State = OttoActivityAttributes.ContentState
  typealias Kind = Activity<OttoActivityAttributes>

  /// Only the id is kept: Activity isn't Sendable, so it's looked up where it's used.
  private var activityId: String?
  private var phoneOnly = false
  private var last: State?
  private var lastPush = Date.distantPast
  private(set) var problem: String?

  /// If the app dies the lock screen would keep saying "Listening", so every
  /// update says how long it's good for and gets refreshed before then.
  static let staleAfter: TimeInterval = 15 * 60

  /// `nil` ends the activity.
  func show(_ state: State?, phoneOnly: Bool) async {
    guard let state else {
      await end()
      return
    }
    guard ActivityAuthorizationInfo().areActivitiesEnabled else {
      problem = "Live Activities are off for Otto in Settings."
      return
    }
    if let id = activityId, phoneOnly != self.phoneOnly || !Self.isActive(id) {
      await end()
    }
    // Timer only (no wake mode): the app gets suspended, so let the timer's end make it stale.
    var stale = Date().addingTimeInterval(Self.staleAfter)
    if state.status == .idle, let end = state.timerEnd { stale = min(stale, end.addingTimeInterval(2)) }
    let content = ActivityContent(state: state, staleDate: stale)
    if let id = activityId {
      guard state != last || Date().timeIntervalSince(lastPush) > Self.staleAfter / 2 else { return }
      await Self.update(id, content)
    } else {
      // Only the app in front may start one; becameActive() tries again.
      guard UIApplication.shared.applicationState == .active else { return }
      do {
        activityId = try Self.start(phoneOnly: phoneOnly, content)
        self.phoneOnly = phoneOnly
        problem = nil
      } catch {
        // Usually: started from the background. Tried again on the next change.
        problem = "Live Activity: \(error.localizedDescription)"
        return
      }
    }
    last = state
    lastPush = Date()
  }

  func end() async {
    activityId = nil
    last = nil
    await Self.endAll()
  }

  private nonisolated static func start(phoneOnly: Bool, _ content: ActivityContent<State>) throws -> String {
    try Kind.request(attributes: OttoActivityAttributes(phoneOnly: phoneOnly), content: content).id
  }

  private nonisolated static func isActive(_ id: String) -> Bool {
    Kind.activities.contains { $0.id == id && $0.activityState == .active }
  }

  private nonisolated static func update(_ id: String, _ content: ActivityContent<State>) async {
    await Kind.activities.first { $0.id == id }?.update(content)
  }

  /// Also clears leftovers from a run that was killed.
  private nonisolated static func endAll() async {
    for a in Kind.activities { await a.end(nil, dismissalPolicy: .immediate) }
  }
}
