import Foundation
import os

// The owner's own choices about the library, kept apart from the wallpapers themselves:
// favourites, whether only favourites rotate, and what was removed for good (so the 24 Hour
// import and the art search never bring it back).
struct LibraryChoices: Codable, Equatable, Sendable {
  var favourites: Set<String> = []
  var favouritesOnly = false
  // Wallpaper ids and art credit ids.
  var removed: Set<String> = []

  init() {}

  // Every field is optional on disk, so a file written by an older Easel still loads.
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    favourites = try container.decodeIfPresent(Set<String>.self, forKey: .favourites) ?? []
    favouritesOnly = try container.decodeIfPresent(Bool.self, forKey: .favouritesOnly) ?? false
    removed = try container.decodeIfPresent(Set<String>.self, forKey: .removed) ?? []
  }

  // The ids rotation may pick from: the favourites when "Favourites Only" is on and at least one
  // of them is in the library, otherwise everything.
  func rotationIDs(from ids: [String]) -> [String] {
    guard favouritesOnly else { return ids }
    let picked = ids.filter { favourites.contains($0) }
    return picked.isEmpty ? ids : picked
  }
}

struct ChoicesStore: Sendable {
  let file: URL

  static var standard: ChoicesStore {
    ChoicesStore(file: WallpaperLibrary.standard.root.deletingLastPathComponent().appending(path: "choices.json"))
  }

  func load() -> LibraryChoices {
    guard let data = try? Data(contentsOf: file) else { return LibraryChoices() }
    do {
      return try JSONDecoder().decode(LibraryChoices.self, from: data)
    } catch {
      Logger.app.error("Library choices unreadable, starting fresh: \(error.localizedDescription, privacy: .public)")
      return LibraryChoices()
    }
  }

  func save(_ choices: LibraryChoices) {
    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      try encoder.encode(choices).write(to: file, options: .atomic)
    } catch {
      Logger.app.error("Saving library choices failed: \(error.localizedDescription, privacy: .public)")
    }
  }
}

// The library as the window shows it: rooms, like a museum's.
enum LibraryRooms {
  struct Room: Equatable, Identifiable {
    let name: String
    let wallpaperIDs: [String]
    var id: String { name }
  }

  static let favouritesName = "Favourites"

  // Favourites first, then art by collection (alphabetical), then other sources (24 Hour
  // scenes). Within a room, by title.
  static func rooms(_ wallpapers: [Wallpaper], favourites: Set<String>) -> [Room] {
    let sorted = wallpapers.sorted { ($0.title, $0.id) < ($1.title, $1.id) }
    var rooms: [Room] = []
    let favourite = sorted.filter { favourites.contains($0.id) }.map(\.id)
    if !favourite.isEmpty { rooms.append(Room(name: favouritesName, wallpaperIDs: favourite)) }

    let art = Dictionary(grouping: sorted.filter { $0.credits != nil }, by: \.title)
    for name in art.keys.sorted() {
      rooms.append(Room(name: name, wallpaperIDs: art[name]!.map(\.id)))
    }
    let others = Dictionary(grouping: sorted.filter { $0.credits == nil }, by: \.source)
    for source in others.keys.sorted() {
      let name = source == SundialImporter.sourceName ? "\(source) scenes" : source
      rooms.append(Room(name: name, wallpaperIDs: others[source]!.map(\.id)))
    }
    return rooms
  }
}
