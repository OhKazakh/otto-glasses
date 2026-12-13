#if DEBUG
import MWDATMockDevice
import SwiftUI
import UIKit

/// Simulated glasses for the simulator and for testing without hardware.
struct MockGlassesSection: View {
  /// Kept here so leaving the page doesn't forget the paired mock.
  private static var paired: (any MockGlasses)?
  @State private var glasses = MockGlassesSection.paired
  @State private var error: String?

  var body: some View {
    Section {
      if glasses == nil {
        Button("Add mock Ray-Ban Meta") { add() }
      } else {
        Button("Put on") { glasses?.don() }
        Button("Take off") { glasses?.doff() }
        Button("Remove mock glasses", role: .destructive) { remove() }
      }
      if let error { Text(error).font(.footnote).foregroundStyle(.red) }
    } header: {
      Text("Debug: mock glasses")
    } footer: {
      Text("Debug builds only. Registers as connected with permissions granted; photos are a generated test image.")
    }
  }

  private func add() {
    do {
      let kit = MockDeviceKit.shared
      if !kit.isEnabled { kit.enable() }
      let g = try kit.pairGlasses(model: .rayBanMeta)
      g.powerOn()
      g.unfold()
      g.don()
      g.services.cameraCapture.setCapturedPhoto(fileURL: try Self.testPhoto())
      glasses = g
      Self.paired = g
    } catch {
      self.error = "\(error)"
    }
  }

  private func remove() {
    MockDeviceKit.shared.disable()
    glasses = nil
    Self.paired = nil
  }

  /// A 4032x3024 test card, written to the caches folder.
  static func testPhoto() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("otto-mock-photo.jpg")
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let image = UIGraphicsImageRenderer(size: CGSize(width: 4032, height: 3024), format: format).image { ctx in
      UIColor.systemTeal.setFill()
      ctx.fill(CGRect(x: 0, y: 0, width: 4032, height: 3024))
      let text = "Otto mock photo" as NSString
      text.draw(at: CGPoint(x: 400, y: 1300), withAttributes: [
        .font: UIFont.boldSystemFont(ofSize: 300), .foregroundColor: UIColor.white,
      ])
    }
    guard let data = image.jpegData(compressionQuality: 0.8) else { throw CocoaError(.fileWriteUnknown) }
    try data.write(to: url, options: .atomic)
    return url
  }
}
#endif
