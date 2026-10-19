import AppKit

// Easel's menu bar item. The menu is rebuilt each time it opens, so it always reflects the
// library on disk and the current settings.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
  private let model: AppModel
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  private let menu = NSMenu()

  init(model: AppModel) {
    self.model = model
    super.init()
    if let button = item.button {
      button.image = NSImage(systemSymbolName: "photo.artframe", accessibilityDescription: "Easel")
      button.setAccessibilityLabel("Easel")
    }
    menu.delegate = self
    menu.autoenablesItems = false
    item.menu = menu
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    model.reload()

    if let current = model.current {
      menu.addItem(label(current.title, bold: true))
      let version = current.hasDarkVersion ? ", \(model.isDark ? "dark" : "light") version" : ""
      menu.addItem(label(current.source + version))
    } else {
      menu.addItem(label(model.isImporting ? "Building your library…" : "No wallpapers yet", bold: true))
    }
    if let message = model.message {
      menu.addItem(label(message))
    }

    menu.addItem(.separator())
    menu.addItem(action("Next Wallpaper", enabled: model.wallpapers.count > 1) { [model] in model.next() })
    menu.addItem(toggle("Change Every Day", on: model.changesDaily) { [model] in model.setChangesDaily(!model.changesDaily) })
    menu.addItem(action("Show in Finder", enabled: model.currentImageURL != nil) { [model] in
      guard let url = model.currentImageURL else { return }
      NSWorkspace.shared.activateFileViewerSelecting([url])
    })

    menu.addItem(.separator())
    menu.addItem(action("Import 24 Hour Wallpaper Scenes", enabled: !model.isImporting) { [model] in
      model.importSundialScenes()
    })
    menu.addItem(action("Open Library Folder", enabled: true) { [model] in
      NSWorkspace.shared.open(model.library.root)
    })

    menu.addItem(.separator())
    menu.addItem(toggle("Open at Login", on: model.opensAtLogin) { [model] in
      model.setOpensAtLogin(!model.opensAtLogin)
    })

    menu.addItem(.separator())
    let quit = action("Quit Easel", enabled: true) { NSApp.terminate(nil) }
    quit.keyEquivalent = "q"
    menu.addItem(quit)
  }

  func menuDidClose(_ menu: NSMenu) {
    model.clearMessage()
  }

  private func label(_ title: String, bold: Bool = false) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    item.isEnabled = false
    if bold {
      item.attributedTitle = NSAttributedString(
        string: title, attributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)])
    }
    return item
  }

  private func action(_ title: String, enabled: Bool, handler: @escaping () -> Void) -> NSMenuItem {
    let item = ClosureMenuItem(title: title, action: handler)
    item.isEnabled = enabled
    return item
  }

  private func toggle(_ title: String, on: Bool, handler: @escaping () -> Void) -> NSMenuItem {
    let item = action(title, enabled: true, handler: handler)
    item.state = on ? .on : .off
    return item
  }
}

private final class ClosureMenuItem: NSMenuItem {
  private let handler: () -> Void

  init(title: String, action: @escaping () -> Void) {
    handler = action
    super.init(title: title, action: #selector(run), keyEquivalent: "")
    target = self
  }

  @available(*, unavailable)
  required init(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  @objc private func run() {
    handler()
  }
}
