import Foundation

// One wallpaper in the library: a light image for light mode and a dark image for dark mode.
// Paths are relative to the wallpaper's own folder, so the library can move without breaking.
struct Wallpaper: Codable, Identifiable, Equatable, Sendable {
  let id: String
  let title: String
  let source: String
  let light: String
  let dark: String

  var hasDarkVersion: Bool { light != dark }
}
