import Foundation
import os

// Tenebra was called Easel while it was being built. The first launch under the new name moves
// the library and carries over the rotation and settings, so nothing the owner had is lost.
enum Migration {
  static let oldDomain = "com.abiodunosagie.Easel"
  // "askedForLogin" is left behind on purpose: the renamed app registers its own login item.
  static let carriedKeys = ["rotation", "changesDaily", "followMode", "lastArtRun", "lastArtAttempt"]
  static let notesRecheckKey = "notesRecheckedAfterFailures"

  static func run() {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    moveFolder(from: support.appending(path: "Easel"), to: support.appending(path: "Tenebra"))
    if let old = UserDefaults(suiteName: oldDomain) {
      carrySettings(from: old, to: .standard)
    }
    recheckEmptyNotesOnce(library: .standard, defaults: .standard)
  }

  // Moves the whole folder (library, ledger, choices). If an earlier move failed part way, the
  // new folder exists already: whatever it doesn't have yet is carried over, nothing is replaced.
  static func moveFolder(from old: URL, to new: URL) {
    let files = FileManager.default
    guard files.fileExists(atPath: old.path) else { return }
    if !files.fileExists(atPath: new.path) {
      do {
        try files.moveItem(at: old, to: new)
        return
      } catch {
        Logger.app.error("Moving the Easel library failed: \(error.localizedDescription, privacy: .public)")
        try? files.createDirectory(at: new, withIntermediateDirectories: true)
      }
    }
    merge(old, into: new)
  }

  private static func merge(_ old: URL, into new: URL) {
    let files = FileManager.default
    let items = (try? files.contentsOfDirectory(atPath: old.path)) ?? []
    for item in items {
      let from = old.appending(path: item), to = new.appending(path: item)
      var isFolder: ObjCBool = false
      if !files.fileExists(atPath: to.path) {
        do {
          try files.moveItem(at: from, to: to)
        } catch {
          Logger.app.error("Moving \(item, privacy: .public) from the Easel library failed: \(error.localizedDescription, privacy: .public)")
        }
      } else if files.fileExists(atPath: to.path, isDirectory: &isFolder), isFolder.boolValue {
        merge(from, into: to)
      }
    }
    // Only an emptied folder goes; anything left behind stays where the owner can find it.
    if (try? files.contentsOfDirectory(atPath: old.path))?.isEmpty == true {
      try? files.removeItem(at: old)
    }
  }

  // Copies the old settings once: only when the new app has none of its own yet.
  static func carrySettings(from old: UserDefaults, to new: UserDefaults) {
    guard new.object(forKey: "rotation") == nil else { return }
    for key in carriedKeys {
      if let value = old.object(forKey: key) { new.set(value, forKey: key) }
    }
  }

  // Earlier builds marked a painting's notes as checked even when the lookup failed (offline, a
  // rate limit), so those paintings never got their story. Once, every checked credit with
  // nothing found is looked up again.
  static func recheckEmptyNotesOnce(library: WallpaperLibrary, defaults: UserDefaults) {
    guard !defaults.bool(forKey: notesRecheckKey) else { return }
    var failed = false
    // Every folder, read straight from meta.json (load() skips some and may drop frames).
    let folders = (try? FileManager.default.contentsOfDirectory(atPath: library.root.path)) ?? []
    for id in folders {
      guard var wallpaper = library.wallpaper(id: id), var credits = wallpaper.credits else { continue }
      let before = credits
      credits.light = reopened(credits.light)
      credits.dark = reopened(credits.dark)
      guard credits != before else { continue }
      wallpaper.credits = credits
      do {
        try library.writeMeta(wallpaper)
      } catch {
        failed = true
        Logger.app.error("Reopening notes for \(wallpaper.id, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
      }
    }
    // A write that failed is tried again on the next launch.
    if !failed { defaults.set(true, forKey: notesRecheckKey) }
  }

  private static func reopened(_ credit: Credit) -> Credit {
    guard credit.notesChecked == true, credit.about == nil, credit.born == nil else { return credit }
    var credit = credit
    credit.notesChecked = nil
    return credit
  }
}
