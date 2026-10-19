import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Tenebra

final class PortraitTests: XCTestCase {
  private static func jpeg(width: Int, height: Int, gray: Double, centre: Double? = nil) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    if let centre {
      context.setFillColor(CGColor(srgbRed: centre, green: centre, blue: centre, alpha: 1))
      context.fill(CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
    }
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
  }

  func testComposedCanvasHasTheScreenShapeAndKeepsThePainting() throws {
    // A dark portrait with a bright face in the middle.
    let painting = Self.jpeg(width: 300, height: 400, gray: 0.1, centre: 0.9)
    let composed = try XCTUnwrap(PortraitComposer.compose(painting, height: 400, aspect: 16.0 / 9.0))
    let check = try XCTUnwrap(ImageCheck.inspect(composed))
    XCTAssertEqual(check.height, 400)
    XCTAssertEqual(check.width, 711)
    // Mostly dark wall, but the bright centre survived.
    XCTAssertLessThan(check.luminance, 0.35)
    XCTAssertGreaterThan(check.luminance, 0.1)
  }

  func testUnreadableImageComposesNothing() {
    XCTAssertNil(PortraitComposer.compose(Data("nope".utf8), height: 100, aspect: 1.5))
    XCTAssertNil(PortraitComposer.compose(Self.jpeg(width: 10, height: 10, gray: 0), height: 0, aspect: 1.5))
  }

  func testPortraitRules() {
    let screen = CGSize(width: 3024, height: 1964)
    // Tall enough and not a landscape.
    XCTAssertTrue(ArtPicker.fits(width: 3840, height: 4974, screen: screen, kind: .portraits))
    // Too short to fill the screen's height.
    XCTAssertFalse(ArtPicker.fits(width: 1000, height: 1300, screen: screen, kind: .portraits))
    // A landscape belongs in pairs, not here.
    XCTAssertFalse(ArtPicker.fits(width: 4000, height: 2500, screen: screen, kind: .portraits))
    // Only dark portraits, like the owner's Rembrandt.
    XCTAssertTrue(ArtPicker.accepts(aspect: 0.77, luminance: 0.12, kind: .portraits))
    XCTAssertFalse(ArtPicker.accepts(aspect: 0.77, luminance: 0.5, kind: .portraits))
    XCTAssertFalse(ArtPicker.accepts(aspect: 0.77, luminance: 0.12, kind: .pairs))
  }

  // The whole portrait pipeline against a fake network: a dark portrait is hung, a bright one
  // and a too-small one are not.
  func testDiscoveryHangsDarkPortraits() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "TenebraPortraits-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root.appending(path: "Library"), withIntermediateDirectories: true)
    let library = WallpaperLibrary(root: root.appending(path: "Library"))
    let ledger = ArtLedger(file: root.appending(path: "ledger.json"))

    var responses: [URL: Data] = [:]
    responses[ArtQueries.metSearch("Rembrandt", limit: ArtDiscovery.perSearch)!] = Data(#"{"total":3,"objectIDs":[1,2,3]}"#.utf8)
    for (id, gray, size) in [(1, 0.1, (60, 80)), (2, 0.8, (60, 80)), (3, 0.1, (15, 20))] {
      responses[ArtQueries.metObject(id)!] = Data("""
      {"objectID":\(id),"isPublicDomain":true,"title":"Portrait \(id)","artistDisplayName":"Rembrandt","objectDate":"165\(id)",
       "primaryImage":"https://images.metmuseum.org/full/\(id).jpg","primaryImageSmall":"https://images.metmuseum.org/small/\(id).jpg",
       "objectURL":"https://www.metmuseum.org/art/collection/search/\(id)"}
      """.utf8)
      responses[URL(string: "https://images.metmuseum.org/small/\(id).jpg")!] = Self.jpeg(width: 30, height: 40, gray: gray)
      responses[URL(string: "https://images.metmuseum.org/full/\(id).jpg")!] = Self.jpeg(width: size.0, height: size.1, gray: gray)
    }
    responses[ArtQueries.clevelandSearch("Rembrandt", limit: ArtDiscovery.perSearch)!] = Data(#"{"data":[]}"#.utf8)
    responses[ArtQueries.smkSearch("Rembrandt", limit: ArtDiscovery.perSearch)!] = Data(#"{"items":[]}"#.utf8)
    responses[ArtQueries.wikimediaSearch("Rembrandt", limit: ArtDiscovery.perSearch)!] = Data(#"{"query":{"pages":[]}}"#.utf8)

    struct Stub: Fetching {
      let responses: [URL: Data]
      func data(from url: URL, limit: Int) async throws -> Data {
        guard let data = responses[url] else { throw WebFetcher.FetchError.status(404) }
        return data
      }
    }
    let discovery = ArtDiscovery(fetcher: Stub(responses: responses), library: library, ledger: ledger,
                                 screen: CGSize(width: 40, height: 30), canvasAspect: 1.5, smkPause: .zero)
    let collection = ArtCollection(name: "Portraits", searches: ["Rembrandt"], kind: .portraits)
    let outcome = await discovery.run(collection: collection, pairs: 8)

    XCTAssertEqual(outcome.added, 1)
    let wallpaper = try XCTUnwrap(library.load().first)
    XCTAssertEqual(wallpaper.id, "art-met-1")
    XCTAssertFalse(wallpaper.hasDarkVersion)
    XCTAssertEqual(wallpaper.credits?.light.title, "Portrait 1")
    let image = try XCTUnwrap(ImageCheck.inspect(Data(contentsOf: library.url(of: wallpaper, dark: false))))
    XCTAssertEqual(image.width, 120)
    XCTAssertEqual(image.height, 80)
    XCTAssertTrue(ledger.load().isRejected("met-2", for: .portraits))
    XCTAssertTrue(ledger.load().isRejected("met-3", for: .portraits))
  }

  // A bright frame line around a dark painting is trimmed away, not hung on the wall.
  func testFrameEdgeIsTrimmed() throws {
    let context = CGContext(data: nil, width: 400, height: 500, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: 1, green: 0.85, blue: 0.4, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 400, height: 500))
    context.setFillColor(CGColor(srgbRed: 0.08, green: 0.06, blue: 0.04, alpha: 1))
    context.fill(CGRect(x: 6, y: 6, width: 388, height: 488))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    let composed = try XCTUnwrap(PortraitComposer.compose(data as Data, height: 500, aspect: 1.6))
    XCTAssertLessThan(try XCTUnwrap(ImageCheck.inspect(composed)).luminance, 0.12)
  }

  // A bright figure touching the painting's edge must not stretch into the wall as a stripe.
  func testBrightEdgeDetailDoesNotLeakIntoTheWall() throws {
    let context = CGContext(data: nil, width: 300, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: 0.08, green: 0.06, blue: 0.04, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
    // A bright band right across the painting, touching both edges.
    context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 190, width: 300, height: 20))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    let composed = try XCTUnwrap(PortraitComposer.compose(data as Data, height: 400, aspect: 2.0))

    // Sample the wall at the far left, level with the bright band.
    let source = try XCTUnwrap(CGImageSourceCreateWithData(composed as CFData, nil))
    let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let cropped = try XCTUnwrap(image.cropping(to: CGRect(x: 0, y: 195, width: 40, height: 10)))
    XCTAssertLessThan(try XCTUnwrap(ImageCheck.meanLuminance(cropped)), 0.15)
  }

  // A painting wider than the screen shape still hangs whole: the canvas grows to fit it.
  func testCanvasIsNeverNarrowerThanThePainting() throws {
    let painting = Self.jpeg(width: 380, height: 400, gray: 0.1)
    let composed = try XCTUnwrap(PortraitComposer.compose(painting, height: 400, aspect: 0.6))
    let check = try XCTUnwrap(ImageCheck.inspect(composed))
    XCTAssertGreaterThanOrEqual(Double(check.width), 380 * 0.95 * 1.4 - 1)
  }

  // A file stored sideways (EXIF orientation 6) is hung upright.
  func testSidewaysFileIsHungUpright() throws {
    let context = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImagePropertyOrientation: 6] as CFDictionary)
    CGImageDestinationFinalize(destination)
    // Upright it is 300 wide and 400 tall, so at height 400 on a 1.5 canvas it spans 600.
    let composed = try XCTUnwrap(PortraitComposer.compose(data as Data, height: 400, aspect: 1.5))
    let check = try XCTUnwrap(ImageCheck.inspect(composed))
    XCTAssertEqual(check.width, 600)
    XCTAssertEqual(check.height, 400)
  }
}
