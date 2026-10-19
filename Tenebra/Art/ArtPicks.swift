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

  enum PickError: Error, Equatable {
    case unreachable, unreadable, tooSmall, alreadyInLibrary

    // What the Add a Painting panel says.
    var userMessage: String {
      switch self {
      case .tooSmall: "That scan is too small to fill your screen sharply. Try another result."
      case .alreadyInLibrary: "That painting is already in your library."
      case .unreachable: "Couldn't reach Wikimedia Commons. Check the connection and try again."
      case .unreadable: "That file couldn't be read. Try another result."
      }
    }
  }

  func search(_ text: String) async throws -> [ArtCandidate] {
    let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty, let url = ArtQueries.ownerSearch(query, limit: Self.results) else { return [] }
    let data: Data
    do { data = try await fetcher.data(from: url, limit: ArtDiscovery.previewLimit) } catch { throw PickError.unreachable }
    return try SourceParsers.wikimedia(data).filter(Self.looksLikeThePainting)
  }

  // Commons also holds altered copies marked public domain (pixelated, AI comparisons, memes,
  // details); only straight scans of the painting are offered. Whole words only, so "Memento
  // mori", "Acropolis", "Aix" or the painter Parodi still pass. "AI" also hides a title or
  // artist named Ai; none of the public-domain painters is.
  static let alteredWords: Set<String> = [
    "ai", "meme", "memes", "crop", "cropped", "parody", "parodies", "comparison", "compared", "compare", "detail", "details",
  ]
  static let alteredStems = ["pixelat"]

  static func looksLikeThePainting(_ candidate: ArtCandidate) -> Bool {
    let words = "\(candidate.title) \(candidate.artist) \(candidate.page.lastPathComponent)".lowercased()
      .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    return !words.contains { word in alteredWords.contains(word) || alteredStems.contains { word.hasPrefix($0) } }
  }

  // Downloads, checks and hangs the painting; returns the new wallpaper's id.
  func add(_ candidate: ArtCandidate) async throws -> String {
    let id = ArtDiscovery.wallpaperID(for: candidate)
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

    let wallpaper = Wallpaper(id: id, title: Self.roomName, source: "Art", light: name, dark: name,
                              credits: .init(light: candidate.credit, dark: candidate.credit))
    try library.install(wallpaper, files: [name: image])
    return id
  }
}
