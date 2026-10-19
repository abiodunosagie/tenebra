import XCTest
@testable import Tenebra

final class DriftTests: XCTestCase {
  // Whatever the picture's shape and whichever way it drifts, the screen stays covered at every
  // point of the path, there and back.
  func testDriftAlwaysCoversTheScreen() {
    let macBook = CGSize(width: 1512, height: 982), monitor = CGSize(width: 1920, height: 1080)
    let pictures = [
      CGSize(width: 4000, height: 2600),  // a landscape painting
      CGSize(width: 5120, height: 2880),  // a composed portrait at 16:9
      CGSize(width: 6300, height: 2700),  // 21:9 panorama
      CGSize(width: 2400, height: 3000),  // a portrait as it is
    ]
    for screen in [macBook, monitor] {
      for picture in pictures {
        for seed in 0..<4 {
          let path = DriftPath.make(image: picture, screen: screen, seed: seed)
          for step in 0...20 {
            XCTAssertTrue(path.covers(screen, at: Double(step) / 20), "\(picture) on \(screen), seed \(seed)")
          }
        }
      }
    }
  }

  func testDriftMovesAndZooms() {
    let path = DriftPath.make(image: CGSize(width: 1600, height: 900), screen: CGSize(width: 1600, height: 900), seed: 0)
    XCTAssertEqual(path.cover, CGSize(width: 1600, height: 900))
    XCTAssertEqual(path.endScale, DriftPath.zoom)
    XCTAssertGreaterThan(abs(path.endOffset.width), 0)
    XCTAssertGreaterThan(abs(path.endOffset.height), 0)
    // A path that would go past the edge is caught by the check.
    let tooFar = DriftPath(cover: path.cover, endScale: path.endScale,
                           endOffset: CGSize(width: path.endOffset.width * 2, height: 0))
    XCTAssertFalse(tooFar.covers(CGSize(width: 1600, height: 900), at: 1))
  }

  func testSeedIsStableAndSpreads() {
    let a = URL(fileURLWithPath: "/lib/art-met-1/light.jpg")
    XCTAssertEqual(DriftPath.seed(for: a), DriftPath.seed(for: URL(fileURLWithPath: "/lib/art-met-1/light.jpg")))
    // Across a library, pictures head for all four corners.
    let corners = Set((1...24).map { number -> [Bool] in
      let path = DriftPath.make(image: CGSize(width: 2, height: 1), screen: CGSize(width: 2, height: 1),
                                seed: DriftPath.seed(for: URL(fileURLWithPath: "/lib/art-\(number)/p.jpg")))
      return [path.endOffset.width > 0, path.endOffset.height > 0]
    })
    XCTAssertEqual(corners.count, 4)
  }

  // Any one reason holds the moving wallpaper still; none lets it move.
  @MainActor
  func testPauseReasons() {
    XCTAssertEqual(PauseMonitor.reasons(reduceMotion: false, onBattery: false, lowPower: false, locked: false, asleep: false), [])
    XCTAssertEqual(PauseMonitor.reasons(reduceMotion: false, onBattery: true, lowPower: false, locked: true, asleep: false),
                   [.battery, .locked])
    XCTAssertEqual(PauseMonitor.reasons(reduceMotion: true, onBattery: true, lowPower: true, locked: true, asleep: true),
                   Set(PauseReason.allCases))
  }
}
