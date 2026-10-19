import XCTest
@testable import Easel

final class LibraryChoicesTests: XCTestCase {
  private func art(_ id: String, room: String) -> Wallpaper {
    let credit = Credit(id: id, title: id, artist: "", date: "", source: "test", license: "pd", page: "")
    return Wallpaper(id: id, title: room, source: "Art", light: "l", dark: "d", credits: .init(light: credit, dark: credit))
  }

  private func scene(_ id: String, title: String) -> Wallpaper {
    Wallpaper(id: id, title: title, source: SundialImporter.sourceName, light: "l", dark: "d")
  }

  func testRoomsOrder() {
    let rooms = LibraryRooms.rooms([
      scene("s1", title: "Venice"), art("a2", room: "The Sea"), art("a1", room: "Nocturnes"), scene("s2", title: "Alabama"),
    ], favourites: ["s1", "a2"])
    XCTAssertEqual(rooms.map(\.name), ["Favourites", "Nocturnes", "The Sea", "24 Hour Wallpaper scenes"])
    XCTAssertEqual(rooms[0].wallpaperIDs, ["a2", "s1"])
    XCTAssertEqual(rooms.last?.wallpaperIDs, ["s2", "s1"])
  }

  func testNoFavouritesRoomWithoutFavourites() {
    XCTAssertEqual(LibraryRooms.rooms([art("a", room: "Nocturnes")], favourites: []).map(\.name), ["Nocturnes"])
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
    choices.removed = ["b"]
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
}
