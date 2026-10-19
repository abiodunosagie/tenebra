import XCTest
@testable import Tenebra

final class DynamicFilesTests: XCTestCase {
  private var files: DynamicFiles!

  override func setUpWithError() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "TenebraDynamic-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    files = DynamicFiles(library: WallpaperLibrary(root: root))
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: files.library.root)
  }

  private let scene = Wallpaper(
    id: "s", title: "S", source: "test", light: "day_2", dark: "night_1",
    frames: [
      .init(path: "sunrise_1", phase: .sunrise), .init(path: "day_1", phase: .day),
      .init(path: "day_2", phase: .day), .init(path: "sunset_1", phase: .sunset),
      .init(path: "night_1", phase: .night),
    ])

  private let pair = Wallpaper(id: "p", title: "P", source: "test", light: "light.heic", dark: "dark.heic")

  func testAppearanceJobIsLightThenDark() throws {
    let job = try XCTUnwrap(files.job(for: pair, preferred: .appearance))
    XCTAssertEqual(job.kind, .appearance)
    XCTAssertEqual(job.frames.map(\.lastPathComponent), ["light.heic", "dark.heic"])
    XCTAssertEqual(job.destination.deletingLastPathComponent().lastPathComponent, "p")
    XCTAssertTrue(job.destination.lastPathComponent.hasPrefix("dynamic-appearance-"))
  }

  func testSunJobUsesEveryFrameInDayOrder() throws {
    let job = try XCTUnwrap(files.job(for: scene, preferred: .sun))
    XCTAssertEqual(job.frames.map(\.lastPathComponent), ["sunrise_1", "day_1", "day_2", "sunset_1", "night_1"])
    XCTAssertTrue(job.destination.lastPathComponent.hasPrefix("dynamic-sun-"))
    guard case let .solar(_, light, dark) = job.kind else { return XCTFail("expected solar") }
    XCTAssertEqual(job.frames[light].lastPathComponent, "day_2")
    XCTAssertEqual(job.frames[dark].lastPathComponent, "night_1")
  }

  func testWallpaperWithoutFramesFallsBackToAppearanceInSunMode() {
    XCTAssertEqual(files.mode(for: pair, preferred: .sun), .appearance)
    XCTAssertEqual(files.job(for: pair, preferred: .sun)?.kind, .appearance)
  }

  func testFramesThatDoNotContainTheLightPickCannotFollowTheSun() {
    let odd = Wallpaper(id: "o", title: "O", source: "test", light: "elsewhere", dark: "night_1", frames: scene.frames)
    XCTAssertEqual(files.mode(for: odd, preferred: .sun), .appearance)
  }

  func testSingleImageNeedsNoFile() {
    let single = Wallpaper(id: "x", title: "X", source: "test", light: "a.heic", dark: "a.heic")
    XCTAssertNil(files.job(for: single, preferred: .appearance))
    XCTAssertNil(files.existing(for: single, preferred: .appearance))
  }

  func testExistingFindsTheBuiltFile() throws {
    let job = try XCTUnwrap(files.job(for: pair, preferred: .appearance))
    XCTAssertNil(files.existing(for: pair, preferred: .appearance))
    try FileManager.default.createDirectory(at: job.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data().write(to: job.destination)
    XCTAssertEqual(files.existing(for: pair, preferred: .appearance), job.destination)
  }

  func testChangedPicksGiveANewFileName() throws {
    let other = Wallpaper(id: "p", title: "P", source: "test", light: "light.heic", dark: "other.heic")
    XCTAssertNotEqual(files.job(for: pair, preferred: .appearance)?.destination,
                      files.job(for: other, preferred: .appearance)?.destination)
  }

  func testRemoveStaleKeepsOnlyTheNewFile() throws {
    let job = try XCTUnwrap(files.job(for: scene, preferred: .sun))
    let folder = job.destination.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for name in [job.destination.lastPathComponent, "dynamic-sun.heic", "dynamic-sun-old.heic", "dynamic-appearance-a.heic", "meta.json"] {
      try Data().write(to: folder.appending(path: name))
    }
    files.removeStale(keeping: job)
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(),
                   [job.destination.lastPathComponent, "meta.json"].sorted())
  }

  // A fixed input must always give the same name, in every process; a hash of serialised
  // dictionaries would not (their key order follows a per-launch random seed).
  func testFingerprintIsAFixedValue() {
    let kind = DynamicHEIC.Kind.solar(positions: [.init(index: 0, altitude: 10, azimuth: 90)], light: 0, dark: 0)
    let frames = [URL(fileURLWithPath: "/nonexistent/a.heic")]
    XCTAssertEqual(DynamicFiles.fingerprint(frames: frames, kind: kind), "10f9aeb31f47")
  }

  func testReplacedFrameGivesANewName() throws {
    let job = try XCTUnwrap(files.job(for: pair, preferred: .appearance))
    let folder = job.destination.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("a".utf8).write(to: folder.appending(path: "light.heic"))
    let before = try XCTUnwrap(files.job(for: pair, preferred: .appearance)).destination
    try Data("longer".utf8).write(to: folder.appending(path: "light.heic"))
    XCTAssertNotEqual(try XCTUnwrap(files.job(for: pair, preferred: .appearance)).destination, before)
  }
}
