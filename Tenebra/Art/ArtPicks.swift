import Foundation

// Paintings the owner asks for by name. Searches Wikimedia Commons (public domain only, the
// parser drops anything else), then hangs the chosen one in "Your Picks": a portrait whole on
// its own wall (PortraitComposer), a landscape filling the screen.
struct ArtPicks: Sendable {
  static let roomName = "Your Picks"
  static let results = 12

  let fetcher: Fetching
  let library: WallpaperLibrary
  let screen: CGSize
  var canvasAspect = 16.0 / 9.0

  enum PickError: Error, Equatable { case unreachable, unreadable, tooSmall, alreadyInLibrary }

  func search(_ text: String) async throws -> [ArtCandidate] {
    let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty, let url = ArtQueries.ownerSearch(query, limit: Self.results) else { return [] }
    let data: Data
    do { data = try await fetcher.data(from: url, limit: ArtDiscovery.previewLimit) } catch { throw PickError.unreachable }
    return try SourceParsers.wikimedia(data).filter(Self.looksLikeThePainting)
  }

  // Commons also holds altered copies marked public domain (pixelated, AI comparisons, memes,
  // details); only straight scans of the painting are offered.
  static let alteredMarkers = ["pixelat", "compar", " ai ", "(ai", "ai-generated", "meme", "parody", "detail", "crop"]

  static func looksLikeThePainting(_ candidate: ArtCandidate) -> Bool {
    let text = " \(candidate.title) \(candidate.artist) \(candidate.page.lastPathComponent) "
      .lowercased().replacingOccurrences(of: "_", with: " ")
    return !alteredMarkers.contains { text.contains($0) }
  }

  // Downloads, checks and hangs the painting; returns the new wallpaper's id.
  func add(_ candidate: ArtCandidate) async throws -> String {
    let id = ArtDiscovery.safeID("art-\(candidate.id)")
    guard !library.contains(id) else { throw PickError.alreadyInLibrary }
    let data: Data
    do { data = try await fetcher.data(from: candidate.image, limit: ArtDiscovery.imageLimit) } catch { throw PickError.unreachable }
    guard let check = ImageCheck.inspect(data) else { throw PickError.unreadable }

    let name: String, image: Data
    if check.aspect < ArtPicker.minAspect {
      guard ArtPicker.coversAsPortrait(width: check.width, height: check.height, screen: screen) else { throw PickError.tooSmall }
      guard let composed = PortraitComposer.compose(data, height: min(check.height, ArtDiscovery.portraitHeight),
                                                    aspect: canvasAspect)
      else { throw PickError.unreadable }
      (name, image) = (PortraitComposer.fileName, composed)
    } else {
      guard ArtPicker.covers(width: check.width, height: check.height, screen: screen) else { throw PickError.tooSmall }
      (name, image) = ("painting.\(check.fileExtension)", data)
    }

    let scratch = library.root.appending(path: "\(DynamicHEIC.scratchPrefix)\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    try image.write(to: scratch.appending(path: name))
    let wallpaper = Wallpaper(id: id, title: Self.roomName, source: "Art", light: name, dark: name,
                              credits: .init(light: candidate.credit, dark: candidate.credit))
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(wallpaper).write(to: scratch.appending(path: WallpaperLibrary.metaFile))
    try FileManager.default.moveItem(at: scratch, to: library.folder(for: id))
    return id
  }
}
