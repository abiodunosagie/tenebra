import AppKit

// A TilePyramid on screen: one level-0 pixel per point, drawn from the tiles at the level the
// zoom needs. Pinch, Command-plus and Command-minus zoom; Command-0 fits the window; a double
// click zooms in where it lands.
final class TiledPictureView: NSView {
  private static let step: CGFloat = 1.6

  init(pyramid: TilePyramid, folder: URL) {
    super.init(frame: NSRect(x: 0, y: 0, width: pyramid.width, height: pyramid.height))
    let tiles = TileLayer(pyramid: pyramid, folder: folder)
    tiles.tileSize = CGSize(width: TilePyramid.tileSize, height: TilePyramid.tileSize)
    tiles.levelsOfDetail = pyramid.levels + 1
    tiles.levelsOfDetailBias = 2
    tiles.isGeometryFlipped = true
    layer = tiles
    wantsLayer = true
  }

  required init?(coder: NSCoder) { nil }

  override var isFlipped: Bool { true }

  override var acceptsFirstResponder: Bool { true }

  private func zoom(by factor: CGFloat, at point: NSPoint? = nil) {
    guard let scroll = enclosingScrollView else { return }
    let centre = point ?? NSPoint(x: visibleRect.midX, y: visibleRect.midY)
    let target = min(scroll.maxMagnification, max(scroll.minMagnification, scroll.magnification * factor))
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.2
      scroll.animator().setMagnification(target, centeredAt: centre)
    }
  }

  override func keyDown(with event: NSEvent) {
    guard event.modifierFlags.contains(.command), let key = event.charactersIgnoringModifiers else {
      return super.keyDown(with: event)
    }
    switch key {
    case "=", "+": zoom(by: Self.step)
    case "-": zoom(by: 1 / Self.step)
    case "0": if let scroll = enclosingScrollView { zoom(by: scroll.minMagnification / scroll.magnification) }
    default: super.keyDown(with: event)
    }
  }

  override func mouseDown(with event: NSEvent) {
    if event.clickCount == 2 { zoom(by: Self.step * Self.step, at: convert(event.locationInWindow, from: nil)) }
  }
}

// Keeps a picture smaller than the window in its middle, rather than in a corner.
final class CentringClipView: NSClipView {
  override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
    var bounds = super.constrainBoundsRect(proposedBounds)
    guard let document = documentView?.frame else { return bounds }
    if bounds.width > document.width { bounds.origin.x = (document.width - bounds.width) / 2 }
    if bounds.height > document.height { bounds.origin.y = (document.height - bounds.height) / 2 }
    return bounds
  }
}

// Draws on Core Animation's own threads. Its pyramid and folder are constants set at init, so
// those reads are safe; a copy Core Animation makes keeps them too (init(layer:)).
private final class TileLayer: CATiledLayer, @unchecked Sendable {
  let pyramid: TilePyramid
  let folder: URL

  init(pyramid: TilePyramid, folder: URL) {
    self.pyramid = pyramid
    self.folder = folder
    super.init()
  }

  override init(layer: Any) {
    let other = layer as? TileLayer
    pyramid = other?.pyramid ?? TilePyramid(width: 0, height: 0, levels: 1)
    folder = other?.folder ?? URL(fileURLWithPath: "/")
    super.init(layer: layer)
  }

  required init?(coder: NSCoder) { nil }

  override class func fadeDuration() -> CFTimeInterval { 0.15 }

  override func draw(in context: CGContext) {
    let level = pyramid.level(forScale: Double(context.ctm.a))
    for tile in pyramid.tiles(level: level, clip: context.boundingBoxOfClipPath) {
      let url = folder.appending(path: TilePyramid.tileName(level: level, column: tile.column, row: tile.row))
      guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
      else { continue }
      let rect = pyramid.rect(level: level, column: tile.column, row: tile.row)
      // The layer runs top-down; images draw bottom-up, so each tile is turned back.
      context.saveGState()
      context.translateBy(x: rect.minX, y: rect.maxY)
      context.scaleBy(x: 1, y: -1)
      context.draw(image, in: CGRect(origin: .zero, size: rect.size))
      context.restoreGState()
    }
  }
}
