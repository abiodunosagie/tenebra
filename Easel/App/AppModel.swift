import AppKit
import ServiceManagement
import os

// Owns the library, the rotation and the triggers that put a picture on the desktop.
@MainActor
final class AppModel {
  static let shared = AppModel()

  private enum Key {
    static let rotation = "rotation"
    static let changesDaily = "changesDaily"
    static let importedSundial = "importedSundial"
    static let askedForLogin = "askedForLogin"
  }

  private let log = Logger(subsystem: "com.abiodunosagie.Easel", category: "App")
  private let defaults = UserDefaults.standard
  let library = WallpaperLibrary.standard

  private(set) var wallpapers: [Wallpaper] = []
  private(set) var isImporting = false
  // One-off status line for the menu (import result, an error); cleared when the menu closes.
  private(set) var message: String?
  private var state = RotationState()
  // Held for the life of the app; AppModel is a singleton that never goes away.
  private var observers: [NSObjectProtocol] = []
  private var appearanceObservation: NSKeyValueObservation?
  private var timer: Timer?

  var current: Wallpaper? { wallpapers.first { $0.id == state.currentID } }

  var isDark: Bool { NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

  var currentImageURL: URL? { current.map { library.url(of: $0, dark: isDark) } }

  var changesDaily: Bool { defaults.object(forKey: Key.changesDaily) as? Bool ?? true }

  // Registered with macOS, whether or not the owner has approved it yet.
  var opensAtLogin: Bool { [.enabled, .requiresApproval].contains(SMAppService.mainApp.status) }

  var loginNeedsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

  func start() {
    loadState()
    do {
      try FileManager.default.createDirectory(at: library.root, withIntermediateDirectories: true)
    } catch {
      log.error("Creating the library folder failed: \(error.localizedDescription, privacy: .public)")
      message = "Easel can't create its library folder."
    }
    registerForLoginOnce()
    observe()
    tick()
    if !defaults.bool(forKey: Key.importedSundial) {
      importSundialScenes()
    }
  }

  // MARK: Rotation

  // Changes the picture when there is none yet or a new day has started; otherwise re-applies
  // the current one (a Space or appearance change may have left a screen out of date).
  func tick() {
    reload()
    guard !wallpapers.isEmpty else { return }
    if current == nil || (changesDaily && Rotation.isDue(state, now: .now)) {
      advance()
    } else {
      apply()
    }
  }

  func next() {
    reload()
    guard !wallpapers.isEmpty else { return }
    advance()
  }

  func setChangesDaily(_ enabled: Bool) {
    defaults.set(enabled, forKey: Key.changesDaily)
    tick()
  }

  func apply() {
    guard let url = currentImageURL else { return }
    let failures = Desktop.apply(url)
    if failures > 0 {
      message = "macOS didn't set the picture on \(failures) screen\(failures == 1 ? "" : "s")."
    }
  }

  // Re-reads the library, so folders added or removed by hand are picked up without a relaunch.
  func reload() {
    wallpapers = library.load()
  }

  // Clears the message only if it is the one the menu showed; one that arrived while the menu
  // was open stays for the next time it opens.
  func clearMessage(ifShown shown: String?) {
    if message == shown { message = nil }
  }

  private func advance() {
    state = Rotation.advance(state, ids: wallpapers.map(\.id), now: .now)
    saveState()
    apply()
  }

  // MARK: Import

  func importSundialScenes() {
    guard !isImporting else { return }
    isImporting = true
    message = "Importing \(SundialImporter.sourceName) scenes…"
    let importer = SundialImporter(scenesFolder: SundialImporter.defaultScenesFolder, library: library)
    Task {
      let result = await Task.detached(priority: .utility) { importer.importAll() }.value
      isImporting = false
      // The automatic import only counts as done once it found scenes; until then every
      // launch tries again (24 Hour Wallpaper may not have downloaded any yet).
      if result.imported + result.skipped > 0 {
        defaults.set(true, forKey: Key.importedSundial)
      }
      message = result.text
      tick()
    }
  }

  // MARK: Login

  // Returns whether macOS took the request. Settings only opens for approval when the owner
  // clicked the toggle; the automatic first-launch request never pops it open by itself.
  @discardableResult
  func setOpensAtLogin(_ enabled: Bool, userInitiated: Bool = true) -> Bool {
    do {
      if enabled {
        try SMAppService.mainApp.register()
      } else {
        try SMAppService.mainApp.unregister()
      }
    } catch {
      log.error("Changing the login item failed: \(error.localizedDescription, privacy: .public)")
      message = "macOS didn't change the login item. Use System Settings > General > Login Items."
      return false
    }
    // macOS can accept the item but hold it until the owner approves it in System Settings.
    if enabled, loginNeedsApproval {
      message = "Approve Easel in System Settings > General > Login Items."
      if userInitiated { SMAppService.openSystemSettingsLoginItems() }
    }
    return true
  }

  // Opening at login is the default, requested on the first launch from /Applications and retried
  // only if macOS refused the request. After that the menu toggle is the owner's choice.
  private func registerForLoginOnce() {
    guard !defaults.bool(forKey: Key.askedForLogin),
          Bundle.main.bundleURL.path.hasPrefix("/Applications/")
    else { return }
    // Already on (the owner turned it on in System Settings): register() would throw.
    if opensAtLogin || setOpensAtLogin(true, userInitiated: false) {
      defaults.set(true, forKey: Key.askedForLogin)
    }
  }

  // MARK: Triggers

  private func observe() {
    let workspace = NSWorkspace.shared.notificationCenter
    let center = NotificationCenter.default
    let reapply: @Sendable (Notification) -> Void = { [weak self] _ in Task { @MainActor in self?.apply() } }
    let check: @Sendable (Notification) -> Void = { [weak self] _ in Task { @MainActor in self?.tick() } }
    observers = [
      workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main, using: reapply),
      workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: check),
      workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main, using: check),
      center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: reapply),
      center.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main, using: check),
    ]
    appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
      Task { @MainActor in self?.apply() }
    }
    // Backstop for a missed day change (for example a Mac that slept through midnight).
    timer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.tick() }
    }
  }

  // MARK: Persistence

  private func loadState() {
    guard let data = defaults.data(forKey: Key.rotation) else { return }
    do {
      state = try JSONDecoder().decode(RotationState.self, from: data)
    } catch {
      log.error("Rotation state unreadable, starting fresh: \(error.localizedDescription, privacy: .public)")
    }
  }

  private func saveState() {
    do {
      defaults.set(try JSONEncoder().encode(state), forKey: Key.rotation)
    } catch {
      log.error("Saving rotation state failed: \(error.localizedDescription, privacy: .public)")
    }
  }
}
