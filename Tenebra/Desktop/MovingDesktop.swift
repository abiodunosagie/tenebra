import AppKit

// Moving wallpaper, one window per screen over the real desktop picture (which Tenebra still
// sets underneath, so the lock screen, Mission Control and the login window stay right).
// Everything holds still while a PauseMonitor reason applies; a screen covered by other windows
// holds still on its own.
@MainActor
final class MovingDesktop {
  static let shared = MovingDesktop()

  // How long switching it off takes to fade back to the real desktop picture.
  static let fadeAway = 0.8

  private var screens: [CGDirectDisplayID: (stage: DesktopStage, content: any MovingContent)] = [:]
  private let pauses = PauseMonitor()

  var isShowing: Bool { !screens.isEmpty }

  private init() {
    pauses.onChange = { [weak self] in self?.updatePauses() }
  }

  // One picture per screen; nil fades that screen back to its real desktop picture.
  func show(_ pictures: [(screen: NSScreen, image: URL?)]) {
    pauses.start()
    let wanted = pictures.compactMap { picture in DesktopWindow.displayID(of: picture.screen).map { ($0, picture) } }
    let kept = Set(wanted.map(\.0))
    for (id, shown) in screens where !kept.contains(id) {
      shown.stage.close(fadingOver: 0)
      screens[id] = nil
    }
    for (id, picture) in wanted {
      if let shown = screens[id] {
        if shown.stage.move(to: picture.screen) { shown.content.redraw() }
        shown.content.show(picture.image)
      } else {
        let stage = DesktopStage(screen: picture.screen)
        stage.onCoveredChange = { [weak self] in self?.updatePauses() }
        let content = DriftContent(stage: stage)
        screens[id] = (stage, content)
        // Paused from the start if it should be, so nothing moves before the first check.
        content.setPaused(isPaused(stage))
        content.show(picture.image)
      }
    }
    updatePauses()
  }

  // Fades every screen back to its real desktop picture.
  func stop() {
    for shown in screens.values { shown.stage.close(fadingOver: Self.fadeAway) }
    screens = [:]
    pauses.stop()
  }

  private func isPaused(_ stage: DesktopStage) -> Bool {
    !pauses.reasons.isEmpty || stage.isCovered
  }

  private func updatePauses() {
    for shown in screens.values { shown.content.setPaused(isPaused(shown.stage)) }
  }
}
