import OttoCore
import SwiftUI

// MARK: - Mac pairing

struct MacSection: View {
  @Bindable var bridge: BridgeClient
  @State private var token = ""

  var body: some View {
    Section {
      TextField("Mac's Tailscale name (mac-name.tailnet.ts.net)", text: $bridge.host)
        .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled()
      SecureField(bridge.hasToken ? "Token saved (paste to replace)" : "Pairing token", text: $token)
        .textInputAutocapitalization(.never).autocorrectionDisabled()
      Button(bridge.hasToken && token.isEmpty ? "Reconnect" : "Pair and connect") {
        bridge.pair(host: bridge.host, token: token)
        token = ""
      }
      .disabled(bridge.host.isEmpty || (!bridge.hasToken && token.isEmpty))
      if bridge.hasToken {
        Button("Forget token", role: .destructive) { bridge.forget() }
      }
    } header: {
      Text("Mac")
    } footer: {
      Text("The token is OTTO_TOKEN in bridge/.env on the Mac. Copy it there and paste here (Universal Clipboard). It's kept in this iPhone's Keychain.")
    }
  }
}

// MARK: - Turn timings

struct TurnsSection: View {
  var talk: Conversation

  var body: some View {
    Section("Question timings (this session)") {
      if talk.turns.isEmpty {
        Text("Ask a few questions, with and without a photo.").foregroundStyle(.secondary)
      }
      ForEach(talk.turns.prefix(8)) { t in
        VStack(alignment: .leading, spacing: 2) {
          HStack {
            Text("\(t.source)\(t.hasImage ? " + photo" : "")").font(.footnote)
            if t.outcome != "ok" { Text(t.outcome).font(.caption).foregroundStyle(.orange) }
            Spacer()
            Text("\(t.totalMs) ms").font(.footnote.monospacedDigit())
          }
          Text(TurnMeasurement.stageNames.compactMap { n in t.stages[n].map { "\(n) \($0)" } }.joined(separator: " · "))
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
      }
      if !talk.turns.isEmpty {
        ShareLink("Share as CSV", item: TurnMeasurement.csv(talk.turns.reversed()))
      }
    }
  }
}
