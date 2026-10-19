import Foundation

// One wallpaper in the library: a light image for light mode and a dark image for dark mode.
// Paths are relative to the wallpaper's own folder, so the library can move without breaking.
struct Wallpaper: Codable, Identifiable, Equatable, Sendable {
  let id: String
  let title: String
  let source: String
  let light: String
  let dark: String
  // The full day of frames, in time order, when the source has them (24 Hour Wallpaper
  // scenes). Needed to follow the sun; wallpapers without frames follow light and dark mode.
  var frames: [Frame]?
  // Who made the light and dark pictures, for art from the museums.
  var credits: Credits?
  // A looping video shown over the desktop (MovingDesktop). `light` and `dark` are then its
  // poster frame, which macOS shows on the lock screen and in Mission Control.
  var video: String?

  struct Credits: Codable, Equatable, Sendable {
    var light: Credit
    var dark: Credit
  }

  struct Frame: Codable, Equatable, Sendable {
    let path: String
    let phase: SunPhase
  }

  var hasDarkVersion: Bool { light != dark }

  var isVideo: Bool { video != nil }

  // A painting (from the museums or the owner's picks). Video loops carry credits too.
  var isArtwork: Bool { credits != nil && !isVideo }

  // A portrait hung on its own wall by PortraitComposer.
  var isComposedPortrait: Bool { light == PortraitComposer.fileName }

  // A painting to show whole on a phone (a landscape); portraits and photos fill the screen.
  var keepsWholeOnPhone: Bool { isArtwork && !isComposedPortrait }

  func credit(dark: Bool) -> Credit? {
    credits.map { dark ? $0.dark : $0.light }
  }
}

// The part of the day a 24 Hour Wallpaper frame belongs to, in the order the day runs.
enum SunPhase: String, Codable, CaseIterable, Sendable {
  case sunrise, day, sunset, night
}
