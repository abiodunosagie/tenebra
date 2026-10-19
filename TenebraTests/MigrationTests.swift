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
}
