import Foundation

/// Where input and output go.
public enum DeviceMode: String, CaseIterable, Sendable, Identifiable {
  case glasses
  case phone
  public var id: String { rawValue }
  public var label: String { self == .glasses ? "Glasses" : "Phone only" }
}

/// Glasses audio while not listening is A2DP (good quality). While the mic is open the
/// route is HFP, which turns all glasses output into call-quality mono.
public enum AudioOut: String, CaseIterable, Sendable, Identifiable {
  case a2dp
  case hfp
  public var id: String { rawValue }
  public var label: String { self == .a2dp ? "A2DP (music quality)" : "HFP (call quality)" }
}

/// Photo path for the glasses. Stream frames need the Hotspot entitlement (paid Apple account).
public enum GlassesPhotoPath: String, CaseIterable, Sendable, Identifiable {
  case photo
  case streamFrame
  public var id: String { rawValue }
  public var label: String { self == .photo ? "Standalone photo" : "Stream frame" }
}
