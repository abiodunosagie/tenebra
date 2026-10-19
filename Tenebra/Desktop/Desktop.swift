import AppKit
import os

// Sets the desktop picture on every connected screen. macOS fills each screen and crops the
// overflow from the centre, so one image fits both the MacBook (3024x1964) and a 16:9 monitor.
//
// macOS only changes the picture of the Space that is active on each screen. AppModel calls
// apply() again whenever the active Space or the screen layout changes, and this skips screens
// that already show the image, so the extra calls cost nothing. While a crossfade is fading a new
// picture in, those calls wait for it (Crossfade.commitOrDefer).
@MainActor
enum Desktop {
  private static let log = Logger(subsystem: "com.abiodunosagie.Tenebra", category: "Desktop")

  private static let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
    .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
    .allowClipping: true,
  ]

  // Returns how many screens refused the picture.
  @discardableResult
  static func apply(_ url: URL) -> Int {
    apply(NSScreen.screens.map { ($0, url) })
  }

  // One picture per screen, for "Different Art on Each Screen".
  @discardableResult
  static func apply(_ assignments: [(NSScreen, URL)]) -> Int {
    let workspace = NSWorkspace.shared
    var failures = 0
    for (screen, url) in assignments {
      if workspace.desktopImageURL(for: screen)?.standardizedFileURL == url.standardizedFileURL { continue }
      do {
        try workspace.setDesktopImageURL(url, for: screen, options: options)
      } catch {
        failures += 1
        log.error("Setting the desktop picture failed: \(error.localizedDescription, privacy: .public)")
      }
    }
    return failures
  }
}
