import OttoCore
import SwiftUI

/// The talk screen: status, the last exchange, anything waiting for a yes, and the talk button.
struct HomeView: View {
  @Bindable var model: AppModel
  var talk: Conversation
  var bridge: BridgeClient
  var open: (SettingsPage) -> Void
  @State private var typed = ""
  @State private var typing = false
  @FocusState private var fieldFocused: Bool

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        problems
        exchange
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding()
    }
    .scrollDismissesKeyboard(.interactively)
    .safeAreaInset(edge: .top, spacing: 0) { header }
    .safeAreaInset(edge: .bottom, spacing: 0) { controls }
    .background(Color(.systemGroupedBackground))
    .navigationTitle("Otto")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button("Settings", systemImage: "gearshape") { open(.all) }
      }
    }
  }

  // MARK: Status

  private var header: some View {
    VStack(spacing: 10) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) { macChip; glassesChip; cameraChip; wakeChip }
        VStack(spacing: 0) {
          HStack(spacing: 8) { macChip; glassesChip }
          HStack(spacing: 8) { cameraChip; wakeChip }
        }
      }
      Picker("Mode", selection: $model.mode) {
        ForEach(DeviceMode.allCases) { Text($0.label).tag($0) }
      }
      .pickerStyle(.segmented)
    }
    .padding(.horizontal)
    .padding(.vertical, 8)
    .background(Color(.systemGroupedBackground))
  }

  private var macChip: some View {
    let ok = bridge.link == .connected && bridge.brainUp
    let waiting = bridge.link == .connecting
    return Chip(text: waiting ? "Connecting" : "Mac", icon: ok ? "checkmark.circle.fill" : waiting ? "ellipsis.circle" : "exclamationmark.circle.fill",
                style: ok ? .on : waiting ? .off : .problem) { open(.mac) }
      .accessibilityLabel(ok ? "Mac connected" : waiting ? "Connecting to the Mac" : "Mac not connected")
  }

  @ViewBuilder private var glassesChip: some View {
    if model.mode == .glasses {
      let there = model.glasses.hasActiveDevice
      Chip(text: "Glasses", icon: "eyeglasses", style: there ? .on : .off) { open(.glasses) }
        .accessibilityLabel(there ? "Glasses connected" : "Glasses not connected")
    }
  }

  private var cameraChip: some View {
    Chip(text: model.cameraOff ? "Camera off" : "Camera on",
         icon: model.cameraOff ? "video.slash.fill" : "video.fill",
         style: model.cameraOff ? .stopped : .on) { model.setCamera(off: !model.cameraOff) }
      .accessibilityHint(model.cameraOff ? "Turns the camera on" : "Turns the camera off")
  }

  private var wakeChip: some View {
    let down = if case .down = talk.wake.state { true } else { false }
    return Chip(text: model.wakeOn ? "Wake on" : "Wake off", icon: model.wakeOn ? "ear.fill" : "ear",
                style: !model.wakeOn ? .off : down || model.waitingForGlasses ? .problem : .on) { model.wakeOn.toggle() }
      .accessibilityHint("Listening for \(model.wakePhrase)")
  }

  // MARK: Problems

  @ViewBuilder private var problems: some View {
    if !bridge.hasToken {
      Notice(text: "Not paired with your Mac yet.", action: "Pair") { open(.mac) }
    } else if case .failed = bridge.link {
      Notice(text: "Can't reach your Mac. Otto answers from the phone until it's back.", action: "Details") { open(.mac) }
    } else if bridge.link == .connected && !bridge.brainUp {
      Notice(text: "The Mac is connected, but Otto's brain isn't running.")
    }
    if model.wakeOn {
      if model.waitingForGlasses {
        Notice(text: "Wake word is off until your glasses connect.")
      } else if case .down(let why) = talk.wake.state {
        Notice(text: why)
      }
      if let p = model.liveProblem { Notice(text: p) }
    }
    if model.mode == .glasses {
      if model.glasses.needsGlassesAppUpdate || model.glasses.needsFirmwareUpdate {
        Notice(text: "Your glasses need an update.", action: "Update") { open(.glasses) }
      }
      if let e = model.glasses.lastError { Notice(text: e) }
    }
    if let e = model.audio.lastError { Notice(text: e) }
    if let m = model.message { Notice(text: m) }
  }

  // MARK: Last exchange

  @ViewBuilder private var exchange: some View {
    if talk.heard.isEmpty && talk.answer.isEmpty && talk.card == nil && talk.note == nil && talk.done == nil
        && model.lastPhoto == nil && !talk.photoInFlight {
      hint
    }
    if !talk.heard.isEmpty {
      Text(talk.heard)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 18))
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 48)
        .accessibilityLabel("You said: \(talk.heard)")
    }
    if talk.photoInFlight {
      Label("Taking a photo…", systemImage: "camera").font(.subheadline).foregroundStyle(.secondary)
    }
    if !talk.answer.isEmpty {
      Text(talk.answer)
        .font(.title3)
        .textSelection(.enabled)
        .accessibilityLabel("Otto: \(talk.answer)")
    }
    if let card = talk.card {
      Text(card)
        .font(.headline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
    if let done = talk.done {
      Label(done, systemImage: "checkmark.circle.fill").font(.subheadline).foregroundStyle(.green)
    }
    if let note = talk.note { Text(note).font(.footnote).foregroundStyle(.orange) }
    if let image = model.lastPhoto {
      VStack(alignment: .leading, spacing: 4) {
        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 220)
          .clipShape(RoundedRectangle(cornerRadius: 12))
        Text("Last photo, not saved").font(.caption).foregroundStyle(.secondary)
      }
    }
  }

  private var hint: some View {
    VStack(spacing: 8) {
      Text(model.wakeOn && !model.waitingForGlasses
           ? "Hold the button, or say “\(model.wakePhrase.capitalized)”."
           : "Hold the button and ask.")
        .font(.title3)
      if model.mode == .glasses {
        Text("With the glasses' camera session open, you can also double press the capture button to start and again to send.")
      }
      Text("“Camera off” and yes/no answers are handled on the phone.")
    }
    .font(.footnote)
    .foregroundStyle(.secondary)
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity)
    .padding(.top, 48)
  }

  // MARK: Confirmations and talking

  private var controls: some View {
    VStack(spacing: 12) {
      if let approval = bridge.approval {
        ConfirmCard(title: "Otto wants to use \(approval.toolName)", detail: approval.detail,
                    yes: "Allow", no: "Deny",
                    onYes: { bridge.answer(approval, allow: true, via: .tap) },
                    onNo: { bridge.answer(approval, allow: false, via: .tap) })
      }
      if let p = talk.pending.first {
        ConfirmCard(title: p.action.readBack(p.lang),
                    detail: talk.pending.count > 1 ? "\(talk.pending.count - 1) more after this" : nil,
                    yes: "Yes", no: "No",
                    onYes: { Task { await talk.decideTapped(yes: true) } },
                    onNo: { Task { await talk.decideTapped(yes: false) } })
      }
      if typing {
        HStack {
          TextField("Type a question", text: $typed)
            .focused($fieldFocused)
            .submitLabel(.send)
            .onSubmit(send)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
          Button("Ask", action: send).disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
        }
      }
      if !fieldFocused {
        HStack {
          Color.clear.frame(width: 44, height: 44)
          Spacer()
          TalkButton(talk: talk)
          Spacer()
          Button {
            typing.toggle()
            fieldFocused = typing
          } label: {
            Label { Text(typing ? "Hide keyboard" : "Type instead") } icon: {
              SwapIcon(name: typing ? "keyboard.chevron.compact.down" : "keyboard")
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
          }
          .labelStyle(.iconOnly)
          .font(.title2)
        }
        Text(TalkButton.label(talk)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
      }
    }
    .padding(.horizontal)
    .padding(.top, 8)
    .padding(.bottom, 4)
    .background(Color(.systemGroupedBackground))
  }

  private func send() {
    let text = typed
    typed = ""
    fieldFocused = false
    // Return on an empty field only closes the keyboard.
    guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
    Task { await talk.ask(typed: text) }
  }
}

struct TalkButton: View {
  var talk: Conversation

  var body: some View {
    Button {} label: {
      ZStack {
        Circle().fill(talk.phase == .listening ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
        if talk.phase == .thinking {
          ProgressView().controlSize(.large).tint(.white)
        } else {
          SwapIcon(name: icon).font(.system(size: 36)).foregroundStyle(.white)
        }
      }
      .frame(width: 92, height: 92)
      .contentShape(Circle())
    }
    .buttonStyle(HoldStyle { pressed in
      Task { if pressed { await talk.pressed() } else { await talk.released() } }
    })
    .accessibilityLabel(Self.label(talk))
  }

  private var icon: String {
    switch talk.phase {
    case .idle, .thinking: "mic.fill"
    case .listening: "waveform"
    case .speaking: "speaker.wave.2.fill"
    }
  }

  static func label(_ talk: Conversation) -> String {
    switch talk.phase {
    case .idle: "Hold to ask"
    case .listening: talk.handsFree ? "Listening…" : "Listening… release to send"
    case .thinking: "Thinking…"
    case .speaking: "Speaking"
    }
  }
}

/// Something that sends or writes waits here for a yes or no. Long read-backs scroll; they're never cut off.
struct ConfirmCard: View {
  let title: String
  let detail: String?
  let yes: String
  let no: String
  let onYes: () -> Void
  let onNo: () -> Void
  @State private var textHeight: CGFloat = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      ScrollView {
        VStack(alignment: .leading, spacing: 6) {
          Text(title).font(.headline)
          if let detail { Text(detail).font(.subheadline) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { textHeight = $0 }
      }
      .scrollBounceBehavior(.basedOnSize)
      .frame(height: min(textHeight, 180))
      HStack(spacing: 12) {
        Button(action: onYes) { Text(yes).frame(maxWidth: .infinity) }
          .buttonStyle(.borderedProminent)
        // Saying no is the safe choice, so it isn't drawn as destructive.
        Button(action: onNo) { Text(no).frame(maxWidth: .infinity) }
          .buttonStyle(.bordered)
          .tint(.primary)
      }
      .controlSize(.large)
    }
    .padding()
    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.tint, lineWidth: 2))
  }
}

/// A symbol that crossfades when it changes; it switches at once with Reduce Motion on.
struct SwapIcon: View {
  let name: String
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Image(systemName: name)
      .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
      .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: name)
  }
}

/// A status pill that's also a button.
private struct Chip: View {
  enum Style { case on, off, stopped, problem }

  let text: String
  let icon: String
  let style: Style
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Label { Text(text) } icon: { SwapIcon(name: icon) }
        .font(.footnote.weight(.medium))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 10)
        .frame(minHeight: 34)
        .foregroundStyle(foreground)
        .background(background, in: Capsule())
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private var foreground: AnyShapeStyle {
    switch style {
    case .on: AnyShapeStyle(.tint)
    case .off: AnyShapeStyle(.secondary)
    case .stopped: AnyShapeStyle(Color(.systemBackground))
    case .problem: AnyShapeStyle(.orange)
    }
  }

  private var background: AnyShapeStyle {
    switch style {
    case .on: AnyShapeStyle(.tint.opacity(0.15))
    case .off: AnyShapeStyle(Color(.tertiarySystemFill))
    case .stopped: AnyShapeStyle(Color.primary)
    case .problem: AnyShapeStyle(.orange.opacity(0.15))
    }
  }
}

/// One problem, in words, with a way to the screen that fixes it.
private struct Notice: View {
  let text: String
  var action: String?
  var perform: () -> Void = {}

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
      Text(text).frame(maxWidth: .infinity, alignment: .leading)
      if let action {
        Button(action: perform) { Text(action).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
      }
    }
    .font(.subheadline)
    .padding(12)
    .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
  }
}
