import Foundation
import Testing
@testable import OttoCore

struct HeadGestureTests {
  /// One full swing and back: sin over `duration`, at 30 Hz, on one axis.
  private func swing(axis: Int, amplitude: Double, duration: Double = 0.5, start: Double = 0,
                     noise: Double = 0.1) -> [(Double, [Double])] {
    let rate = 30.0
    return (0..<Int(duration * rate)).map { i in
      let t = start + Double(i) / rate
      var v = [noise * sin(t * 7), noise * cos(t * 5), noise * sin(t * 3)]
      v[axis] += amplitude * sin(2 * .pi * Double(i) / (duration * rate))
      return (t, v)
    }
  }

  private func run(_ samples: [(Double, [Double])], nodAxis: Int = 0, shakeAxis: Int = 1) -> [HeadGestureDetector.Gesture] {
    var d = HeadGestureDetector(nodAxis: nodAxis, shakeAxis: shakeAxis)
    var out: [HeadGestureDetector.Gesture] = []
    let tail = (1...10).map { i in (samples.last!.0 + Double(i) / 30, [0.0, 0.0, 0.0]) }
    for (t, v) in samples + tail {
      if let g = d.add(t: t, x: v[0], y: v[1], z: v[2]) { out.append(g) }
    }
    return out
  }

  @Test func nodOnPitchAxis() {
    #expect(run(swing(axis: 0, amplitude: 3)) == [.nod])
  }

  @Test func shakeOnYawAxis() {
    #expect(run(swing(axis: 1, amplitude: 3)) == [.shake])
  }

  @Test func axesAreSettings() {
    #expect(run(swing(axis: 2, amplitude: 3), nodAxis: 2, shakeAxis: 1) == [.nod])
    #expect(run(swing(axis: 2, amplitude: 3)).isEmpty)
  }

  @Test func slowOrSmallMovementIsIgnored() {
    #expect(run(swing(axis: 0, amplitude: 1)).isEmpty)
    // Looking down and back up over two seconds.
    #expect(run(swing(axis: 0, amplitude: 1.4, duration: 2)).isEmpty)
  }

  @Test func oneWayTurnIsNotAGesture() {
    let rate = 30.0
    let turn: [(Double, [Double])] = (0..<15).map { i in
      (Double(i) / rate, [0, 3 * sin(.pi * Double(i) / 15), 0])
    }
    #expect(run(turn).isEmpty)
  }

  @Test func diagonalMovementIsNotANod() {
    let s = swing(axis: 0, amplitude: 3).map { (t, v) in (t, [v[0], v[0] * 0.9, v[2]]) }
    #expect(run(s).isEmpty)
  }

  @Test func doubleNodCountsOnce() {
    let s = swing(axis: 0, amplitude: 3) + swing(axis: 0, amplitude: 3, start: 0.5)
    #expect(run(s) == [.nod])
  }
}
