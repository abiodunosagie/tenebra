import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Tenebra

final class DynamicHEICTests: XCTestCase {
  private var temp: URL!

  override func setUpWithError() throws {
    temp = FileManager.default.temporaryDirectory.appending(path: "TenebraHEIC-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: temp)
  }

  // The same value Apple stores in /System/Library/Desktop Pictures/Sonoma.heic.
  func testAppearancePlistMatchesApple() throws {
    let apple = "YnBsaXN0MDDSAQIDBFFsUWQQABABCA0PERMAAAAAAAABAQAAAAAAAAAFAAAAAAAAAAAAAAAAAAAAFQ=="
    let data = try DynamicHEIC.metadataPlist(for: .appearance)
    let decoded = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Int])
    let appleDecoded = try XCTUnwrap(
      PropertyListSerialization.propertyList(from: Data(base64Encoded: apple)!, format: nil) as? [String: Int])
    XCTAssertEqual(decoded, appleDecoded)
  }

  func testSolarPlistShape() throws {
    let kind = DynamicHEIC.Kind.solar(
      positions: [.init(index: 0, altitude: -10, azimuth: 90), .init(index: 1, altitude: 40, azimuth: 180)],
      light: 1, dark: 0)
    let data = try DynamicHEIC.metadataPlist(for: kind)
    let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    XCTAssertEqual(plist["ap"] as? [String: Int], ["l": 1, "d": 0])
    let si = try XCTUnwrap(plist["si"] as? [[String: Any]])
    XCTAssertEqual(si.count, 2)
    XCTAssertEqual(si[1]["i"] as? Int, 1)
    XCTAssertEqual(si[1]["a"] as? Double, 40)
    XCTAssertEqual(si[1]["z"] as? Double, 180)
  }

  func testWritesAllFramesWithTheTag() throws {
    let frames = try [0.9, 0.1, 0.5].enumerated().map { try makeImage(named: "f\($0.offset)", gray: $0.element) }
    let output = temp.appending(path: "dynamic.heic")
    let kind = DynamicHEIC.Kind.solar(
      positions: (0..<3).map { .init(index: $0, altitude: Double($0), azimuth: 90) }, light: 0, dark: 1)
    try DynamicHEIC.write(frames: frames, kind: kind, to: output)

    let source = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
    XCTAssertEqual(CGImageSourceGetCount(source), 3)
    let metadata = try XCTUnwrap(CGImageSourceCopyMetadataAtIndex(source, 0, nil))
    let tag = try XCTUnwrap(CGImageMetadataCopyTagWithPath(metadata, nil, "apple_desktop:solar" as CFString))
    let value = try XCTUnwrap(CGImageMetadataTagCopyValue(tag) as? String)
    let stored = try XCTUnwrap(Data(base64Encoded: value))
    XCTAssertEqual(
      try PropertyListSerialization.propertyList(from: stored, format: nil) as? NSDictionary,
      try PropertyListSerialization.propertyList(from: DynamicHEIC.metadataPlist(for: kind), format: nil) as? NSDictionary)
    // The finished file and the inputs, no scratch files.
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: temp.path).sorted(),
                   ["dynamic.heic", "f0.png", "f1.png", "f2.png"])
  }

  func testAppearanceFileCarriesTheAprTag() throws {
    let frames = try [0.9, 0.1].enumerated().map { try makeImage(named: "f\($0.offset)", gray: $0.element) }
    let output = temp.appending(path: "pair.heic")
    try DynamicHEIC.write(frames: frames, kind: .appearance, to: output)
    let source = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
    XCTAssertEqual(CGImageSourceGetCount(source), 2)
    let metadata = try XCTUnwrap(CGImageSourceCopyMetadataAtIndex(source, 0, nil))
    XCTAssertNotNil(CGImageMetadataCopyTagWithPath(metadata, nil, "apple_desktop:apr" as CFString))
  }

  func testFrameCountMustMatchTheMetadata() throws {
    let frame = try makeImage(named: "only", gray: 0.5)
    XCTAssertThrowsError(try DynamicHEIC.write(frames: [frame], kind: .appearance, to: temp.appending(path: "x.heic")))
  }

  func testUnreadableFrameLeavesNoFile() throws {
    let output = temp.appending(path: "dynamic.heic")
    let missing = temp.appending(path: "missing.heic")
    XCTAssertThrowsError(try DynamicHEIC.write(frames: [missing, missing], kind: .appearance, to: output))
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: temp.path), [])
  }

  private func makeImage(named name: String, gray: Double) throws -> URL {
    let context = try XCTUnwrap(CGContext(
      data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(gray: gray, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
    let url = temp.appending(path: "\(name).png")
    let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
    XCTAssertTrue(CGImageDestinationFinalize(destination))
    return url
  }
}
