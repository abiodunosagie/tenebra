import Foundation

// Fills in the story and artist birthday for art already in the library, a few pieces per run,
// in the background. Each credit is looked up once (`notesChecked`), found or not.
struct ArtNotesUpdater: Sendable {
  static let perRun = 30

  let notes: ArtNotes
  let library: WallpaperLibrary

  // Returns how many wallpapers gained a story or a birthday.
  func run() async -> Int {
    var updated = 0
    var looked = 0
    for wallpaper in library.load() where looked < Self.perRun {
      guard var credits = wallpaper.credits,
            credits.light.notesChecked != true || credits.dark.notesChecked != true
      else { continue }
      let samePainting = credits.light.id == credits.dark.id
      credits.light = await filled(credits.light)
      credits.dark = samePainting ? credits.light : await filled(credits.dark)
      looked += 1
      // Re-read before writing: the owner may have removed it meanwhile.
      guard var current = library.wallpaper(id: wallpaper.id) else { continue }
      let gained = credits.light.about != nil || credits.light.born != nil
        || credits.dark.about != nil || credits.dark.born != nil
      current.credits = credits
      try? library.writeMeta(current)
      if gained { updated += 1 }
    }
    return updated
  }

  private func filled(_ credit: Credit) async -> Credit {
    guard credit.notesChecked != true else { return credit }
    let found = await notes.notes(for: credit)
    var credit = credit
    credit.about = found.about
    credit.aboutSource = found.aboutSource
    credit.born = found.born
    credit.notesChecked = true
    return credit
  }
}
