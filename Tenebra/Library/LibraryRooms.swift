import Foundation

// The library as the window shows it: rooms, like a museum's.
enum LibraryRooms {
  struct Room: Equatable, Identifiable {
    // Kind-prefixed, so a collection named like a source or "Favourites" can't clash.
    let id: String
    let name: String
    let wallpaperIDs: [String]
  }

  static let favouritesName = "Favourites"

  // Favourites first, then art by collection (alphabetical), then other sources (24 Hour
  // scenes). Within a room, by title.
  static func rooms(_ wallpapers: [Wallpaper], favourites: Set<String>) -> [Room] {
    let sorted = wallpapers.sorted { ($0.title, $0.id) < ($1.title, $1.id) }
    var rooms: [Room] = []
    let favourite = sorted.filter { favourites.contains($0.id) }.map(\.id)
    if !favourite.isEmpty { rooms.append(Room(id: "favourites", name: favouritesName, wallpaperIDs: favourite)) }

    let art = Dictionary(grouping: sorted.filter { $0.credits != nil }, by: \.title)
    for name in art.keys.sorted() {
      rooms.append(Room(id: "art:\(name)", name: name, wallpaperIDs: art[name]!.map(\.id)))
    }
    let others = Dictionary(grouping: sorted.filter { $0.credits == nil }, by: \.source)
    for source in others.keys.sorted() {
      let name = source == SundialImporter.sourceName ? "\(source) scenes" : source
      rooms.append(Room(id: "source:\(source)", name: name, wallpaperIDs: others[source]!.map(\.id)))
    }
    return rooms
  }
}
