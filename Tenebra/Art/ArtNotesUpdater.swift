import Foundation
import os

// Fills in the story and artist birthday for art already in the library, a few pieces per run,
// in the background. Each credit is looked up until a source answers (`notesChecked`), found or
// not; a run stops at the first source it can't reach (offline, rate limited) and the next run
// picks up from there.
struct ArtNotesUpdater: Sendable {
  static let perRun = 30

  let notes: ArtNotes
  let library: WallpaperLibrary

  // Returns how many wallpapers gained a story or a birthday.
  func run() async -> Int {
    var updated = 0
    var looked = 0
    for wallpaper in library.load() where looked < Self.perRun {
      guard wallpaper.isArtwork, var credits = wallpaper.credits,
            credits.light.notesChecked != true || credits.dark.notesChecked != true
      else { continue }
      let samePainting = credits.light.id == credits.dark.id
      guard let light = await filled(credits.light),
            let dark = samePainting ? light : await filled(credits.dark)
      else { break }
      credits.light = light
      credits.dark = dark
      looked += 1
      // Re-read before writing: the owner may have removed it meanwhile.
      guard var current = library.wallpaper(id: wallpaper.id) else { continue }
      let gained = credits.light.about != nil || credits.light.born != nil
        || credits.dark.about != nil || credits.dark.born != nil
      current.credits = credits
      do {
        try library.writeMeta(current)
        if gained { updated += 1 }
      } catch {
        // Removed meanwhile (its folder went to the Trash), or the disk refused the write.
        Logger.art.error("Saving notes for \(wallpaper.id, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
      }
    }
    return updated
  }

  // Nil when a source couldn't be reached.
  private func filled(_ credit: Credit) async -> Credit? {
    guard credit.notesChecked != true else { return credit }
    guard let found = await notes.notes(for: credit) else { return nil }
    var credit = credit
    credit.about = found.about
    credit.aboutSource = found.aboutSource
    credit.born = found.born
    credit.notesChecked = true
    return credit
  }
}
