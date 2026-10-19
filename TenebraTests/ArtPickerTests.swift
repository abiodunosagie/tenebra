import XCTest
@testable import Tenebra

final class ArtPickerTests: XCTestCase {
  private let macBook = CGSize(width: 3024, height: 1964)

  private func candidate(_ id: String, artist: String = "", width: Int? = nil, height: Int? = nil) -> ArtCandidate {
    let url = URL(string: "https://images.metmuseum.org/\(id).jpg")!
    return ArtCandidate(id: id, source: .met, title: id, artist: artist, date: "", license: "pd",
                        page: url, preview: url, image: url, width: width, height: height)
  }

  private func judged(_ id: String, _ luminance: Double, artist: String = "") -> ArtPicker.Judged {
    .init(candidate: candidate(id, artist: artist), luminance: luminance)
  }

  func testCoverRule() {
    XCTAssertTrue(ArtPicker.covers(width: 3400, height: 2525, screen: macBook))
    XCTAssertTrue(ArtPicker.covers(width: 3024, height: 1964, screen: macBook))
    // Too small: macOS would have to enlarge it.
    XCTAssertFalse(ArtPicker.covers(width: 1686, height: 1200, screen: macBook))
    // Tall enough in pixels but a portrait.
    XCTAssertFalse(ArtPicker.covers(width: 3840, height: 4926, screen: macBook))
    // Wide but too short to fill the height.
    XCTAssertFalse(ArtPicker.covers(width: 6000, height: 1500, screen: macBook))
  }

  func testUnknownSizeIsWorthAPreview() {
    XCTAssertTrue(ArtPicker.worthPreviewing(candidate("a"), screen: macBook))
    XCTAssertFalse(ArtPicker.worthPreviewing(candidate("b", width: 2808, height: 3764), screen: macBook))
  }

  func testTones() {
    XCTAssertEqual(ArtPicker.tone(luminance: 0.1), .dark)
    XCTAssertEqual(ArtPicker.tone(luminance: 0.30), .dark)
    XCTAssertNil(ArtPicker.tone(luminance: 0.35))
    XCTAssertEqual(ArtPicker.tone(luminance: 0.40), .light)
  }

  func testSameArtistPairsFirst() {
    let pairs = ArtPicker.pairs([
      judged("turner-light", 0.6, artist: "Turner"),
      judged("friedrich-dark", 0.05, artist: "Friedrich"),
      judged("turner-dark", 0.2, artist: "Turner"),
      judged("friedrich-light", 0.5, artist: "Friedrich"),
    ], limit: 5)
    XCTAssertEqual(pairs.map { "\($0.light.candidate.id)+\($0.dark.candidate.id)" },
                   ["turner-light+turner-dark", "friedrich-light+friedrich-dark"])
  }

  func testCrossArtistPairsBrightestWithDarkest() {
    let pairs = ArtPicker.pairs([
      judged("a", 0.45), judged("b", 0.7), judged("c", 0.25), judged("d", 0.05), judged("mid", 0.35),
    ], limit: 5)
    XCTAssertEqual(pairs.map { "\($0.light.candidate.id)+\($0.dark.candidate.id)" }, ["b+d", "a+c"])
  }

  func testLimitAndEachPieceOnce() {
    let pairs = ArtPicker.pairs([judged("l1", 0.5), judged("l2", 0.6), judged("d1", 0.1)], limit: 5)
    XCTAssertEqual(pairs.count, 1)
    XCTAssertEqual(ArtPicker.pairs([judged("l1", 0.5), judged("d1", 0.1), judged("l2", 0.6), judged("d2", 0.2)], limit: 1).count, 1)
    XCTAssertEqual(ArtPicker.pairs([], limit: 3), [])
  }

  func testSameWorkFromTwoSourcesHasOneKey() {
    XCTAssertEqual(ArtPicker.workKey(title: "Two Men Contemplating the Moon", date: "1819"),
                   ArtPicker.workKey(title: "Two men contemplating the Moon ", date: "ca. 1819"))
    // Same title, different years: two different works (Rembrandt painted many self-portraits).
    XCTAssertNotEqual(ArtPicker.workKey(title: "Self-Portrait", date: "1660"),
                      ArtPicker.workKey(title: "Self-Portrait", date: "1669"))
    // Nothing to tell works apart: no key, so nothing is dropped as a duplicate.
    XCTAssertNil(ArtPicker.workKey(title: "Untitled", date: "1950"))
    XCTAssertNil(ArtPicker.workKey(title: "", date: "1950"))
    XCTAssertNil(ArtPicker.workKey(title: "Landscape", date: ""))
  }

  func testRequirementOnScreensWiderThanTheSourcesRender() {
    XCTAssertEqual(ArtPicker.required(for: macBook), macBook)
    // A 4K display asks for 3400 px wide at its own shape, so 3400 px Cleveland prints qualify.
    XCTAssertEqual(ArtPicker.required(for: CGSize(width: 3840, height: 2160)), CGSize(width: 3400, height: 1913))
    XCTAssertTrue(ArtPicker.covers(width: 3400, height: 2525, screen: CGSize(width: 3840, height: 2160)))
  }
}
