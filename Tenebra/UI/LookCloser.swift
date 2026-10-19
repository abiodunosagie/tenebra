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
  // The library copy's tiles, shown until the full scan replaces them; gone when the window
  // closes.
  private var preview: URL?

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
    dropPreview()
    LookCloser.open = LookCloser.open.filter { $0.value !== self }
  }

  private func start(creditID: String?, cacheKey: String, picture: URL) {
    showWindow(nil)
    NSApp.activate(ignoringOtherApps: true)
    let store = ScanStore(fetcher: WebFetcher(resourceTimeout: 30 * 60), root: ScanStore.standardRoot)
    if let pyramid = store.cached(cacheKey) {
      present(pyramid, folder: store.folder(for: cacheKey))
      return
    }
    // The library's copy straight away, as tiles too (quick at 3840 px), so zooming works at once.
    let fetchesScan = creditID.flatMap(Originals.lookupURL) != nil && !store.recentlyFailed(cacheKey)
    status.stringValue = fetchesScan ? "Fetching the museum's full scan…" : ""
    work = Task {
      if let cut = try? await store.cutPreview(of: picture) {
        guard !Task.isCancelled else {
          try? FileManager.default.removeItem(at: cut.folder)
          return
        }
        preview = cut.folder
        present(cut.pyramid, folder: cut.folder)
      }
      guard fetchesScan, let creditID else { return }
      do {
        let pyramid = try await store.fetchAndCut(creditID: creditID, key: cacheKey)
        guard !Task.isCancelled else { return }
        present(pyramid, folder: store.folder(for: cacheKey), keepingView: true)
        status.stringValue = ""
        dropPreview()
      } catch {
        Logger.app.error("Look Closer could not fetch the full scan: \(error.localizedDescription, privacy: .private)")
        status.stringValue = "The museum's full scan couldn't be fetched; this is the library's copy."
      }
    }
  }

  private func dropPreview() {
    if let preview { try? FileManager.default.removeItem(at: preview) }
    preview = nil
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
