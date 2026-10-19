import AppKit
import Observation
import ServiceManagement
import os

// Owns the library, the rotation and the triggers that put a picture on the desktop.
// Observable, so the library window redraws when any of it changes.
@MainActor
@Observable
final class AppModel {
  static let shared = AppModel()

  private enum Key {
    static let rotation = "rotation"
    static let changesDaily = "changesDaily"
    static let followMode = "followMode"
    static let differentPerScreen = "differentPerScreen"
    static let slowDrift = "slowDrift"
    static let pauseOnBattery = "pauseOnBattery"
    static let dimAtNight = "dimAtNight"
    static let followWeather = "followWeather"
    static let lastWeatherMood = "lastWeatherMood"
    static let focusRoom = "focusRoom"
    static let beforeFocus = "beforeFocus"
    static let lastArtRun = "lastArtRun"
    static let lastArtAttempt = "lastArtAttempt"
    static let askedForLogin = "askedForLogin"
  }

  private let log = Logger.app
  private let defaults = UserDefaults.standard
  let library = WallpaperLibrary.standard
  private let dynamicFiles = DynamicFiles(library: WallpaperLibrary.standard)
  private let choicesStore = ChoicesStore.standard

  private(set) var wallpapers: [Wallpaper] = []
  private(set) var isImporting = false
  private(set) var isFindingArt = false
  private(set) var isAddingVideos = false
  @ObservationIgnored private var isUpdatingNotes = false
  // One-off status line for the menu (import result, an error); cleared when the menu closes.
  private(set) var message: String?
  private(set) var choices = LibraryChoices()
  private var state = RotationState()
  // One dynamic file builds at a time (each holds a full day of 5K frames in flight); ones that
  // failed are not retried until relaunch.
  private var building: URL?
  private var failedBuilds: Set<URL> = []
  // Held for the life of the app; AppModel is a singleton that never goes away.
  @ObservationIgnored private var observers: [NSObjectProtocol] = []
  @ObservationIgnored private var appearanceObservation: NSKeyValueObservation?
  @ObservationIgnored private var timer: Timer?
  @ObservationIgnored private var dimTimer: Timer?
  @ObservationIgnored let skyService = Sky(fetcher: WebFetcher(), file: Sky.standardFile)
  @ObservationIgnored private var isAskingSky = false
  // Until start() has loaded the rotation and the choices, a Focus change waits (FocusFilter).
  @ObservationIgnored private var isStarted = false
  private struct FocusChange { let room: String? }
  @ObservationIgnored private var pendingFocus: FocusChange?
  // The pending auto-clear of the status line; a newer message cancels it.
  @ObservationIgnored private var messageClear: Task<Void, Never>?

  var current: Wallpaper? { wallpapers.first { $0.id == state.currentID } }

  var isDark: Bool { NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

  var followMode: FollowMode {
    defaults.string(forKey: Key.followMode).flatMap(FollowMode.init) ?? .appearance
  }

  // The dynamic file once it is built; until then the plain image for the current appearance.
  var currentImageURL: URL? { current.map(imageURL) }

  private func imageURL(_ wallpaper: Wallpaper) -> URL {
    dynamicFiles.existing(for: wallpaper, preferred: followMode) ?? plainImageURL(wallpaper)
  }

  // The still image for the current appearance: the dark one only where there is one.
  private func plainImageURL(_ wallpaper: Wallpaper) -> URL {
    library.url(of: wallpaper, prefersDark: isDark)
  }

  // Stored so the menu and the window redraw when it changes.
  private(set) var differentPerScreen = UserDefaults.standard.bool(forKey: Key.differentPerScreen)

  func setDifferentPerScreen(_ enabled: Bool) {
    differentPerScreen = enabled
    defaults.set(enabled, forKey: Key.differentPerScreen)
    apply()
  }

  // Slow Drift: the art creeps in and across (MovingDesktop).
  private(set) var slowDrift = UserDefaults.standard.bool(forKey: Key.slowDrift)

  // Night dimming and weather-aware pictures (AppModel+Sky); both on by default.
  private(set) var dimsAtNight = UserDefaults.standard.object(forKey: Key.dimAtNight) as? Bool ?? true
  private(set) var followsWeather = UserDefaults.standard.object(forKey: Key.followWeather) as? Bool ?? true

  func setDimsAtNight(_ enabled: Bool) {
    dimsAtNight = enabled
    defaults.set(enabled, forKey: Key.dimAtNight)
    updateNightDim()
    if enabled { refreshSky() }
  }

  func setFollowsWeather(_ enabled: Bool) {
    followsWeather = enabled
    defaults.set(enabled, forKey: Key.followWeather)
    // Starting again: the weather now counts as new.
    lastWeatherMood = nil
    if enabled { refreshSky() }
  }

  // The weather Tenebra last acted on (or saw while not following it).
  var lastWeatherMood: String? {
    get { defaults.string(forKey: Key.lastWeatherMood) }
    set { defaults.set(newValue, forKey: Key.lastWeatherMood) }
  }

  // Moving wallpaper holds still on battery unless the owner says otherwise. On by default.
  private(set) var pausesMotionOnBattery = UserDefaults.standard.object(forKey: Key.pauseOnBattery) as? Bool
    ?? PauseMonitor.pausesOnBatteryByDefault

  func setPausesMotionOnBattery(_ enabled: Bool) {
    pausesMotionOnBattery = enabled
    defaults.set(enabled, forKey: Key.pauseOnBattery)
    MovingDesktop.shared.pausesOnBattery = enabled
  }

  func setSlowDrift(_ enabled: Bool) {
    slowDrift = enabled
    defaults.set(enabled, forKey: Key.slowDrift)
    apply()
  }

  // The main screen shows the current wallpaper; with "Different Art on Each Screen" the others
  // show the next ones the rotation will deal, so each day every screen moves on together.
  private func screenWallpapers(screens: Int) -> [Wallpaper] {
    guard let current else { return [] }
    guard differentPerScreen, screens > 1 else { return Array(repeating: current, count: screens) }
    let byID = Dictionary(wallpapers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let upcoming = Self.upcomingIDs(after: current.id, bag: state.bag,
                                    pool: rotationPool(from: wallpapers.map(\.id)), count: screens - 1)
    return [current] + upcoming.compactMap { byID[$0] }
  }

  // The next ids the bag will deal, topped up from the pool, never repeating the current one.
  // Bag entries no longer in the pool (removed, or outside Favourites Only) are skipped, as
  // Rotation.advance skips them.
  static func upcomingIDs(after current: String, bag: [String], pool: [String], count: Int) -> [String] {
    let eligible = Set(pool)
    var picked: [String] = []
    for id in bag.filter(eligible.contains) + pool where id != current && !picked.contains(id) && picked.count < count {
      picked.append(id)
    }
    while picked.count < count { picked.append(picked.last ?? current) }
    return picked
  }

  // What the current wallpaper changes with, for the menu. Says nothing until the file is built.
  var currentBehaviour: String? {
    guard let current, let job = dynamicFiles.job(for: current, preferred: followMode) else { return nil }
    let mode = dynamicFiles.mode(for: current, preferred: followMode)
    if building == job.destination { return "getting ready to change with \(mode.phrase)…" }
    guard FileManager.default.fileExists(atPath: job.destination.path) else { return nil }
    return "changes with \(mode.phrase)"
  }

  // Who made the picture showing now, for art from the museums.
  var currentCredit: Credit? {
    current?.credits.map { isDark ? $0.dark : $0.light }
  }

  func canFollowSun(_ wallpaper: Wallpaper) -> Bool {
    dynamicFiles.mode(for: wallpaper, preferred: .sun) == .sun
  }

  var changesDaily: Bool { defaults.object(forKey: Key.changesDaily) as? Bool ?? true }

  // Registered with macOS, whether or not the owner has approved it yet.
  var opensAtLogin: Bool { [.enabled, .requiresApproval].contains(SMAppService.mainApp.status) }

  var loginNeedsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

  func start() {
    Migration.run()
    startNightDim()
    MovingDesktop.shared.pausesOnBattery = pausesMotionOnBattery
    loadState()
    choices = choicesStore.load()
    library.removeScratchFolders()
    ScanStore(fetcher: WebFetcher(), root: ScanStore.standardRoot).removeLeftovers()
    do {
      try FileManager.default.createDirectory(at: library.root, withIntermediateDirectories: true)
    } catch {
      log.error("Creating the library folder failed: \(error.localizedDescription, privacy: .public)")
      say("Tenebra can't create its library folder.")
    }
    registerForLoginOnce()
    observe()
    tick()
    // Every launch picks up scenes 24 Hour Wallpaper downloaded since.
    runImport(announce: .newScenesOnly)
    topUpArt()
    refreshNotes()
    refreshSky()
    isStarted = true
    // A Focus that changed while Tenebra was starting.
    if let pending = pendingFocus {
      pendingFocus = nil
      setFocusRoom(pending.room)
    }
  }

  // MARK: Rotation

  // Changes the picture when there is none yet or a new day has started; otherwise re-applies
  // the current one (a Space or appearance change may have left a screen out of date).
  func tick() {
    reload()
    guard !wallpapers.isEmpty else {
      // The last wallpaper went: nothing may keep playing from a folder now in the Trash.
      if MovingDesktop.shared.isShowing { MovingDesktop.shared.stop() }
      return
    }
    if current == nil || (changesDaily && Rotation.isDue(state, now: .now)) {
      if !hangArtOfTheDay() { advance() }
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

  func setFollowMode(_ mode: FollowMode) {
    defaults.set(mode.rawValue, forKey: Key.followMode)
    apply()
  }

  // `changing` is true when the wallpaper itself changed (Next, the daily change, Show on
  // Desktop): the screens whose picture changes cross-fade. Re-applies are instant.
  func apply(changing: Bool = false) {
    // The main screen first: NSScreen.screens[0] is the one with the menu bar.
    let screens = NSScreen.screens
    let shown = screenWallpapers(screens: screens.count)
    guard !shown.isEmpty else { return }
    // One dynamic file builds at a time; each finished build calls apply() again for the next.
    for wallpaper in shown { buildDynamicFileIfNeeded(for: wallpaper) }
    if let current { PlacardWriter.update(current, image: plainImageURL(current), credit: currentCredit) }
    let assignments = zip(screens, shown.map(imageURL)).map { ($0, $1) }
    let commit = { [weak self] in
      let failures = Desktop.apply(assignments)
      if failures > 0 {
        self?.say("macOS didn't set the picture on \(failures) screen\(failures == 1 ? "" : "s").")
      }
    }
    let moving = movingPictures(screens: screens, shown: shown)
    if moving.contains(where: { $0.picture != nil }) {
      // The moving-wallpaper window covers the desktop and dissolves by itself; the picture
      // underneath is set straight away.
      Crossfade.shared.cancel()
      commit()
      MovingDesktop.shared.show(moving)
    } else if MovingDesktop.shared.isShowing {
      leaveMovingDesktop(changing: changing, screens: screens, shown: shown, commit: commit)
    } else if changing, Crossfade.isWanted {
      let changed = Crossfade.changedScreens(current: screens.map { NSWorkspace.shared.desktopImageURL(for: $0) },
                                             target: assignments.map(\.1))
      Crossfade.shared.run(changed.map { (screens[$0], plainImageURL(shown[$0])) }, commit: commit)
    } else {
      Crossfade.shared.commitOrDefer(commit)
    }
  }

  // Back to still pictures after a video or a drift. A real change crossfades the new pictures in
  // over the moving window on every screen (it covers them all), which goes once covered; a
  // re-apply during that crossfade waits for it; otherwise the window fades back to the real
  // desktop picture by itself.
  private func leaveMovingDesktop(changing: Bool, screens: [NSScreen], shown: [Wallpaper], commit: @escaping () -> Void) {
    let commitAndStop = {
      commit()
      MovingDesktop.shared.stop(fadingOver: 0)
    }
    if changing, Crossfade.isWanted {
      Crossfade.shared.run(zip(screens, shown).map { ($0, plainImageURL($1)) }, commit: commitAndStop)
    } else if Crossfade.shared.isFadingIn {
      Crossfade.shared.commitOrDefer(commitAndStop)
    } else {
      MovingDesktop.shared.stop()
      commit()
    }
  }

  // Re-reads the library, so folders added or removed by hand are picked up without a relaunch.
  // Anything the owner removed stays out, even if its folder could not be moved to the Trash.
  func reload() {
    wallpapers = library.load().filter { !choices.removed.contains($0.id) }
  }

  // Clears the message only if it is the one the menu showed; one that arrived while the menu
  // was open stays for the next time it opens.
  func clearMessage(ifShown shown: String?) {
    if message == shown { message = nil }
  }

  // Shows a status line in the menu and the library window. It clears itself after a while, so
  // the window's header goes back to the library counts even if the menu is never opened.
  // Internal for the extensions (picks, videos).
  func say(_ text: String) {
    message = text
    messageClear?.cancel()
    messageClear = Task { [weak self] in
      try? await Task.sleep(for: .seconds(12))
      guard !Task.isCancelled else { return }
      self?.message = nil
    }
  }

  // The excluded wallpaper is dropped before the Favourites Only rule picks its set, so removing
  // the only favourite falls back to the whole library instead of to nothing.
  private func advance(excluding excluded: String? = nil) {
    let ids = rotationPool(from: wallpapers.map(\.id).filter { $0 != excluded })
    guard !ids.isEmpty else {
      // Nothing left to show: forget the current one rather than point at a removed file.
      if excluded != nil, state.currentID == excluded {
        state = RotationState()
        saveState()
        if MovingDesktop.shared.isShowing { MovingDesktop.shared.stop() }
      }
      return
    }
    if let room = focusPool(from: ids) {
      // A Focus room is a short visit: one of its pictures, while the daily cycle (bag and
      // known ids) is kept for when the Focus ends.
      let visit = Rotation.advance(RotationState(currentID: state.currentID), ids: room, now: .now)
      state.currentID = visit.currentID
      state.changedAt = visit.changedAt
    } else {
      state = Rotation.advance(state, ids: ids, now: .now)
    }
    saveState()
    apply(changing: true)
  }

  // MARK: Library window actions

  // Puts a wallpaper on the desktop now; the daily change counts from this moment.
  func show(_ id: String) {
    guard wallpapers.contains(where: { $0.id == id }) else { return }
    state.currentID = id
    state.changedAt = .now
    saveState()
    apply(changing: true)
  }

  func toggleFavourite(_ id: String) {
    guard wallpapers.contains(where: { $0.id == id }) else { return }
    choices = choices.togglingFavourite(id)
    choicesStore.save(choices)
  }

  // One sky request at a time (AppModel+Sky).
  func beginAskingSky() -> Bool {
    guard !isAskingSky else { return false }
    isAskingSky = true
    return true
  }

  func endAskingSky() {
    isAskingSky = false
  }

  func scheduleNightDim() {
    dimTimer?.invalidate()
    dimTimer = Timer.scheduledTimer(withTimeInterval: NightCurve.step, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.updateNightDim() }
    }
  }

  // MARK: Focus

  // The room a Focus switched to (FocusFilter), kept across launches until the Focus ends.
  var focusRoom: String? { defaults.string(forKey: Key.focusRoom) }

  // What the rotation may show: the Focus room's wallpapers while a Focus asks for one (when it
  // has any), then the Favourites Only rule.
  func rotationPool(from ids: [String]) -> [String] {
    Self.rotationPool(from: ids, wallpapers: wallpapers, choices: choices, focusRoom: focusRoom)
  }

  private func focusPool(from ids: [String]) -> [String]? {
    Self.focusPool(from: ids, wallpapers: wallpapers, choices: choices, focusRoom: focusRoom)
  }

  static func rotationPool(from ids: [String], wallpapers: [Wallpaper], choices: LibraryChoices, focusRoom: String?) -> [String] {
    focusPool(from: ids, wallpapers: wallpapers, choices: choices, focusRoom: focusRoom) ?? choices.rotationIDs(from: ids)
  }

  // The Focus room's wallpapers among `ids`, or nil when no Focus asks for a room (or it is empty).
  static func focusPool(from ids: [String], wallpapers: [Wallpaper], choices: LibraryChoices, focusRoom: String?) -> [String]? {
    guard let focusRoom else { return nil }
    let rooms = LibraryRooms.rooms(wallpapers.filter { ids.contains($0.id) }, favourites: choices.favourites)
    guard let room = rooms.first(where: { $0.name == focusRoom }), !room.wallpaperIDs.isEmpty else { return nil }
    return ids.filter(room.wallpaperIDs.contains)
  }

  // A Focus turning on shows the room straight away; turning off puts back what was showing.
  // Before start() has run (macOS can start Tenebra for a Focus), the change waits for it.
  func setFocusRoom(_ name: String?) {
    guard isStarted else {
      pendingFocus = FocusChange(room: name)
      return
    }
    guard name != focusRoom else { return }
    reload()
    if let name {
      if focusRoom == nil { defaults.set(state.currentID, forKey: Key.beforeFocus) }
      defaults.set(name, forKey: Key.focusRoom)
      next()
      say("Focus: \(name).")
    } else {
      defaults.removeObject(forKey: Key.focusRoom)
      let before = defaults.string(forKey: Key.beforeFocus)
      defaults.removeObject(forKey: Key.beforeFocus)
      if let before, wallpapers.contains(where: { $0.id == before }) { show(before) } else { next() }
    }
  }

  // The ids in the order the rotation will deal them next.
  var rotationOrder: [String] { state.bag }

  // One loop download at a time (AppModel+Videos); false when one is already running.
  func beginAddingVideos() -> Bool {
    guard !isAddingVideos else { return false }
    isAddingVideos = true
    return true
  }

  func endAddingVideos() {
    isAddingVideos = false
  }

  // Takes a painting off the removed lists, for when the owner chooses it again.
  func restore(_ id: String, artID: String) {
    choices = choices.restoring(id, artID: artID)
    choicesStore.save(choices)
  }

  func setFavouritesOnly(_ enabled: Bool) {
    choices.favouritesOnly = enabled
    choicesStore.save(choices)
  }

  // Removes a wallpaper for good: it goes to the Trash (so a slip can be undone from Finder),
  // the 24 Hour import never copies it back and the art search never fetches its paintings
  // again. A wallpaper on the desktop is replaced first, so the desktop never points at a file
  // that has gone.
  func remove(_ id: String) {
    // The id names its own folder exactly (folder(for:) would rename anything unsafe).
    guard let wallpaper = wallpapers.first(where: { $0.id == id }),
          library.folder(for: id).lastPathComponent == id
    else { return }
    choices = choices.removing(wallpaper)
    choicesStore.save(choices)
    if state.currentID == id {
      advance(excluding: id)
    }
    NSWorkspace.shared.recycle([library.folder(for: id)]) { [weak self] _, error in
      Task { @MainActor in
        if let error {
          self?.log.error("Moving a wallpaper to the Trash failed: \(error.localizedDescription, privacy: .public)")
        }
        self?.tick()
      }
    }
  }

  // MARK: Dynamic files

  // Builds the current wallpaper's dynamic file in the background, then puts it on the
  // desktop. The plain image stays up meanwhile, so the desktop is never blank. When the build
  // ends, apply() runs again for whatever is current by then, which starts the next build if
  // the wallpaper changed in the meantime.
  private func buildDynamicFileIfNeeded(for wallpaper: Wallpaper) {
    guard building == nil,
          let job = dynamicFiles.job(for: wallpaper, preferred: followMode),
          !FileManager.default.fileExists(atPath: job.destination.path),
          !failedBuilds.contains(job.destination)
    else { return }
    building = job.destination
    let files = dynamicFiles
    Task {
      let outcome = await Task.detached(priority: .utility) {
        Result {
          try DynamicHEIC.write(frames: job.frames, kind: job.kind, to: job.destination)
          files.removeStale(keeping: job)
        }
      }.value
      building = nil
      // A wallpaper removed while its file was being built is gone; that is not a failure.
      if case let .failure(error) = outcome, wallpapers.contains(where: { $0.id == wallpaper.id }) {
        failedBuilds.insert(job.destination)
        log.error("Building \(job.destination.lastPathComponent, privacy: .public) for \(wallpaper.id, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        say("Couldn't prepare \(wallpaper.title); showing the plain image.")
      }
      apply()
    }
  }

  // MARK: Art

  // Paintings, for the art search's limit.
  var artCount: Int { wallpapers.filter(\.isArtwork).count }

  var videoCount: Int { wallpapers.filter(\.isVideo).count }

  var canAddArt: Bool { !isFindingArt && artCount < ArtSchedule.maximum }

  func addArtNow() {
    findArt(announce: true)
  }

  private func topUpArt() {
    guard ArtSchedule.shouldTopUp(
      artCount: artCount,
      lastRun: defaults.object(forKey: Key.lastArtRun) as? Date,
      lastAttempt: defaults.object(forKey: Key.lastArtAttempt) as? Date,
      now: .now)
    else { return }
    findArt(announce: false)
  }

  // Only a run that reached the sources counts: it starts the 6 hour wait and moves on to the
  // next collection. A run without network leaves both; the next try waits 15 minutes.
  private func findArt(announce: Bool) {
    guard canAddArt else { return }
    isFindingArt = true
    defaults.set(Date.now, forKey: Key.lastArtAttempt)
    if announce { say("Looking for art…") }
    let ledger = ArtLedger.standard
    let collection = ledger.nextCollection(from: ArtCollection.all)
    let discovery = ArtDiscovery(fetcher: WebFetcher(), library: library, ledger: ledger, screen: Self.largestScreen(),
                                 blocked: choices.removedArt, canvasAspect: Self.widestAspect())
    let perRun = collection.kind == .portraits ? ArtSchedule.portraitsPerRun : ArtSchedule.pairsPerRun
    // Never past the library maximum, however many a run could add.
    let limit = min(perRun, ArtSchedule.maximum - artCount)
    Task {
      let outcome = await Task.detached(priority: .utility) {
        await discovery.run(collection: collection, pairs: limit)
      }.value
      isFindingArt = false
      if outcome.reachedSources {
        defaults.set(Date.now, forKey: Key.lastArtRun)
        ledger.advanceCollection(count: ArtCollection.all.count)
      }
      if outcome.added > 0 {
        say("Added \(outcome.added) \(outcome.added == 1 ? "artwork" : "artworks") from \(outcome.collection)")
      } else if announce {
        say(outcome.reachedSources
          ? "No new art in \(outcome.collection) this time"
          : "Couldn't reach the museums. Check the connection and try again.")
      }
      tick()
      refreshNotes()
    }
  }

  // Looks up stories and artist birthdays for art that hasn't been checked yet. One job at a
  // time, and never while an art search is writing to the library.
  func refreshNotes() {
    guard !isUpdatingNotes, !isFindingArt else { return }
    isUpdatingNotes = true
    let updater = ArtNotesUpdater(notes: ArtNotes(fetcher: WebFetcher()), library: library)
    Task {
      let updated = await Task.detached(priority: .utility) { await updater.run() }.value
      isUpdatingNotes = false
      if updated > 0 { reload() }
    }
  }

  // On an artist's birthday, one of their paintings goes up instead of the next in rotation,
  // chosen from what the rotation may show (Favourites Only applies).
  private func hangArtOfTheDay() -> Bool {
    let today = Calendar.current.dateComponents([.month, .day], from: .now)
    let eligible = Set(rotationPool(from: wallpapers.map(\.id)))
    guard let month = today.month, let day = today.day,
          let pick = ArtOfTheDay.pick(wallpapers.filter { eligible.contains($0.id) }, excluding: state.currentID,
                                      month: month, day: day)
    else { return false }
    // Shown today, so the bag doesn't deal it again soon.
    state.bag.removeAll { $0 == pick.wallpaperID }
    state.currentID = pick.wallpaperID
    state.changedAt = .now
    saveState()
    apply(changing: true)
    say("Today is \(pick.artist)'s birthday (born \(pick.bornYear)).")
    return true
  }

  // The widest screen shape, for composed portraits (so no screen crops the painting itself).
  static func widestAspect() -> Double {
    NSScreen.screens.map { $0.frame.width / max(1, $0.frame.height) }.max() ?? 16.0 / 9.0
  }

  // What moves on each screen: a video loop always; with Slow Drift, a still picture. A scene
  // following the sun gets nil: the drift window can only show one still, so that screen keeps
  // its real, sun-following desktop picture instead.
  private func movingPictures(screens: [NSScreen], shown: [Wallpaper]) -> [(screen: NSScreen, picture: MovingPicture?)] {
    zip(screens, shown).map { screen, wallpaper in
      if let video = wallpaper.video { return (screen, .video(library.url(of: wallpaper, path: video))) }
      guard slowDrift, dynamicFiles.mode(for: wallpaper, preferred: followMode) != .sun else { return (screen, nil) }
      return (screen, .drift(plainImageURL(wallpaper)))
    }
  }

  // Each screen's size in pixels, the largest width and height across them.
  static func largestScreen() -> CGSize {
    NSScreen.screens.reduce(CGSize(width: 1, height: 1)) { size, screen in
      let scale = screen.backingScaleFactor
      return CGSize(width: max(size.width, screen.frame.width * scale),
                    height: max(size.height, screen.frame.height * scale))
    }
  }

  // MARK: Import

  enum ImportAnnouncement { case everything, newScenesOnly }

  func importSundialScenes() {
    runImport(announce: .everything)
  }

  // The launch import stays quiet unless it brought in new scenes, so a scene that keeps
  // failing does not show a message on every launch.
  private func runImport(announce: ImportAnnouncement) {
    guard !isImporting else { return }
    isImporting = true
    if announce == .everything { say("Importing \(SundialImporter.sourceName) scenes…") }
    let importer = SundialImporter(
      scenesFolder: SundialImporter.defaultScenesFolder, library: library, removed: choices.removed)
    Task {
      let result = await Task.detached(priority: .utility) { importer.importAll() }.value
      isImporting = false
      if announce == .everything || result.imported > 0 {
        say(result.text)
      }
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
      say("macOS didn't change the login item. Use System Settings > General > Login Items.")
      return false
    }
    // macOS can accept the item but hold it until the owner approves it in System Settings.
    if enabled, loginNeedsApproval {
      say("Approve Tenebra in System Settings > General > Login Items.")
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
    let check: @Sendable (Notification) -> Void = { [weak self] _ in
      Task { @MainActor in
        self?.tick()
        self?.topUpArt()
        self?.refreshSky()
      }
    }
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
      Task { @MainActor in
        self?.tick()
        self?.refreshSky()
      }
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
