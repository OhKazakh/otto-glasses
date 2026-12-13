/// Nod (yes) and head shake (no) from the glasses' gyroscope.
///
/// A gesture is a quick swing one way and back on one axis: two opposite peaks
/// above `threshold` within `window`, with that axis clearly stronger than the
/// others. Walking and looking around rarely swing back that fast.
///
/// The glasses' axes aren't documented, so which axis is "nod" is a setting;
/// the app shows the axis of every swing it sees, to check on the device.
public struct HeadGestureDetector: Sendable {
  public enum Gesture: String, Sendable, Equatable { case nod, shake }

  public struct Swing: Sendable, Equatable {
    public let axis: Int
    public let peak: Double
  }

  /// 0 = x, 1 = y, 2 = z.
  public var nodAxis: Int
  public var shakeAxis: Int
  /// rad/s. A deliberate nod peaks around 2–4 rad/s; turning to look around, ~1.
  public var threshold = 1.5
  public var window = 0.9
  /// The gesture axis must beat the others by this much.
  public var dominance = 1.6
  /// No second gesture right after one.
  public var refractory = 1.0

  private struct Peak { let t: Double; let axis: Int; let value: Double }
  private var peaks: [Peak] = []
  private var current: Peak?
  private var others: [(t: Double, max: Double, axis: Int)] = []
  private var lastGesture = -Double.infinity

  public private(set) var lastSwing: Swing?

  public init(nodAxis: Int = 0, shakeAxis: Int = 1) {
    self.nodAxis = nodAxis
    self.shakeAxis = shakeAxis
  }

  /// `t` in seconds (any monotonic clock), angular velocity in rad/s.
  public mutating func add(t: Double, x: Double, y: Double, z: Double) -> Gesture? {
    let v = [x, y, z]
    let axis = (0..<3).max { abs(v[$0]) < abs(v[$1]) }!
    let value = v[axis]
    others.append((t, v.enumerated().filter { $0.offset != axis }.map { abs($0.element) }.max() ?? 0, axis))
    others.removeAll { t - $0.t > window }

    // Track the peak of the current swing; a swing ends when it drops under the threshold.
    if abs(value) >= threshold {
      if let c = current, c.axis == axis, (c.value > 0) == (value > 0) {
        if abs(value) > abs(c.value) { current = Peak(t: t, axis: axis, value: value) }
      } else {
        closeSwing()
        current = Peak(t: t, axis: axis, value: value)
      }
      return nil
    }
    closeSwing()
    peaks.removeAll { t - $0.t > window }
    guard t - lastGesture > refractory, peaks.count >= 2 else { return nil }

    let a = peaks[peaks.count - 2], b = peaks[peaks.count - 1]
    guard a.axis == b.axis, (a.value > 0) != (b.value > 0) else { return nil }
    // Cross-talk on the other axes while the swing happened.
    let crossTalk = others.filter { $0.t >= a.t - 0.1 }.map(\.max).max() ?? 0
    guard min(abs(a.value), abs(b.value)) >= crossTalk * dominance else { return nil }
    let gesture: Gesture? = a.axis == nodAxis ? .nod : a.axis == shakeAxis ? .shake : nil
    guard let gesture else { return nil }
    lastGesture = t
    peaks.removeAll()
    return gesture
  }

  private mutating func closeSwing() {
    guard let c = current else { return }
    peaks.append(c)
    lastSwing = Swing(axis: c.axis, peak: c.value)
    current = nil
  }
}
