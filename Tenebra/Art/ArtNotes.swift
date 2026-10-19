import Foundation
import os

// The story behind a painting and its artist's birthday, from sources that really have them:
// - Cleveland: the museum's own description and "did you know" line.
// - The Met: its object record links the painting and the artist to Wikidata.
// - Wikimedia Commons: the file's structured data names the painting it shows (P6243, or the
//   first thing it depicts, P180).
// From Wikidata: the painting's English Wikipedia article (whose summary is the story), the
// creator (P170) and the creator's date of birth (P569, used only when precise to the day).
// SMK has none of these links, so its paintings get no story rather than a guessed one.
struct ArtNotes: Sendable {
  struct Notes: Equatable, Sendable {
    var about: String?
    var aboutSource: String?
    // "1606-07-15", only when known to the day.
    var born: String?
  }

  // Museum texts can run long; a wall label keeps the first few sentences.
  static let maxAboutLength = 700

  let fetcher: Fetching
  private static let limit = 2 * 1024 * 1024

  func notes(for credit: Credit) async -> Notes {
    let parts = credit.id.split(separator: "-", maxSplits: 1).map(String.init)
    guard parts.count == 2 else { return Notes() }
    switch parts[0] {
    case ArtSource.cleveland.idPrefix:
      return await cleveland(parts[1])
    case ArtSource.met.idPrefix:
      guard let url = URL(string: "https://collectionapi.metmuseum.org/public/collection/v1/objects/\(parts[1])"),
            let data = await get(url), let links = try? Self.metWikidata(data)
      else { return Notes() }
      return await wikidata(painting: links.painting, artist: links.artist)
    case ArtSource.wikimedia.idPrefix:
      guard let url = URL(string: "https://commons.wikimedia.org/w/api.php?action=wbgetentities&ids=M\(parts[1])&format=json"),
            let data = await get(url), let painting = try? Self.commonsPainting(data, pageID: parts[1])
      else { return Notes() }
      return await wikidata(painting: painting, artist: nil)
    default:
      return Notes()
    }
  }

  // MARK: Sources

  private func cleveland(_ id: String) async -> Notes {
    guard let url = URL(string: "https://openaccess-api.clevelandart.org/api/artworks/\(id)"),
          let data = await get(url), let text = try? Self.clevelandText(data)
    else { return Notes() }
    return Notes(about: text, aboutSource: ArtSource.cleveland.name, born: nil)
  }

  private func wikidata(painting: String?, artist: String?) async -> Notes {
    var notes = Notes()
    if let painting, let title = await enwikiTitle(painting), let extract = await summary(title) {
      notes.about = extract
      notes.aboutSource = "Wikipedia"
    }
    var creator = artist
    if creator == nil, let painting { creator = await claimItem(painting, property: "P170") }
    if let creator { notes.born = await birthDate(creator) }
    return notes
  }

  private func enwikiTitle(_ item: String) async -> String? {
    guard let url = URL(string: "https://www.wikidata.org/w/api.php?action=wbgetentities&ids=\(item)&props=sitelinks&sitefilter=enwiki&format=json"),
          let data = await get(url)
    else { return nil }
    return try? Self.enwikiTitle(data, item: item)
  }

  private func summary(_ title: String) async -> String? {
    let path = title.replacingOccurrences(of: " ", with: "_")
      .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? ""
    guard let url = URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/\(path)"),
          let data = await get(url)
    else { return nil }
    return try? Self.summaryExtract(data)
  }

  private func claimItem(_ item: String, property: String) async -> String? {
    guard let url = URL(string: "https://www.wikidata.org/w/api.php?action=wbgetclaims&entity=\(item)&property=\(property)&format=json"),
          let data = await get(url)
    else { return nil }
    return try? Self.firstItemClaim(data, property: property)
  }

  private func birthDate(_ person: String) async -> String? {
    guard let url = URL(string: "https://www.wikidata.org/w/api.php?action=wbgetclaims&entity=\(person)&property=P569&format=json"),
          let data = await get(url)
    else { return nil }
    return try? Self.dayPreciseDate(data)
  }

  private func get(_ url: URL) async -> Data? {
    do {
      return try await fetcher.data(from: url, limit: Self.limit)
    } catch {
      Logger.art.error("Notes from \(url.host ?? "", privacy: .public) failed: \(String(describing: error), privacy: .public)")
      return nil
    }
  }

  // MARK: Parsers (shapes read from real responses, saved under TenebraTests/Fixtures)

  static func clevelandText(_ data: Data) throws -> String? {
    struct Artwork: Decodable { let description: String?; let did_you_know: String? }
    struct Response: Decodable { let data: Artwork }
    let artwork = try JSONDecoder().decode(Response.self, from: data).data
    let parts = [artwork.description, artwork.did_you_know].map { SourceParsers.stripHTML($0, limit: maxAboutLength) }
      .filter { !$0.isEmpty }
    return parts.isEmpty ? nil : trimmed(parts.joined(separator: " "))
  }

  // Item ids ("Q7311573") from the Met's "https://www.wikidata.org/wiki/Q7311573" links.
  static func metWikidata(_ data: Data) throws -> (painting: String?, artist: String?) {
    struct Object: Decodable { let objectWikidata_URL: String?; let artistWikidata_URL: String? }
    let object = try JSONDecoder().decode(Object.self, from: data)
    return (itemID(object.objectWikidata_URL), itemID(object.artistWikidata_URL))
  }

  static func itemID(_ url: String?) -> String? {
    guard let last = url?.split(separator: "/").last, last.first == "Q", Int(last.dropFirst()) != nil else { return nil }
    return String(last)
  }

  // The painting a Commons file shows: "digital representation of" (P6243), else the first
  // thing it depicts (P180).
  static func commonsPainting(_ data: Data, pageID: String) throws -> String? {
    guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let entities = root["entities"] as? [String: Any],
          let entity = entities["M\(pageID)"] as? [String: Any],
          let statements = entity["statements"] as? [String: Any]
    else { return nil }
    for property in ["P6243", "P180"] {
      if let id = (statements[property] as? [[String: Any]])?.lazy.compactMap(itemValue).first { return id }
    }
    return nil
  }

  static func enwikiTitle(_ data: Data, item: String) throws -> String? {
    struct Link: Decodable { let title: String }
    struct Entity: Decodable { let sitelinks: [String: Link]? }
    struct Response: Decodable { let entities: [String: Entity] }
    return try JSONDecoder().decode(Response.self, from: data).entities[item]?.sitelinks?["enwiki"]?.title
  }

  static func summaryExtract(_ data: Data) throws -> String? {
    struct Summary: Decodable { let type: String?; let extract: String? }
    let summary = try JSONDecoder().decode(Summary.self, from: data)
    // Disambiguation pages list other articles; they say nothing about the painting.
    guard summary.type == "standard", let extract = summary.extract else { return nil }
    let text = SourceParsers.clean(extract, limit: maxAboutLength)
    return text.isEmpty ? nil : trimmed(text)
  }

  static func firstItemClaim(_ data: Data, property: String) throws -> String? {
    guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let claims = (root["claims"] as? [String: Any])?[property] as? [[String: Any]]
    else { return nil }
    return claims.lazy.compactMap(itemValue).first
  }

  // The first date of birth given to the day (precision 11): "+1606-07-15T00:00:00Z" -> "1606-07-15".
  static func dayPreciseDate(_ data: Data) throws -> String? {
    guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let claims = (root["claims"] as? [String: Any])?["P569"] as? [[String: Any]]
    else { return nil }
    for claim in claims {
      guard let value = ((claim["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])?["value"] as? [String: Any],
            value["precision"] as? Int == 11, let time = value["time"] as? String
      else { continue }
      let date = time.dropFirst().prefix(10)
      if date.count == 10, date.dropFirst(4).first == "-" { return String(date) }
    }
    return nil
  }

  private static func itemValue(_ claim: [String: Any]) -> String? {
    (((claim["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])?["value"] as? [String: Any])?["id"] as? String
  }

  // Ends a capped text on a full sentence when it was cut.
  static func trimmed(_ text: String) -> String {
    guard text.hasSuffix("…"), let end = text.range(of: ". ", options: .backwards) else { return text }
    return String(text[..<end.lowerBound]) + "."
  }
}
