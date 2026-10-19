import AppKit
import KeyboardShortcuts

// Tenebra's menu bar item. The menu is rebuilt each time it opens, so it always reflects the
// library on disk and the current settings.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
  private let model: AppModel
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  private let menu = NSMenu()
  private var shownMessage: String?

  init(model: AppModel) {
    self.model = model
    super.init()
    if let button = item.button {
      button.image = NSImage(systemSymbolName: "photo.artframe", accessibilityDescription: "Tenebra")
      button.setAccessibilityLabel("Tenebra")
    }
    menu.delegate = self
    menu.autoenablesItems = false
    item.menu = menu
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    // Re-reads the library and fixes the desktop if a wallpaper was removed by hand.
    model.tick()
    shownMessage = model.message
    addHeader(to: menu)
    menu.addItem(.separator())
    addControls(to: menu)
    menu.addItem(.separator())
    addLibrary(to: menu)
    menu.addItem(.separator())
    addSystem(to: menu)
  }

  func menuDidClose(_ menu: NSMenu) {
    model.clearMessage(ifShown: shownMessage)
  }

  private func addHeader(to menu: NSMenu) {
    if let credit = model.currentCredit {
      menu.addItem(label(credit.displayTitle, bold: true))
      menu.addItem(label(credit.byline))
      menu.addItem(label([credit.source, model.currentBehaviour].compactMap { $0 }.joined(separator: ", ")))
    } else if let current = model.current {
      menu.addItem(label(current.title, bold: true))
      menu.addItem(label([current.source, model.currentBehaviour].compactMap { $0 }.joined(separator: ", ")))
    } else {
      menu.addItem(label(model.isImporting ? "Building your library…" : "No wallpapers yet", bold: true))
    }
    if let message = shownMessage {
      menu.addItem(label(message))
    }
  }

  private func addControls(to menu: NSMenu) {
    let library = action("Open Library…") { LibraryWindow.shared.show() }
    library.setShortcut(for: .openLibrary)
    menu.addItem(library)
    let next = action("Next Wallpaper", enabled: model.wallpapers.count > 1) { [model] in model.next() }
    next.setShortcut(for: .nextWallpaper)
    menu.addItem(next)
    menu.addItem(toggle("Change Every Day", on: model.changesDaily) { [model] in model.setChangesDaily(!model.changesDaily) })
    menu.addItem(followMenu())
    let favouritesOnly = toggle("Favourites Only", on: model.choices.favouritesOnly) { [model] in
      model.setFavouritesOnly(!model.choices.favouritesOnly)
    }
    favouritesOnly.isEnabled = !model.choices.favourites.isEmpty
    menu.addItem(favouritesOnly)
    let perScreen = toggle("Different Art on Each Screen", on: model.differentPerScreen) { [model] in
      model.setDifferentPerScreen(!model.differentPerScreen)
    }
    perScreen.isEnabled = NSScreen.screens.count > 1 || model.differentPerScreen
    menu.addItem(perScreen)
    menu.addItem(toggle("Slow Drift", on: model.slowDrift) { [model] in model.setSlowDrift(!model.slowDrift) })
    menu.addItem(toggle("Pause Motion on Battery", on: model.pausesMotionOnBattery) { [model] in
      model.setPausesMotionOnBattery(!model.pausesMotionOnBattery)
    })
    menu.addItem(toggle("Dim at Night", on: model.dimsAtNight) { [model] in model.setDimsAtNight(!model.dimsAtNight) })
    menu.addItem(toggle("Follow the Weather in \(Sky.place.name)", on: model.followsWeather) { [model] in
      model.setFollowsWeather(!model.followsWeather)
    })
    if model.dimsAtNight || model.followsWeather { menu.addItem(label(Sky.credit)) }
    menu.addItem(action("Show in Finder", enabled: model.currentImageURL != nil) { [model] in
      guard let url = model.currentImageURL else { return }
      NSWorkspace.shared.activateFileViewerSelecting([url])
    })
  }

  private func followMenu() -> NSMenuItem {
    let submenu = NSMenu()
    submenu.autoenablesItems = false
    for mode in FollowMode.allCases {
      let enabled = mode == .appearance || model.current.map(model.canFollowSun) == true
      let item = toggle(mode.title, on: model.followMode == mode) { [model] in model.setFollowMode(mode) }
      item.isEnabled = enabled
      submenu.addItem(item)
    }
    let item = NSMenuItem(title: "Change With", action: nil, keyEquivalent: "")
    item.submenu = submenu
    return item
  }

  private func addLibrary(to menu: NSMenu) {
    menu.addItem(action(model.isFindingArt ? "Finding Art…" : "Add Art Now", enabled: model.canAddArt) { [model] in
      model.addArtNow()
    })
    menu.addItem(action(model.isAddingVideos ? "Adding Video Loops…" : "Add Video Loops", enabled: !model.isAddingVideos) { [model] in
      model.addVideoLoops()
    })
    menu.addItem(action("Add Your Own Video…") { [weak self] in self?.chooseVideo() })
    menu.addItem(action("Import \(SundialImporter.sourceName) Scenes", enabled: !model.isImporting) { [model] in
      model.importSundialScenes()
    })
    menu.addItem(action("Open Library Folder") { [model] in
      NSWorkspace.shared.open(model.library.root)
    })
  }

  private func addSystem(to menu: NSMenu) {
    let login = model.loginNeedsApproval ? "Open at Login (needs approval)" : "Open at Login"
    menu.addItem(toggle(login, on: model.opensAtLogin) { [model] in
      model.setOpensAtLogin(!model.opensAtLogin)
    })
    menu.addItem(.separator())
    let quit = action("Quit Tenebra") { NSApp.terminate(nil) }
    quit.keyEquivalent = "q"
    menu.addItem(quit)
  }

  private func chooseVideo() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = OwnVideo.types
    panel.message = "Choose an MP4 or MOV to loop on your desktop."
    // A menu bar app has to come forward for the panel to take the keyboard.
    NSApp.activate(ignoringOtherApps: true)
    guard panel.runModal() == .OK, let file = panel.url else { return }
    model.addOwnVideo(file)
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

  private func action(_ title: String, enabled: Bool = true, handler: @escaping () -> Void) -> NSMenuItem {
    let item = ClosureMenuItem(title: title, action: handler)
    item.isEnabled = enabled
    return item
  }

  private func toggle(_ title: String, on: Bool, handler: @escaping () -> Void) -> NSMenuItem {
    let item = action(title, handler: handler)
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
