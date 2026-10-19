import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Tenebra

// The whole art pipeline against a fake network: search, preview, pair, download, write.
final class ArtDiscoveryTests: XCTestCase {
  private var root: URL!
  private var library: WallpaperLibrary!
  private var ledger: ArtLedger!
  // A tiny "screen" keeps the generated images small.
  private let screen = CGSize(width: 60, height: 40)

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appending(path: "TenebraArt-\(UUID().uuidString)")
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
    XCTAssertEqual(outcome, .init(collection: "Test", added: 1, reachedSources: true))

    let wallpaper = try XCTUnwrap(library.load().first)
    XCTAssertEqual(wallpaper.id, "art-met-1--met-2")
    XCTAssertEqual(wallpaper.credits?.light.id, "met-1")
    XCTAssertEqual(wallpaper.credits?.dark.id, "met-2")
    XCTAssertEqual(wallpaper.credits?.light.line, "Turner, Work 1, 1800")
    XCTAssertEqual(wallpaper.light, "light.jpg")
    XCTAssertEqual(ImageCheck.inspect(try Data(contentsOf: library.url(of: wallpaper, dark: true)))?.width, 90)
    // The mid-tone piece is remembered so its preview is never fetched again.
    XCTAssertTrue(ledger.load().isRejected("met-3", for: .pairs))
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
    XCTAssertTrue(ledger.load().isRejected("met-2", for: .pairs))
  }

  func testNetworkFailureAddsNothingAndSaysSo() async {
    let outcome = await discovery(StubFetcher(responses: [:])).run(collection: collection, pairs: 4)
    XCTAssertEqual(outcome, .init(collection: "Test", added: 0, reachedSources: false))
    XCTAssertEqual(library.load(), [])
  }

  // The brightest light piece (4) is too small at full size; it drops out and the next light
  // piece (1) pairs with the dark one instead.
  func testFailedPieceDropsOutAndItsPartnerPairsAgain() async throws {
    let outcome = await discovery(fetcher()).run(collection: collection, pairs: 4)
    XCTAssertEqual(outcome.added, 1)
    XCTAssertEqual(library.load().first?.credits?.light.id, "met-1")
    XCTAssertTrue(ledger.load().isRejected("met-4", for: .pairs))
  }

  // A second run never downloads previews of pieces already judged or rejected.
  func testSecondRunUsesTheLedgerInsteadOfPreviews() async {
    // Only the dark piece's full image is too small, so nothing is added and the light
    // pieces stay judged in the ledger.
    _ = await discovery(fetcher(fullSizeOfDark: (50, 30))).run(collection: collection, pairs: 4)
    XCTAssertNotNil(ledger.load().tone(of: "met-1"))

    var responses = fetcher().responses
    for id in 1...4 { responses[URL(string: "https://images.metmuseum.org/small/\(id).jpg")!] = nil }
    let outcome = await discovery(StubFetcher(responses: responses)).run(collection: collection, pairs: 4)
    // met-2 was rejected for being too small; no dark piece is left, so nothing pairs, and no
    // preview was needed (they are gone from the stub, so a fetch would have failed silently).
    XCTAssertEqual(outcome.added, 0)
    XCTAssertTrue(ledger.load().isRejected("met-2", for: .pairs) && ledger.load().isRejected("met-3", for: .pairs))
    XCTAssertNotNil(ledger.load().tone(of: "met-1"))
  }

  func testSameWorkFromTwoSourcesIsJudgedOnce() async {
    var responses = fetcher().responses
    // Object 5 is the same painting as object 1 (same title and year).
    responses[ArtQueries.metSearch("Turner", limit: ArtDiscovery.perSearch)!] = Data(#"{"total":5,"objectIDs":[1,2,3,4,5]}"#.utf8)
    responses[ArtQueries.metObject(5)!] = Data("""
    {"objectID":5,"isPublicDomain":true,"title":"Work 1","artistDisplayName":"J. M. W. Turner","objectDate":"1800",
     "primaryImage":"https://images.metmuseum.org/full/5.jpg","primaryImageSmall":"https://images.metmuseum.org/small/5.jpg",
     "objectURL":"https://www.metmuseum.org/art/collection/search/5"}
    """.utf8)
    _ = await discovery(StubFetcher(responses: responses)).run(collection: collection, pairs: 4)
    XCTAssertNil(ledger.load().tone(of: "met-5"))
    XCTAssertFalse(ledger.load().isRejected("met-5", for: .pairs))
  }

  func testRemovedPaintingsAreNeverOfferedAgain() async {
    var blocked = discovery(fetcher())
    blocked.blocked = ["met-1", "met-4"]
    let outcome = await blocked.run(collection: collection, pairs: 4)
    // Without its bright pieces the dark one has no partner.
    XCTAssertEqual(outcome.added, 0)
    XCTAssertNil(ledger.load().tone(of: "met-1"))
  }

  // A portrait turned down by a pairs run is still offered to the portraits collection.
  func testRejectionsBelongToOneKindOfCollection() {
    var state = ArtLedger.State()
    state.reject("met-7", for: .pairs)
    XCTAssertTrue(state.isRejected("met-7", for: .pairs))
    XCTAssertFalse(state.isRejected("met-7", for: .portraits))
  }

  func testPortraitThatNeverComposesIsGivenUpAfterThreeTries() {
    var state = ArtLedger.State()
    state.composeFailed("met-9")
    state.composeFailed("met-9")
    XCTAssertFalse(state.isRejected("met-9", for: .portraits))
    state.composeFailed("met-9")
    XCTAssertTrue(state.isRejected("met-9", for: .portraits))
    XCTAssertFalse(state.isRejected("met-9", for: .pairs))
  }

  func testWallpaperIDIsSafeAsAFolderName() {
    XCTAssertEqual(ArtDiscovery.wallpaperID(light: "smk-KMS 9/16", dark: "wm-1"), "art-smk-KMS_9_16--wm-1")
  }

  func testLedgerCyclesThroughCollectionsOnlyWhenAdvanced() {
    XCTAssertEqual(ledger.nextCollection(from: ArtCollection.all), ArtCollection.all[0])
    XCTAssertEqual(ledger.nextCollection(from: ArtCollection.all), ArtCollection.all[0])
    let names = (0..<ArtCollection.all.count).map { _ -> String in
      defer { ledger.advanceCollection(count: ArtCollection.all.count) }
      return ledger.nextCollection(from: ArtCollection.all).name
    }
    XCTAssertEqual(Set(names).count, ArtCollection.all.count)
    XCTAssertEqual(ledger.nextCollection(from: ArtCollection.all), ArtCollection.all[0])
  }

  func testLedgerFromBeforeTonesStillLoads() throws {
    try Data(#"{"nextCollection":2,"rejected":["met-9"]}"#.utf8).write(to: ledger.file)
    let state = ledger.load()
    XCTAssertEqual(state.nextCollection, 2)
    // Old rejections had no kind and mixed both; they are dropped and judged again.
    XCTAssertFalse(state.isRejected("met-9", for: .pairs))
    XCTAssertNil(state.tone(of: "met-9"))
  }

  func testTrimDropsTheOldestMemoriesFirst() {
    var state = ArtLedger.State()
    let start = Date(timeIntervalSince1970: 0)
    state.reject("old", for: .pairs, at: start)
    state.reject("new", for: .pairs, at: start.addingTimeInterval(10))
    state.remember("a-old", luminance: 0.1, aspect: 1.5, at: start)
    state.remember("z-new", luminance: 0.9, aspect: 1.5, at: start.addingTimeInterval(10))
    state.trim(to: 1)
    XCTAssertTrue(state.isRejected("new", for: .pairs))
    XCTAssertFalse(state.isRejected("old", for: .pairs))
    XCTAssertEqual(state.tone(of: "z-new")?.luminance, 0.9)
    XCTAssertNil(state.tone(of: "a-old"))
  }

  func testTopUpSchedule() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    func due(_ count: Int, run: TimeInterval?, attempt: TimeInterval?) -> Bool {
      ArtSchedule.shouldTopUp(artCount: count, lastRun: run.map { now.addingTimeInterval(-$0) },
                              lastAttempt: attempt.map { now.addingTimeInterval(-$0) }, now: now)
    }
    XCTAssertTrue(due(0, run: nil, attempt: nil))
    XCTAssertFalse(due(0, run: 60, attempt: 60))
    XCTAssertTrue(due(0, run: ArtSchedule.interval, attempt: ArtSchedule.interval))
    XCTAssertFalse(due(ArtSchedule.target, run: nil, attempt: nil))
    // An attempt without network a minute ago: wait, even though no run has succeeded.
    XCTAssertFalse(due(0, run: nil, attempt: 60))
    XCTAssertTrue(due(0, run: nil, attempt: ArtSchedule.retryInterval))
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
