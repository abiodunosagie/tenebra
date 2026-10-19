import XCTest
@testable import Tenebra

final class LibraryChoicesTests: XCTestCase {
  // An art wallpaper's title is its collection name, which is the room it hangs in.
  private func art(_ id: String, collection: String) -> Wallpaper {
    let credit = Credit(id: id, title: id, artist: "", date: "", source: "test", license: "pd", page: "")
    return Wallpaper(id: id, title: collection, source: "Art", light: "l", dark: "d", credits: .init(light: credit, dark: credit))
  }

  private func scene(_ id: String, title: String) -> Wallpaper {
    Wallpaper(id: id, title: title, source: SundialImporter.sourceName, light: "l", dark: "d")
  }

  func testRoomsOrder() {
    let rooms = LibraryRooms.rooms([
      scene("s1", title: "Venice"), art("a2", collection: "The Sea"), art("a1", collection: "Nocturnes"), scene("s2", title: "Alabama"),
    ], favourites: ["s1", "a2"])
    XCTAssertEqual(rooms.map(\.name), ["Favourites", "Nocturnes", "The Sea", "24 Hour Wallpaper scenes"])
    XCTAssertEqual(rooms[0].wallpaperIDs, ["a2", "s1"])
    XCTAssertEqual(rooms.last?.wallpaperIDs, ["s2", "s1"])
  }

  func testNoFavouritesRoomWithoutFavourites() {
    XCTAssertEqual(LibraryRooms.rooms([art("a", collection: "Nocturnes")], favourites: []).map(\.name), ["Nocturnes"])
    XCTAssertEqual(LibraryRooms.rooms([], favourites: ["gone"]), [])
  }

  func testFavouritesOnlyFilter() {
    var choices = LibraryChoices()
    choices.favourites = ["b"]
    XCTAssertEqual(choices.rotationIDs(from: ["a", "b", "c"]), ["a", "b", "c"])
    choices.favouritesOnly = true
    XCTAssertEqual(choices.rotationIDs(from: ["a", "b", "c"]), ["b"])
    // Favourites all gone from the library: rotate everything rather than nothing.
    XCTAssertEqual(choices.rotationIDs(from: ["a", "c"]), ["a", "c"])
  }

  func testChoicesPersistAndOldFilesLoad() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "choices-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let store = ChoicesStore(file: file)
    XCTAssertEqual(store.load(), LibraryChoices())
    var choices = LibraryChoices()
    choices.favourites = ["a"]
    choices.removed = ["sundial-b"]
    choices.favouritesOnly = true
    store.save(choices)
    XCTAssertEqual(store.load(), choices)
    try Data(#"{"favourites":["x"]}"#.utf8).write(to: file)
    XCTAssertEqual(store.load().favourites, ["x"])
    XCTAssertEqual(store.load().removed, [])
  }

  func testImporterSkipsRemovedScenes() throws {
    let temp = FileManager.default.temporaryDirectory.appending(path: "removed-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: temp) }
    let frames = temp.appending(path: "Scenes/rome_24h.sundialScene/images/5120x2880")
    try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
    try Data().write(to: frames.appending(path: "day_1.heic"))
    let library = WallpaperLibrary(root: temp.appending(path: "Library"))
    let importer = SundialImporter(scenesFolder: temp.appending(path: "Scenes"), library: library, removed: ["sundial-rome_24h"])
    XCTAssertEqual(importer.importAll(), SundialImporter.ImportSummary())
    XCTAssertEqual(library.load(), [])
  }

  func testRemovingTheOnlyFavouriteTurnsFavouritesOnlyOff() {
    var choices = LibraryChoices()
    choices.favourites = ["a"]
    choices.favouritesOnly = true
    let wallpaper = art("a", collection: "Nocturnes")
    let next = choices.removing(wallpaper)
    XCTAssertEqual(next.removed, ["a"])
    XCTAssertEqual(next.removedArt, ["a"])
    XCTAssertEqual(next.favourites, [])
    XCTAssertFalse(next.favouritesOnly)
    // With the removed one gone, rotation can use everything left.
    XCTAssertEqual(next.rotationIDs(from: ["b", "c"]), ["b", "c"])
  }

  func testRemovingKeepsOtherFavouritesAndTheirFilter() {
    var choices = LibraryChoices()
    choices.favourites = ["a", "b"]
    choices.favouritesOnly = true
    let next = choices.removing(scene("a", title: "Venice"))
    XCTAssertEqual(next.favourites, ["b"])
    XCTAssertTrue(next.favouritesOnly)
    XCTAssertEqual(next.removedArt, [])
  }

  func testTogglingTheLastFavouriteOffTurnsFavouritesOnlyOff() {
    var choices = LibraryChoices().togglingFavourite("a")
    choices.favouritesOnly = true
    XCTAssertEqual(choices.favourites, ["a"])
    XCTAssertFalse(choices.togglingFavourite("a").favouritesOnly)
  }

  func testCorruptChoicesFileStartsFresh() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "choices-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    try Data("{not json".utf8).write(to: file)
    XCTAssertEqual(ChoicesStore(file: file).load(), LibraryChoices())
  }

  func testRoomIDsNeverClash() {
    let rooms = LibraryRooms.rooms([art("a", collection: "Favourites"), scene("s", title: "x")], favourites: ["a"])
    XCTAssertEqual(Set(rooms.map(\.id)).count, rooms.count)
  }

  // The first library window kept removed paintings' ids among the wallpaper ids.
  func testOldRemovedPaintingsMoveToRemovedArt() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "choices-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    try Data(#"{"removed":["art-met-1--smk-2","met-1","smk-2","sundial-rome_24h"]}"#.utf8).write(to: file)
    XCTAssertEqual(ChoicesStore(file: file).load().removedArt, ["met-1", "smk-2"])
  }

  func testFolderForAnIdStaysInsideTheLibrary() {
    let library = WallpaperLibrary(root: URL(fileURLWithPath: "/lib"))
    XCTAssertEqual(library.folder(for: "../x").path, "/lib/.._x")
    XCTAssertEqual(library.folder(for: "..").path, "/lib/_")
    XCTAssertEqual(library.folder(for: "a/b").deletingLastPathComponent().path, "/lib")
  }

  // Choosing a removed painting again brings it back for the library and the art search.
  func testRestoringARemovedPick() {
    var choices = LibraryChoices()
    choices.removed = ["art-wm-1", "art-met-2"]
    choices.removedArt = ["wm-1", "met-2"]
    let restored = choices.restoring("art-wm-1", artID: "wm-1")
    XCTAssertEqual(restored.removed, ["art-met-2"])
    XCTAssertEqual(restored.removedArt, ["met-2"])
  }
}
