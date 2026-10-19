import Foundation

// The open-access collections Tenebra takes art from. All four publish public-domain images
// without an API key; each one's quirks are in SourceParsers.
enum ArtSource: String, Codable, CaseIterable, Sendable {
  case met, cleveland, smk, wikimedia

  var name: String {
    switch self {
    case .met: "The Met"
    case .cleveland: "Cleveland Museum of Art"
    case .smk: "SMK, National Gallery of Denmark"
    case .wikimedia: "Wikimedia Commons"
    }
  }

  // Short prefix for stable ids, so the same artwork is never added twice.
  var idPrefix: String {
    switch self {
    case .met: "met"
    case .cleveland: "cma"
    case .smk: "smk"
    case .wikimedia: "wm"
    }
  }

  // "cma-152263" is Cleveland's artwork 152263; nil for an id no source made.
  static func parse(_ id: String) -> (source: ArtSource, key: String)? {
    let parts = id.split(separator: "-", maxSplits: 1).map(String.init)
    guard parts.count == 2, let source = allCases.first(where: { $0.idPrefix == parts[0] }) else { return nil }
    return (source, parts[1])
  }
}

// One artwork a source offered, before Tenebra has looked at it.
struct ArtCandidate: Equatable, Sendable {
  let id: String
  let source: ArtSource
  let title: String
  let artist: String
  let date: String
  let license: String
  let page: URL
  // A small image for judging brightness and shape, and the full image to keep.
  let preview: URL
  let image: URL
  // Pixel size of `image` when the source says so (The Met only tells after downloading).
  let width: Int?
  let height: Int?

  var workKey: String? { ArtPicker.workKey(title: title, date: date) }

  var credit: Credit {
    Credit(id: id, title: title, artist: artist, date: date, source: source.name,
           license: license, page: page.absoluteString)
  }
}

// Who made a picture and where it came from, kept with the wallpaper and shown in the menu.
struct Credit: Codable, Equatable, Sendable {
  let id: String
  let title: String
  let artist: String
  let date: String
  let source: String
  let license: String
  let page: String
  // Filled in later by ArtNotes, where a source has them.
  var about: String? = nil
  var aboutSource: String? = nil
  // The artist's date of birth, "1606-07-15", for art of the day.
  var born: String? = nil
  // True once a source answered ArtNotes, found or not, so it never asks again.
  var notesChecked: Bool? = nil

  // "Rembrandt, Self-Portrait, 1660" with empty parts left out.
  var line: String {
    [artist, title, date].filter { !$0.isEmpty }.joined(separator: ", ")
  }

  // The title without a date it repeats ("River Landscape by Moonlight, c. 1650-1659" becomes
  // "River Landscape by Moonlight"), since the date is always shown next to it.
  var displayTitle: String { SourceParsers.withoutTrailingDate(title) }

  // "Rembrandt, 1660": the line under the title in the menu.
  var byline: String {
    [artist, date].filter { !$0.isEmpty }.joined(separator: ", ")
  }

  var workKey: String? { ArtPicker.workKey(title: title, date: date) }
}
