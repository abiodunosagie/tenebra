import AppKit

// The slow drift: the picture creeps in and across over half an hour, then back, the way a
// documentary camera moves over a painting, so slowly it is barely visible. Every point of the
// path keeps the screen covered.
struct DriftPath: Equatable {
  // How far in it zooms, and how much of the room that zoom leaves it travels across.
  static let zoom = 1.08
  static let travel = 0.8
  static let duration = 30.0 * 60
  // A fraction of a point a second needs no 120 Hz: a low frame rate keeps WindowServer nearly
  // idle (measured at 15 Hz: about 3% more than a still desktop, against 38% uncapped).
  static let frameRate: (min: Float, max: Float, preferred: Float) = (4, 10, 6)
  // Each picture moves its own way: towards one of the four corners.
  static let directions: [(x: Double, y: Double)] = [(1, 1), (-1, 1), (1, -1), (-1, -1)]

  // The picture filled to the screen at the start (in points): one side matches, the other
  // overhangs and is cropped from the centre, as macOS draws the desktop picture.
  let cover: CGSize
  let endScale: Double
  // Where the centre ends up, relative to the screen's centre.
  let endOffset: CGSize

  static func make(image: CGSize, screen: CGSize, seed: Int) -> DriftPath {
    let fill = max(screen.width / image.width, screen.height / image.height)
    let cover = CGSize(width: image.width * fill, height: image.height * fill)
    // At the end, the zoomed picture overhangs by this much on each side.
    let roomX = (cover.width * zoom - screen.width) / 2
    let roomY = (cover.height * zoom - screen.height) / 2
    let direction = directions[Int(UInt(bitPattern: seed) % UInt(directions.count))]
    return DriftPath(cover: cover, endScale: zoom,
                     endOffset: CGSize(width: direction.x * roomX * travel, height: direction.y * roomY * travel))
  }

  // The scale and offset at `t` (0 at the start, 1 at the end). Core Animation eases one
  // fraction and moves both along it, so whatever the easing, they stay in step as here.
  func state(at t: Double) -> (scale: Double, offset: CGSize) {
    (1 + (endScale - 1) * t, CGSize(width: endOffset.width * t, height: endOffset.height * t))
  }

  // Whether the picture still covers the whole screen at `t`.
  func covers(_ screen: CGSize, at t: Double) -> Bool {
    let (scale, offset) = state(at: t)
    let tolerance = 0.001
    return abs(offset.width) <= (cover.width * scale - screen.width) / 2 + tolerance
      && abs(offset.height) <= (cover.height * scale - screen.height) / 2 + tolerance
  }

  // A seed that stays the same for the same file across launches (String.hashValue doesn't).
  static func seed(for url: URL) -> Int {
    url.path.unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) }
  }
}

// What a moving-wallpaper window shows: a drifting picture or a video loop. MovingDesktop owns
// the windows and the pauses; each content owns its own view, how it moves and how it holds
// still.
@MainActor
protocol MovingContent: AnyObject {
  var url: URL? { get }
  // Changes to `url`, dissolving; nil fades out to the real desktop picture.
  func show(_ url: URL?)
  func setPaused(_ paused: Bool)
  // The screen changed size: draw again for the new one.
  func redraw()
  // Fades out and takes its view away, for another kind of content on this screen.
  func dismiss()
}

// A still picture drifting on one screen. A new picture dissolves in over the old (or over the
// real desktop picture, which is the same one); while paused, changes are instant.
@MainActor
final class DriftContent: MovingContent {
  static let dissolve = 1.4
  // WallpaperAgent draws a new desktop picture within a moment of being told; a fade out to it
  // waits this long first, so it never reveals the previous one.
  static let settle = 0.6

  private let stage: DesktopStage
  private let view: NSView
  private let host: CALayer
  private(set) var url: URL?
  private var loading: Task<Void, Never>?
  private var paused = false

  private enum Key {
    static let drift = "drift"
    static let fadeIn = "fadeIn"
    static let fadeOut = "fadeOut"
  }

  init(stage: DesktopStage) {
    self.stage = stage
    (view, host) = DesktopWindow.addLayerView(to: stage.container)
  }

  func dismiss() {
    loading?.cancel()
    url = nil
    DesktopWindow.fadeAndRemove(view, over: Self.dissolve)
  }

  func show(_ url: URL?) {
    guard url != self.url else { return }
    self.url = url
    loading?.cancel()
    guard let url else {
      fadeOutAll()
      return
    }
    // Decoded with room for the zoom, so the end of the drift is as sharp as the start.
    let pixels = DesktopWindow.pixelSize(of: stage.screen)
    let size = CGSize(width: pixels.width * DriftPath.zoom, height: pixels.height * DriftPath.zoom)
    loading = Task { [weak self] in
      let image = await DesktopImage.decoded([(url, size)], priority: .utility).first ?? nil
      guard let self, !Task.isCancelled else { return }
      guard let image else {
        // Unreadable: the real desktop picture shows, and the next apply tries again.
        self.url = nil
        fadeOutAll()
        return
      }
      present(image, seed: DriftPath.seed(for: url))
    }
  }

  func redraw() {
    let current = url
    url = nil
    show(current)
  }

  // Freezes the layer clock (everything on the screen stops where it is) and finishes any fade,
  // so a pause never leaves two pictures blended.
  func setPaused(_ paused: Bool) {
    guard paused != self.paused else { return }
    self.paused = paused
    if paused {
      finishFades()
      let now = host.convertTime(CACurrentMediaTime(), from: nil)
      host.speed = 0
      host.timeOffset = now
    } else {
      let pausedAt = host.timeOffset
      host.speed = 1
      host.timeOffset = 0
      host.beginTime = 0
      host.beginTime = host.convertTime(CACurrentMediaTime(), from: nil) - pausedAt
    }
  }

  private func present(_ image: CGImage, seed: Int) {
    let screen = stage.screen.frame.size
    let path = DriftPath.make(image: CGSize(width: image.width, height: image.height), screen: screen, seed: seed)
    let layer = CALayer()
    layer.contents = image
    layer.contentsGravity = .resizeAspectFill
    layer.bounds = CGRect(origin: .zero, size: path.cover)
    layer.position = CGPoint(x: screen.width / 2, y: screen.height / 2)
    layer.add(Self.driftAnimation(path), forKey: Key.drift)

    let old = host.sublayers ?? []
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    host.addSublayer(layer)
    CATransaction.commit()
    guard !paused else {
      old.forEach { $0.removeFromSuperlayer() }
      return
    }
    CATransaction.begin()
    CATransaction.setCompletionBlock { old.forEach { $0.removeFromSuperlayer() } }
    layer.add(Self.fade(from: 0, to: 1, after: 0, in: host), forKey: Key.fadeIn)
    CATransaction.commit()
  }

  private func fadeOutAll() {
    let layers = host.sublayers ?? []
    guard !paused else {
      layers.forEach { $0.removeFromSuperlayer() }
      return
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    CATransaction.setCompletionBlock { layers.forEach { $0.removeFromSuperlayer() } }
    for layer in layers {
      layer.opacity = 0
      layer.add(Self.fade(from: 1, to: 0, after: Self.settle, in: host), forKey: Key.fadeOut)
    }
    CATransaction.commit()
  }

  private func finishFades() {
    for layer in host.sublayers ?? [] where layer.animation(forKey: Key.fadeOut) != nil {
      layer.removeFromSuperlayer()
    }
    guard let layers = host.sublayers, let newest = layers.last,
          newest.animation(forKey: Key.fadeIn) != nil
    else { return }
    newest.removeAnimation(forKey: Key.fadeIn)
    layers.dropLast().forEach { $0.removeFromSuperlayer() }
  }

  // An opacity fade starting `delay` seconds from now in the host's (pausable) time.
  private static func fade(from: Float, to: Float, after delay: Double, in host: CALayer) -> CAAnimation {
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = from
    fade.toValue = to
    fade.duration = dissolve
    fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    if delay > 0 {
      fade.beginTime = host.convertTime(CACurrentMediaTime(), from: nil) + delay
      fade.fillMode = .backwards
    }
    return fade
  }

  private static func driftAnimation(_ path: DriftPath) -> CAAnimation {
    let scale = CABasicAnimation(keyPath: "transform.scale")
    scale.fromValue = 1
    scale.toValue = path.endScale
    let move = CABasicAnimation(keyPath: "transform.translation")
    move.fromValue = NSValue(size: .zero)
    move.toValue = NSValue(size: path.endOffset)
    // The same length on both, so they share one eased fraction.
    for part in [scale, move] { part.duration = DriftPath.duration }
    let group = CAAnimationGroup()
    group.animations = [scale, move]
    group.duration = DriftPath.duration
    group.autoreverses = true
    group.repeatCount = .infinity
    group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    group.preferredFrameRateRange = CAFrameRateRange(minimum: DriftPath.frameRate.min, maximum: DriftPath.frameRate.max,
                                                     preferred: DriftPath.frameRate.preferred)
    // Kept when the window goes off screen and back (a Space change, sleep).
    group.isRemovedOnCompletion = false
    return group
  }
}
