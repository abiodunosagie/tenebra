import XCTest
@testable import Tenebra

final class MigrationTests: XCTestCase {
  func testFolderMovesOnceAndNeverOverwrites() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "migrate-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let old = root.appending(path: "Easel"), new = root.appending(path: "Tenebra")
    try FileManager.default.createDirectory(at: old.appending(path: "Library/a"), withIntermediateDirectories: true)
    Migration.moveFolder(from: old, to: new)
    XCTAssertTrue(FileManager.default.fileExists(atPath: new.appending(path: "Library/a").path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
    // A second old folder never replaces the new one.
    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    Migration.moveFolder(from: old, to: new)
    XCTAssertTrue(FileManager.default.fileExists(atPath: new.appending(path: "Library/a").path))
  }

  func testSettingsCarryOverExceptTheLoginFlag() throws {
    let oldName = "tenebra-test-old-\(UUID().uuidString)", newName = "tenebra-test-new-\(UUID().uuidString)"
    let old = try XCTUnwrap(UserDefaults(suiteName: oldName)), new = try XCTUnwrap(UserDefaults(suiteName: newName))
    defer { old.removePersistentDomain(forName: oldName); new.removePersistentDomain(forName: newName) }
    old.set(Data("r".utf8), forKey: "rotation")
    old.set("sun", forKey: "followMode")
    old.set(true, forKey: "askedForLogin")
    Migration.carrySettings(from: old, to: new)
    XCTAssertEqual(new.data(forKey: "rotation"), Data("r".utf8))
    XCTAssertEqual(new.string(forKey: "followMode"), "sun")
    XCTAssertNil(new.object(forKey: "askedForLogin"))
    // Once the new app has its own rotation, nothing is copied again.
    old.set("appearance", forKey: "followMode")
    Migration.carrySettings(from: old, to: new)
    XCTAssertEqual(new.string(forKey: "followMode"), "sun")
  }

  // A move that failed part way left both folders: what the new one lacks is carried over,
  // nothing it has is replaced, and the old folder goes once it is empty.
  func testLeftoverOldFolderIsMerged() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "migrate-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let old = root.appending(path: "Easel"), new = root.appending(path: "Tenebra")
    let files = FileManager.default
    try files.createDirectory(at: old.appending(path: "Library/a"), withIntermediateDirectories: true)
    try files.createDirectory(at: new.appending(path: "Library/b"), withIntermediateDirectories: true)
    try Data("old".utf8).write(to: old.appending(path: "choices.json"))
    try Data("new".utf8).write(to: new.appending(path: "choices.json"))
    Migration.moveFolder(from: old, to: new)
    XCTAssertTrue(files.fileExists(atPath: new.appending(path: "Library/a").path))
    XCTAssertTrue(files.fileExists(atPath: new.appending(path: "Library/b").path))
    XCTAssertEqual(try Data(contentsOf: new.appending(path: "choices.json")), Data("new".utf8))
    // choices.json stayed behind (the new one wins), so the old folder is kept.
    XCTAssertTrue(files.fileExists(atPath: old.appending(path: "choices.json").path))
    XCTAssertFalse(files.fileExists(atPath: old.appending(path: "Library").path))
  }

  // Credits stamped as checked with nothing found (by builds that stamped failed lookups) are
  // opened again, once; ones with a story stay as they are.
  func testEmptyCheckedNotesAreReopenedOnce() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "notes-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let library = WallpaperLibrary(root: root)
    let suite = "tenebra-test-notes-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var empty = Credit(id: "met-1", title: "a", artist: "", date: "", source: "", license: "", page: "")
    empty.notesChecked = true
    var told = Credit(id: "met-2", title: "b", artist: "", date: "", source: "", license: "", page: "")
    told.notesChecked = true
    told.about = "A story."
    for (id, credit) in [("art-met-1", empty), ("art-met-2", told)] {
      try library.install(Wallpaper(id: id, title: "c", source: "Art", light: "p.jpg", dark: "p.jpg",
                                    credits: .init(light: credit, dark: credit)), files: ["p.jpg": Data("x".utf8)])
    }
    Migration.recheckEmptyNotesOnce(library: library, defaults: defaults)
    XCTAssertNil(library.wallpaper(id: "art-met-1")?.credits?.light.notesChecked)
    XCTAssertEqual(library.wallpaper(id: "art-met-2")?.credits?.light.notesChecked, true)
    // Only once: a later empty answer stays checked.
    try library.writeMeta(Wallpaper(id: "art-met-1", title: "c", source: "Art", light: "p.jpg", dark: "p.jpg",
                                    credits: .init(light: empty, dark: empty)))
    Migration.recheckEmptyNotesOnce(library: library, defaults: defaults)
    XCTAssertEqual(library.wallpaper(id: "art-met-1")?.credits?.light.notesChecked, true)
  }
}
