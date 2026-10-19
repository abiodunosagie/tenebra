import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Tenebra

final class PhoneComposerTests: XCTestCase {
  private func file(width: Int, height: Int, gray: Double) throws -> URL {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let url = FileManager.default.temporaryDirectory.appending(path: "phone-\(UUID().uuidString).png")
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    XCTAssertTrue(CGImageDestinationFinalize(destination))
    return url
  }

  func testPhoneImageHasTheLockScreenShape() throws {
    for keepWhole in [false, true] {
      let source = try file(width: 400, height: 300, gray: 0.2)
      defer { try? FileManager.default.removeItem(at: source) }
      let check = try XCTUnwrap(ImageCheck.inspect(XCTUnwrap(PhoneComposer.compose(source, keepWhole: keepWhole))))
      XCTAssertEqual(check.width, 1290)
      XCTAssertEqual(check.height, 2796)
    }
  }

  func testWhichPiecesStayWhole() {
    let credit = Credit(id: "x", title: "t", artist: "", date: "", source: "s", license: "pd", page: "")
    let pair = Wallpaper(id: "p", title: "c", source: "Art", light: "light.jpg", dark: "dark.jpg",
                         credits: .init(light: credit, dark: credit))
    let portrait = Wallpaper(id: "q", title: "c", source: "Art", light: PortraitComposer.fileName,
                             dark: PortraitComposer.fileName, credits: .init(light: credit, dark: credit))
    let scene = Wallpaper(id: "s", title: "Venice", source: "24 Hour Wallpaper", light: "a", dark: "b")
    XCTAssertTrue(pair.keepsWholeOnPhone)
    XCTAssertFalse(portrait.keepsWholeOnPhone)
    XCTAssertFalse(scene.keepsWholeOnPhone)
  }
}
