import Foundation

// On an artist's birthday, one of their paintings goes up that day.
enum ArtOfTheDay {
  struct Pick: Equatable {
    let wallpaperID: String
    let artist: String
    let bornYear: String
  }

  // A wallpaper whose artist was born on this month and day (and isn't already showing), the
  // first by id so the choice is stable through the day.
  static func pick(_ wallpapers: [Wallpaper], excluding current: String?, month: Int, day: Int) -> Pick? {
    let suffix = String(format: "-%02d-%02d", month, day)
    for wallpaper in wallpapers.sorted(by: { $0.id < $1.id }) where wallpaper.id != current {
      guard let credits = wallpaper.credits else { continue }
      for credit in [credits.light, credits.dark] {
        if let born = credit.born, born.hasSuffix(suffix), !credit.artist.isEmpty {
          return Pick(wallpaperID: wallpaper.id, artist: credit.artist, bornYear: String(born.prefix(4)))
        }
      }
    }
    return nil
  }
}
