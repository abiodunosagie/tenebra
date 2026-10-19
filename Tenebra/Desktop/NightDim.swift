import AppKit

// Gradual dimming at night: after sunset the desktop picture darkens gently, and it brightens
// again towards sunrise, whatever the picture (a still, a drift or a video). A black layer over
// each screen, just above the desktop picture and Tenebra's own windows, below the icons.
enum NightCurve {
  // How dark the night gets, and how long the change takes at each end.
  static let night = 0.35
  static let fade: TimeInterval = 45 * 60
  // How often the level is worked out, and how long each change eases over: the same, so the
  // dusk and dawn changes are one continuous glide.
  static let step: TimeInterval = 60
  private static let day: TimeInterval = 24 * 60 * 60

  // 0 by day; rising to `night` over the `fade` after sunset; falling back to 0 over the `fade`
  // before sunrise. The report's days rarely include the sunset that began tonight (they start
  // at midnight) or, after days offline, today at all, so each known time stands for the same
  // time on every day: the nearest known one is moved by whole days (it drifts about a minute a
  // day), which is all the curve needs.
  static func dimming(at now: Date, sunrises: [Date], sunsets: [Date]) -> Double {
    guard let sunset = latest(sunsets, atOrBefore: now), let sunrise = earliest(sunrises, after: sunset) else { return 0 }
    guard now < sunrise else { return 0 }
    return night * min(1, now.timeIntervalSince(sunset) / fade, sunrise.timeIntervalSince(now) / fade)
  }

  // The latest moment at or before `now` that falls a whole number of days from a known time.
  static func latest(_ times: [Date], atOrBefore now: Date) -> Date? {
    times.map { time in
      time.addingTimeInterval((now.timeIntervalSince(time) / day).rounded(.down) * day)
    }.max()
  }

  static func earliest(_ times: [Date], after moment: Date) -> Date? {
    times.map { time in
      var shifted = time.addingTimeInterval((moment.timeIntervalSince(time) / day).rounded(.up) * day)
      if shifted <= moment { shifted.addTimeInterval(day) }
      return shifted
    }.min()
  }
}

@MainActor
final class NightDim {
  static let shared = NightDim()

  private var windows: [CGDirectDisplayID: (window: NSWindow, layer: CALayer)] = [:]

  // Sets how dark every screen is, and follows screens that come and go. Each change eases over
  // one step of the curve, so the steps don't show.
  func show(_ level: Double) {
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
      CATransaction.setAnimationDuration(NightCurve.step)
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
