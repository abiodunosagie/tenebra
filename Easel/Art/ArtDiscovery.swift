import Foundation
import os

// Finds new art for one collection and adds it to the library as light/dark pairs:
// search every source, drop what can't fill the screen, look at a small preview of the rest to
// judge brightness and shape, pair bright with dark, then download the full images, check them
// again and write the wallpaper. Runs off the main thread; one run at a time (AppModel).
struct ArtDiscovery: Sendable {
  private static let log = Logger(subsystem: "com.abiodunosagie.Easel", category: "Art")

  // Results per search and source; enough choice without hammering the museums.
  static let perSearch = 6
  static let previewLimit = 8 * 1024 * 1024
  static let imageLimit = 60 * 1024 * 1024

  let fetcher: Fetching
  let library: WallpaperLibrary
  let ledger: ArtLedger
  // The largest screen in pixels; every piece must fill it without being enlarged.
  let screen: CGSize
  // SMK's rate limit is undocumented; one request a second keeps Easel polite.
  var smkPause: Duration = .seconds(1)

  struct Outcome: Equatable, Sendable {
    let collection: String
    let added: Int
  }

  func run(collection: ArtCollection, pairs limit: Int) async -> Outcome {
    var state = ledger.load()
    let credits = library.load().flatMap { [$0.credits?.light, $0.credits?.dark].compactMap { $0 } }
    let known = Set(credits.map(\.id))
    var seen = Set<String>()
    var works = Set(credits.map { ArtPicker.workKey(artist: $0.artist, title: $0.title) })

    // 1. Candidates from every source, minus anything already used, rejected or too small.
    var candidates: [ArtCandidate] = []
    for search in collection.searches {
      for source in ArtSource.allCases {
        for candidate in await self.search(source, for: search)
        where seen.insert(candidate.id).inserted && !known.contains(candidate.id)
          && !state.rejected.contains(candidate.id) && ArtPicker.worthPreviewing(candidate, screen: screen)
          && works.insert(ArtPicker.workKey(artist: candidate.artist, title: candidate.title)).inserted {
          candidates.append(candidate)
        }
      }
    }

    // 2. Judge each by a small preview; mid-tone and portrait pieces are remembered and skipped.
    var judged: [ArtPicker.Judged] = []
    for candidate in candidates {
      guard let data = await fetch(candidate.preview, limit: Self.previewLimit, source: candidate.source),
            let check = ImageCheck.inspect(data)
      else { continue }
      if check.aspect < ArtPicker.minAspect || ArtPicker.tone(luminance: check.luminance) == nil {
        state.rejected.insert(candidate.id)
        continue
      }
      judged.append(.init(candidate: candidate, luminance: check.luminance))
    }

    // 3. Pair, download, check the real size, and write. A piece whose full image fails drops
    //    out on its own and the rest pair again, so its partner gets another chance.
    var added = 0
    var downloaded: [String: (Data, ImageCheck)] = [:]
    while added < limit, let pair = ArtPicker.pairs(judged, limit: 1).first {
      var failed = false
      for piece in [pair.light, pair.dark] where downloaded[piece.candidate.id] == nil {
        if let full = await download(piece.candidate, rejecting: &state) {
          downloaded[piece.candidate.id] = full
        } else {
          judged.removeAll { $0.candidate.id == piece.candidate.id }
          failed = true
          break
        }
      }
      guard !failed, let light = downloaded[pair.light.candidate.id], let dark = downloaded[pair.dark.candidate.id]
      else { continue }
      judged.removeAll { $0.candidate.id == pair.light.candidate.id || $0.candidate.id == pair.dark.candidate.id }
      do {
        try write(light: (pair.light.candidate, light), dark: (pair.dark.candidate, dark), collection: collection)
        added += 1
      } catch {
        Self.log.error("Writing art pair failed: \(error.localizedDescription, privacy: .public)")
      }
    }
    ledger.save(state)
    return Outcome(collection: collection.name, added: added)
  }

  // MARK: Steps

  private func search(_ source: ArtSource, for term: String) async -> [ArtCandidate] {
    do {
      switch source {
      case .met:
        guard let url = ArtQueries.metSearch(term, limit: Self.perSearch),
              let data = await fetch(url, limit: Self.previewLimit, source: source)
        else { return [] }
        var result: [ArtCandidate] = []
        for id in try SourceParsers.metObjectIDs(data).prefix(Self.perSearch) {
          guard let objectURL = ArtQueries.metObject(id),
                let object = await fetch(objectURL, limit: Self.previewLimit, source: source),
                let candidate = try? SourceParsers.metObject(object)
          else { continue }
          result.append(candidate)
        }
        return result
      case .cleveland:
        guard let url = ArtQueries.clevelandSearch(term, limit: Self.perSearch),
              let data = await fetch(url, limit: Self.previewLimit, source: source)
        else { return [] }
        return try SourceParsers.cleveland(data)
      case .smk:
        guard let url = ArtQueries.smkSearch(term, limit: Self.perSearch),
              let data = await fetch(url, limit: Self.previewLimit, source: source)
        else { return [] }
        return try SourceParsers.smk(data)
      case .wikimedia:
        guard let url = ArtQueries.wikimediaSearch(term, limit: Self.perSearch),
              let data = await fetch(url, limit: Self.previewLimit, source: source)
        else { return [] }
        return try SourceParsers.wikimedia(data)
      }
    } catch {
      Self.log.error("\(source.rawValue, privacy: .public) search for \(term, privacy: .public) unreadable: \(error.localizedDescription, privacy: .public)")
      return []
    }
  }

  // The full image, only if it decodes and really fills the screen.
  private func download(_ candidate: ArtCandidate, rejecting state: inout ArtLedger.State) async -> (Data, ImageCheck)? {
    guard let data = await fetch(candidate.image, limit: Self.imageLimit, source: candidate.source) else { return nil }
    guard let check = ImageCheck.inspect(data),
          ArtPicker.covers(width: check.width, height: check.height, screen: screen)
    else {
      state.rejected.insert(candidate.id)
      return nil
    }
    return (data, check)
  }

  private func fetch(_ url: URL, limit: Int, source: ArtSource) async -> Data? {
    if source == .smk { try? await Task.sleep(for: smkPause) }
    do {
      return try await fetcher.data(from: url, limit: limit)
    } catch {
      Self.log.error("Fetching \(url.host ?? "", privacy: .public) failed: \(String(describing: error), privacy: .public)")
      return nil
    }
  }

  // Writes into a scratch folder and moves it into place, so a half-written pair never shows
  // up in the library. File names are Easel's own, never the remote ones.
  private func write(light: (ArtCandidate, (Data, ImageCheck)), dark: (ArtCandidate, (Data, ImageCheck)),
                     collection: ArtCollection) throws {
    let id = Self.wallpaperID(light: light.0.id, dark: dark.0.id)
    let scratch = library.root.appending(path: "\(DynamicHEIC.scratchPrefix)\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }

    let lightName = "light.\(light.1.1.fileExtension)"
    let darkName = "dark.\(dark.1.1.fileExtension)"
    try light.1.0.write(to: scratch.appending(path: lightName))
    try dark.1.0.write(to: scratch.appending(path: darkName))
    let wallpaper = Wallpaper(
      id: id, title: collection.name, source: "Art", light: lightName, dark: darkName,
      credits: .init(light: light.0.credit, dark: dark.0.credit))
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(wallpaper).write(to: scratch.appending(path: WallpaperLibrary.metaFile))
    try FileManager.default.moveItem(at: scratch, to: library.folder(for: id))
  }

  // "art-met-437397--smk-KMS9216"; anything but letters, digits and dashes becomes "_".
  static func wallpaperID(light: String, dark: String) -> String {
    let raw = "art-\(light)--\(dark)"
    return String(raw.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
  }
}

// The search URLs, built from each source's documented parameters.
enum ArtQueries {
  // The Met's European Paintings department (from /public/collection/v1/departments).
  static let metEuropeanPaintings = 11

  static func metSearch(_ term: String, limit: Int) -> URL? {
    components("https://collectionapi.metmuseum.org/public/collection/v1.1/search", [
      "q": term, "hasImages": "true", "departmentId": "\(metEuropeanPaintings)", "limit": "\(limit)",
    ])
  }

  static func metObject(_ id: Int) -> URL? {
    URL(string: "https://collectionapi.metmuseum.org/public/collection/v1/objects/\(id)")
  }

  // `cc0` is a bare flag in Cleveland's API.
  static func clevelandSearch(_ term: String, limit: Int) -> URL? {
    components("https://openaccess-api.clevelandart.org/api/artworks/", [
      "q": term, "cc0": "", "has_image": "1", "type": "Painting", "limit": "\(limit)",
    ])
  }

  static func smkSearch(_ term: String, limit: Int) -> URL? {
    components("https://api.smk.dk/api/v1/art/search/", [
      "keys": term, "offset": "0", "rows": "\(limit)", "lang": "en",
      "filters": "[has_image:true],[public_domain:true]",
    ])
  }

  // Google Art Project scans are the museums' own high-resolution captures.
  static func wikimediaSearch(_ term: String, limit: Int) -> URL? {
    components("https://commons.wikimedia.org/w/api.php", [
      "action": "query", "format": "json", "formatversion": "2", "generator": "search",
      "gsrnamespace": "6", "gsrsearch": "\(term) Google Art Project filew:>3000", "gsrlimit": "\(limit)",
      "prop": "imageinfo", "iiprop": "url|size|extmetadata", "iiurlwidth": "\(SourceParsers.fullWidth)",
      "iiextmetadatafilter": "LicenseShortName|License|Artist|ObjectName|DateTimeOriginal",
    ])
  }

  private static func components(_ base: String, _ query: [String: String]) -> URL? {
    var components = URLComponents(string: base)
    components?.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
    return components?.url
  }
}
