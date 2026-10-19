import AppKit

// What moves on one screen: a still picture drifting, or a video loop.
enum MovingPicture: Equatable {
  case drift(URL)
  case video(URL)

  enum Kind { case drift, video }

  var url: URL {
    switch self {
    case let .drift(url), let .video(url): url
    }
  }

  var kind: Kind {
    switch self {
    case .drift: .drift
    case .video: .video
    }
  }
}

// Moving wallpaper, one window per screen over the real desktop picture (which Tenebra still
// sets underneath, so the lock screen, Mission Control and the login window stay right).
// Everything holds still while a PauseMonitor reason applies; a screen covered by other windows
// holds still on its own.
@MainActor
final class MovingDesktop {
  static let shared = MovingDesktop()

  // How long switching it off takes to fade back to the real desktop picture.
  static let fadeAway = 0.8

  private struct Screen {
    let stage: DesktopStage
    var content: any MovingContent
    var kind: MovingPicture.Kind
  }

  private var screens: [CGDirectDisplayID: Screen] = [:]
  private let pauses = PauseMonitor()

  var isShowing: Bool { !screens.isEmpty }

  var pausesOnBattery: Bool {
    get { pauses.pausesOnBattery }
    set { pauses.pausesOnBattery = newValue }
  }

  private init() {
    pauses.onChange = { [weak self] in self?.updatePauses() }
  }

  // One picture per screen; nil fades that screen back to its real desktop picture.
  func show(_ pictures: [(screen: NSScreen, picture: MovingPicture?)]) {
    pauses.start()
    let wanted = pictures.compactMap { item in DesktopWindow.displayID(of: item.screen).map { ($0, item) } }
    let kept = Set(wanted.map(\.0))
    for (id, shown) in screens where !kept.contains(id) {
      shown.stage.close(fadingOver: 0)
      screens[id] = nil
    }
    for (id, item) in wanted {
      var shown = screens[id] ?? makeScreen(on: item.screen, kind: item.picture?.kind ?? .drift)
      if shown.stage.move(to: item.screen) { shown.content.redraw() }
      // Another kind of content: the old one fades out as the new one comes in.
      if let kind = item.picture?.kind, kind != shown.kind {
        shown.content.dismiss()
        shown.content = makeContent(kind, on: shown.stage)
        shown.kind = kind
      }
      shown.content.setPaused(isPaused(shown.stage))
      shown.content.show(item.picture?.url)
      screens[id] = shown
    }
    updatePauses()
  }

  // Fades every screen back to its real desktop picture (at once when a crossfade covers it).
  func stop(fadingOver seconds: Double = fadeAway) {
    for shown in screens.values { shown.stage.close(fadingOver: seconds) }
    screens = [:]
    pauses.stop()
  }

  private func makeScreen(on nsScreen: NSScreen, kind: MovingPicture.Kind) -> Screen {
    let stage = DesktopStage(screen: nsScreen)
    stage.onCoveredChange = { [weak self] in self?.updatePauses() }
    return Screen(stage: stage, content: makeContent(kind, on: stage), kind: kind)
  }

  private func makeContent(_ kind: MovingPicture.Kind, on stage: DesktopStage) -> any MovingContent {
    switch kind {
    case .drift: DriftContent(stage: stage)
    case .video: VideoContent(stage: stage)
    }
  }

  private func isPaused(_ stage: DesktopStage) -> Bool {
    !pauses.reasons.isEmpty || stage.isCovered
  }

  private func updatePauses() {
    for shown in screens.values { shown.content.setPaused(isPaused(shown.stage)) }
  }
}
