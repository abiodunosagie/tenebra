import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Tenebra

final class ArtPicksTests: XCTestCase {
  private var root: URL!

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appending(path: "picks-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root.appending(path: "Library"), withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

  private static func jpeg(_ width: Int, _ height: Int) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: 0.2, green: 0.15, blue: 0.1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
  }

  private struct Stub: Fetching {
    let data: [URL: Data]
    func data(from url: URL, limit: Int) async throws -> Data {
      guard let found = data[url] else { throw WebFetcher.FetchError.status(404) }
      return found
    }
  }

  private func candidate(_ id: String) -> ArtCandidate {
    let image = URL(string: "https://upload.wikimedia.org/\(id).jpg")!
    return ArtCandidate(id: id, source: .wikimedia, title: "Girl", artist: "Vermeer", date: "1665", license: "pd",
                        page: URL(string: "https://commons.wikimedia.org/wiki/File:x.jpg")!, preview: image, image: image,
                        width: nil, height: nil)
  }

  func testPortraitIsHungWholeInYourPicks() async throws {
    let library = WallpaperLibrary(root: root.appending(path: "Library"))
    let pick = candidate("wm-7")
    let picks = ArtPicks(fetcher: Stub(data: [pick.image: Self.jpeg(80, 100)]), library: library,
                         screen: CGSize(width: 60, height: 40), canvasAspect: 1.5)
    let id = try await picks.add(pick)
    XCTAssertEqual(id, "art-wm-7")
    let wallpaper = try XCTUnwrap(library.wallpaper(id: id))
    XCTAssertEqual(wallpaper.title, ArtPicks.roomName)
    XCTAssertTrue(wallpaper.isComposedPortrait)
    // Adding it twice is refused.
    do { _ = try await picks.add(pick); XCTFail("expected alreadyInLibrary") } catch {
      XCTAssertEqual(error as? ArtPicks.PickError, .alreadyInLibrary)
    }
  }

  func testTooSmallScanIsRefused() async {
    let library = WallpaperLibrary(root: root.appending(path: "Library"))
    let pick = candidate("wm-8")
    let picks = ArtPicks(fetcher: Stub(data: [pick.image: Self.jpeg(30, 20)]), library: library,
                         screen: CGSize(width: 60, height: 40))
    do { _ = try await picks.add(pick); XCTFail("expected tooSmall") } catch {
      XCTAssertEqual(error as? ArtPicks.PickError, .tooSmall)
    }
    XCTAssertEqual(library.load(), [])
  }

  func testAlteredCopiesAreNotOffered() {
    func named(_ title: String, artist: String = "Johannes Vermeer") -> ArtCandidate {
      let url = URL(string: "https://upload.wikimedia.org/x.jpg")!
      return ArtCandidate(id: "wm-1", source: .wikimedia, title: title, artist: artist, date: "", license: "pd",
                          page: URL(string: "https://commons.wikimedia.org/wiki/File:x.jpg")!, preview: url, image: url,
                          width: nil, height: nil)
    }
    XCTAssertTrue(ArtPicks.looksLikeThePainting(named("Girl with a Pearl Earring")))
    XCTAssertFalse(ArtPicks.looksLikeThePainting(named("Girl with a Pearl Earring (pixelated)")))
    XCTAssertFalse(ArtPicks.looksLikeThePainting(named("Girl with a Pearl Earring (Compare AI with Iranian art)")))
    XCTAssertFalse(ArtPicks.looksLikeThePainting(named("Girl with a Pearl Earring, AI-generated")))
    XCTAssertFalse(ArtPicks.looksLikeThePainting(named("The Night Watch (detail)")))
    // Words that only contain a marker are real titles.
    XCTAssertTrue(ArtPicks.looksLikeThePainting(named("Vanitas Still Life, Memento Mori")))
    XCTAssertTrue(ArtPicks.looksLikeThePainting(named("View of the Acropolis")))
    XCTAssertTrue(ArtPicks.looksLikeThePainting(named("Mont Sainte-Victoire (Aix-en-Provence)")))
    XCTAssertTrue(ArtPicks.looksLikeThePainting(named("Saint Michael", artist: "Raphael")))
    XCTAssertTrue(ArtPicks.looksLikeThePainting(named("Allegory of Spring", artist: "Domenico Parodi")))
    XCTAssertTrue(ArtPicks.looksLikeThePainting(named("A Detailed View of Delft")))
  }
}
