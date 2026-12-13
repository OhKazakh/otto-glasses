import CoreLocation
import Foundation
import OttoCore

/// Rough location (about 10 km) for weather questions, and the forecast from Open-Meteo.
/// The location is asked for only when a weather question comes, kept rounded, and used for
/// nothing else. In the background (wake mode, phone locked) the last known place is used.
@MainActor
final class WeatherService: NSObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var waiting: [CheckedContinuation<Void, Never>] = []
  private static let placeKey = "otto.place"

  override init() {
    super.init()
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyKilometer
  }

  /// The last place, rounded to 0.1° (about 10 km).
  private var place: (Double, Double)? {
    get {
      guard let a = UserDefaults.standard.array(forKey: Self.placeKey) as? [Double], a.count == 2 else { return nil }
      return (a[0], a[1])
    }
    set {
      UserDefaults.standard.set(newValue.map { [$0.0, $0.1] }, forKey: Self.placeKey)
    }
  }

  private var allowed: Bool {
    [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus)
  }

  /// When the app comes to the front: update the place quietly, if allowed.
  func refresh() {
    if allowed { manager.requestLocation() }
  }

  /// Forecast lines for the brain, or nil if there's no place or no answer in time.
  func lines() async -> [String]? {
    guard let (lat, lon) = await currentPlace() else { return nil }
    var req = URLRequest(url: WeatherIntent.url(latitude: lat, longitude: lon))
    req.timeoutInterval = 4
    do {
      let (data, response) = try await URLSession.shared.data(for: req)
      guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
      return try JSONDecoder().decode(OpenMeteo.self, from: data).lines
    } catch {
      NSLog("[Otto] weather fetch failed: \(error.localizedDescription)")
      return nil
    }
  }

  private func currentPlace() async -> (Double, Double)? {
    if manager.authorizationStatus == .notDetermined {
      // First weather question: iOS asks once. Only possible with the app on screen.
      manager.requestWhenInUseAuthorization()
      await wait(seconds: 20)
    }
    guard allowed else { return nil }
    if place == nil || manager.location.map({ -$0.timestamp.timeIntervalSinceNow > 3600 }) ?? true {
      manager.requestLocation()
      await wait(seconds: 3)
    }
    if let l = manager.location { store(l) }
    return place
  }

  private func store(_ l: CLLocation) {
    place = ((l.coordinate.latitude * 10).rounded() / 10, (l.coordinate.longitude * 10).rounded() / 10)
  }

  /// Waits for the next location or permission answer, or the timeout.
  private func wait(seconds: Double) async {
    await withCheckedContinuation { cont in
      waiting.append(cont)
      Task {
        try? await Task.sleep(for: .seconds(seconds))
        self.wake()
      }
    }
  }

  private func wake() {
    let w = waiting
    waiting = []
    w.forEach { $0.resume() }
  }

  nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    let last = locations.last
    MainActor.assumeIsolated {
      if let last { self.store(last) }
      self.wake()
    }
  }

  nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
    MainActor.assumeIsolated { self.wake() }
  }

  nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    MainActor.assumeIsolated {
      if self.allowed { self.manager.requestLocation() } else if self.manager.authorizationStatus != .notDetermined { self.wake() }
    }
  }
}
