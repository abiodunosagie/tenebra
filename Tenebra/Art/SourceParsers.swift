import Foundation

// Turns each source's JSON into candidates. Field names and filters come from the sources'
// own docs and from real responses (saved under TenebraTests/Fixtures):
// - The Met (metmuseum.github.io): v1.1 search returns ids only (`objectIDs` is null when
//   nothing matches); each object says `isPublicDomain` and gives `primaryImage` (original
//   JPEG, size unknown until downloaded) and `primaryImageSmall`.
// - Cleveland (openaccess-api.clevelandart.org): `share_license_status` "CC0"; `images.print`
//   is a 3400 px JPEG, sizes are strings. `images.full` is a 100-500 MB TIFF and never used.
// - SMK (api.smk.dk): `public_domain`, `image_width`/`image_height` of the native image, and a
//   IIIF id; Tenebra asks IIIF for a 3840 px render instead of the 8000 px native file.
// - Wikimedia Commons: imageinfo with `formatversion=2`; licence from `extmetadata`; the
//   `iiurlwidth=3840` thumbnail is a standard size bucket, and so is 500 px for previews.
enum SourceParsers {
  static let fullWidth = 3840

  // MARK: The Met

  static func metObjectIDs(_ data: Data) throws -> [Int] {
    struct Search: Decodable { let objectIDs: [Int]? }
    return try JSONDecoder().decode(Search.self, from: data).objectIDs ?? []
  }

  static func metObject(_ data: Data) throws -> ArtCandidate? {
    struct Object: Decodable {
      let objectID: Int
      let isPublicDomain: Bool?
      let primaryImage: String?
      let primaryImageSmall: String?
      let title: String?
      let artistDisplayName: String?
      let objectDate: String?
      let objectURL: String?
    }
    let object = try JSONDecoder().decode(Object.self, from: data)
    guard object.isPublicDomain == true,
          let image = url(object.primaryImage), let preview = url(object.primaryImageSmall),
          let page = pageURL(object.objectURL)
    else { return nil }
    return ArtCandidate(
      id: "\(ArtSource.met.idPrefix)-\(object.objectID)", source: .met,
      title: clean(object.title), artist: artistName(object.artistDisplayName), date: clean(object.objectDate),
      license: "Public domain (Met Open Access)", page: page, preview: preview, image: image,
      width: nil, height: nil)
  }

  // MARK: Cleveland

  static func cleveland(_ data: Data) throws -> [ArtCandidate] {
    struct Rendition: Decodable { let url: String?; let width: String?; let height: String? }
    struct Images: Decodable { let web: Rendition?; let print: Rendition? }
    struct Creator: Decodable { let description: String? }
    struct Artwork: Decodable {
      let id: Int
      let title: String?
      let share_license_status: String?
      let creation_date: String?
      let url: String?
      let images: Images?
      let creators: [Creator]?
    }
    struct Response: Decodable { let data: [Artwork] }
    return try JSONDecoder().decode(Response.self, from: data).data.compactMap { artwork in
      guard artwork.share_license_status == "CC0",
            let print = artwork.images?.print, let image = url(print.url),
            let preview = url(artwork.images?.web?.url), let page = pageURL(artwork.url)
      else { return nil }
      return ArtCandidate(
        id: "\(ArtSource.cleveland.idPrefix)-\(artwork.id)", source: .cleveland,
        title: clean(artwork.title), artist: artistName(artwork.creators?.first?.description),
        date: clean(artwork.creation_date), license: "CC0 (Cleveland Museum of Art Open Access)",
        page: page, preview: preview, image: image,
        width: print.width.flatMap { Int($0) }, height: print.height.flatMap { Int($0) })
    }
  }

  // "Joseph Mallord William Turner (British, 1775–1851)" -> "Joseph Mallord William Turner".
  static func artistName(_ description: String?) -> String {
    let text = clean(description)
    guard let open = text.firstIndex(of: "(") else { return text }
    return text[..<open].trimmingCharacters(in: .whitespaces)
  }

  // MARK: SMK

  static func smk(_ data: Data) throws -> [ArtCandidate] {
    struct Title: Decodable { let title: String?; let language: String? }
    struct Production: Decodable { let creator: String? }
    struct Period: Decodable { let start: String?; let end: String? }
    struct Item: Decodable {
      let object_number: String
      let titles: [Title]?
      let production: [Production]?
      let production_date: [Period]?
      let public_domain: Bool?
      let image_iiif_id: String?
      let image_thumbnail: String?
      let image_width: Int?
      let image_height: Int?
      let frontend_url: String?
      let object_names: [Name]?
    }
    struct Name: Decodable { let name: String? }
    struct Response: Decodable { let items: [Item]? }
    return try JSONDecoder().decode(Response.self, from: data).items?.compactMap { item in
      // Paintings only: SMK's drawings and prints are mostly pale paper.
      guard item.public_domain == true,
            item.object_names?.contains(where: { $0.name == "Painting" }) == true,
            let iiif = item.image_iiif_id, let width = item.image_width, let height = item.image_height,
            width > 0, height > 0,
            let preview = url(item.image_thumbnail), let page = pageURL(item.frontend_url)
      else { return nil }
      // IIIF renders any width up to the native one; never ask it to enlarge.
      let renderWidth = min(width, fullWidth)
      guard let image = iiifURL(iiif, width: renderWidth) else { return nil }
      let title = item.titles?.first { $0.language == "engelsk" }?.title ?? item.titles?.first?.title
      return ArtCandidate(
        id: "\(ArtSource.smk.idPrefix)-\(item.object_number)", source: .smk,
        title: clean(title), artist: smkArtist(item.production?.first?.creator),
        date: smkYears(start: item.production_date?.first?.start, end: item.production_date?.first?.end), license: "Public domain (SMK Open)",
        page: page, preview: preview, image: image,
        width: renderWidth, height: Int((Double(height) * Double(renderWidth) / Double(width)).rounded()))
    } ?? []
  }

  // "Hammershøi, Vilhelm" -> "Vilhelm Hammershøi".
  static func smkArtist(_ creator: String?) -> String {
    let parts = clean(creator).split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
    return parts.count == 2 ? "\(parts[1]) \(parts[0])" : clean(creator)
  }

  // "1902-01-01T00:00:00.000Z" to "1903-12-31T..." -> "1902-1903"; one year when they match.
  static func smkYears(start: String?, end: String?) -> String {
    let from = String((start ?? "").prefix(4)), to = String((end ?? "").prefix(4))
    guard Int(from) != nil else { return "" }
    return Int(to) == nil || to == from ? from : "\(from)-\(to)"
  }

  // MARK: Wikimedia Commons

  static func wikimedia(_ data: Data) throws -> [ArtCandidate] {
    struct Field: Decodable { let value: String? }
    struct Info: Decodable {
      let width: Int?
      let height: Int?
      let thumburl: String?
      let descriptionurl: String?
      let extmetadata: [String: Field]?
    }
    struct Page: Decodable { let pageid: Int?; let title: String?; let imageinfo: [Info]? }
    struct Query: Decodable { let pages: [Page]? }
    struct Response: Decodable { let query: Query? }
    let pages = try JSONDecoder().decode(Response.self, from: data).query?.pages ?? []
    return pages.compactMap { page in
      guard let pageID = page.pageid, let info = page.imageinfo?.first,
            let width = info.width, let height = info.height, width > 0, height > 0,
            let thumb = info.thumburl, let image = url(thumb), let descriptionPage = Self.pageURL(info.descriptionurl),
            isPublicDomain(info.extmetadata?["LicenseShortName"]?.value, info.extmetadata?["License"]?.value),
            let preview = url(thumb.replacingOccurrences(of: "/\(fullWidth)px-", with: "/500px-")),
            preview != image
      else { return nil }
      let shownWidth = min(width, fullWidth)
      let artist = stripHTML(info.extmetadata?["Artist"]?.value)
      return ArtCandidate(
        id: "\(ArtSource.wikimedia.idPrefix)-\(pageID)", source: .wikimedia,
        title: wikimediaTitle(file: page.title ?? "", objectName: info.extmetadata?["ObjectName"]?.value, artist: artist),
        artist: artist,
        date: firstYear(stripHTML(info.extmetadata?["DateTimeOriginal"]?.value)),
        license: "Public domain (Wikimedia Commons)", page: descriptionPage, preview: preview, image: image,
        width: shownWidth, height: Int((Double(height) * Double(shownWidth) / Double(width)).rounded()))
    }
  }

  // Commons' ObjectName is often the multilingual Wikidata label block ("title QS:P1476,de:..."),
  // so the title comes from the file name first. Commons names scans "Artist - Title - Google
  // Art Project.jpg": the project tag and bare years are dropped, and a leading part that is
  // the artist's name (any word of it, or any first part when the artist is unknown) goes too.
  static func wikimediaTitle(file: String, objectName: String?, artist: String) -> String {
    let name = ((file.hasPrefix("File:") ? String(file.dropFirst(5)) : file) as NSString).deletingPathExtension
    let segments = name.components(separatedBy: " - ").map { $0.trimmingCharacters(in: .whitespaces) }
    // "Google Art Project", and variants with a suffix such as "Google Art ProjectFXD".
    var parts = segments.filter { !$0.isEmpty && !$0.lowercased().hasPrefix("google art project") && Int($0) == nil }
    let artistWords = Set(words(artist)).subtracting(nameParticles)
    if parts.count >= 2, artistWords.isEmpty || !artistWords.isDisjoint(with: words(parts[0])) {
      parts.removeFirst()
    }
    if segments.count > 1, !parts.isEmpty { return clean(parts.joined(separator: " - ")) }
    let label = stripHTML(objectName)
    if let cut = label.range(of: #"\s(title|label) QS:"#, options: .regularExpression) {
      let short = clean(String(label[..<cut.lowerBound]))
      if !short.isEmpty { return short }
    }
    return label.isEmpty ? clean(name) : label
  }

  // Words in names that say nothing about who the artist is ("Jan van Huysum").
  private static let nameParticles: Set<String> = [
    "van", "von", "de", "der", "den", "di", "da", "du", "la", "le", "ter", "the", "of", "and",
  ]

  private static func words(_ text: String) -> [String] {
    text.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count >= 2 }
  }

  // Licences that allow showing a work with credit: public domain, CC0, CC BY and CC BY-SA in
  // any version; never non-commercial (NC) or no-derivatives (ND). Returns the name to show.
  static func creditedLicense(_ shortName: String?) -> String? {
    guard let name = shortName?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
    let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }
    if words == ["public", "domain"] || words == ["cc0"] { return name }
    guard words.starts(with: ["cc", "by"]), !words.contains("nc"), !words.contains("nd") else { return nil }
    return name
  }

  static func isPublicDomain(_ shortName: String?, _ license: String?) -> Bool {
    let short = (shortName ?? "").lowercased()
    let code = (license ?? "").lowercased()
    return short == "public domain" || short == "cc0" || code == "pd" || code == "cc0"
  }

  // MARK: Text

  static func stripHTML(_ html: String?, limit: Int = maxTextLength) -> String {
    guard let html else { return "" }
    var text = html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
    for (entity, character) in ["&amp;": "&", "&quot;": "\"", "&#39;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " "] {
      text = text.replacingOccurrences(of: entity, with: character)
    }
    // A removed inline tag leaves a space before punctuation ("a <em>tronie</em>, a" -> "a tronie , a").
    text = text.replacingOccurrences(of: #"\s+([,.;:!?)])"#, with: "$1", options: .regularExpression)
    return clean(text, limit: limit)
  }

  // Strips a date at the end of a title: ", c. 1650-1659", " (1818)", ", ca. 1825–30".
  static func withoutTrailingDate(_ title: String) -> String {
    let pattern = #"[\s,;(]+(c\.|ca\.|circa)?\s*\d{4}(\s*[-–]\s*\d{2,4})?\)?\s*$"#
    guard let range = title.range(of: pattern, options: .regularExpression), range.lowerBound > title.startIndex
    else { return title }
    return String(title[..<range.lowerBound])
  }

  static func firstYear(_ text: String) -> String {
    text.range(of: "\\b\\d{4}\\b", options: .regularExpression).map { String(text[$0]) } ?? text
  }

  // Remote text is shown in the menu and kept in meta.json; nothing longer than this is kept.
  static let maxTextLength = 200

  // Trims and collapses whitespace (including non-breaking spaces), drops control characters
  // and caps the length; nil becomes "".
  static func clean(_ text: String?, limit: Int = maxTextLength) -> String {
    let words = (text ?? "")
      .replacingOccurrences(of: "\u{00A0}", with: " ")
      .unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0) }
      .map(String.init).joined()
      .split(whereSeparator: \.isWhitespace)
      .joined(separator: " ")
    return words.count > limit ? String(words.prefix(limit - 1)) + "…" : words
  }

  // Only https links are kept.
  static func url(_ string: String?) -> URL? {
    guard let string, let url = URL(string: string), url.scheme == "https", url.host != nil else { return nil }
    return url
  }

  // The sources' own web pages for an artwork, the only places a credit may link to.
  static let pageHosts: Set<String> = [
    "www.metmuseum.org", "clevelandart.org", "www.clevelandart.org", "open.smk.dk", "commons.wikimedia.org",
  ]

  // An IIIF image service's render of the whole picture `width` pixels wide.
  static func iiifURL(_ service: String, width: Int) -> URL? {
    url("\(service)/full/\(width),/0/default.jpg")
  }

  static func pageURL(_ string: String?) -> URL? {
    guard let url = url(string), let host = url.host, pageHosts.contains(host) else { return nil }
    return url
  }
}

private extension String {
  var nonEmpty: String? { isEmpty ? nil : self }
}
