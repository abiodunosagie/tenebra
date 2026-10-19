import Foundation

// The owner's own choices about the library, kept apart from the wallpapers themselves:
// favourites, whether only favourites rotate, and what was removed for good (so the 24 Hour
// import and the art search never bring it back).
struct LibraryChoices: Codable, Equatable, Sendable {
  var favourites: Set<String> = []
  var favouritesOnly = false
  // Wallpaper ids removed in the library window; the 24 Hour import skips them.
  var removed: Set<String> = []
  // Paintings (art credit ids) removed with their wallpaper; the art search skips them.
  var removedArt: Set<String> = []

  init() {}

  // Every field is optional on disk, so a file written by an older Tenebra still loads.
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    favourites = try container.decodeIfPresent(Set<String>.self, forKey: .favourites) ?? []
    favouritesOnly = try container.decodeIfPresent(Bool.self, forKey: .favouritesOnly) ?? false
    removed = try container.decodeIfPresent(Set<String>.self, forKey: .removed) ?? []
    removedArt = try container.decodeIfPresent(Set<String>.self, forKey: .removedArt) ?? []
    // The first library window kept removed paintings' ids in `removed` with the wallpaper ids;
    // anything there that isn't a wallpaper folder name (art- or sundial-) is a painting. An id
    // misfiled here is harmless: `removedArt` is only compared with painting ids.
    removedArt.formUnion(removed.filter { !$0.hasPrefix("art-") && !$0.hasPrefix(SundialImporter.idPrefix) })
  }

  // The ids rotation may pick from: the favourites when "Favourites Only" is on and at least one
  // of them is in the library, otherwise everything.
  func rotationIDs(from ids: [String]) -> [String] {
    guard favouritesOnly else { return ids }
    let picked = ids.filter { favourites.contains($0) }
    return picked.isEmpty ? ids : picked
  }

  // The choices once a wallpaper is removed: it is out of the library and the favourites, its
  // paintings are never fetched again, and "Favourites Only" switches off when no favourite is
  // left (so a favourite added much later doesn't silently narrow the rotation to one picture).
  func removing(_ wallpaper: Wallpaper) -> LibraryChoices {
    var next = self
    next.removed.insert(wallpaper.id)
    next.favourites.remove(wallpaper.id)
    if let credits = wallpaper.credits { next.removedArt.formUnion([credits.light.id, credits.dark.id]) }
    if next.favourites.isEmpty { next.favouritesOnly = false }
    return next
  }

  // The choices once the owner hangs a removed painting again by choosing it: it is back in the
  // library and the art search may offer it again.
  func restoring(_ id: String, artID: String) -> LibraryChoices {
    var next = self
    next.removed.remove(id)
    next.removedArt.remove(artID)
    return next
  }

  func togglingFavourite(_ id: String) -> LibraryChoices {
    var next = self
    if next.favourites.remove(id) == nil { next.favourites.insert(id) }
    if next.favourites.isEmpty { next.favouritesOnly = false }
    return next
  }
}
