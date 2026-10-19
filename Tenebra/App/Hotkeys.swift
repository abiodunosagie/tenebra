import KeyboardShortcuts

// Defaults use Control-Option-Command, which other apps rarely claim: plain Option-Command with
// an arrow switches tabs in Safari and Chrome. The owner can change them in the library window (Shortcuts…).
extension KeyboardShortcuts.Name {
  static let nextWallpaper = Self("nextWallpaper", default: .init(.rightArrow, modifiers: [.control, .option, .command]))
  static let toggleFavourite = Self("toggleFavourite", default: .init(.f, modifiers: [.control, .option, .command]))
  static let openLibrary = Self("openLibrary", default: .init(.l, modifiers: [.control, .option, .command]))
}

// Global keyboard shortcuts: they work from any app, without opening a menu.
@MainActor
enum Hotkeys {
  static func install(model: AppModel) {
    KeyboardShortcuts.onKeyUp(for: .nextWallpaper) { model.next() }
    KeyboardShortcuts.onKeyUp(for: .toggleFavourite) {
      if let id = model.current?.id { model.toggleFavourite(id) }
    }
    KeyboardShortcuts.onKeyUp(for: .openLibrary) { LibraryWindow.shared.show() }
  }
}
