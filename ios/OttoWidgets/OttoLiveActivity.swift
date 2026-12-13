import ActivityKit
import SwiftUI
import WidgetKit

@main
struct OttoWidgets: WidgetBundle {
  var body: some Widget { OttoLiveActivity() }
}

struct OttoLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: OttoActivityAttributes.self) { context in
      LockScreenView(state: context.state, phoneOnly: context.attributes.phoneOnly, stale: context.isStale)
        .padding()
        .activityBackgroundTint(Color.black.opacity(0.6))
        .activitySystemActionForegroundColor(.white)
    } dynamicIsland: { context in
      let state = context.state
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Label(state.status.title, systemImage: state.status.symbol).font(.caption.weight(.semibold))
        }
        DynamicIslandExpandedRegion(.trailing) {
          if let end = state.timerEnd, end > .now {
            Text(timerInterval: Date.now...end, countsDown: true).monospacedDigit().font(.caption)
              .frame(maxWidth: 60)
          } else if state.cameraOff {
            Image(systemName: "video.slash.fill").foregroundStyle(.orange)
          }
        }
        DynamicIslandExpandedRegion(.bottom) {
          if let line = state.line { Text(line).font(.footnote).lineLimit(2) }
        }
      } compactLeading: {
        Image(systemName: state.status.symbol).foregroundStyle(statusColor(state.status))
      } compactTrailing: {
        if let end = state.timerEnd, end > .now {
          Text(timerInterval: Date.now...end, countsDown: true).monospacedDigit().frame(maxWidth: 44)
        } else if state.cameraOff {
          Image(systemName: "video.slash.fill").foregroundStyle(.orange)
        }
      } minimal: {
        Image(systemName: state.status.symbol).foregroundStyle(statusColor(state.status))
      }
    }
  }
}

private func statusColor(_ status: OttoActivityAttributes.ContentState.Status) -> Color {
  switch status {
  case .listening: .red
  case .thinking, .speaking: .blue
  case .micDown: .orange
  default: .green
  }
}

struct LockScreenView: View {
  let state: OttoActivityAttributes.ContentState
  let phoneOnly: Bool
  let stale: Bool

  private var title: String {
    if let end = state.timerEnd, end <= .now { return "Timer done" }
    return stale ? "Otto (not running?)" : state.status.title
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Label(title, systemImage: state.status.symbol)
          .font(.headline)
          .foregroundStyle(stale ? Color.secondary : statusColor(state.status))
        Spacer()
        if state.cameraOff { Image(systemName: "video.slash.fill").foregroundStyle(.orange) }
        Text(phoneOnly ? "Phone" : "Glasses").font(.caption).foregroundStyle(.secondary)
      }
      if let end = state.timerEnd, end > .now {
        HStack {
          Image(systemName: "timer")
          Text(state.timerLabel ?? "Timer")
          Spacer()
          Text(timerInterval: Date.now...end, countsDown: true).monospacedDigit()
        }
        .font(.subheadline)
      }
      if let line = state.line {
        Text(line).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
      }
    }
    .foregroundStyle(.white)
  }
}
