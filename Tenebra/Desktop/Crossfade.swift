import AppKit
import ImageIO

// A slow dissolve when the wallpaper changes, instead of macOS's instant swap. For each screen
// whose picture changes, a window at the desktop level fades the new picture in over the old one;
// then the desktop picture is set underneath and the window fades out. On macOS 27 the desktop
// level sits one above the window WindowManager draws the picture in and well below the desktop
// icons and widgets, so these windows cover the picture and nothing else.
//
// The window shows the plain image for the appearance at the start of the fade, while a dynamic
// file may show another frame (the sun's), and an appearance change mid-fade sets the other
// picture; the fade out hides either difference.
//
// Only an actual change fades (Next, the daily change, Show on Desktop). A Space or appearance
// change re-applies without one, and Reduce Motion turns it off.
@MainActor
final class Crossfade {
  static let shared = Crossfade()

  enum Timing {
    // Slow enough to read as a dissolve, quick enough that Next still feels immediate.
    static let fadeIn = 1.4
    // WallpaperAgent draws the new picture within a moment of being told.
    static let hold = 0.6
    static let fadeOut = 0.5
  }

  // The windows of the running fade.
  private var windows: [NSWindow] = []
  // Windows of a fade cut short by a newer change: they stay up, so the screen doesn't flash
  // back to the old picture, until the newer fade has covered them.
  private var outgoing: [NSWindow] = []
  private var running: Task<Void, Never>?
  // Sets the desktop pictures once the fade in ends; nil once it has run.
  private var pendingCommit: (() -> Void)?

  // The screens (by position) whose picture would change.
  static func changedScreens(current: [URL?], target: [URL]) -> [Int] {
    target.indices.filter { index in
      index >= current.count || current[index]?.standardizedFileURL != target[index].standardizedFileURL
    }
  }

  static var isWanted: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

  // Fades `pictures` in on their screens, then calls `commit` (which sets the desktop pictures)
  // and fades back out. A change while one is running takes over from it.
  func run(_ pictures: [(screen: NSScreen, image: URL)], commit: @escaping () -> Void) {
    running?.cancel()
    pendingCommit = nil
    outgoing += windows
    windows = []
    guard !pictures.isEmpty else {
      closeOutgoing()
      commit()
      return
    }
    pendingCommit = commit
    running = Task { [weak self] in
      let jobs = pictures.map { (url: $0.image, size: Self.pixelSize(of: $0.screen)) }
      let decoding = Task.detached(priority: .userInitiated) {
        jobs.map { Task.isCancelled ? nil : Self.decode($0.url, filling: $0.size) }
      }
      let images = await withTaskCancellationHandler { await decoding.value } onCancel: { decoding.cancel() }
      guard let self, !Task.isCancelled else { return }
      // A picture that can't be read just changes without a fade.
      windows = zip(pictures, images).compactMap { picture, image in
        image.map { Self.makeWindow(on: picture.screen, showing: $0) }
      }
      for window in windows { window.orderFrontRegardless() }
      await Self.animate(windows, to: 1, over: Timing.fadeIn)
      guard !Task.isCancelled else { return }
      closeOutgoing()
      let commit = pendingCommit
      pendingCommit = nil
      commit?()
      // A cancelled sleep ends early; the check below stops there.
      try? await Task.sleep(for: .seconds(Timing.hold))
      guard !Task.isCancelled else { return }
      await Self.animate(windows, to: 0, over: Timing.fadeOut)
      guard !Task.isCancelled else { return }
      for window in windows { window.orderOut(nil) }
      windows = []
    }
  }

  // Sets the desktop now, or, while a new picture is still fading in (its dynamic file finished
  // building, say), when the fade in ends, so a re-apply doesn't cut the fade short. Once the
  // fade's own commit has run, re-applies set the desktop at once.
  func commitOrDefer(_ commit: @escaping () -> Void) {
    if pendingCommit != nil {
      pendingCommit = commit
    } else {
      commit()
    }
  }

  private func closeOutgoing() {
    for window in outgoing { window.orderOut(nil) }
    outgoing = []
  }

  private static func makeWindow(on screen: NSScreen, showing image: CGImage) -> NSWindow {
    let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = false
    window.ignoresMouseEvents = true
    window.isReleasedWhenClosed = false
    window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
    window.alphaValue = 0
    // Filled and cropped from the centre, as macOS draws the desktop picture.
    let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
    view.wantsLayer = true
    view.layer?.contentsGravity = .resizeAspectFill
    view.layer?.masksToBounds = true
    view.layer?.contents = image
    window.contentView = view
    window.setFrame(screen.frame, display: false)
    return window
  }

  private static func animate(_ windows: [NSWindow], to alpha: CGFloat, over seconds: Double) async {
    await withCheckedContinuation { continuation in
      NSAnimationContext.runAnimationGroup { context in
        context.duration = seconds
        context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        for window in windows { window.animator().alphaValue = alpha }
      } completionHandler: {
        continuation.resume()
      }
    }
  }

  private static func pixelSize(of screen: NSScreen) -> CGSize {
    let scale = screen.backingScaleFactor
    return CGSize(width: screen.frame.width * scale, height: screen.frame.height * scale)
  }

  // Decoded just large enough to fill `size` (a 5K painting decoded whole would hold up the
  // fade), never larger than the image itself.
  nonisolated static func decode(_ url: URL, filling size: CGSize) -> CGImage? {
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
}
