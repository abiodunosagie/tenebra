import XCTest
@testable import Tenebra

// Parsers against real responses saved on 2026-10-19, and the lookup chain against a stub.
final class ArtNotesTests: XCTestCase {
  private func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json")))
  }

  func testParsers() throws {
    let link = try XCTUnwrap(ArtNotes.commonsPainting(fixture("commons-mediainfo"), pageID: "23594212"))
    XCTAssertEqual(link.item, "Q2872723")
    XCTAssertFalse(link.isDepiction)
    XCTAssertEqual(try ArtNotes.enwikiTitle(fixture("wikidata-sitelinks"), item: "Q2872723"),
                   "Self-Portrait with Beret and Turned-Up Collar")
    XCTAssertEqual(try ArtNotes.itemClaims(fixture("wikidata-creator"), property: "P170").first, "Q5598")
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

  private struct Stub: Fetching {
    let responses: [String: Data]
    // What a request no response matches gets: a 404 by default.
    var missing: WebFetcher.FetchError = .status(404)
    func data(from url: URL, limit: Int) async throws -> Data {
      guard let key = responses.keys.first(where: { url.absoluteString.contains($0) }) else { throw missing }
      return responses[key]!
    }
  }

  // Ids from remote JSON go into request URLs: only "Q" and digits pass.
  func testItemIDsAreValidated() {
    XCTAssertEqual(ArtNotes.validItem("Q5598"), "Q5598")
    for bad in ["Q", "Q+5", "Q-5", "Q5&action=x", "P170", "q5", "Q５"] {
      XCTAssertNil(ArtNotes.validItem(bad), bad)
    }
    let claims = Data(#"{"claims":{"P170":[{"mainsnak":{"datavalue":{"value":{"id":"Q1&x=y"}}}},{"mainsnak":{"datavalue":{"value":{"id":"Q7"}}}}]}}"#.utf8)
    XCTAssertEqual(try ArtNotes.itemClaims(claims, property: "P170"), ["Q7"])
    XCTAssertEqual(ArtNotes.itemID("https://www.wikidata.org/wiki/Q7311573"), "Q7311573")
    XCTAssertNil(ArtNotes.itemID("https://www.wikidata.org/wiki/Q73x"))
  }

  func testCreditIDsParse() {
    XCTAssertEqual(ArtSource.parse("cma-152263")?.source, .cleveland)
    XCTAssertEqual(ArtSource.parse("cma-152263")?.key, "152263")
    XCTAssertEqual(ArtSource.parse("wm-23594212")?.source, .wikimedia)
    XCTAssertNil(ArtSource.parse("xyz-1"))
    XCTAssertNil(ArtSource.parse("met"))
  }

  // A source that can't be reached is not an answer: nil, so the painting is looked up again.
  func testUnreachableSourceIsNotAnAnswer() async throws {
    for failure in [WebFetcher.FetchError.status(429), .status(503)] {
      let notes = ArtNotes(fetcher: Stub(responses: [:], missing: failure))
      let found = await notes.notes(for: Credit(id: "met-1", title: "x", artist: "", date: "", source: "", license: "", page: ""))
      XCTAssertNil(found)
    }
    // Part way down the chain: the Commons file answered, Wikidata did not.
    let partial = ArtNotes(fetcher: Stub(responses: ["ids=M23594212": try fixture("commons-mediainfo")], missing: .status(429)))
    let found = await partial.notes(for: Credit(id: "wm-23594212", title: "x", artist: "", date: "", source: "", license: "", page: ""))
    XCTAssertNil(found)
  }

  // An unreachable source leaves the painting unchecked, so a later run looks it up again.
  func testUpdaterOnlyStampsAnswers() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "updater-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let library = WallpaperLibrary(root: root)
    let credit = Credit(id: "met-1", title: "a", artist: "", date: "", source: "", license: "", page: "")
    try library.install(Wallpaper(id: "art-met-1", title: "c", source: "Art", light: "p.jpg", dark: "p.jpg",
                                  credits: .init(light: credit, dark: credit)), files: ["p.jpg": Data("x".utf8)])
    let offline = ArtNotesUpdater(notes: ArtNotes(fetcher: Stub(responses: [:], missing: .status(503))), library: library)
    _ = await offline.run()
    XCTAssertNil(library.wallpaper(id: "art-met-1")?.credits?.light.notesChecked)
    let answered = ArtNotesUpdater(notes: ArtNotes(fetcher: Stub(responses: [:])), library: library)
    _ = await answered.run()
    XCTAssertEqual(library.wallpaper(id: "art-met-1")?.credits?.light.notesChecked, true)
  }

  // A source that refuses one painting for good (403, oversized) answers "nothing", so that
  // painting doesn't hold up every lookup after it.
  func testRefusedPaintingIsAnAnswer() async {
    for refusal in [WebFetcher.FetchError.status(403), .tooLarge] {
      let notes = ArtNotes(fetcher: Stub(responses: [:], missing: refusal))
      let found = await notes.notes(for: Credit(id: "met-1", title: "x", artist: "", date: "", source: "", license: "", page: ""))
      XCTAssertEqual(found, ArtNotes.Notes())
    }
    // A key that isn't a number never reaches a URL.
    let notes = ArtNotes(fetcher: Stub(responses: [:], missing: .status(503)))
    let found = await notes.notes(for: Credit(id: "cma-1/../x", title: "x", artist: "", date: "", source: "", license: "", page: ""))
    XCTAssertEqual(found, ArtNotes.Notes())
  }

  // A file that only names what it depicts gets a story only when that is a painting.
  func testDepictedItemMustBeAPainting() async throws {
    let mediainfo = Data(#"{"entities":{"M9":{"statements":{"P180":[{"mainsnak":{"datavalue":{"value":{"id":"Q5598"}}}}]}}}}"#.utf8)
    let person = Data(#"{"claims":{"P31":[{"mainsnak":{"datavalue":{"value":{"id":"Q5"}}}}]}}"#.utf8)
    let notes = ArtNotes(fetcher: Stub(responses: [
      "ids=M9": mediainfo,
      "property=P31": person,
      "props=sitelinks": try fixture("wikidata-sitelinks"),
      "page/summary/": try fixture("wikipedia-summary"),
    ]))
    let found = await notes.notes(for: Credit(id: "wm-9", title: "x", artist: "", date: "", source: "", license: "", page: ""))
    XCTAssertEqual(found, ArtNotes.Notes())
  }

  // The full Wikimedia chain: Commons file -> painting -> Wikipedia summary, creator -> birthday.
  func testCommonsChainAgainstAStub() async throws {
    let notes = ArtNotes(fetcher: Stub(responses: [
      "ids=M23594212": try fixture("commons-mediainfo"),
      "props=sitelinks": try fixture("wikidata-sitelinks"),
      "page/summary/": try fixture("wikipedia-summary"),
      "property=P170": try fixture("wikidata-creator"),
      "property=P569": try fixture("wikidata-born"),
    ]))
    let credit = Credit(id: "wm-23594212", title: "Self-Portrait", artist: "Rembrandt", date: "1659",
                        source: "Wikimedia Commons", license: "pd", page: "")
    let answer = await notes.notes(for: credit)
    let found = try XCTUnwrap(answer)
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
