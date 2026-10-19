import XCTest
@testable import Tenebra

// Parsers against real responses saved from each source on 2026-10-19.
final class SourceParsersTests: XCTestCase {
  private func fixture(_ name: String) throws -> Data {
    let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json"))
    return try Data(contentsOf: url)
  }

  func testMetSearchIDs() throws {
    XCTAssertEqual(try SourceParsers.metObjectIDs(fixture("met-search")), [486789, 11380, 337065])
    // No matches: the Met sends null, not an empty list.
    XCTAssertEqual(try SourceParsers.metObjectIDs(Data(#"{"total":0,"objectIDs":null}"#.utf8)), [])
  }

  func testMetObject() throws {
    let candidate = try XCTUnwrap(SourceParsers.metObject(fixture("met-object")))
    XCTAssertEqual(candidate.id, "met-437397")
    XCTAssertEqual(candidate.title, "Self-Portrait")
    XCTAssertEqual(candidate.artist, "Rembrandt")
    XCTAssertEqual(candidate.date, "1660")
    XCTAssertEqual(candidate.image.absoluteString, "https://images.metmuseum.org/CRDImages/ep/original/DP-16323-001.jpg")
    XCTAssertEqual(candidate.preview.absoluteString, "https://images.metmuseum.org/CRDImages/ep/web-large/DP-16323-001.jpg")
    XCTAssertNil(candidate.width)
  }

  func testMetObjectOutsidePublicDomainIsSkipped() throws {
    let json = #"{"objectID":1,"isPublicDomain":false,"primaryImage":"https://images.metmuseum.org/a.jpg","primaryImageSmall":"https://images.metmuseum.org/b.jpg","objectURL":"https://www.metmuseum.org/x"}"#
    XCTAssertNil(try SourceParsers.metObject(Data(json.utf8)))
  }

  func testCleveland() throws {
    let candidates = try SourceParsers.cleveland(fixture("cleveland-search"))
    XCTAssertEqual(candidates.map(\.id), ["cma-122351", "cma-95263"])
    let first = try XCTUnwrap(candidates.first)
    XCTAssertEqual(first.artist, "Joseph Mallord William Turner")
    XCTAssertEqual(first.image.lastPathComponent, "1942.647_print.jpg")
    XCTAssertEqual(first.width, 3400)
    XCTAssertEqual(first.height, 2525)
  }

  func testClevelandSkipsCopyrighted() throws {
    let json = #"{"data":[{"id":1,"share_license_status":"Copyrighted","url":"https://clevelandart.org/a","images":{"web":{"url":"https://openaccess-cdn.clevelandart.org/w.jpg"},"print":{"url":"https://openaccess-cdn.clevelandart.org/p.jpg","width":"3400","height":"2500"}}}]}"#
    XCTAssertEqual(try SourceParsers.cleveland(Data(json.utf8)), [])
  }

  func testSMKKeepsPaintingsAndRendersAt3840() throws {
    let candidates = try SourceParsers.smk(fixture("smk-search"))
    // KKS21235 is a drawing and is skipped.
    XCTAssertEqual(candidates.map(\.id), ["smk-KMS9216", "smk-KMS6692"])
    let landscape = try XCTUnwrap(candidates.first)
    XCTAssertEqual(landscape.artist, "Svend Hammershøi")
    XCTAssertEqual(landscape.date, "1902-1903")
    XCTAssertEqual(landscape.image.absoluteString, "https://iip.smk.dk/iiif/jp2/zk51vn85b_kms9216.tif.jp2/full/3840,/0/default.jpg")
    XCTAssertEqual(landscape.width, 3840)
    XCTAssertEqual(landscape.height, 3159)
    // A native image narrower than 3840 is never enlarged.
    XCTAssertEqual(candidates.last?.width, 2808)
    XCTAssertEqual(candidates.last?.title, "Self-Portrait")
  }

  func testWikimedia() throws {
    let candidates = try SourceParsers.wikimedia(fixture("wikimedia-search"))
    XCTAssertEqual(candidates.map(\.id), ["wm-21847238", "wm-23073208", "wm-127245432"])
    let first = try XCTUnwrap(candidates.first)
    XCTAssertTrue(first.image.absoluteString.contains("/3840px-"))
    XCTAssertTrue(first.preview.absoluteString.contains("/500px-"))
    XCTAssertEqual(first.width, 3840)
    XCTAssertEqual(first.height, 2912)
    XCTAssertEqual(first.date, "1807")
    XCTAssertFalse(first.artist.contains("<"))
    XCTAssertTrue(first.page.absoluteString.hasPrefix("https://commons.wikimedia.org/wiki/File:"))
  }

  func testWikimediaLicenceCheck() {
    XCTAssertTrue(SourceParsers.isPublicDomain("Public domain", nil))
    XCTAssertTrue(SourceParsers.isPublicDomain(nil, "cc0"))
    XCTAssertFalse(SourceParsers.isPublicDomain("CC BY-SA 4.0", "cc-by-sa-4.0"))
  }

  func testTextHelpers() {
    XCTAssertEqual(SourceParsers.stripHTML(#"<bdi><a href="x">Caspar&nbsp;David</a>  Friedrich</bdi>"#), "Caspar David Friedrich")
    XCTAssertEqual(SourceParsers.smkArtist("Hammershøi, Vilhelm"), "Vilhelm Hammershøi")
    XCTAssertEqual(SourceParsers.smkArtist("Unknown"), "Unknown")
    XCTAssertEqual(SourceParsers.smkYears(start: "1890-01-01T00", end: "1890-12-31T00"), "1890")
    XCTAssertEqual(SourceParsers.smkYears(start: nil, end: nil), "")
    XCTAssertEqual(SourceParsers.firstYear("circa 1818 or later"), "1818")
    XCTAssertNil(SourceParsers.url("http://images.metmuseum.org/a.jpg"))
    XCTAssertNil(SourceParsers.url("javascript:alert(1)"))
  }

  func testWikimediaTitleFromFileName() {
    let messy = #"German: Hünengrab im Schnee Cairn in Snow title QS:P1476,de:"Hünengrab im Schnee ""#
    XCTAssertEqual(SourceParsers.wikimediaTitle(
      file: "File:Caspar David Friedrich - Cairn in Snow - Google Art Project.jpg", objectName: messy,
      artist: "Caspar David Friedrich"), "Cairn in Snow")
    XCTAssertEqual(SourceParsers.wikimediaTitle(
      file: "File:Friedrich - Two Men Contemplating the Moon.jpg", objectName: nil,
      artist: "Caspar David Friedrich"), "Two Men Contemplating the Moon")
    // No artist part in the file name: the label up to its Wikidata tail.
    XCTAssertEqual(SourceParsers.wikimediaTitle(
      file: "File:Walk at dusk.jpg", objectName: #"Walk at Dusk label QS:Lde,"Spaziergang""#,
      artist: "Caspar David Friedrich"), "Walk at Dusk")
    XCTAssertEqual(SourceParsers.wikimediaTitle(file: "File:Untitled.jpg", objectName: nil, artist: ""), "Untitled")
  }

  func testWikimediaTitleWhenTheFileUsesAnotherFormOfTheName() {
    XCTAssertEqual(SourceParsers.wikimediaTitle(
      file: "File:Rembrandt - The Night Watch - Google Art Project.jpg", objectName: nil,
      artist: "Rembrandt Harmensz. van Rijn"), "The Night Watch")
    // Unknown artist: the "Artist - Title" convention still drops the first part.
    XCTAssertEqual(SourceParsers.wikimediaTitle(
      file: "File:Caspar David Friedrich - Cairn in Snow - Google Art Project.jpg", objectName: nil, artist: ""),
      "Cairn in Snow")
    // A title with its own dash keeps it.
    XCTAssertEqual(SourceParsers.wikimediaTitle(
      file: "File:Turner - Venice - The Dogana - Google Art Project.jpg", objectName: nil, artist: "J. M. W. Turner"),
      "Venice - The Dogana")
  }

  func testRemoteTextIsCappedAndCleaned() {
    let long = String(repeating: "a", count: 5000)
    XCTAssertEqual(SourceParsers.clean(long).count, SourceParsers.maxTextLength)
    XCTAssertEqual(SourceParsers.clean("Night\u{0007}\u{0000} Watch\n"), "Night Watch")
  }

  func testCreditLinksOnlyToTheSourcesPages() {
    XCTAssertNotNil(SourceParsers.pageURL("https://www.metmuseum.org/art/collection/search/1"))
    XCTAssertNotNil(SourceParsers.pageURL("https://open.smk.dk/artwork/image/KMS1"))
    XCTAssertNil(SourceParsers.pageURL("https://evil.example.com/phish"))
    XCTAssertNil(SourceParsers.pageURL("http://www.metmuseum.org/x"))
  }

  func testWikimediaTitleMatchesWholeArtistWordsOnly() {
    // "van" is a name particle and "Vanitas" is not the artist.
    XCTAssertEqual(SourceParsers.wikimediaTitle(
      file: "File:Vanitas - Still Life - Google Art Project.jpg", objectName: nil, artist: "Jan van Huysum"),
      "Vanitas - Still Life")
    XCTAssertEqual(SourceParsers.wikimediaTitle(
      file: "File:Jan van Huysum - Flowers - Google Art Project.jpg", objectName: nil, artist: "Jan van Huysum"),
      "Flowers")
  }

  func testTrailingDatesLeaveTitles() {
    XCTAssertEqual(SourceParsers.withoutTrailingDate("River Landscape by Moonlight, c. 1650-1659"), "River Landscape by Moonlight")
    XCTAssertEqual(SourceParsers.withoutTrailingDate("Wanderer (1818)"), "Wanderer")
    XCTAssertEqual(SourceParsers.withoutTrailingDate("Children and a Cow, ca. 1635–39"), "Children and a Cow")
    // A title that is only a year, or has a year inside it, stays.
    XCTAssertEqual(SourceParsers.withoutTrailingDate("1812"), "1812")
    XCTAssertEqual(SourceParsers.withoutTrailingDate("The Year 1812 in Moscow"), "The Year 1812 in Moscow")
  }

  func testCreditDisplayTitleDropsARepeatedDate() {
    let credit = Credit(id: "x", title: "River Landscape by Moonlight, c. 1650-1659", artist: "Aert van der Neer",
                        date: "1650", source: "test", license: "pd", page: "")
    XCTAssertEqual(credit.displayTitle, "River Landscape by Moonlight")
    XCTAssertEqual(credit.byline, "Aert van der Neer, 1650")
  }

  func testWikimediaTitleDropsProjectTagVariants() {
    XCTAssertEqual(SourceParsers.wikimediaTitle(
      file: "File:Rembrandt van Rijn - Self-Portrait - Google Art ProjectFXD.jpg", objectName: nil,
      artist: "Rembrandt"), "Self-Portrait")
  }
}
