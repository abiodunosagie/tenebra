import Foundation

// The largest scan each museum publishes, for Look Closer: Commons' original file (the
// Rembrandt self-portrait is 12,243 x 15,859 px), SMK's IIIF render at full size, the Met's
// original JPEG. Cleveland's larger file is a 100-500 MB TIFF, so its 3400 px print, already in
// the library, is the closest look there is.
enum Originals {
  // Commons' Google Art Project scans run to about 200 MB.
  static let downloadLimit = 250 * 1024 * 1024
  static let lookupLimit = 2 * 1024 * 1024
  // The tiles go no larger than this on the long side: 12,000 px reaches the brushstrokes, and
  // decoding it needs about 450 MB once, while the tiles are cut.
  static let maxSide = 12_000

  // The API answer that names the image, for a library credit id ("wm-23594212").
  static func lookupURL(for creditID: String) -> URL? {
    guard let (source, key) = ArtSource.parse(creditID).map({ ($0.source, $0.key) }) else { return nil }
    switch source {
    case .wikimedia:
      guard key.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
      return ArtQueries.components("https://commons.wikimedia.org/w/api.php", [
        "action": "query", "format": "json", "formatversion": "2", "prop": "imageinfo",
        "iiprop": "url|size", "pageids": key,
      ])
    case .met:
      guard key.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
      return URL(string: "https://collectionapi.metmuseum.org/public/collection/v1/objects/\(key)")
    case .smk:
      return ArtQueries.components("https://api.smk.dk/api/v1/art/", ["object_number": key])
    case .cleveland:
      return nil
    }
  }

  // The image URL in that answer, on a host WebFetcher allows.
  static func imageURL(for creditID: String, in data: Data) throws -> URL? {
    guard let source = ArtSource.parse(creditID)?.source else { return nil }
    let url: URL?
    switch source {
    case .wikimedia:
      struct Info: Decodable { let url: String? }
      struct Page: Decodable { let imageinfo: [Info]? }
      struct Query: Decodable { let pages: [Page]? }
      struct Response: Decodable { let query: Query? }
      url = try JSONDecoder().decode(Response.self, from: data).query?.pages?.first?.imageinfo?.first?.url
        .flatMap(URL.init(string:))
    case .met:
      struct Object: Decodable { let primaryImage: String? }
      url = try JSONDecoder().decode(Object.self, from: data).primaryImage.flatMap(URL.init(string:))
    case .smk:
      struct Item: Decodable { let image_iiif_id: String?; let image_width: Int? }
      struct Response: Decodable { let items: [Item]? }
      guard let item = try JSONDecoder().decode(Response.self, from: data).items?.first,
            let iiif = item.image_iiif_id, let width = item.image_width
      else { return nil }
      url = URL(string: "\(iiif)/full/\(min(width, maxSide)),/0/default.jpg")
    case .cleveland:
      url = nil
    }
    guard let url, (try? WebFetcher.check(url)) != nil else { return nil }
    return url
  }
}
