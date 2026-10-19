import XCTest
@testable import Tenebra

final class SundialImporterTests: XCTestCase {
  private var temp: URL!

  override func setUpWithError() throws {
    temp = FileManager.default.temporaryDirectory.appending(path: "TenebraTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: temp)
  }

  func testPicksMiddleDayAndNightFrames() {
    let files = (1...8).map { "day_\($0).heic" } + (1...4).map { "night_\($0).heic" } + ["sunset_1.heic", ".DS_Store"]
    let pick = SundialImporter.pickFrames(files)
    XCTAssertEqual(pick?.light, "day_4.heic")
    XCTAssertEqual(pick?.dark, "night_2.heic")
  }

  func testSortsFrameNumbersNumerically() {
    let files = ["day_1.heic", "day_10.heic", "day_2.heic"]
    XCTAssertEqual(SundialImporter.pickFrames(files)?.light, "day_2.heic")
  }

  func testNoNightFramesUsesDayForBoth() {
    let pick = SundialImporter.pickFrames(["day_1.heic"])
    XCTAssertEqual(pick?.light, "day_1.heic")
    XCTAssertEqual(pick?.dark, "day_1.heic")
  }

  func testFallsBackToSunsetThenSunrise() {
    XCTAssertEqual(SundialImporter.pickFrames(["sunrise_1.heic", "night_1.heic"])?.light, "sunrise_1.heic")
    XCTAssertEqual(SundialImporter.pickFrames(["sunrise_1.heic", "sunset_1.heic"])?.light, "sunset_1.heic")
  }

  func testNoUsableFrames() {
    XCTAssertNil(SundialImporter.pickFrames(["night_1.heic", "readme.txt"]))
  }

  func testLargestSizeWins() {
    XCTAssertEqual(SundialImporter.largestSize(["2560x1440", "5120x2880", "junk"]), "5120x2880")
    XCTAssertNil(SundialImporter.largestSize(["junk"]))
  }

  func testTitles() {
    XCTAssertEqual(SundialImporter.title(fromSceneName: "utah_canyonlands_green-river-overlook_24h"),
                   "Utah Canyonlands Green River Overlook")
    XCTAssertEqual(SundialImporter.title(fromSceneName: "venice_1_mix"), "Venice")
    XCTAssertEqual(SundialImporter.title(fromSceneName: "monterey_bay_1_24h"), "Monterey Bay")
  }

  func testImportCopiesSceneAndSkipsItTheSecondTime() throws {
    let scenes = temp.appending(path: "Scenes")
    let frames = scenes.appending(path: "pure_sky_1_24h.sundialScene/images/5120x2880")
    try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
    for name in ["day_1.heic", "day_2.heic", "day_3.heic", "night_1.heic"] {
      try Data(name.utf8).write(to: frames.appending(path: name))
    }
    // A broken scene must not leave a half-built folder behind.
    try FileManager.default.createDirectory(
      at: scenes.appending(path: "empty_24h.sundialScene/images"), withIntermediateDirectories: true)

    let library = WallpaperLibrary(root: temp.appending(path: "Library"))
    let importer = SundialImporter(scenesFolder: scenes, library: library)

    XCTAssertEqual(importer.importAll(), SundialImporter.ImportSummary(imported: 1, skipped: 0, failed: 1))
    let wallpapers = library.load()
    XCTAssertEqual(wallpapers.map(\.id), ["sundial-pure_sky_1_24h"])
    XCTAssertEqual(wallpapers.first?.title, "Pure Sky")
    let light = try XCTUnwrap(wallpapers.first.map { library.url(of: $0, dark: false) })
    let dark = try XCTUnwrap(wallpapers.first.map { library.url(of: $0, dark: true) })
    XCTAssertEqual(try String(contentsOf: light, encoding: .utf8), "day_2.heic")
    XCTAssertEqual(try String(contentsOf: dark, encoding: .utf8), "night_1.heic")
    XCTAssertFalse(FileManager.default.fileExists(atPath: library.folder(for: "sundial-empty_24h").path))

    XCTAssertEqual(importer.importAll(), SundialImporter.ImportSummary(imported: 0, skipped: 1, failed: 1))
  }

  func testInterruptedImportIsRedoneCleanly() throws {
    let scenes = temp.appending(path: "Scenes")
    let frames = scenes.appending(path: "venice_1_mix.sundialScene/images/5120x2880")
    try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
    try Data("day".utf8).write(to: frames.appending(path: "day_1.heic"))

    // A previous run copied the scene but stopped before writing meta.json.
    let library = WallpaperLibrary(root: temp.appending(path: "Library"))
    let partial = library.folder(for: "sundial-venice_1_mix").appending(path: "venice_1_mix.sundialScene")
    try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)

    let importer = SundialImporter(scenesFolder: scenes, library: library)
    XCTAssertEqual(importer.importAll(), SundialImporter.ImportSummary(imported: 1, skipped: 0, failed: 0))
    XCTAssertEqual(library.load().map(\.title), ["Venice"])
  }

  func testMissingScenesFolderImportsNothing() {
    let library = WallpaperLibrary(root: temp.appending(path: "Library"))
    let importer = SundialImporter(scenesFolder: temp.appending(path: "Nope"), library: library)
    XCTAssertEqual(importer.importAll(), SundialImporter.ImportSummary())
  }

  func testTitleEdgeCases() {
    XCTAssertEqual(SundialImporter.title(fromSceneName: "24h"), "24h")
    XCTAssertEqual(SundialImporter.title(fromSceneName: "paris_2"), "Paris")
  }

  func testSummaryText() {
    typealias Summary = SundialImporter.ImportSummary
    XCTAssertEqual(Summary().text, "No 24 Hour Wallpaper scenes found")
    XCTAssertEqual(Summary(imported: 1).text, "Imported 1 scene")
    XCTAssertEqual(Summary(imported: 3, skipped: 2, failed: 1).text, "Imported 3 scenes, 2 already in library, 1 failed")
    XCTAssertEqual(Summary(skipped: 9).text, "All 9 scenes already in library")
  }

  func testRecordsEveryFrameInDayOrder() throws {
    let scenes = temp.appending(path: "Scenes")
    let frames = scenes.appending(path: "tokyo_24h.sundialScene/images/5120x2880")
    try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
    for name in ["night_1.heic", "day_2.heic", "day_1.heic", "sunrise_1.heic", "sunset_1.heic", "day_10.heic"] {
      try Data().write(to: frames.appending(path: name))
    }
    let library = WallpaperLibrary(root: temp.appending(path: "Library"))
    _ = SundialImporter(scenesFolder: scenes, library: library).importAll()

    let wallpaper = try XCTUnwrap(library.load().first)
    XCTAssertEqual(wallpaper.frames?.map { ($0.path as NSString).lastPathComponent },
                   ["sunrise_1.heic", "day_1.heic", "day_2.heic", "day_10.heic", "sunset_1.heic", "night_1.heic"])
    XCTAssertEqual(wallpaper.frames?.map(\.phase), [.sunrise, .day, .day, .day, .sunset, .night])
    XCTAssertNotNil(SolarPlan.make(frames: wallpaper.frames ?? [], light: wallpaper.light, dark: wallpaper.dark))
  }

  func testAddsFramesToScenesImportedBeforeFramesExisted() throws {
    let scenes = temp.appending(path: "Scenes")
    let frames = scenes.appending(path: "rome_24h.sundialScene/images/5120x2880")
    try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
    for name in ["day_1.heic", "night_1.heic", "sunset_1.heic"] {
      try Data().write(to: frames.appending(path: name))
    }
    let library = WallpaperLibrary(root: temp.appending(path: "Library"))
    let importer = SundialImporter(scenesFolder: scenes, library: library)
    _ = importer.importAll()

    // Rewrite meta.json the way the first version of Tenebra wrote it, without frames, and with a
    // title the owner changed by hand.
    let imported = try XCTUnwrap(library.load().first)
    let old = Wallpaper(id: imported.id, title: "My Rome", source: imported.source,
                        light: imported.light, dark: imported.dark)
    try library.writeMeta(old)
    XCTAssertNil(library.load().first?.frames)

    XCTAssertEqual(importer.importAll(), SundialImporter.ImportSummary(skipped: 1))
    XCTAssertEqual(library.load().first?.frames?.count, 3)
    XCTAssertEqual(library.load().first?.title, "My Rome")
  }
}
