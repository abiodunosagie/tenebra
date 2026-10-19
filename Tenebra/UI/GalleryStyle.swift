import SwiftUI

// The gallery's colours and type. The wall is warm gallery white in light mode and charcoal in
// dark mode; the label card stays ivory with dark text in both, like a museum wall label.
// Muted text is kept dark enough to read on each (about 6:1 or better).
enum GalleryStyle {
  static func wall(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? Color(red: 0.086, green: 0.078, blue: 0.071) : Color(red: 0.902, green: 0.882, blue: 0.847)
  }

  static func ink(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? Color(red: 0.929, green: 0.906, blue: 0.863) : Color(red: 0.118, green: 0.102, blue: 0.082)
  }

  static func muted(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? Color(red: 0.671, green: 0.635, blue: 0.580) : Color(red: 0.357, green: 0.325, blue: 0.290)
  }

  // A thin line between the wall and the rooms, and around the selected piece.
  static func rule(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.10)
  }

  // The label card is light in both appearances, so it uses the light-mode ink.
  static let label = Color(red: 0.953, green: 0.933, blue: 0.894)
  static let labelInk = ink(.light)
  static let labelMuted = muted(.light)
  static let labelEdge = Color(red: 0.847, green: 0.816, blue: 0.761)
  static func warning(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? Color(red: 0.95, green: 0.47, blue: 0.42) : Color(red: 0.62, green: 0.16, blue: 0.12)
  }

  static func serif(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    .system(size: size, weight: weight, design: .serif)
  }
}
