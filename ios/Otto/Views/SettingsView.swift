import SwiftUI

enum SettingsPage: Hashable {
  case all, glasses, voice, wake, mac, aboutMe, privacy, diagnostics

  var title: String {
    switch self {
    case .all: "Settings"
    case .glasses: "Glasses"
    case .voice: "Voice and language"
    case .wake: "Wake word"
    case .mac: "Mac"
    case .aboutMe: "About me"
    case .privacy: "Privacy and storage"
    case .diagnostics: "Diagnostics"
    }
  }

  var icon: String {
    switch self {
    case .all: "gearshape"
    case .glasses: "eyeglasses"
    case .voice: "speaker.wave.2"
    case .wake: "ear"
    case .mac: "desktopcomputer"
    case .aboutMe: "person"
    case .privacy: "hand.raised"
    case .diagnostics: "stethoscope"
    }
  }
}

/// The settings index and each of its pages.
struct SettingsPageView: View {
  let page: SettingsPage
  @Bindable var model: AppModel
  /// Something was asked from a settings page: go back to see the answer.
  var asked: () -> Void

  var body: some View {
    Form {
      switch page {
      case .all:
        Section {
          if model.mode == .glasses { link(.glasses) }
          link(.voice)
          link(.wake)
        }
        Section {
          link(.mac)
          link(.aboutMe)
          link(.privacy)
        }
        Section { link(.diagnostics) }
      case .glasses:
        GlassesSection(glasses: model.glasses)
        NodSection(model: model, glasses: model.glasses)
      case .voice:
        AudioSection(model: model, audio: model.audio)
        SpotifySection(spotify: model.spotify)
      case .wake:
        WakeSection(model: model, wake: model.conversation.wake)
      case .mac:
        Section { LabeledContent("Status", value: macText) }
        MacSection(bridge: model.bridge)
      case .aboutMe:
        AboutMeSection(talk: model.conversation, bridge: model.bridge, asked: asked)
      case .privacy:
        cameraSection
        StorageSection(bridge: model.bridge, battery: model.battery)
        Section { Link("Weather data by Open-Meteo.com (CC BY 4.0)", destination: URL(string: "https://open-meteo.com")!) }
      case .diagnostics:
        BatterySection(battery: model.battery)
        TurnsSection(talk: model.conversation)
        PhotoSection(model: model)
        MeasurementsSection(model: model)
        #if DEBUG
        MockGlassesSection()
        #endif
      }
    }
    .scrollDismissesKeyboard(.immediately)
    .navigationTitle(page.title)
    .navigationBarTitleDisplayMode(.inline)
  }

  private func link(_ to: SettingsPage) -> some View {
    NavigationLink(value: to) { Label(to.title, systemImage: to.icon) }
  }

  private var cameraSection: some View {
    Section {
      Toggle("Camera", isOn: Binding(get: { !model.cameraOff }, set: { model.setCamera(off: !$0) }))
    } footer: {
      Text("While off, no photos are taken from the glasses or the phone.")
    }
  }

  private var macText: String {
    switch model.bridge.link {
    case .off: model.bridge.hasToken ? "Off" : "Not paired"
    case .connecting: "Connecting…"
    case .connected: model.bridge.brainUp ? "Connected" : "Connected, brain not running"
    case .failed(let why): why
    }
  }
}
