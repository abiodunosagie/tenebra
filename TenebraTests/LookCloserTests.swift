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
