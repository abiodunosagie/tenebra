import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Easel

// The whole art pipeline against a fake network: search, preview, pair, download, write.
final class ArtDiscoveryTests: XCTestCase {
  private var root: URL!
  private var library: WallpaperLibrary!
  private var ledger: ArtLedger!
  // A tiny "screen" keeps the generated images small.
  private let screen = CGSize(width: 60, height: 40)

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appending(path: "EaselArt-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root.appending(path: "Library"), withIntermediateDirectories: true)
    library = WallpaperLibrary(root: root.appending(path: "Library"))
    ledger = ArtLedger(file: root.appending(path: "art-ledger.json"))
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: root)
  }

  // Serves fixed bytes per URL; anything else fails like a network error.
  private struct StubFetcher: Fetching {
    let responses: [URL: Data]
    func data(from url: URL, limit: Int) async throws -> Data {
      try WebFetcher.check(url)
      guard let data = responses[url] else { throw WebFetcher.FetchError.status(404) }
      guard data.count <= limit else { throw WebFetcher.FetchError.tooLarge }
      return data
    }
  }

  private static func jpeg(width: Int, height: Int, gray: Double) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
  }

  private func metObject(_ id: Int, artist: String) -> Data {
    Data("""
    {"objectID":\(id),"isPublicDomain":true,"title":"Work \(id)","artistDisplayName":"\(artist)","objectDate":"1800",
     "primaryImage":"https://images.metmuseum.org/full/\(id).jpg","primaryImageSmall":"https://images.metmuseum.org/small/\(id).jpg",
     "objectURL":"https://www.metmuseum.org/art/collection/search/\(id)"}
    """.utf8)
  }

  // One search term; the Met offers a bright piece, a dark piece, a mid-tone piece and one too
  // small to fill the screen. The other sources answer with nothing.
  private func fetcher(fullSizeOfDark: (Int, Int) = (90, 60)) -> StubFetcher {
    let collection = ArtCollection(name: "Test", searches: ["Turner"])
    var responses: [URL: Data] = [:]
    responses[ArtQueries.metSearch("Turner", limit: ArtDiscovery.perSearch)!] = Data(#"{"total":4,"objectIDs":[1,2,3,4]}"#.utf8)
    for (id, gray, full) in [(1, 0.8, (90, 60)), (2, 0.05, fullSizeOfDark), (3, 0.35, (90, 60)), (4, 0.9, (30, 20))] {
      responses[ArtQueries.metObject(id)!] = metObject(id, artist: "Turner")
      responses[URL(string: "https://images.metmuseum.org/small/\(id).jpg")!] = Self.jpeg(width: 30, height: 20, gray: gray)
      responses[URL(string: "https://images.metmuseum.org/full/\(id).jpg")!] = Self.jpeg(width: full.0, height: full.1, gray: gray)
    }
    responses[ArtQueries.clevelandSearch("Turner", limit: ArtDiscovery.perSearch)!] = Data(#"{"data":[]}"#.utf8)
    responses[ArtQueries.smkSearch("Turner", limit: ArtDiscovery.perSearch)!] = Data(#"{"items":[]}"#.utf8)
    responses[ArtQueries.wikimediaSearch("Turner", limit: ArtDiscovery.perSearch)!] = Data(#"{"query":{"pages":[]}}"#.utf8)
    _ = collection
    return StubFetcher(responses: responses)
  }

  private func discovery(_ fetcher: StubFetcher) -> ArtDiscovery {
    var discovery = ArtDiscovery(fetcher: fetcher, library: library, ledger: ledger, screen: screen)
    discovery.smkPause = .zero
    return discovery
  }

  private let collection = ArtCollection(name: "Test", searches: ["Turner"])

  func testAddsOneLightDarkPairWithCredits() async throws {
    let outcome = await discovery(fetcher()).run(collection: collection, pairs: 4)
    XCTAssertEqual(outcome, .init(collection: "Test", added: 1))

    let wallpaper = try XCTUnwrap(library.load().first)
    XCTAssertEqual(wallpaper.id, "art-met-1--met-2")
    XCTAssertEqual(wallpaper.credits?.light.id, "met-1")
    XCTAssertEqual(wallpaper.credits?.dark.id, "met-2")
    XCTAssertEqual(wallpaper.credits?.light.line, "Turner, Work 1, 1800")
    XCTAssertEqual(wallpaper.light, "light.jpg")
    XCTAssertEqual(ImageCheck.inspect(try Data(contentsOf: library.url(of: wallpaper, dark: true)))?.width, 90)
    // The mid-tone piece is remembered so its preview is never fetched again.
    XCTAssertTrue(ledger.load().rejected.contains("met-3"))
    // No scratch folder left behind.
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: library.root.path), [wallpaper.id])
  }

  func testSecondRunDoesNotAddTheSameArtAgain() async {
    _ = await discovery(fetcher()).run(collection: collection, pairs: 4)
    let again = await discovery(fetcher()).run(collection: collection, pairs: 4)
    XCTAssertEqual(again.added, 0)
    XCTAssertEqual(library.load().count, 1)
  }

  func testFullImageTooSmallIsRejectedAndNothingWritten() async {
    let outcome = await discovery(fetcher(fullSizeOfDark: (50, 30))).run(collection: collection, pairs: 4)
    XCTAssertEqual(outcome.added, 0)
    XCTAssertEqual(library.load(), [])
    XCTAssertTrue(ledger.load().rejected.contains("met-2"))
  }

  func testNetworkFailureAddsNothing() async {
    let outcome = await discovery(StubFetcher(responses: [:])).run(collection: collection, pairs: 4)
    XCTAssertEqual(outcome.added, 0)
    XCTAssertEqual(library.load(), [])
  }

  func testWallpaperIDIsSafeAsAFolderName() {
    XCTAssertEqual(ArtDiscovery.wallpaperID(light: "smk-KMS 9/16", dark: "wm-1"), "art-smk-KMS_9_16--wm-1")
  }

  func testLedgerCyclesThroughCollections() {
    let names = (0..<7).map { _ in ledger.takeNextCollection(from: ArtCollection.all).name }
    XCTAssertEqual(names.first, ArtCollection.all[0].name)
    XCTAssertEqual(names.last, ArtCollection.all[0].name)
    XCTAssertEqual(Set(names).count, ArtCollection.all.count)
  }

  func testOnlyAllowedHttpsHosts() {
    XCTAssertNoThrow(try WebFetcher.check(URL(string: "https://api.smk.dk/api/v1/art/search/")!))
    XCTAssertThrowsError(try WebFetcher.check(URL(string: "http://api.smk.dk/x")!))
    XCTAssertThrowsError(try WebFetcher.check(URL(string: "https://evil.example.com/x.jpg")!))
  }

  func testImageCheck() {
    let check = ImageCheck.inspect(Self.jpeg(width: 40, height: 20, gray: 1))
    XCTAssertEqual(check?.width, 40)
    XCTAssertEqual(check?.fileExtension, "jpg")
    XCTAssertGreaterThan(check?.luminance ?? 0, 0.95)
    XCTAssertLessThan(ImageCheck.inspect(Self.jpeg(width: 40, height: 20, gray: 0))?.luminance ?? 1, 0.05)
    XCTAssertNil(ImageCheck.inspect(Data("<html>not an image</html>".utf8)))
  }
}
