import Foundation
import os

// Finds new art for one collection and adds it to the library as light/dark pairs, in three
// steps: gather candidates from every source, judge each by a small preview (brightness and
// shape), then pair bright with dark, download the full images, check them again and write the
// wallpaper. Runs off the main thread; one run at a time (AppModel).
struct ArtDiscovery: Sendable {
  // Results per search and source; enough choice without hammering the museums.
  static let perSearch = 6
  static let previewLimit = 8 * 1024 * 1024
  static let imageLimit = 60 * 1024 * 1024

  let fetcher: Fetching
  let library: WallpaperLibrary
  let ledger: ArtLedger
  // The largest screen in pixels; every piece must fill it (ArtPicker.covers).
  let screen: CGSize
  // Paintings the owner removed; never offered again (choices.json, so a ledger trim can't
  // bring them back).
  var blocked: Set<String> = []
  // The widest screen's width over height: the shape of a composed portrait's canvas.
  var canvasAspect = 16.0 / 9.0
  // Composed portraits are at most this tall; enough for a 5K screen, small enough to stay light.
  static let portraitHeight = 3200
  // SMK's rate limit is undocumented; one request a second (searches, previews and images
  // alike) keeps Tenebra polite.
  var smkPause: Duration = .seconds(1)

  struct Outcome: Equatable, Sendable {
    let collection: String
    let added: Int
    // False when no source answered at all (no network): the run doesn't count.
    let reachedSources: Bool
  }

  // A full image that passed its checks, ready to write.
  private struct Downloaded {
    let candidate: ArtCandidate
    let data: Data
    let check: ImageCheck
  }

  func run(collection: ArtCollection, pairs limit: Int) async -> Outcome {
    var state = ledger.load()
    let credits = library.load().flatMap { [$0.credits?.light, $0.credits?.dark].compactMap { $0 } }
    let (candidates, reached) = await gather(collection, skipping: Set(credits.map(\.id)).union(blocked), state: state)
    var judged = await judge(candidates, claimed: Set(credits.compactMap(\.workKey)), kind: collection.kind, state: &state)
    let added = switch collection.kind {
    case .pairs: await pairAndWrite(&judged, limit: limit, collection: collection, state: &state)
    case .portraits: await hangPortraits(judged, limit: limit, collection: collection, state: &state)
    }
    state.trim()
    ledger.save(state)
    return Outcome(collection: collection.name, added: added, reachedSources: reached)
  }

  // MARK: 1. Gather

  private func gather(_ collection: ArtCollection, skipping used: Set<String>,
                      state: ArtLedger.State) async -> ([ArtCandidate], Bool) {
    var candidates: [ArtCandidate] = []
    var seen = Set<String>()
    var reached = false
    for search in collection.searches {
      for source in ArtSource.allCases {
        guard let found = await self.search(source, for: search) else { continue }
        reached = true
        for candidate in found {
          guard seen.insert(candidate.id).inserted, !used.contains(candidate.id),
                !state.isRejected(candidate.id, for: collection.kind),
                ArtPicker.worthPreviewing(candidate, screen: screen, kind: collection.kind)
          else { continue }
          candidates.append(candidate)
        }
      }
    }
    return (candidates, reached)
  }

  // Nil when the source could not be reached; an empty list when it had nothing.
  private func search(_ source: ArtSource, for term: String) async -> [ArtCandidate]? {
    let query: URL? = switch source {
    case .met: ArtQueries.metSearch(term, limit: Self.perSearch)
    case .cleveland: ArtQueries.clevelandSearch(term, limit: Self.perSearch)
    case .smk: ArtQueries.smkSearch(term, limit: Self.perSearch)
    case .wikimedia: ArtQueries.wikimediaSearch(term, limit: Self.perSearch)
    }
    guard let query, let data = await fetch(query, limit: Self.previewLimit, source: source) else { return nil }
    do {
      switch source {
      case .met: return await metObjects(try SourceParsers.metObjectIDs(data))
      case .cleveland: return try SourceParsers.cleveland(data)
      case .smk: return try SourceParsers.smk(data)
      case .wikimedia: return try SourceParsers.wikimedia(data)
      }
    } catch {
      Logger.art.error("\(source.rawValue, privacy: .public) search for \(term, privacy: .public) unreadable: \(error.localizedDescription, privacy: .public)")
      return []
    }
  }

  // The Met's search returns ids only; each object is a second request.
  private func metObjects(_ ids: [Int]) async -> [ArtCandidate] {
    var result: [ArtCandidate] = []
    for id in ids.prefix(Self.perSearch) {
      guard let url = ArtQueries.metObject(id),
            let data = await fetch(url, limit: Self.previewLimit, source: .met),
            let candidate = try? SourceParsers.metObject(data)
      else { continue }
      result.append(candidate)
    }
    return result
  }

  // MARK: 2. Judge

  // Brightness from a small preview (or from the ledger, if judged before). Mid-tone and
  // portrait pieces are rejected for good. One copy per work: the same painting from a second
  // source, or one already in the library, is skipped once a copy has passed.
  private func judge(_ candidates: [ArtCandidate], claimed: Set<String>, kind: ArtCollection.Kind,
                     state: inout ArtLedger.State) async -> [ArtPicker.Judged] {
    var claimed = claimed
    var judged: [ArtPicker.Judged] = []
    for candidate in candidates {
      let key = candidate.workKey
      if let key, claimed.contains(key) { continue }
      // The preview's brightness and shape, from the ledger when a run of either kind saw it.
      let luminance: Double, aspect: Double
      if let known = state.tone(of: candidate.id), let knownAspect = known.aspect {
        (luminance, aspect) = (known.luminance, knownAspect)
      } else {
        guard let data = await fetch(candidate.preview, limit: Self.previewLimit, source: candidate.source),
              let check = ImageCheck.inspect(data)
        else { continue }
        (luminance, aspect) = (check.luminance, check.aspect)
        state.remember(candidate.id, luminance: luminance, aspect: aspect)
      }
      guard ArtPicker.accepts(aspect: aspect, luminance: luminance, kind: kind) else {
        state.reject(candidate.id, for: kind)
        continue
      }
      if let key { claimed.insert(key) }
      judged.append(.init(candidate: candidate, luminance: luminance))
    }
    return judged
  }

  // MARK: 3. Pair and write

  // A piece whose full image fails drops out on its own and the rest pair again, so its
  // partner gets another chance.
  private func pairAndWrite(_ judged: inout [ArtPicker.Judged], limit: Int, collection: ArtCollection,
                            state: inout ArtLedger.State) async -> Int {
    var added = 0
    var downloaded: [String: Downloaded] = [:]
    while added < limit, let pair = ArtPicker.pairs(judged, limit: 1).first {
      var failed = false
      for piece in [pair.light.candidate, pair.dark.candidate] where downloaded[piece.id] == nil {
        if let full = await download(piece, state: &state) {
          downloaded[piece.id] = full
        } else {
          judged.removeAll { $0.candidate.id == piece.id }
          failed = true
          break
        }
      }
      guard !failed,
            let light = downloaded.removeValue(forKey: pair.light.candidate.id),
            let dark = downloaded.removeValue(forKey: pair.dark.candidate.id)
      else { continue }
      judged.removeAll { $0.candidate.id == light.candidate.id || $0.candidate.id == dark.candidate.id }
      do {
        try write(light: light, dark: dark, collection: collection)
        state.forget(light.candidate.id)
        state.forget(dark.candidate.id)
        added += 1
      } catch {
        Logger.art.error("Writing art pair failed: \(error.localizedDescription, privacy: .public)")
      }
    }
    return added
  }

  // Each dark portrait, darkest first, hung whole on its own wall and written as one picture
  // for both light and dark mode.
  private func hangPortraits(_ judged: [ArtPicker.Judged], limit: Int, collection: ArtCollection,
                             state: inout ArtLedger.State) async -> Int {
    var added = 0
    for piece in judged.sorted(by: { $0.luminance < $1.luminance }) where added < limit {
      // Already hung (a run that stopped before saving the ledger): nothing to fetch. A folder
      // without a readable meta.json is broken and is replaced.
      let id = Self.safeID("art-\(piece.candidate.id)")
      if library.contains(id) { continue }
      try? FileManager.default.removeItem(at: library.folder(for: id))
      guard let full = await download(piece.candidate, kind: .portraits, state: &state) else { continue }
      let height = min(full.check.height, Self.portraitHeight)
      guard let composed = PortraitComposer.compose(full.data, height: height, aspect: canvasAspect) else {
        state.composeFailed(piece.candidate.id)
        continue
      }
      do {
        try writePortrait(piece.candidate, id: id, image: composed, collection: collection)
        state.forget(piece.candidate.id)
        added += 1
      } catch {
        Logger.art.error("Writing portrait failed: \(error.localizedDescription, privacy: .public)")
      }
    }
    return added
  }

  // The full image, only if it decodes and really fills the screen. A network failure is not
  // held against the piece; a wrong image is.
  private func download(_ candidate: ArtCandidate, kind: ArtCollection.Kind = .pairs,
                        state: inout ArtLedger.State) async -> Downloaded? {
    guard let data = await fetch(candidate.image, limit: Self.imageLimit, source: candidate.source) else { return nil }
    guard let check = ImageCheck.inspect(data),
          ArtPicker.fits(width: check.width, height: check.height, screen: screen, kind: kind)
    else {
      state.reject(candidate.id, for: kind)
      return nil
    }
    return Downloaded(candidate: candidate, data: data, check: check)
  }

  private func fetch(_ url: URL, limit: Int, source: ArtSource) async -> Data? {
    if source == .smk { try? await Task.sleep(for: smkPause) }
    do {
      return try await fetcher.data(from: url, limit: limit)
    } catch {
      Logger.art.error("Fetching from \(url.host ?? "", privacy: .public) failed: \(String(describing: error), privacy: .public)")
      return nil
    }
  }

  // File names are Tenebra's own, never the remote ones.
  private func write(light: Downloaded, dark: Downloaded, collection: ArtCollection) throws {
    let lightName = "light.\(light.check.fileExtension)"
    let darkName = "dark.\(dark.check.fileExtension)"
    try writeFolder(id: Self.wallpaperID(light: light.candidate.id, dark: dark.candidate.id),
                    files: [lightName: light.data, darkName: dark.data], wallpaper: { id in
      Wallpaper(id: id, title: collection.name, source: "Art", light: lightName, dark: darkName,
                credits: .init(light: light.candidate.credit, dark: dark.candidate.credit))
    })
  }

  private func writePortrait(_ candidate: ArtCandidate, id: String, image: Data, collection: ArtCollection) throws {
    let name = PortraitComposer.fileName
    try writeFolder(id: id, files: [name: image], wallpaper: { id in
      Wallpaper(id: id, title: collection.name, source: "Art", light: name, dark: name,
                credits: .init(light: candidate.credit, dark: candidate.credit))
    })
  }

  // Writes into a scratch folder and moves it into place, so a half-written wallpaper never
  // shows up in the library.
  private func writeFolder(id: String, files: [String: Data], wallpaper: (String) -> Wallpaper) throws {
    let scratch = library.root.appending(path: "\(DynamicHEIC.scratchPrefix)\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    for (name, data) in files { try data.write(to: scratch.appending(path: name)) }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(wallpaper(id)).write(to: scratch.appending(path: WallpaperLibrary.metaFile))
    try FileManager.default.moveItem(at: scratch, to: library.folder(for: id))
  }

  // "art-met-437397--smk-KMS9216"; anything but letters, digits and dashes becomes "_".
  static func wallpaperID(light: String, dark: String) -> String {
    safeID("art-\(light)--\(dark)")
  }

  static func safeID(_ raw: String) -> String {
    String(raw.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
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
    commonsSearch("\(term) Google Art Project filew:>3000", limit: limit)
  }

  // A search the owner typed ("Vermeer Girl with a Pearl Earring"), any large file.
  static func ownerSearch(_ text: String, limit: Int) -> URL? {
    commonsSearch("\(text) filew:>2000", limit: limit)
  }

  private static func commonsSearch(_ search: String, limit: Int) -> URL? {
    components("https://commons.wikimedia.org/w/api.php", [
      "action": "query", "format": "json", "formatversion": "2", "generator": "search",
      "gsrnamespace": "6", "gsrsearch": search, "gsrlimit": "\(limit)",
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
