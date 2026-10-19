import AppKit
import SwiftUI

// Tenebra lives in the menu bar, so its one window needs some care: it is kept (not released) on
// close, it brings the app forward when opened, and closing it never quits Tenebra.
@MainActor
final class LibraryWindow {
  static let shared = LibraryWindow()

  private var window: NSWindow?

  func show() {
    let window = window ?? makeWindow()
    self.window = window
    // A hidden app (Cmd-H, or "Hide Others" from another app) keeps its windows hidden too.
    NSApp.unhide(nil)
    if window.isMiniaturized { window.deminiaturize(nil) }
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }

  private func makeWindow() -> NSWindow {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1240, height: 780),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.title = "Tenebra"
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isReleasedWhenClosed = false
    window.minSize = NSSize(width: 1080, height: 660)
    window.contentViewController = NSHostingController(rootView: LibraryView(model: AppModel.shared))
    window.setFrameAutosaveName("TenebraLibrary")
    if !window.setFrameUsingName("TenebraLibrary") { window.center() }
    return window
  }
}
