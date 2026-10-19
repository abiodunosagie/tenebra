import AppKit
import ImageIO
import os

// The windows Tenebra draws on the desktop with (the crossfade, moving wallpaper): borderless, at
// the desktop level, on every Space, never clickable or focusable. On macOS 27 the desktop level
// sits one above the window WindowManager draws the picture in and well below the desktop icons
// and widgets, so these windows cover the picture and nothing else.
@MainActor
enum DesktopWindow {
  // A transparent window over `screen`. What it shows goes in views added to its content view
  // (a layer of pictures, or a web view playing a video).
  static func make(on screen: NSScreen) -> (window: NSWindow, container: NSView) {
    let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = false
    window.ignoresMouseEvents = true
    window.isReleasedWhenClosed = false
    window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
    let container = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
    container.wantsLayer = true
    window.contentView = container
    window.setFrame(screen.frame, display: false)
    return (window, container)
  }

  // Fades a content view out and takes it away.
  static func fadeAndRemove(_ view: NSView, over seconds: Double) {
    NSAnimationContext.runAnimationGroup { context in
      context.duration = seconds
      view.animator().alphaValue = 0
    } completionHandler: {
      view.removeFromSuperview()
    }
  }

  // A view filling `container` whose layer is Tenebra's to draw in (layer-hosting, so AppKit
  // leaves its sublayers, speed and timing alone).
  static func addLayerView(to container: NSView) -> (view: NSView, layer: CALayer) {
    let layer = CALayer()
    layer.masksToBounds = true
    let view = NSView(frame: container.bounds)
    view.layer = layer
    view.wantsLayer = true
    view.autoresizingMask = [.width, .height]
    container.addSubview(view)
    return (view, layer)
  }

  // A screen's size in pixels.
  static func pixelSize(of screen: NSScreen) -> CGSize {
    let scale = screen.backingScaleFactor
    return CGSize(width: screen.frame.width * scale, height: screen.frame.height * scale)
  }

  // Stable across launches and Space changes, unlike NSScreen instances.
  static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
    screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
  }
}

// One screen's moving-wallpaper window. It reports when other windows cover it completely (a
// full-screen or maximised app), so what it shows can hold still while nobody can see it.
@MainActor
final class DesktopStage {
  let window: NSWindow
  // Where content puts its view.
  let container: NSView
  private(set) var screen: NSScreen
  private(set) var isCovered = false
  var onCoveredChange: (() -> Void)?
  private var observer: NSObjectProtocol?

  init(screen: NSScreen) {
    (window, container) = DesktopWindow.make(on: screen)
    self.screen = screen
    observer = NotificationCenter.default.addObserver(
      forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        let covered = !self.window.occlusionState.contains(.visible)
        guard covered != self.isCovered else { return }
        self.isCovered = covered
        Logger.app.notice("Moving wallpaper \(covered ? "covered" : "visible", privacy: .public)")
        self.onCoveredChange?()
      }
    }
    window.orderFrontRegardless()
  }

  // Follows a screen that changed size or arrangement; true when the size changed.
  func move(to screen: NSScreen) -> Bool {
    let resized = screen.frame.size != self.screen.frame.size
    self.screen = screen
    if window.frame != screen.frame { window.setFrame(screen.frame, display: false) }
    return resized
  }

  // Fades the window away (the real desktop picture shows) and closes it.
  func close(fadingOver seconds: Double) {
    if let observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil
    let window = window
    NSAnimationContext.runAnimationGroup { context in
      context.duration = seconds
      window.animator().alphaValue = 0
    } completionHandler: {
      window.orderOut(nil)
    }
  }
}

// Not tied to the main actor: decoding runs on background tasks.
enum DesktopImage {
  // Decoded just large enough to fill `size` (a 5K painting decoded whole would hold up a
  // fade), never larger than the image itself.
  static func decode(_ url: URL, filling size: CGSize) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          var width = properties[kCGImagePropertyPixelWidth] as? Double,
          var height = properties[kCGImagePropertyPixelHeight] as? Double,
          width > 0, height > 0
    else { return nil }
    // EXIF orientations 5 to 8 turn the image a quarter.
    if let orientation = properties[kCGImagePropertyOrientation] as? Int, (5...8).contains(orientation) {
      swap(&width, &height)
    }
    let longest = min(max(width, height), (max(size.width / width, size.height / height) * max(width, height)).rounded(.up))
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: Int(longest),
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }

  // The same, off the main thread; cancelling the caller stops a decode that hasn't started.
  static func decoded(_ jobs: [(url: URL, size: CGSize)], priority: TaskPriority) async -> [CGImage?] {
    let decoding = Task.detached(priority: priority) {
      jobs.map { Task.isCancelled ? nil : decode($0.url, filling: $0.size) }
    }
    return await withTaskCancellationHandler { await decoding.value } onCancel: { decoding.cancel() }
  }
}
