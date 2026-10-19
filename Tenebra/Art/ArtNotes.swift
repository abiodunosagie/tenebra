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

  // Nil when a source couldn't be reached (offline, a timeout, a rate limit): the painting is
  // looked up again later. A source that answered, even with nothing, gives a definite Notes.
  func notes(for credit: Credit) async -> Notes? {
    do {
      return try await lookUp(credit)
    } catch {
      return nil
    }
  }

  private func lookUp(_ credit: Credit) async throws -> Notes {
    // Met, Cleveland and Commons keys are numbers; anything else (a hand-edited meta.json) is
    // never put into a URL.
    guard let parsed = ArtSource.parse(credit.id),
          parsed.source == .smk || parsed.key.allSatisfy({ $0.isASCII && $0.isNumber })
    else { return Notes() }
    let (source, key) = parsed
    switch source {
    case .cleveland:
      guard let url = URL(string: "https://openaccess-api.clevelandart.org/api/artworks/\(key)"),
            let data = try await get(url), let text = try? Self.clevelandText(data)
      else { return Notes() }
      return Notes(about: text, aboutSource: ArtSource.cleveland.name, born: nil)
    case .met:
      guard let url = URL(string: "https://collectionapi.metmuseum.org/public/collection/v1/objects/\(key)"),
            let data = try await get(url), let links = try? Self.metWikidata(data)
      else { return Notes() }
      return try await wikidata(painting: links.painting, artist: links.artist)
    case .wikimedia:
      guard let url = Self.api("https://commons.wikimedia.org/w/api.php", ["action": "wbgetentities", "ids": "M\(key)"]),
            let data = try await get(url), let link = try? Self.commonsPainting(data, pageID: key)
      else { return Notes() }
      // Something a file depicts may be the sitter or a place, not the painting.
      if link.isDepiction {
        let classes = try await claimItems(link.item, property: "P31")
        guard classes.contains(Self.paintingClass) else { return Notes() }
      }
      return try await wikidata(painting: link.item, artist: nil)
    case .smk:
      return Notes()
    }
  }

  // MARK: Wikidata

  // Wikidata's class for a painting (P31 "instance of").
  static let paintingClass = "Q3305213"

  private func wikidata(painting: String?, artist: String?) async throws -> Notes {
    var notes = Notes()
    if let painting, let title = try await enwikiTitle(painting), let extract = try await summary(title) {
      notes.about = extract
      notes.aboutSource = "Wikipedia"
    }
    var creator = artist
    if creator == nil, let painting { creator = try await claimItems(painting, property: "P170").first }
    if let creator { notes.born = try await birthDate(creator) }
    return notes
  }

  private func enwikiTitle(_ item: String) async throws -> String? {
    guard let url = Self.api(Self.wikidataAPI, ["action": "wbgetentities", "ids": item, "props": "sitelinks", "sitefilter": "enwiki"]),
          let data = try await get(url)
    else { return nil }
    return try? Self.enwikiTitle(data, item: item)
  }

  private func summary(_ title: String) async throws -> String? {
    let path = title.replacingOccurrences(of: " ", with: "_")
      .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? ""
    guard let url = URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/\(path)"),
          let data = try await get(url)
    else { return nil }
    return try? Self.summaryExtract(data)
  }

  private func claimItems(_ item: String, property: String) async throws -> [String] {
    guard let url = Self.api(Self.wikidataAPI, ["action": "wbgetclaims", "entity": item, "property": property]),
          let data = try await get(url)
    else { return [] }
    return (try? Self.itemClaims(data, property: property)) ?? []
  }

  private func birthDate(_ person: String) async throws -> String? {
    guard let url = Self.api(Self.wikidataAPI, ["action": "wbgetclaims", "entity": person, "property": "P569"]),
          let data = try await get(url)
    else { return nil }
    return try? Self.dayPreciseDate(data)
  }

  private static let wikidataAPI = "https://www.wikidata.org/w/api.php"

  // Parameters in name order, so the same lookup is always the same URL.
  static func api(_ base: String, _ parameters: [String: String]) -> URL? {
    var components = URLComponents(string: base)
    components?.queryItems = parameters.merging(["format": "json"]) { first, _ in first }
      .sorted { $0.key < $1.key }
      .map { URLQueryItem(name: $0.key, value: $0.value) }
    return components?.url
  }

  // Nil when the source answered with nothing usable (no such page, a refused or oversized
  // response): that is an answer. Throws when it couldn't answer now (offline, a timeout, rate
  // limited, a server error), so the painting is looked up again later.
  private func get(_ url: URL) async throws -> Data? {
    do {
      return try await fetcher.data(from: url, limit: Self.limit)
    } catch let error as WebFetcher.FetchError where !Self.isTransient(error) {
      if error != .status(404) {
        Logger.art.error("Notes from \(url.host ?? "", privacy: .public) refused: \(String(describing: error), privacy: .public)")
      }
      return nil
    } catch {
      Logger.art.error("Notes from \(url.host ?? "", privacy: .public) failed: \(String(describing: error), privacy: .public)")
      throw error
    }
  }

  static func isTransient(_ error: WebFetcher.FetchError) -> Bool {
    if case let .status(code) = error { return code == 429 || code >= 500 }
    return false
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
    url?.split(separator: "/").last.map(String.init).flatMap(validItem)
  }

  // "Q" and digits only: ids from remote JSON go into request URLs.
  static func validItem(_ id: String) -> String? {
    let digits = id.dropFirst()
    guard id.first == "Q", !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
    return id
  }

  // The painting a Commons file shows: "digital representation of" (P6243), else the first
  // thing it depicts (P180), which the caller checks is a painting.
  static func commonsPainting(_ data: Data, pageID: String) throws -> (item: String, isDepiction: Bool)? {
    guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let entities = root["entities"] as? [String: Any],
          let entity = entities["M\(pageID)"] as? [String: Any],
          let statements = entity["statements"] as? [String: Any]
    else { return nil }
    for property in ["P6243", "P180"] {
      if let id = (statements[property] as? [[String: Any]])?.lazy.compactMap(itemValue).first {
        return (id, property == "P180")
      }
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

  static func itemClaims(_ data: Data, property: String) throws -> [String] {
    guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let claims = (root["claims"] as? [String: Any])?[property] as? [[String: Any]]
    else { return [] }
    return claims.compactMap(itemValue)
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
    ((((claim["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])?["value"] as? [String: Any])?["id"] as? String)
      .flatMap(validItem)
  }

  // Ends a capped text on a full sentence when it was cut.
  static func trimmed(_ text: String) -> String {
    guard text.hasSuffix("…"), let end = text.range(of: ". ", options: .backwards) else { return text }
    return String(text[..<end.lowerBound]) + "."
  }
}
