import Foundation

// Tenebra was called Easel while it was being built. The first launch under the new name moves
// the library and carries over the rotation and settings, so nothing the owner had is lost.
enum Migration {
  static let oldDomain = "com.abiodunosagie.Easel"
  // "askedForLogin" is left behind on purpose: the renamed app registers its own login item.
  static let carriedKeys = ["rotation", "changesDaily", "followMode", "lastArtRun", "lastArtAttempt"]

  static func run() {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    moveFolder(from: support.appending(path: "Easel"), to: support.appending(path: "Tenebra"))
    if let old = UserDefaults(suiteName: oldDomain) {
      carrySettings(from: old, to: .standard)
    }
  }

  // Moves the whole folder (library, ledger, choices) when the new one doesn't exist yet.
  static func moveFolder(from old: URL, to new: URL) {
    let files = FileManager.default
    guard files.fileExists(atPath: old.path), !files.fileExists(atPath: new.path) else { return }
    try? files.moveItem(at: old, to: new)
  }

  // Copies the old settings once: only when the new app has none of its own yet.
  static func carrySettings(from old: UserDefaults, to new: UserDefaults) {
    guard new.object(forKey: "rotation") == nil else { return }
    for key in carriedKeys {
      if let value = old.object(forKey: key) { new.set(value, forKey: key) }
    }
  }
}
