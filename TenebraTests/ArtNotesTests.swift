import XCTest
@testable import Tenebra

// Parsers against real responses saved on 2026-10-19, and the lookup chain against a stub.
final class ArtNotesTests: XCTestCase {
  private func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json")))
  }

  func testParsers() throws {
    XCTAssertEqual(try ArtNotes.commonsPainting(fixture("commons-mediainfo"), pageID: "23594212"), "Q2872723")
    XCTAssertEqual(try ArtNotes.enwikiTitle(fixture("wikidata-sitelinks"), item: "Q2872723"),
                   "Self-Portrait with Beret and Turned-Up Collar")
    XCTAssertEqual(try ArtNotes.firstItemClaim(fixture("wikidata-creator"), property: "P170"), "Q5598")
    XCTAssertEqual(try ArtNotes.dayPreciseDate(fixture("wikidata-born")), "1606-07-15")
    let extract = try XCTUnwrap(ArtNotes.summaryExtract(fixture("wikipedia-summary")))
    XCTAssertTrue(extract.hasPrefix("Self-Portrait with Beret and Turned-Up Collar is a 1659 oil on canvas"))
    let met = try ArtNotes.metWikidata(fixture("met-object"))
    XCTAssertEqual(met.painting, "Q7311573")
    XCTAssertEqual(met.artist, "Q5598")
    let cleveland = try XCTUnwrap(ArtNotes.clevelandText(fixture("cleveland-artwork")))
    XCTAssertTrue(cleveland.contains("tronie"))
    XCTAssertFalse(cleveland.contains("<em>"))
    XCTAssertTrue(cleveland.contains("a tronie, a Dutch word"))
  }

  func testOnlyDayPreciseBirthDatesCount() throws {
    let yearOnly = Data(#"{"claims":{"P569":[{"mainsnak":{"datavalue":{"value":{"time":"+1606-01-01T00:00:00Z","precision":9}}}}]}}"#.utf8)
    XCTAssertNil(try ArtNotes.dayPreciseDate(yearOnly))
  }

  func testDisambiguationPagesAreNotStories() throws {
    XCTAssertNil(try ArtNotes.summaryExtract(Data(#"{"type":"disambiguation","extract":"may refer to"}"#.utf8)))
  }

  func testLongTextEndsOnASentence() {
    XCTAssertEqual(ArtNotes.trimmed("One. Two. Thr…"), "One. Two.")
    XCTAssertEqual(ArtNotes.trimmed("Whole text."), "Whole text.")
  }

  // The full Wikimedia chain: Commons file -> painting -> Wikipedia summary, creator -> birthday.
  func testCommonsChainAgainstAStub() async throws {
    struct Stub: Fetching {
      let responses: [String: Data]
      func data(from url: URL, limit: Int) async throws -> Data {
        guard let key = responses.keys.first(where: { url.absoluteString.contains($0) }) else {
          throw WebFetcher.FetchError.status(404)
        }
        return responses[key]!
      }
    }
    let notes = ArtNotes(fetcher: Stub(responses: [
      "ids=M23594212": try fixture("commons-mediainfo"),
      "props=sitelinks": try fixture("wikidata-sitelinks"),
      "page/summary/": try fixture("wikipedia-summary"),
      "property=P170": try fixture("wikidata-creator"),
      "property=P569": try fixture("wikidata-born"),
    ]))
    let credit = Credit(id: "wm-23594212", title: "Self-Portrait", artist: "Rembrandt", date: "1659",
                        source: "Wikimedia Commons", license: "pd", page: "")
    let found = await notes.notes(for: credit)
    XCTAssertEqual(found.aboutSource, "Wikipedia")
    XCTAssertEqual(found.born, "1606-07-15")
    XCTAssertTrue(found.about?.contains("over 40 self-portraits") == true)
    // SMK has no links to follow: nothing, rather than a guess.
    let smk = await notes.notes(for: Credit(id: "smk-KMS1", title: "x", artist: "", date: "", source: "", license: "", page: ""))
    XCTAssertEqual(smk, ArtNotes.Notes())
  }

  func testArtOfTheDay() {
    var born = Credit(id: "met-1", title: "Self-Portrait", artist: "Rembrandt", date: "1659", source: "s", license: "pd", page: "")
    born.born = "1606-07-15"
    let other = Credit(id: "met-2", title: "x", artist: "Hals", date: "", source: "s", license: "pd", page: "")
    let rembrandt = Wallpaper(id: "art-met-1", title: "c", source: "Art", light: "p", dark: "p", credits: .init(light: born, dark: born))
    let hals = Wallpaper(id: "art-met-2", title: "c", source: "Art", light: "p", dark: "p", credits: .init(light: other, dark: other))
    XCTAssertEqual(ArtOfTheDay.pick([hals, rembrandt], excluding: nil, month: 7, day: 15),
                   .init(wallpaperID: "art-met-1", artist: "Rembrandt", bornYear: "1606"))
    XCTAssertNil(ArtOfTheDay.pick([hals, rembrandt], excluding: nil, month: 7, day: 16))
    // Already on the desktop today: no need to hang it again.
    XCTAssertNil(ArtOfTheDay.pick([rembrandt], excluding: "art-met-1", month: 7, day: 15))
  }
}
