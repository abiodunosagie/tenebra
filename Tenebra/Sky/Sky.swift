import Foundation
import os

// The sky over the owner's city: sunrise, sunset and the weather now, from Open-Meteo (free for
// personal use, no key; data under CC BY 4.0, credited as "Weather data by Open-Meteo.com"
// wherever Tenebra shows it). Asked at most once an hour; the last answer is kept on disk, so
// a launch without network still knows tonight's sunset.
struct Sky: Sendable {
  // The owner's choice: a fixed city, Lagos. (Open-Meteo's geocoding gives its centre.)
  static let place = (name: "Lagos", latitude: 6.45407, longitude: 3.39467)
  static let credit = "Weather data by Open-Meteo.com"
  static let refreshInterval: TimeInterval = 60 * 60
  private static let limit = 64 * 1024

  struct Report: Codable, Equatable, Sendable {
    let fetchedAt: Date
    // A WMO weather code (Open-Meteo's table).
    let weatherCode: Int
    let isDay: Bool
    // Today's and the next days' sunrises and sunsets, as moments.
    let sunrises: [Date]
    let sunsets: [Date]
  }

  let fetcher: Fetching
  let file: URL

  static var standardFile: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appending(path: "Tenebra/sky.json")
  }

  static func forecastURL() -> URL? {
    ArtQueries.components("https://api.open-meteo.com/v1/forecast", [
      "latitude": "\(place.latitude)", "longitude": "\(place.longitude)",
      "current": "weather_code,is_day", "daily": "sunrise,sunset",
      "timezone": "auto", "forecast_days": "3",
    ])
  }

  // Open-Meteo gives local wall-clock times ("2026-10-19T18:30") with the offset alongside.
  static func parse(_ data: Data, fetchedAt: Date) throws -> Report? {
    struct Current: Decodable { let weather_code: Int?; let is_day: Int? }
    struct Daily: Decodable { let sunrise: [String]?; let sunset: [String]? }
    struct Response: Decodable { let utc_offset_seconds: Int?; let current: Current?; let daily: Daily? }
    let response = try JSONDecoder().decode(Response.self, from: data)
    guard let offset = response.utc_offset_seconds, let code = response.current?.weather_code,
          let isDay = response.current?.is_day, let timeZone = TimeZone(secondsFromGMT: offset)
    else { return nil }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
    let rises = (response.daily?.sunrise ?? []).compactMap(formatter.date(from:))
    let sets = (response.daily?.sunset ?? []).compactMap(formatter.date(from:))
    guard !rises.isEmpty, !sets.isEmpty else { return nil }
    return Report(fetchedAt: fetchedAt, weatherCode: code, isDay: isDay == 1, sunrises: rises, sunsets: sets)
  }

  // Weather from more than two refreshes ago says nothing about now.
  static func isFresh(_ report: Report, now: Date) -> Bool {
    now.timeIntervalSince(report.fetchedAt) < 2 * refreshInterval
  }

  func cached() -> Report? {
    guard let data = try? Data(contentsOf: file) else { return nil }
    return try? JSONDecoder().decode(Report.self, from: data)
  }

  // The cached report when it is fresh enough, otherwise a new one (falling back to the cache
  // when Open-Meteo can't be reached).
  func report(now: Date = .now) async -> Report? {
    let cached = cached()
    if let cached, now.timeIntervalSince(cached.fetchedAt) < Self.refreshInterval { return cached }
    guard let url = Self.forecastURL() else { return cached }
    do {
      let data = try await fetcher.data(from: url, limit: Self.limit)
      guard let fresh = try Self.parse(data, fetchedAt: now) else { return cached }
      try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      do {
        try JSONEncoder().encode(fresh).write(to: file, options: .atomic)
      } catch {
        Logger.app.error("Saving the sky report failed: \(error.localizedDescription, privacy: .public)")
      }
      return fresh
    } catch {
      Logger.app.error("Asking Open-Meteo failed: \(error.localizedDescription, privacy: .public)")
      return cached
    }
  }
}
