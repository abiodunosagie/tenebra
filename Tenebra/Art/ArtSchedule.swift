import Foundation

// When Tenebra fetches art on its own, and how much.
enum ArtSchedule {
  // The library keeps at least this many art pairs; below it Tenebra fetches more on its own.
  static let target = 24
  // "Add Art Now" stops here, so the library can't grow without end.
  static let maximum = 60
  static let pairsPerRun = 4
  static let portraitsPerRun = 8
  // Automatic runs wait this long after the last one that reached the sources.
  static let interval: TimeInterval = 6 * 60 * 60
  // And this long after any attempt, so a Mac without network doesn't retry on every wake.
  static let retryInterval: TimeInterval = 15 * 60

  static func shouldTopUp(artCount: Int, lastRun: Date?, lastAttempt: Date?, now: Date) -> Bool {
    artCount < target
      && now.timeIntervalSince(lastRun ?? .distantPast) >= interval
      && now.timeIntervalSince(lastAttempt ?? .distantPast) >= retryInterval
  }
}
