import AppKit

// A slow dissolve when the wallpaper changes, instead of macOS's instant swap. For each screen
// whose picture changes, a DesktopWindow fades the new picture in over the old one; then the
// desktop picture is set underneath and the window fades out. With Slow Drift on, the drift
// window dissolves by itself and this is not used.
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
      let jobs = pictures.map { (url: $0.image, size: DesktopWindow.pixelSize(of: $0.screen)) }
      let images = await DesktopImage.decoded(jobs, priority: .userInitiated)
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

  // Ends any fade at once (its windows go, its commit is dropped), for when Slow Drift takes
  // over the desktop; the caller sets the pictures.
  func cancel() {
    running?.cancel()
    running = nil
    pendingCommit = nil
    closeOutgoing()
    for window in windows { window.orderOut(nil) }
    windows = []
  }

  // A new picture is still fading in; its commit hasn't run.
  var isFadingIn: Bool { pendingCommit != nil }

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
    let (window, container) = DesktopWindow.make(on: screen)
    let host = DesktopWindow.addLayerView(to: container).layer
    window.alphaValue = 0
    // Filled and cropped from the centre, as macOS draws the desktop picture.
    host.contentsGravity = .resizeAspectFill
    host.contents = image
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
}
