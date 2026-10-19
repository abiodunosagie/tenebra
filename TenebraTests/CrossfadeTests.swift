import XCTest
@testable import Tenebra

final class CrossfadeTests: XCTestCase {
  private let a = URL(fileURLWithPath: "/lib/a/light.jpg"), b = URL(fileURLWithPath: "/lib/b/light.jpg")

  // Only screens whose picture actually changes fade.
  @MainActor
  func testOnlyChangedScreensFade() {
    XCTAssertEqual(Crossfade.changedScreens(current: [a, a], target: [b, b]), [0, 1])
    XCTAssertEqual(Crossfade.changedScreens(current: [a, b], target: [b, b]), [0])
    XCTAssertEqual(Crossfade.changedScreens(current: [a], target: [a]), [])
    // A screen macOS reports no picture for, or one just plugged in, counts as changed.
    XCTAssertEqual(Crossfade.changedScreens(current: [nil], target: [a]), [0])
    XCTAssertEqual(Crossfade.changedScreens(current: [a], target: [a, b]), [1])
    // The same file spelled differently is not a change.
    XCTAssertEqual(Crossfade.changedScreens(current: [URL(fileURLWithPath: "/lib/a/../a/light.jpg")], target: [a]), [])
  }

  private func png(_ width: Int, _ height: Int) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "fade-\(UUID().uuidString).png")
    let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
    XCTAssertTrue(CGImageDestinationFinalize(destination))
    return url
  }

  // Decoded just large enough to fill the screen: a landscape by its height, a portrait by its
  // width, and never past the image's own size.
  func testDecodeFillsTheScreen() throws {
    let landscape = try png(800, 200), portrait = try png(300, 400)
    defer { [landscape, portrait].forEach { try? FileManager.default.removeItem(at: $0) } }
    let screen = CGSize(width: 150, height: 100)
    let wide = try XCTUnwrap(Crossfade.decode(landscape, filling: screen))
    XCTAssertEqual([wide.width, wide.height], [400, 100])
    let tall = try XCTUnwrap(Crossfade.decode(portrait, filling: screen))
    XCTAssertEqual([tall.width, tall.height], [150, 200])
    let small = try XCTUnwrap(Crossfade.decode(portrait, filling: CGSize(width: 3000, height: 2000)))
    XCTAssertEqual([small.width, small.height], [300, 400])
    XCTAssertNil(Crossfade.decode(URL(fileURLWithPath: "/nonexistent.jpg"), filling: screen))
  }
}
