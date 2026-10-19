import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Tenebra

final class LookCloserTests: XCTestCase {
  private func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json")))
  }

  // The full scans, from real answers saved on 2026-10-19.
  func testOriginalsFromEachMuseum() throws {
    let rembrandt = try XCTUnwrap(Originals.imageURL(for: "wm-23594212", in: fixture("commons-original")))
    XCTAssertEqual(rembrandt.host, "upload.wikimedia.org")
    XCTAssertTrue(rembrandt.path.hasSuffix("Rembrandt_van_Rijn_-_Self-Portrait_-_Google_Art_Project.jpg"))
    let met = try XCTUnwrap(Originals.imageURL(for: "met-437397", in: fixture("met-object")))
    XCTAssertEqual(met.absoluteString, "https://images.metmuseum.org/CRDImages/ep/original/DP-16323-001.jpg")
    let smk = try XCTUnwrap(Originals.imageURL(for: "smk-KMS3885", in: fixture("smk-object")))
    XCTAssertEqual(smk.absoluteString, "https://iip.smk.dk/iiif/jp2/wd376111r_KMS3885_crop.tif.jp2/full/4942,/0/default.jpg")
    // Cleveland publishes nothing larger than the library's copy in JPEG.
    XCTAssertNil(Originals.lookupURL(for: "cma-152263"))
    for id in ["wm-23594212", "met-437397", "smk-KMS3885"] {
      XCTAssertNoThrow(try WebFetcher.check(XCTUnwrap(Originals.lookupURL(for: id))), id)
    }
    XCTAssertNil(Originals.lookupURL(for: "wm-1&x=y"))
    XCTAssertNil(Originals.lookupURL(for: "video-1"))
  }

  func testKeysAreChecked() {
    XCTAssertTrue(ArtSource.isSafeKey("KMSsp448", for: .smk))
    XCTAssertFalse(ArtSource.isSafeKey("X&y=z", for: .smk))
    XCTAssertFalse(ArtSource.isSafeKey("12a", for: .met))
    XCTAssertFalse(ArtSource.isSafeKey("", for: .wikimedia))
    XCTAssertNil(Originals.lookupURL(for: "smk-KMS1&y=z"))
  }

  func testDrawLevelAndTiles() {
    let pyramid = TilePyramid(width: 9264, height: 12_000, levels: 6)
    XCTAssertEqual(pyramid.level(forScale: 2), 0)
    XCTAssertEqual(pyramid.level(forScale: 0.5), 1)
    XCTAssertEqual(pyramid.level(forScale: 0.2), 2)
    XCTAssertEqual(pyramid.level(forScale: 0.001), 5)
    XCTAssertEqual(pyramid.tiles(level: 0, clip: CGRect(x: 0, y: 0, width: 600, height: 100)).count, 2)
    XCTAssertEqual(pyramid.tiles(level: 5, clip: CGRect(x: 0, y: 0, width: 9264, height: 12_000)).count, 1)
    XCTAssertTrue(pyramid.tiles(level: 0, clip: CGRect(x: 20_000, y: 0, width: 10, height: 10)).isEmpty)
  }

  // A scan that can't be fetched is remembered for a day; a fetched one is cut and kept.
  func testScanStore() async throws {
    struct Stub: Fetching {
      let files: [URL: Data]
      func data(from url: URL, limit: Int) async throws -> Data {
        guard let data = files[url] else { throw WebFetcher.FetchError.status(503) }
        return data
      }
    }
    let root = FileManager.default.temporaryDirectory.appending(path: "scans-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let failing = ScanStore(fetcher: Stub(files: [:]), root: root)
    do {
      _ = try await failing.fetchAndCut(creditID: "met-437397", key: "met-437397")
      XCTFail("expected a failure")
    } catch {}
    XCTAssertTrue(failing.recentlyFailed("met-437397"))
    XCTAssertFalse(failing.recentlyFailed("met-437397", now: .now.addingTimeInterval(ScanStore.retryAfter + 1)))

    let context = try XCTUnwrap(CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let scan = try XCTUnwrap(PhoneComposer.jpeg(XCTUnwrap(context.makeImage())))
    let lookup = try XCTUnwrap(Originals.lookupURL(for: "met-437397"))
    let image = try XCTUnwrap(Originals.imageURL(for: "met-437397", in: fixture("met-object")))
    let store = ScanStore(fetcher: Stub(files: [lookup: try fixture("met-object"), image: scan]), root: root)
    let pyramid = try await store.fetchAndCut(creditID: "met-437397", key: "met-437397")
    XCTAssertEqual(store.cached("met-437397"), pyramid)
    XCTAssertEqual(pyramid.width, 1200)
    // Nothing temporary is left behind.
    let left = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(DynamicHEIC.scratchPrefix) }
    XCTAssertEqual(left, [])
  }

  func testPyramidGeometry() {
    XCTAssertEqual(TilePyramid.levels(width: 512, height: 300), 1)
    XCTAssertEqual(TilePyramid.levels(width: 12_000, height: 9_000), 6)
    let pyramid = TilePyramid(width: 1300, height: 600, levels: 3)
    XCTAssertEqual(pyramid.grid(level: 0).columns, 3)
    XCTAssertEqual(pyramid.grid(level: 0).rows, 2)
    XCTAssertEqual(pyramid.grid(level: 1).columns, 2)
    XCTAssertEqual(pyramid.rect(level: 0, column: 2, row: 1), CGRect(x: 1024, y: 512, width: 276, height: 88))
    XCTAssertEqual(pyramid.rect(level: 1, column: 1, row: 0), CGRect(x: 1024, y: 0, width: 276, height: 600))
  }

  // Cut a picture larger than the cap: level 0 is capped, every level's tiles are on disk, and a
  // tile holds the right part of the picture (left half red, right half blue).
  func testBuildCutsEveryLevel() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "pyramid-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let context = try XCTUnwrap(CGContext(data: nil, width: 2400, height: 1200, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 1200, height: 1200))
    context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
    context.fill(CGRect(x: 1200, y: 0, width: 1200, height: 1200))
    let source = root.appending(path: "scan.png")
    let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(source as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
    XCTAssertTrue(CGImageDestinationFinalize(destination))

    let folder = root.appending(path: "tiles")
    let pyramid = try TilePyramid.build(from: source, into: folder, maxSide: 2000)
    XCTAssertEqual(pyramid.width, 2000)
    XCTAssertEqual(pyramid.height, 1000)
    XCTAssertEqual(TilePyramid.read(from: folder), pyramid)
    for level in 0..<pyramid.levels {
      let (columns, rows) = pyramid.grid(level: level)
      for row in 0..<rows {
        for column in 0..<columns {
          XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: TilePyramid.tileName(level: level, column: column, row: row)).path))
        }
      }
    }
    func colour(_ name: String) throws -> (red: UInt8, blue: UInt8) {
      let image = try XCTUnwrap(CGImageSourceCreateWithURL(folder.appending(path: name) as CFURL, nil)
        .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
      var pixel = [UInt8](repeating: 0, count: 4)
      let probe = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
      probe.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
      return (pixel[0], pixel[2])
    }
    XCTAssertGreaterThan(try colour("0-0-0.jpg").red, 200)
    XCTAssertGreaterThan(try colour("0-3-0.jpg").blue, 200)
  }
}
