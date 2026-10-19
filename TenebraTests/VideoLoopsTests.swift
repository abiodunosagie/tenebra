import XCTest
@testable import Tenebra

// Against the real Commons answer for the curated loops, saved on 2026-10-19.
final class VideoLoopsTests: XCTestCase {
  private var root: URL!

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appending(path: "loops-\(UUID().uuidString)")
  }

  override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

  private func fixture() throws -> Data {
    try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "commons-videos", withExtension: "json")))
  }

  private struct Stub: Fetching {
    var files: [URL: Data] = [:]
    var info: Data?
    func data(from url: URL, limit: Int) async throws -> Data {
      if url.path.hasSuffix("api.php"), let info { return info }
      guard let data = files[url] else { throw WebFetcher.FetchError.status(404) }
      return data
    }
  }

  private func poster() throws -> Data {
    let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    return try XCTUnwrap(PhoneComposer.jpeg(XCTUnwrap(context.makeImage())))
  }

  func testCuratedLoopsParse() throws {
    let found = try VideoLoops.parse(fixture())
    XCTAssertEqual(Set(found.map(\.pageID)), Set(VideoLoops.curated.map(\.pageID)))
    for loop in found {
      XCTAssertEqual(loop.fileExtension, "webm")
      // Every request stays on the hosts WebFetcher allows, and the page is a Commons page.
      XCTAssertNoThrow(try WebFetcher.check(loop.video))
      XCTAssertNoThrow(try WebFetcher.check(loop.poster))
      XCTAssertEqual(loop.page?.host, "commons.wikimedia.org")
    }
    let alaska = try XCTUnwrap(found.first { $0.pageID == 197_917_900 })
    XCTAssertEqual(alaska.license, "Public domain")
    XCTAssertEqual(alaska.title, "Aurora over Alaska")
    let clouds = try XCTUnwrap(found.first { $0.pageID == 68_311_894 })
    XCTAssertEqual(clouds.license, "CC BY 2.0")
    XCTAssertFalse(clouds.artist.contains("<"))
  }

  // Shown with credit only: no non-commercial or no-derivatives licences, nothing unlabelled.
  func testLicences() {
    for allowed in ["CC BY-SA 4.0", "CC BY 2.0", "CC BY 4.0 International", "CC0", "Public domain"] {
      XCTAssertEqual(SourceParsers.creditedLicense(allowed), allowed)
    }
    for refused in ["CC BY-NC 4.0", "CC BY-ND 3.0", "CC BY-NC-SA 2.0", "GFDL", "", nil] as [String?] {
      XCTAssertNil(SourceParsers.creditedLicense(refused), refused ?? "nil")
    }
  }

  func testOnlyPlayableFormats() {
    XCTAssertEqual(VideoLoops.videoExtension("video/webm"), "webm")
    XCTAssertEqual(VideoLoops.videoExtension("video/mp4"), "mp4")
    XCTAssertNil(VideoLoops.videoExtension("application/ogg"))
    XCTAssertNil(VideoLoops.videoExtension("image/jpeg"))
    XCTAssertEqual(OwnVideo.videoFile(extension: "MOV"), "loop.mov")
    XCTAssertEqual(OwnVideo.videoFile(extension: "m4v"), "loop.mp4")
  }

  // A loop hangs in Loops with its poster as the desktop picture and its credit kept.
  func testAddHangsTheLoop() async throws {
    let library = WallpaperLibrary(root: root)
    let candidate = try XCTUnwrap(VideoLoops.parse(fixture()).first { $0.pageID == 197_917_900 })
    let loops = VideoLoops(fetcher: Stub(files: [candidate.poster: try poster(), candidate.video: Data("webm".utf8)]),
                           library: library)
    let id = try await loops.add(candidate)
    let wallpaper = try XCTUnwrap(library.load().first { $0.id == id })
    XCTAssertEqual(wallpaper.title, VideoLoops.roomName)
    XCTAssertEqual(wallpaper.video, "loop.webm")
    XCTAssertEqual(wallpaper.light, VideoLoops.posterFile)
    XCTAssertEqual(wallpaper.credits?.light.title, "Aurora over Alaska")
    // A loop is not a painting: not counted as art, filled on a phone.
    XCTAssertFalse(wallpaper.isArtwork)
    XCTAssertFalse(wallpaper.keepsWholeOnPhone)
  }

  // Loops already in the library, or removed by the owner, are never fetched again.
  func testMissingSkipsHungAndRemoved() async throws {
    let library = WallpaperLibrary(root: root)
    try library.install(Wallpaper(id: VideoLoops.wallpaperID(pageID: 197_917_900), title: "Loops", source: "Video",
                                  light: "p.jpg", dark: "p.jpg"), files: ["p.jpg": Data("x".utf8)])
    let lookup = VideoLoops(fetcher: Stub(info: try fixture()), library: library)
    let missing = try await lookup.missing(skipping: [VideoLoops.wallpaperID(pageID: 68_311_894)])
    XCTAssertEqual(missing.map(\.pageID), VideoLoops.curated.map(\.pageID).filter { $0 != 197_917_900 && $0 != 68_311_894 })
    // An answer that isn't the API's shape is reported as such, not as a connection problem.
    do {
      _ = try await VideoLoops(fetcher: Stub(info: Data("<html>".utf8)), library: library).missing(skipping: [])
      XCTFail("expected unexpectedAnswer")
    } catch {
      XCTAssertEqual(error as? VideoLoops.LoopError, .unexpectedAnswer)
    }
  }

  // Only Tenebra's own video names count, and the file must be there; otherwise the poster
  // shows as a still picture. A meta.json from before videos still loads.
  func testVideoFieldIsChecked() throws {
    let library = WallpaperLibrary(root: root)
    for (id, name) in [("video-kept", "loop.webm"), ("video-missing", "loop.mp4"), ("video-odd", #"x" onerror="alert(1).mp4"#)] {
      var files = ["p.jpg": Data("x".utf8)]
      if id != "video-missing" { files[name] = Data("v".utf8) }
      try library.install(Wallpaper(id: id, title: "Loops", source: "Video", light: "p.jpg", dark: "p.jpg", video: name),
                          files: files)
    }
    let loaded = Dictionary(uniqueKeysWithValues: library.load().map { ($0.id, $0) })
    XCTAssertEqual(loaded["video-kept"]?.video, "loop.webm")
    XCTAssertNil(loaded["video-missing"]?.video)
    XCTAssertNil(loaded["video-odd"]?.video)
    let old = Data(#"{"id":"a","title":"t","source":"s","light":"l.jpg","dark":"l.jpg"}"#.utf8)
    XCTAssertNil(try JSONDecoder().decode(Wallpaper.self, from: old).video)
  }

  func testPagePlaysOnlyTenebrasOwnFile() {
    let page = VideoContentPage.html(for: "loop.webm")
    XCTAssertTrue(page.contains(#"<video id="v" src="loop.webm" autoplay loop muted playsinline>"#))
    XCTAssertTrue(VideoContentPage.html(for: #"a" onerror="x"#).contains(#"src="""#))
  }

  // A long file name still makes a folder name the file system takes.
  func testOwnVideoIDsStayShort() {
    let id = OwnVideo.wallpaperID(name: String(repeating: "très long nom ", count: 40))
    XCTAssertLessThan(id.utf8.count, 120)
    XCTAssertTrue(id.hasPrefix("video-own-"))
  }
}
