import Foundation

// What the desktop widget shows: the wall label for the picture on the desktop, written by the
// app into the container it shares with the widget.
struct Placard: Codable, Equatable, Sendable {
  let wallpaperID: String
  let title: String
  // "Rembrandt van Rijn, 1659"; empty for a scene without an artist.
  let byline: String
  // The room it hangs in, or where it came from.
  let room: String

  // Must match com.apple.security.application-groups in Tenebra.entitlements and
  // TenebraWidget.entitlements (team prefix, then the app's id).
  static let appGroup = "R87873B42W.com.abiodunosagie.Tenebra"
  static let file = "placard.json"
  static let image = "placard.jpg"

  static var folder: URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
  }

  static func read() -> Placard? {
    guard let url = folder?.appending(path: file), let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode(Placard.self, from: data)
  }

  static var imageURL: URL? { folder?.appending(path: image) }
}
