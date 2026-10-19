import AppKit

// Gradual dimming at night: after sunset the desktop picture darkens gently, and it brightens
// again towards sunrise, whatever the picture (a still, a drift or a video). A black layer over
// each screen, just above the desktop picture and Tenebra's own windows, below the icons.
enum NightCurve {
  // How dark the night gets, and how long the change takes at each end.
  static let night = 0.35
  static let fade: TimeInterval = 45 * 60

  // 0 by day; rising to `night` over the `fade` after sunset; falling back to 0 over the `fade`
  // before sunrise. `sunsets` and `sunrises` come from the sky report, in time order.
  static func dimming(at now: Date, sunrises: [Date], sunsets: [Date]) -> Double {
    guard let lastSunset = sunsets.last(where: { $0 <= now }) else { return 0 }
    // The night that began at that sunset ends at the next sunrise after it.
    guard let morning = sunrises.first(where: { $0 > lastSunset }) else {
      // The report ends before the morning: hold the night once fully dark.
      return night * min(1, now.timeIntervalSince(lastSunset) / fade)
    }
    guard now < morning else { return 0 }
    let sinceSunset = now.timeIntervalSince(lastSunset)
    let untilSunrise = morning.timeIntervalSince(now)
    return night * min(1, sinceSunset / fade, untilSunrise / fade)
  }
}

@MainActor
final class NightDim {
  static let shared = NightDim()

  private var windows: [CGDirectDisplayID: (window: NSWindow, layer: CALayer)] = [:]
  private var level = 0.0
  private var timer: Timer?

  // Sets how dark every screen is, and follows screens that come and go. The change eases over a
  // minute, so each step of the curve is invisible.
  func show(_ level: Double) {
    self.level = level
    let screens = NSScreen.screens.compactMap { screen in DesktopWindow.displayID(of: screen).map { ($0, screen) } }
    let wanted = Set(screens.map(\.0))
    for (id, shown) in windows where !wanted.contains(id) {
      shown.window.orderOut(nil)
      windows[id] = nil
    }
    guard level > 0 else {
      for shown in windows.values { shown.window.orderOut(nil) }
      windows = [:]
      return
    }
    for (id, screen) in screens {
      let shown = windows[id] ?? makeWindow(on: screen)
      windows[id] = shown
      if shown.window.frame != screen.frame { shown.window.setFrame(screen.frame, display: false) }
      CATransaction.begin()
      CATransaction.setAnimationDuration(60)
      shown.layer.opacity = Float(level)
      CATransaction.commit()
    }
  }

  func hide() {
    show(0)
  }

  private func makeWindow(on screen: NSScreen) -> (window: NSWindow, layer: CALayer) {
    let (window, container) = DesktopWindow.make(on: screen)
    // One above the desktop level, so it covers the drift, video and crossfade windows too.
    window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
    let layer = DesktopWindow.addLayerView(to: container).layer
    layer.backgroundColor = NSColor.black.cgColor
    layer.opacity = 0
    window.orderFrontRegardless()
    return (window, layer)
  }
}
