import MWDATCore
import SwiftUI

@main
struct OttoApp: App {
  @State private var model: AppModel
  @Environment(\.scenePhase) private var scenePhase

  init() {
    do { try Wearables.configure() } catch {
      NSLog("[Otto] Wearables.configure failed: \(error)")
    }
    _model = State(wrappedValue: AppModel(wearables: Wearables.shared))
  }

  var body: some Scene {
    WindowGroup {
      ContentView(model: model)
        .onOpenURL { url in Task { await model.glasses.handle(url: url) } }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active {
        Task { await model.glasses.refreshCameraPermission() }
        model.becameActive()
      }
    }
  }
}
