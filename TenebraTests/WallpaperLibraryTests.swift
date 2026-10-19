import XCTest
@testable import Tenebra

final class WallpaperLibraryTests: XCTestCase {
  private var library: WallpaperLibrary!

  override func setUpWithError() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "TenebraLibraryTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    library = WallpaperLibrary(root: root)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: library.root)
  }

  // Writes a complete wallpaper folder: both images plus meta.json.
  private func add(_ id: String, dark: String = "dark.heic") throws {
    let folder = library.folder(for: id)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data().write(to: folder.appending(path: "light.heic"))
    try Data().write(to: folder.appending(path: dark))
    try library.writeMeta(Wallpaper(id: id, title: id, source: "test", light: "light.heic", dark: dark))
  }

  func testLoadsSortedById() throws {
    try add("b")
    try add("a")
    XCTAssertEqual(library.load().map(\.id), ["a", "b"])
    XCTAssertTrue(library.contains("a"))
  }

  func testRoundTripsMetaAndResolvesImages() throws {
    try add("a")
    let wallpaper = try XCTUnwrap(library.load().first)
    XCTAssertEqual(wallpaper, Wallpaper(id: "a", title: "a", source: "test", light: "light.heic", dark: "dark.heic"))
    XCTAssertEqual(library.url(of: wallpaper, dark: true).lastPathComponent, "dark.heic")
    XCTAssertEqual(library.url(of: wallpaper, dark: false).lastPathComponent, "light.heic")
  }

  func testSkipsUnreadableMeta() throws {
    try add("good")
    let bad = library.folder(for: "bad")
    try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
    try Data("not json".utf8).write(to: bad.appending(path: WallpaperLibrary.metaFile))
    XCTAssertEqual(library.load().map(\.id), ["good"])
  }

  func testSkipsFolderWhoseIdDoesNotMatch() throws {
    try add("a")
    try FileManager.default.moveItem(at: library.folder(for: "a"), to: library.folder(for: "renamed"))
    XCTAssertEqual(library.load(), [])
  }

  func testSkipsWallpaperWhoseImageIsGone() throws {
    try add("a")
    try FileManager.default.removeItem(at: library.folder(for: "a").appending(path: "dark.heic"))
    XCTAssertEqual(library.load(), [])
  }

  func testMissingRootIsAnEmptyLibrary() {
    XCTAssertEqual(WallpaperLibrary(root: library.root.appending(path: "nope")).load(), [])
  }

  func testRejectsPathsOutsideTheWallpaperFolder() throws {
    try add("a", dark: "../outside.heic")
    XCTAssertEqual(library.load(), [])
  }

  func testRejectsSymlinkPointingOutside() throws {
    let outside = library.root.deletingLastPathComponent().appending(path: "outside-\(UUID().uuidString).heic")
    try Data().write(to: outside)
    defer { try? FileManager.default.removeItem(at: outside) }
    try add("a")
    let dark = library.folder(for: "a").appending(path: "dark.heic")
    try FileManager.default.removeItem(at: dark)
    try FileManager.default.createSymbolicLink(at: dark, withDestinationURL: outside)
    XCTAssertEqual(library.load(), [])
  }

  func testDropsFramesThatPointOutsideTheFolder() throws {
    try add("a")
    var wallpaper = try XCTUnwrap(library.load().first)
    wallpaper.frames = [.init(path: "light.heic", phase: .day), .init(path: "../../etc/hosts", phase: .night)]
    try library.writeMeta(wallpaper)
    let loaded = try XCTUnwrap(library.load().first)
    XCTAssertNil(loaded.frames)
    XCTAssertEqual(loaded.light, "light.heic")
  }

  func testKeepsFramesThatAreAllThere() throws {
    try add("a")
    var wallpaper = try XCTUnwrap(library.load().first)
    wallpaper.frames = [.init(path: "light.heic", phase: .day), .init(path: "dark.heic", phase: .night)]
    try library.writeMeta(wallpaper)
    XCTAssertEqual(library.load().first?.frames?.count, 2)
  }

  func testRemovesLeftoverScratchFolders() throws {
    try add("a")
    let scratch = library.folder(for: "a").appending(path: "\(DynamicHEIC.scratchPrefix)123")
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    library.removeScratchFolders()
    XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.path))
    XCTAssertEqual(library.load().map(\.id), ["a"])
  }

  func testDamagedMetaDoesNotCountAsPresent() throws {
    try add("a")
    try Data("{".utf8).write(to: library.folder(for: "a").appending(path: WallpaperLibrary.metaFile))
    XCTAssertFalse(library.contains("a"))
  }

  func testRemovesScratchFoldersInTheLibraryItself() throws {
    try add("a")
    let scratch = library.root.appending(path: "\(DynamicHEIC.scratchPrefix)art")
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    library.removeScratchFolders()
    XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.path))
    XCTAssertEqual(library.load().map(\.id), ["a"])
  }
}
