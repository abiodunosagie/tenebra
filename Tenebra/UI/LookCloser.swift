import AppKit
import os

// Look Closer: one painting in its own window, zoomable down to the brushstrokes. It opens at
// once on the library's copy; the museum's largest scan is fetched and cut into tiles in the
// background (once, kept in Caches), then takes over.
@MainActor
final class LookCloser: NSWindowController, NSWindowDelegate {
  private static var open: [String: LookCloser] = [:]

  private let scroll = NSScrollView()
  private let status = NSTextField(labelWithString: "")
  private var work: Task<Void, Never>?

  static func show(_ wallpaper: Wallpaper, credit: Credit?, picture: URL) {
    let key = credit?.id ?? wallpaper.id
    if let window = open[key]?.window {
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      return
    }
    let controller = LookCloser(title: credit?.displayTitle ?? wallpaper.title)
    open[key] = controller
    controller.start(creditID: credit?.id, cacheKey: key, picture: picture)
  }

  private init(title: String) {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 780),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
    window.title = "Look Closer: \(title)"
    window.isReleasedWhenClosed = false
    window.backgroundColor = NSColor(red: 0.086, green: 0.078, blue: 0.071, alpha: 1)
    super.init(window: window)
    window.delegate = self
    scroll.contentView = CentringClipView()
    scroll.drawsBackground = false
    scroll.hasHorizontalScroller = true
    scroll.hasVerticalScroller = true
    scroll.allowsMagnification = true
    scroll.autoresizingMask = [.width, .height]
    let content = NSView(frame: window.contentLayoutRect)
    scroll.frame = content.bounds
    content.addSubview(scroll)
    status.textColor = NSColor(red: 0.671, green: 0.635, blue: 0.580, alpha: 1)
    status.font = .systemFont(ofSize: 12)
    status.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(status)
    NSLayoutConstraint.activate([
      status.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
      status.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
    ])
    window.contentView = content
    window.center()
  }

  required init?(coder: NSCoder) { nil }

  func windowWillClose(_ notification: Notification) {
    work?.cancel()
    LookCloser.open = LookCloser.open.filter { $0.value !== self }
  }

  private func start(creditID: String?, cacheKey: String, picture: URL) {
    showWindow(nil)
    NSApp.activate(ignoringOtherApps: true)
    let folder = Self.cacheFolder(for: cacheKey)
    if let pyramid = TilePyramid.read(from: folder) {
      present(pyramid, folder: folder)
      return
    }
    // The library's copy straight away, as tiles too (quick at 3840 px), so zooming works at once.
    status.stringValue = creditID.flatMap(Originals.lookupURL) != nil ? "Fetching the museum's full scan…" : ""
    let preview = folder.appending(path: "preview")
    work = Task {
      if let pyramid = try? await Self.cut(picture, into: preview) { present(pyramid, folder: preview) }
      guard let creditID, Originals.lookupURL(for: creditID) != nil else { return }
      do {
        let pyramid = try await Self.fetchAndCut(creditID: creditID, into: folder)
        guard !Task.isCancelled else { return }
        present(pyramid, folder: folder, keepingView: true)
        status.stringValue = ""
        try? FileManager.default.removeItem(at: preview)
      } catch {
        Logger.app.error("Look Closer could not fetch the full scan: \(String(describing: error), privacy: .public)")
        status.stringValue = "The museum's full scan couldn't be fetched; this is the library's copy."
      }
    }
  }

  private static func cacheFolder(for key: String) -> URL {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appending(path: "com.abiodunosagie.Tenebra/LookCloser/\(ArtDiscovery.safeID(key))", directoryHint: .isDirectory)
  }

  private static func cut(_ picture: URL, into folder: URL) async throws -> TilePyramid {
    try await Task.detached(priority: .userInitiated) {
      try? FileManager.default.removeItem(at: folder)
      return try TilePyramid.build(from: picture, into: folder, maxSide: Originals.maxSide)
    }.value
  }

  // Downloads the scan to the cache, cuts it into tiles and lets the download go.
  private static func fetchAndCut(creditID: String, into folder: URL) async throws -> TilePyramid {
    guard let lookup = Originals.lookupURL(for: creditID) else { throw CocoaError(.fileNoSuchFile) }
    let fetcher = WebFetcher(resourceTimeout: 30 * 60)
    let answer = try await fetcher.data(from: lookup, limit: Originals.lookupLimit)
    guard let image = try Originals.imageURL(for: creditID, in: answer) else { throw CocoaError(.fileNoSuchFile) }
    let data = try await fetcher.data(from: image, limit: Originals.downloadLimit)
    return try await Task.detached(priority: .userInitiated) {
      let scan = folder.deletingLastPathComponent().appending(path: "\(folder.lastPathComponent)-scan")
      defer { try? FileManager.default.removeItem(at: scan) }
      try data.write(to: scan)
      return try TilePyramid.build(from: scan, into: folder, maxSide: Originals.maxSide)
    }.value
  }

  // Shows the pyramid fitted to the window; the second, sharper one keeps the place and zoom.
  private func present(_ pyramid: TilePyramid, folder: URL, keepingView: Bool = false) {
    let visible = scroll.documentVisibleRect
    let old = scroll.documentView?.frame.size ?? .zero
    let view = TiledPictureView(pyramid: pyramid, folder: folder)
    scroll.documentView = view
    window?.makeFirstResponder(view)
    let fit = min(scroll.bounds.width / CGFloat(pyramid.width), scroll.bounds.height / CGFloat(pyramid.height))
    scroll.minMagnification = fit
    // Two screen points per scan pixel at the most: the brushstrokes, not the JPEG blocks.
    scroll.maxMagnification = 2
    // Same shape (the scan of a painting whose library copy fills the screen): keep the place.
    // A composed portrait's copy includes its wall, so the scan starts fitted instead.
    let sameShape = old.width > 0 && abs(old.width / old.height - CGFloat(pyramid.width) / CGFloat(pyramid.height)) < 0.01
    if keepingView, sameShape {
      let ratio = CGFloat(pyramid.width) / old.width
      scroll.magnification = scroll.magnification / ratio
      view.scroll(CGPoint(x: visible.minX * ratio, y: visible.minY * ratio))
    } else {
      scroll.magnification = fit
    }
  }
}

// Keeps a picture smaller than the window in its middle, rather than in a corner.
private final class CentringClipView: NSClipView {
  override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
    var bounds = super.constrainBoundsRect(proposedBounds)
    guard let document = documentView?.frame else { return bounds }
    if bounds.width > document.width { bounds.origin.x = (document.width - bounds.width) / 2 }
    if bounds.height > document.height { bounds.origin.y = (document.height - bounds.height) / 2 }
    return bounds
  }
}

// One level-0 pixel per point; the tiles draw at the level the zoom needs. Pinch, Command-plus
// and Command-minus zoom; Command-0 fits the window; a double click zooms in where it lands.
private final class TiledPictureView: NSView {
  private static let step: CGFloat = 1.6

  override var acceptsFirstResponder: Bool { true }

  private var scrollView: NSScrollView? { enclosingScrollView }

  private func zoom(by factor: CGFloat, at point: NSPoint? = nil) {
    guard let scroll = scrollView else { return }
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
    case "0": if let scroll = scrollView { zoom(by: scroll.minMagnification / scroll.magnification) }
    default: super.keyDown(with: event)
    }
  }

  override func mouseDown(with event: NSEvent) {
    if event.clickCount == 2 { zoom(by: Self.step * Self.step, at: convert(event.locationInWindow, from: nil)) }
  }

  init(pyramid: TilePyramid, folder: URL) {
    super.init(frame: NSRect(x: 0, y: 0, width: pyramid.width, height: pyramid.height))
    let tiles = TileLayer()
    tiles.pyramid = pyramid
    tiles.folder = folder
    tiles.tileSize = CGSize(width: TilePyramid.tileSize, height: TilePyramid.tileSize)
    tiles.levelsOfDetail = pyramid.levels + 1
    tiles.levelsOfDetailBias = 2
    tiles.isGeometryFlipped = true
    layer = tiles
    wantsLayer = true
  }

  required init?(coder: NSCoder) { nil }

  override var isFlipped: Bool { true }
}

// Draws on Core Animation's own threads; the pyramid and folder are set once, before it draws.
private final class TileLayer: CATiledLayer, @unchecked Sendable {
  var pyramid: TilePyramid?
  var folder: URL?

  override class func fadeDuration() -> CFTimeInterval { 0.15 }

  override func draw(in context: CGContext) {
    guard let pyramid, let folder else { return }
    let clip = context.boundingBoxOfClipPath
    // Device pixels per level-0 pixel at this zoom: the finest level that still has enough.
    let scale = Double(context.ctm.a)
    let level = scale >= 1 ? 0 : min(pyramid.levels - 1, Int(floor(log2(1 / scale))))
    let span = CGFloat(TilePyramid.tileSize << level)
    let (columns, rows) = pyramid.grid(level: level)
    let firstColumn = max(0, Int(clip.minX / span)), lastColumn = min(columns - 1, Int(clip.maxX / span))
    let firstRow = max(0, Int(clip.minY / span)), lastRow = min(rows - 1, Int(clip.maxY / span))
    guard firstColumn <= lastColumn, firstRow <= lastRow else { return }
    for row in firstRow...lastRow {
      for column in firstColumn...lastColumn {
        let url = folder.appending(path: TilePyramid.tileName(level: level, column: column, row: row))
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let tile = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { continue }
        let rect = pyramid.rect(level: level, column: column, row: row)
        // The layer runs top-down; images draw bottom-up, so each tile is turned back.
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(tile, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
      }
    }
  }
}
