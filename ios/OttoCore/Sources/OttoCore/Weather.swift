import Foundation

/// Is the question about the weather here? Then the phone fetches a forecast and sends it along.
public enum WeatherIntent {
  public static func needsWeather(_ text: String) -> Bool {
    let t = text.lowercased()
    return Lang.allCases.contains {
      mentions(t, $0.pack.weatherWords, wholeWords: true) || mentions(t, $0.pack.weatherStems, wholeWords: false)
    }
  }

  /// The Open-Meteo request: current conditions, the next hours and two days, local time.
  public static func url(latitude: Double, longitude: Double) -> URL {
    var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
    c.queryItems = [
      .init(name: "latitude", value: String(format: "%.1f", latitude)),
      .init(name: "longitude", value: String(format: "%.1f", longitude)),
      .init(name: "current", value: "temperature_2m,apparent_temperature,precipitation,weather_code,wind_speed_10m"),
      .init(name: "hourly", value: "temperature_2m,precipitation_probability,weather_code"),
      .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset"),
      .init(name: "timezone", value: "auto"),
      .init(name: "forecast_days", value: "2"),
    ]
    return c.url!
  }
}

/// Open-Meteo's answer, only the fields Otto uses.
public struct OpenMeteo: Decodable, Sendable {
  struct Current: Decodable, Sendable {
    let time: String
    let temperature_2m: Double
    let apparent_temperature: Double
    let precipitation: Double
    let weather_code: Int
    let wind_speed_10m: Double
  }
  struct Hourly: Decodable, Sendable {
    let time: [String]
    let temperature_2m: [Double]
    let precipitation_probability: [Int?]
    let weather_code: [Int]
  }
  struct Daily: Decodable, Sendable {
    let time: [String]
    let weather_code: [Int]
    let temperature_2m_max: [Double]
    let temperature_2m_min: [Double]
    let precipitation_probability_max: [Int?]
    let sunrise: [String]
    let sunset: [String]
  }
  let current: Current
  let hourly: Hourly
  let daily: Daily

  /// A few short lines for the brain (at most 10, each under 200 characters).
  public var lines: [String] {
    let c = current
    var out = ["Now \(Self.hm(c.time)): \(Self.deg(c.temperature_2m)), feels \(Self.deg(c.apparent_temperature)), \(Self.sky(c.weather_code)), wind \(Int(c.wind_speed_10m.rounded())) km/h"
      + (c.precipitation > 0 ? ", \(c.precipitation) mm falling" : "")]
    // Every 3 hours for the next 12, from the current hour on.
    if let i = hourly.time.firstIndex(where: { $0 >= String(c.time.prefix(13)) }) {
      let picks = stride(from: i + 3, through: min(i + 12, hourly.time.count - 1), by: 3).map { j in
        "\(Self.hm(hourly.time[j])) \(Self.deg(hourly.temperature_2m[j])) \(Self.sky(hourly.weather_code[j]))"
          + (hourly.precipitation_probability[j].map { $0 >= 20 ? ", rain chance \($0)%" : "" } ?? "")
      }
      if !picks.isEmpty { out.append("Next hours: " + picks.joined(separator: "; ")) }
    }
    for (k, name) in ["Today", "Tomorrow"].enumerated() where k < daily.time.count {
      var d = "\(name): \(Self.deg(daily.temperature_2m_min[k])) to \(Self.deg(daily.temperature_2m_max[k])), \(Self.sky(daily.weather_code[k]))"
      if let p = daily.precipitation_probability_max[k] { d += ", rain chance \(p)%" }
      d += ", sunrise \(Self.hm(daily.sunrise[k])), sunset \(Self.hm(daily.sunset[k]))"
      out.append(d)
    }
    return out.map { String($0.prefix(200)) }
  }

  static func hm(_ iso: String) -> String { String(iso.suffix(5)) }
  static func deg(_ v: Double) -> String { "\(Int(v.rounded()))°C" }

  /// WMO weather codes in plain words.
  static func sky(_ code: Int) -> String {
    switch code {
    case 0: "clear"
    case 1: "mostly clear"
    case 2: "partly cloudy"
    case 3: "overcast"
    case 45, 48: "fog"
    case 51, 53, 55: "drizzle"
    case 56, 57: "freezing drizzle"
    case 61: "light rain"
    case 63: "rain"
    case 65: "heavy rain"
    case 66, 67: "freezing rain"
    case 71: "light snow"
    case 73: "snow"
    case 75: "heavy snow"
    case 77: "snow grains"
    case 80, 81: "rain showers"
    case 82: "heavy showers"
    case 85, 86: "snow showers"
    case 95: "thunderstorm"
    case 96, 99: "thunderstorm with hail"
    default: "code \(code)"
    }
  }
}
