import Foundation

/// Chooses the glasses among the phone's Bluetooth mics. iOS lists every
/// connected headset (AirPods often stay connected in their case), and the
/// first one is not necessarily the glasses.
public enum MicPicker {
  static let glassesWords = ["ray-ban", "rayban", "meta", "glasses"]

  /// Index of the glasses mic in `names`, or nil if it can't be told apart.
  public static func pick(_ names: [String], glassesName: String?) -> Int? {
    let lower = names.map { $0.lowercased() }
    if let g = glassesName?.lowercased(), !g.isEmpty,
       let i = lower.firstIndex(where: { $0 == g || $0.contains(g) || g.contains($0) }) {
      return i
    }
    if let i = lower.firstIndex(where: { name in glassesWords.contains { name.contains($0) } }) {
      return i
    }
    return names.count == 1 ? 0 : nil
  }
}
