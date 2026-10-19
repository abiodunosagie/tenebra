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
}
