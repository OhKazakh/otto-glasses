import OttoCore
import MWDATCamera
import MWDATCore
import SwiftUI

struct ContentView: View {
  @Bindable var model: AppModel
  @State private var path: [SettingsPage] = []

  var body: some View {
    NavigationStack(path: $path) {
      HomeView(model: model, talk: model.conversation, bridge: model.bridge) { path = [$0] }
        .navigationDestination(for: SettingsPage.self) { page in
          SettingsPageView(page: page, model: model) { path = [] }
        }
    }
    .tint(.indigo)
    // A yes or no must not wait behind a settings page.
    .onChange(of: model.bridge.approval != nil || !model.conversation.pending.isEmpty) { _, waiting in
      if waiting { path = [] }
    }
  }
}

// MARK: - Glasses

struct GlassesSection: View {
  @Bindable var glasses: GlassesService

  var body: some View {
    Section {
      LabeledContent("Connection", value: registrationText)
      if glasses.registration == .registered {
        LabeledContent("Glasses", value: glasses.deviceName ?? "not found")
        LabeledContent("Battery", value: glasses.batteryLevel.map { "\($0)%" + (glasses.charging ? " · charging" : "") } ?? "not reported")
        LabeledContent("Worn today", value: glasses.wear.text + (glasses.donState == .donned ? " · on now" : ""))
        LabeledContent("Camera session", value: glasses.sessionState.description)
        LabeledContent("Camera access", value: permissionText)
        LabeledContent("Capture button", value: glasses.inputsState.description)
      }

      switch glasses.registration {
      case .registered:
        if glasses.cameraPermission != .granted {
          Button("Allow camera (opens Meta AI)") { Task { await glasses.requestCameraPermission() } }
        }
        if !glasses.isSessionLive {
          Button("Start camera session") { Task { do { try await glasses.ensureSession() } catch { glasses.lastError = "\(error)" } } }
        } else {
          Button("Stop camera session", role: .destructive) { glasses.stopSession() }
        }
        Button("Disconnect from Otto", role: .destructive) { Task { await glasses.unregister() } }
      case .registering:
        ProgressView("Finish in the Meta AI app…")
      default:
        Button("Connect glasses (opens Meta AI)") { Task { await glasses.register() } }
      }
      if glasses.needsGlassesAppUpdate {
        Button("Update the app on the glasses") { Task { await glasses.openGlassesAppUpdate() } }
      }
      if glasses.needsFirmwareUpdate {
        Button("Update glasses firmware") { Task { await glasses.openFirmwareUpdate() } }
      }
      if let error = glasses.lastError {
        Text(error).font(.footnote).foregroundStyle(.red)
      }
    } header: {
      Text("Glasses")
    } footer: {
      Text("The camera session opens for a photo and closes after a minute idle. While it's open, a tap on the glasses pauses it instead of your music.")
    }
  }

  private var registrationText: String {
    switch glasses.registration {
    case .registered: "Connected"
    case .registering: "Connecting…"
    case .available: "Not connected"
    case .unavailable: "Meta AI app not ready"
    @unknown default: "Unknown"
    }
  }

  private var permissionText: String {
    switch glasses.cameraPermission {
    case .granted: "Allowed"
    case .denied: "Not allowed"
    case nil: "Unknown"
    @unknown default: "Unknown"
    }
  }
}

// MARK: - Photo

struct PhotoSection: View {
  @Bindable var model: AppModel

  var body: some View {
    Section {
      if model.mode == .glasses {
        Picker("Photo method", selection: $model.photoPath) {
          ForEach(GlassesPhotoPath.allCases) { Text($0.label).tag($0) }
        }
        if model.photoPath == .photo {
          Picker("Resolution", selection: $model.photoResolution) {
            ForEach(AppModel.resolutions, id: \.self) { Text($0.rawValue).tag($0) }
          }
        }
      }
      Button {
        Task { await model.takePhoto() }
      } label: {
        HStack {
          Label("Take photo", systemImage: "camera")
          Spacer()
          if model.isCapturing {
            if let p = model.glasses.photoProgress { ProgressView(value: p).frame(width: 60) } else { ProgressView() }
          }
        }
      }
      .disabled(model.isCapturing || model.cameraOff)
      if let image = model.lastPhoto {
        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 260)
          .clipShape(RoundedRectangle(cornerRadius: 8))
      }
      if let m = model.measurements.first {
        Text(summary(m)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
      }
      if let message = model.message {
        Text(message).font(.footnote).foregroundStyle(.red)
      }
    } header: {
      Text("Photo")
    } footer: {
      Text("Photos stay in memory only and are never saved.")
    }
  }

  private func summary(_ m: PhotoMeasurement) -> String {
    let stages = m.stages.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: " · ")
    return "\(m.totalMs) ms \(m.warm ? "warm" : "cold") · \(m.width)×\(m.height) · \(m.bytes / 1024) KB\n\(stages)"
  }
}

// MARK: - Audio

// MARK: - Wake word

struct WakeSection: View {
  @Bindable var model: AppModel
  var wake: WakeListener
  @State private var phrase = ""

  var body: some View {
    Section {
      Toggle(isOn: $model.wakeOn) {
        Label("Listen for \"\(model.wakePhrase.capitalized)\"", systemImage: "ear")
      }
      // Holding the button uses this mic too, so it shows with the wake word off.
      if model.mode == .glasses {
        Toggle("Use iPhone mic (music stays normal)", isOn: $model.wakeOnPhoneMic)
      }
      if model.wakeOn {
        LabeledContent("State", value: model.waitingForGlasses ? "Off until your glasses connect" : stateText)
        if let p = model.liveProblem { Text(p).font(.caption).foregroundStyle(.orange) }
        if !wake.lastHeard.isEmpty {
          Text("Heard: \(wake.lastHeard)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
      }
      HStack {
        TextField("Wake phrase", text: $phrase)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .submitLabel(.done)
          .onSubmit(savePhrase)
        if phrase.lowercased() != model.wakePhrase { Button("Save", action: savePhrase) }
      }
    } header: {
      Text("Wake word")
    } footer: {
      Text(model.mode == .glasses && model.wakeOnPhoneMic
           ? "Music on the glasses stays full quality, but Otto may miss you if the phone is buried. Uses more battery. Nothing is recorded."
           : model.mode == .glasses
           ? "Replies sound like a phone call while this is on. Uses more battery. Nothing is recorded."
           : "The phone mic stays open. Uses more battery. Nothing is recorded.")
    }
    .onAppear { phrase = model.wakePhrase }
  }

  private var stateText: String {
    switch wake.state {
    case .off: "Off"
    case .waiting: "Listening for the phrase"
    case .question: "Listening to the question"
    case .paused: "Busy"
    case .down(let why): why
    }
  }

  private func savePhrase() {
    let p = phrase.trimmingCharacters(in: .whitespaces).lowercased()
    model.wakePhrase = p.isEmpty ? WakePhrase.defaultPhrase : p
    phrase = model.wakePhrase
    model.restartWake()
  }
}

// MARK: - Nod to confirm

struct NodSection: View {
  @Bindable var model: AppModel
  var glasses: GlassesService
  private let axes = ["x", "y", "z"]

  var body: some View {
    Section {
      Toggle("Nod for yes, shake for no", isOn: $model.nodOn)
      Picker("Nod axis", selection: $model.nodAxis) { ForEach(0..<3, id: \.self) { Text(axes[$0]).tag($0) } }
      Picker("Shake axis", selection: $model.shakeAxis) { ForEach(0..<3, id: \.self) { Text(axes[$0]).tag($0) } }
      Button(model.nodTestUntil == nil ? "Test for 30 seconds" : "Testing… nod and shake now") { model.testNods() }
        .disabled(model.nodTestUntil != nil)
      if glasses.watchingNods { Label("Watching head movement", systemImage: "gyroscope").font(.footnote) }
      if let s = glasses.lastSwing {
        Text("Last swing: \(axes[s.axis]) axis, \(String(format: "%.1f", s.peak)) rad/s")
          .font(.caption).foregroundStyle(.secondary)
      }
      if let g = model.lastGesture { Text(g).font(.caption) }
    } header: {
      Text("Nod to confirm")
    } footer: {
      Text("Only watches while Otto waits for a yes or no, using the glasses' motion sensor (beta). If the test shows a nod on the wrong axis, change it here.")
    }
  }
}

// MARK: - About me

struct AboutMeSection: View {
  var talk: Conversation
  var bridge: BridgeClient
  var asked: () -> Void
  @State private var profile = ""
  @State private var copied = false

  var body: some View {
    Section {
      Button {
        UIPasteboard.general.string = AboutMe.prompt
        copied = true
      } label: {
        Label { Text(copied ? "Prompt copied" : "Copy prompt") } icon: { SwapIcon(name: copied ? "checkmark" : "doc.on.doc") }
      }
      TextField("Paste your profile here", text: $profile, axis: .vertical).lineLimit(3...10)
      Button("Save to Otto") {
        let text = AboutMe.message(profile)
        profile = ""
        Task { await talk.ask(typed: text) }
        asked()
      }
      .disabled(profile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || bridge.link != .connected || !bridge.brainUp || talk.phase != .idle)
    } header: {
      Text("About me")
    } footer: {
      Text("Give the prompt to an assistant that knows you, or fill in its labels yourself. It's saved on your Mac and processed by Claude. No passwords or card numbers.")
    }
  }
}

// MARK: - Storage (privacy)

struct StorageSection: View {
  var bridge: BridgeClient
  var battery: BatteryMeter
  @State private var confirmMac = false

  var body: some View {
    Section {
      if let info = bridge.storage {
        if info.items.isEmpty {
          Text("Nothing stored on the Mac.").foregroundStyle(.secondary)
        }
        ForEach(info.items) { item in
          LabeledContent(label(item.name), value: "\(item.count) \(unit(item)) · \(size(item.bytes))")
        }
        if let n = info.deleted { Text("Deleted \(n) files.").font(.footnote).foregroundStyle(.green) }
        if !info.items.isEmpty {
          Button("Delete everything on the Mac", role: .destructive) { confirmMac = true }
        }
      } else {
        Text(bridge.link == .connected ? "Loading…" : "Connect to the Mac to see what it keeps.")
          .foregroundStyle(.secondary)
      }
      Button("Refresh") { bridge.refreshStorage() }.disabled(bridge.link != .connected)
      LabeledContent("On this phone", value: "settings, pairing token\(battery.history.isEmpty ? "" : ", battery runs")")
    } header: {
      Text("What Otto keeps")
    } footer: {
      Text("Questions, answers and photos aren't saved unless you say \"save\", \"remember\" or \"keep\". \"Remember this\" notes and their photos are deleted after \(bridge.storage?.visualTtlHours ?? 24) hours unless you say \"keep\".")
    }
    .onAppear { if bridge.link == .connected { bridge.refreshStorage() } }
    .onChange(of: bridge.link) { _, link in if link == .connected { bridge.refreshStorage() } }
    .confirmationDialog("Delete everything Otto keeps on the Mac?", isPresented: $confirmMac, titleVisibility: .visible) {
      Button("Delete all", role: .destructive) { bridge.deleteAllStorage() }
    } message: {
      Text("Memory notes, saved photos and timing logs are deleted and the brain session is cleared. This can't be undone.")
    }
  }

  private func label(_ name: String) -> String {
    switch name {
    case "facts.md": "About you"
    case "people.md": "People"
    case "saved.md": "Saved"
    case "visual.md": "Remembered things"
    case "photos": "Photos"
    case "timing log": "Timing log"
    default: name
    }
  }

  private func unit(_ item: StorageInfo.Item) -> String {
    switch item.kind {
    case "photos": item.count == 1 ? "photo" : "photos"
    case "notes": item.count == 1 ? "note" : "notes"
    default: item.count == 1 ? "entry" : "entries"
    }
  }

  private func size(_ bytes: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
  }
}

// MARK: - Battery

struct BatterySection: View {
  var battery: BatteryMeter

  var body: some View {
    Section {
      if battery.charging {
        Text("Charging: not measuring.").foregroundStyle(.secondary)
      } else if let run = battery.current {
        row(run, now: true)
      } else {
        Text("Battery level unknown here.").foregroundStyle(.secondary)
      }
      ForEach(battery.history) { row($0, now: false) }
      if !battery.history.isEmpty {
        Button("Clear battery history", role: .destructive) { battery.clearHistory() }
      }
    } header: {
      Text("Battery")
    } footer: {
      Text("A new run starts when the mode or wake word changes. Runs under 10 minutes aren't kept. Keep the screen off for fair numbers.")
    }
  }

  private func row(_ run: BatteryMeter.Run, now: Bool) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack {
        Text(run.setup).font(.subheadline.weight(now ? .semibold : .regular))
        Spacer()
        Text(run.perHour.map { String(format: "%.1f%%/h", $0) } ?? "measuring…").monospacedDigit()
      }
      Text("\(now ? "Now: " : "")\(run.minutes) min, \(String(format: "%.0f", run.dropped))% used")
        .font(.caption).foregroundStyle(.secondary)
    }
  }
}

struct AudioSection: View {
  @Bindable var model: AppModel
  var audio: AudioService
  @AppStorage(NaturalVoice.settingKey) private var naturalVoice = true

  var body: some View {
    Section {
      if model.mode == .glasses {
        Picker("Speak through", selection: $model.audioOut) {
          ForEach(AudioOut.allCases) { Text($0.label).tag($0) }
        }
      }
      Picker("Language", selection: $model.lang) {
        ForEach(Lang.allCases) { Text($0.pack.displayName).tag($0) }
      }
      Toggle("Otto's own voice", isOn: $naturalVoice)
      VoicePicker(locale: model.lang.voiceLocale)
      Button {
        Task { await audio.speakTest(lang: model.lang, mode: model.mode, out: model.audioOut) }
      } label: {
        Label("Speak test sentence", systemImage: "speaker.wave.2")
      }
      if let s = audio.lastSpeak { Text(s).font(.footnote).foregroundStyle(.secondary) }

      LabeledContent("Output", value: audio.routeText.isEmpty ? "–" : audio.routeText)
      LabeledContent("Input", value: audio.inputText.isEmpty ? "–" : audio.inputText)
      if let e = audio.lastError { Text(e).font(.footnote).foregroundStyle(.red) }
    } header: {
      Text("Audio")
    } footer: {
      Text("Speech and Otto's voice are processed on this iPhone; audio is never recorded or sent. The Apple voice is used when Otto's own is off or fails. With the wake word on, the glasses sound like a phone call.")
    }
  }
}

struct SpotifySection: View {
  @Bindable var spotify: SpotifyControl

  var body: some View {
    Section {
      if spotify.connected {
        LabeledContent("Spotify", value: "Connected")
        Button("Disconnect", role: .destructive) { spotify.disconnect() }
      } else {
        TextField("Client ID", text: $spotify.clientID)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        Button("Connect Spotify") { spotify.connect() }
          .disabled(spotify.clientID.isEmpty)
      }
      if let s = spotify.status { Text(s).font(.footnote).foregroundStyle(.secondary) }
    } header: {
      Text("Music")
    } footer: {
      Text("Pauses Spotify while you talk with Otto and plays it again after. Needs Premium and your own app on developer.spotify.com with the redirect URI \(SpotifyAPI.redirectURI)")
        .textSelection(.enabled)
    }
  }
}

/// Installed voices for one language; the choice is kept per language.
struct VoicePicker: View {
  let locale: String
  @State private var id = ""

  var body: some View {
    let voices = Speaker.voices(locale)
    Picker("Apple voice (backup)", selection: $id) {
      Text("Best installed").tag("")
      ForEach(voices, id: \.identifier) { Text(Speaker.label($0)).tag($0.identifier) }
    }
    .onAppear { id = UserDefaults.standard.string(forKey: Speaker.voiceKey(locale)) ?? "" }
    .onChange(of: locale) { _, l in id = UserDefaults.standard.string(forKey: Speaker.voiceKey(l)) ?? "" }
    .onChange(of: id) { _, v in
      UserDefaults.standard.set(v.isEmpty ? nil : v, forKey: Speaker.voiceKey(locale))
    }
  }
}

struct HoldStyle: ButtonStyle {
  let onChange: (Bool) -> Void

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .opacity(configuration.isPressed ? 0.6 : 1)
      .onChange(of: configuration.isPressed) { _, pressed in onChange(pressed) }
  }
}

// MARK: - Measurements

struct MeasurementsSection: View {
  var model: AppModel

  var body: some View {
    Section("Photo timings (this session)") {
      if model.measurements.isEmpty {
        Text("Take a few photos, cold and warm.").foregroundStyle(.secondary)
      }
      ForEach(model.measurements) { m in
        HStack {
          Text("\(m.source) \(m.path == "phone" ? "" : m.path)").font(.footnote)
          Text(m.warm ? "warm" : "cold").font(.caption).foregroundStyle(.secondary)
          Spacer()
          Text("\(m.totalMs) ms").font(.footnote.monospacedDigit())
        }
      }
      if !model.measurements.isEmpty {
        ShareLink("Share as CSV", item: model.measurementsCSV)
        Button("Clear", role: .destructive) { model.clearMeasurements() }
      }
    }
  }
}

extension DeviceSessionState {
  var description: String {
    switch self {
    case .idle: "idle"
    case .starting: "starting"
    case .started: "started"
    case .paused: "paused"
    case .stopping: "stopping"
    case .stopped: "stopped"
    @unknown default: "unknown"
    }
  }
}
