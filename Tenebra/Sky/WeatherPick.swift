import Foundation

// Weather-aware: rain over the city brings a rainy painting or loop; a clear night brings a
// moonlit one. Chosen from what the rotation may show (Favourites Only applies), by words in the
// painting's title and its room, so nothing is guessed about a picture.
enum WeatherPick {
  enum Mood: String, Equatable, Sendable {
    case rain
    case clearNight

    var phrase: String {
      switch self {
      case .rain: "It's raining in \(Sky.place.name)"
      case .clearNight: "A clear night in \(Sky.place.name)"
      }
    }
  }

  // WMO codes: drizzle, rain, showers and thunderstorms are rain; clear or mainly clear after
  // dark is a clear night.
  static func mood(weatherCode: Int, isDay: Bool) -> Mood? {
    switch weatherCode {
    case 51...67, 80...82, 95...99: .rain
    case 0 where !isDay, 1 where !isDay: .clearNight
    default: nil
    }
  }

  static let rainWords: Set<String> = ["rain", "rainy", "rainstorm", "storm", "stormy", "shower", "showers", "squall", "tempest", "thunderstorm", "wet"]
  static let nightWords: Set<String> = ["moon", "moonlight", "moonlit", "moonrise", "night", "nocturne", "nocturnes", "aurora", "star", "stars"]

  static func fits(_ wallpaper: Wallpaper, _ mood: Mood) -> Bool {
    let text = [wallpaper.title, wallpaper.credits?.light.title, wallpaper.credits?.dark.title]
      .compactMap { $0 }.joined(separator: " ").lowercased()
    let words = Set(text.split { !$0.isLetter }.map(String.init))
    return !words.isDisjoint(with: mood == .rain ? rainWords : nightWords)
  }

  // The first fitting wallpaper in the order the rotation would deal them, or nil when the one
  // showing already fits (or none does).
  static func pick(_ wallpapers: [Wallpaper], order: [String], current: String?, mood: Mood) -> String? {
    let byID = Dictionary(wallpapers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    if let current, let shown = byID[current], fits(shown, mood) { return nil }
    let ordered = order.compactMap { byID[$0] } + wallpapers.sorted { $0.id < $1.id }
    return ordered.first { $0.id != current && fits($0, mood) }?.id
  }
}
