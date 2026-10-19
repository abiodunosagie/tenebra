import Foundation

// The rules for what makes a good wallpaper and how pieces pair up. Pure functions, so every
// rule is tested without the network.
enum ArtPicker {
  // A dark-mode piece is at most this bright, a light-mode piece at least this bright.
  static let darkMax = 0.30
  static let lightMin = 0.40
  // Wider than tall by this much; a portrait painting on a wide screen loses most of itself.
  static let minAspect = 1.2

  // The image must fill the screen without being enlarged (macOS fills and crops the centre).
  static func covers(width: Int, height: Int, screen: CGSize) -> Bool {
    Double(width) >= screen.width && Double(height) >= screen.height
      && Double(width) / Double(height) >= minAspect
  }

  // A size the source already gave rules a piece out before anything is downloaded.
  static func worthPreviewing(_ candidate: ArtCandidate, screen: CGSize) -> Bool {
    guard let width = candidate.width, let height = candidate.height else { return true }
    return covers(width: width, height: height, screen: screen)
  }

  // Two sources often hold the same painting (or a near-identical second version), so pieces
  // are compared by artist surname and title, letters and digits only.
  static func workKey(artist: String, title: String) -> String {
    let surname = artist.split(separator: " ").last.map(String.init) ?? ""
    let letters = { (text: String) in String(text.lowercased().filter { $0.isLetter || $0.isNumber }) }
    return "\(letters(surname))|\(letters(title))"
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
