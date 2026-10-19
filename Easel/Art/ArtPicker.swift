import Foundation

// The rules for what makes a good wallpaper and how pieces pair up. Pure functions, so every
// rule is tested without the network.
enum ArtPicker {
  // A dark-mode piece is at most this bright, a light-mode piece at least this bright.
  static let darkMax = 0.30
  static let lightMin = 0.40
  // Wider than tall by this much; a portrait painting on a wide screen loses most of itself.
  static let minAspect = 1.2

  // The sources render at most 3400 to 3840 px wide. On screens wider than this the requirement
  // is scaled down to it, accepting a slight enlargement rather than finding no art at all.
  static let maxRequiredWidth = 3400.0

  static func required(for screen: CGSize) -> CGSize {
    guard screen.width > maxRequiredWidth else { return screen }
    return CGSize(width: maxRequiredWidth, height: (screen.height * maxRequiredWidth / screen.width).rounded())
  }

  // The image must fill the screen without being enlarged (macOS fills and crops the centre).
  static func covers(width: Int, height: Int, screen: CGSize) -> Bool {
    let needed = required(for: screen)
    return Double(width) >= needed.width && Double(height) >= needed.height
      && Double(width) / Double(height) >= minAspect
  }

  // A portrait is hung at full height on its own wall, so only its height has to fill the
  // screen, and it must not be a landscape (those go into pairs).
  static func coversAsPortrait(width: Int, height: Int, screen: CGSize) -> Bool {
    Double(height) >= required(for: screen).height && Double(width) / Double(height) < minAspect
  }

  static func fits(width: Int, height: Int, screen: CGSize, kind: ArtCollection.Kind) -> Bool {
    switch kind {
    case .pairs: covers(width: width, height: height, screen: screen)
    case .portraits: coversAsPortrait(width: width, height: height, screen: screen)
    }
  }

  // A size the source already gave rules a piece out before anything is downloaded.
  static func worthPreviewing(_ candidate: ArtCandidate, screen: CGSize, kind: ArtCollection.Kind = .pairs) -> Bool {
    guard let width = candidate.width, let height = candidate.height else { return true }
    return fits(width: width, height: height, screen: screen, kind: kind)
  }

  // Judged from the preview: the right shape for the collection, and a clear tone (portraits
  // must be dark, like the owner's Rembrandt).
  static func accepts(aspect: Double, luminance: Double, kind: ArtCollection.Kind) -> Bool {
    switch kind {
    case .pairs: aspect >= minAspect && tone(luminance: luminance) != nil
    case .portraits: aspect < minAspect && tone(luminance: luminance) == .dark
    }
  }

  // Two sources often hold the same painting, so pieces are compared by title and year,
  // letters and digits only. Artist names differ too much between sources to be part of the
  // key ("Rembrandt" vs "Rembrandt van Rijn"), and the year keeps a generic title like
  // "Landscape" or "Self-Portrait" from shutting out every other work of that name. Without a
  // title, a year, or with an "Untitled" title, there is no key and no deduplication.
  static func workKey(title: String, date: String) -> String? {
    let letters = String(title.lowercased().filter { $0.isLetter || $0.isNumber })
    let year = SourceParsers.firstYear(date)
    guard !letters.isEmpty, letters != "untitled", year.count == 4, Int(year) != nil else { return nil }
    return "\(letters)|\(year)"
  }

  enum Tone: Equatable, Sendable { case light, dark }

  static func tone(luminance: Double) -> Tone? {
    luminance <= darkMax ? .dark : luminance >= lightMin ? .light : nil
  }

  struct Judged: Equatable, Sendable {
    let candidate: ArtCandidate
    let luminance: Double
  }

  struct Pair: Equatable, Sendable {
    let light: Judged
    let dark: Judged
  }

  // Pairs the brightest light piece with the darkest dark piece by the same artist first,
  // then across the collection, each piece used once.
  static func pairs(_ judged: [Judged], limit: Int) -> [Pair] {
    var lights = judged.filter { tone(luminance: $0.luminance) == .light }.sorted { $0.luminance > $1.luminance }
    var darks = judged.filter { tone(luminance: $0.luminance) == .dark }.sorted { $0.luminance < $1.luminance }
    var result: [Pair] = []

    func take(where match: (Judged, Judged) -> Bool) {
      var l = 0
      while l < lights.count, result.count < limit {
        if let d = darks.firstIndex(where: { match(lights[l], $0) }) {
          result.append(Pair(light: lights.remove(at: l), dark: darks.remove(at: d)))
        } else {
          l += 1
        }
      }
    }
    take { !$0.candidate.artist.isEmpty && $0.candidate.artist == $1.candidate.artist }
    take { _, _ in true }
    return result
  }
}
