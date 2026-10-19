import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private var statusItem: StatusItemController?

  // XCTest launches the app as its test host; the tests must not change the real desktop.
  private var isRunningTests: Bool {
    ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    guard !isRunningTests else { return }
    statusItem = StatusItemController(model: AppModel.shared)
    Hotkeys.install(model: AppModel.shared)
    AppModel.shared.start()
  }

  // Opening Tenebra again (Finder, Spotlight, `open`) shows the library window.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    LibraryWindow.shared.show()
    return false
  }
}

@main
struct TenebraApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

  // The menu bar item is AppKit-managed (StatusItemController); SwiftUI only needs a scene.
  var body: some Scene {
    Settings {
      EmptyView()
    }
  }
}
