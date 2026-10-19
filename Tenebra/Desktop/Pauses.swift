import AppKit
import IOKit.ps
import os

// Why moving wallpaper (the slow drift, video loops) holds still: anything that means nobody is
// looking, or the Mac would rather save power or motion.
enum PauseReason: String, CaseIterable, Sendable {
  case reduceMotion
  case battery
  case lowPower
  case locked
  case asleep
}

// Watches every pause reason that applies to all screens and calls `onChange` when the set
// changes. (A screen covered by other windows pauses on its own: see DesktopStage.)
@MainActor
final class PauseMonitor {
  private(set) var reasons: Set<PauseReason> = []
  var onChange: (() -> Void)?

  // For checking the motion on a Mac that is unplugged: launching with `--ignore-battery`
  // keeps it moving. A launch argument only, never saved.
  private static let ignoresBattery = ProcessInfo.processInfo.arguments.contains("--ignore-battery")

  private var observers: [(NotificationCenter, NSObjectProtocol)] = []
  private var powerSource: CFRunLoopSource?
  private var locked = false
  // Another user's session is on screen (fast user switching).
  private var switchedAway = false
  // The Mac sleeping, and the displays sleeping, end separately (a dark wake leaves them off).
  private var systemAsleep = false
  private var displaysAsleep = false

  var isWatching: Bool { !observers.isEmpty }

  static func reasons(reduceMotion: Bool, onBattery: Bool, lowPower: Bool, locked: Bool, asleep: Bool) -> Set<PauseReason> {
    var reasons: Set<PauseReason> = []
    if reduceMotion { reasons.insert(.reduceMotion) }
    if onBattery { reasons.insert(.battery) }
    if lowPower { reasons.insert(.lowPower) }
    if locked { reasons.insert(.locked) }
    if asleep { reasons.insert(.asleep) }
    return reasons
  }

  func start() {
    guard !isWatching else { return }
    let workspace = NSWorkspace.shared.notificationCenter
    let distributed = DistributedNotificationCenter.default()
    // The screen lock (Control-Command-Q, the screen saver's lock).
    watch(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.locked = true }
    watch(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.locked = false }
    watch(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.switchedAway = true }
    watch(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.switchedAway = false }
    watch(workspace, NSWorkspace.willSleepNotification) { $0.systemAsleep = true }
    watch(workspace, NSWorkspace.didWakeNotification) { $0.systemAsleep = false }
    watch(workspace, NSWorkspace.screensDidSleepNotification) { $0.displaysAsleep = true }
    watch(workspace, NSWorkspace.screensDidWakeNotification) { $0.displaysAsleep = false }
    // These only need the state read again.
    watch(workspace, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
    watch(NotificationCenter.default, .NSProcessInfoPowerStateDidChange)
    // Plugging in or unplugging the charger. The monitor lives as long as the app (it belongs
    // to a singleton), and stop() removes the source, so the unretained pointer stays valid.
    let context = Unmanaged.passUnretained(self).toOpaque()
    if let source = IOPSNotificationCreateRunLoopSource({ context in
      guard let context else { return }
      let monitor = Unmanaged<PauseMonitor>.fromOpaque(context).takeUnretainedValue()
      MainActor.assumeIsolated { monitor.refresh() }
    }, context)?.takeRetainedValue() {
      CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
      powerSource = source
    }
    refresh()
  }

  func stop() {
    for (center, observer) in observers { center.removeObserver(observer) }
    observers = []
    if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .commonModes) }
    powerSource = nil
    locked = false
    switchedAway = false
    systemAsleep = false
    displaysAsleep = false
    reasons = []
  }

  private func watch(_ center: NotificationCenter, _ name: Notification.Name,
                     _ update: @escaping @MainActor (PauseMonitor) -> Void = { _ in }) {
    let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        update(self)
        self.refresh()
      }
    }
    observers.append((center, observer))
  }

  private func refresh() {
    let now = Self.reasons(
      reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
      onBattery: Self.onBattery() && !Self.ignoresBattery,
      lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
      locked: locked || switchedAway,
      asleep: systemAsleep || displaysAsleep)
    guard now != reasons else { return }
    reasons = now
    Logger.app.notice("Moving wallpaper pauses: \(now.map(\.rawValue).sorted().joined(separator: ", "), privacy: .public)")
    onChange?()
  }

  private static func onBattery() -> Bool {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue()
    else { return false }
    return (type as String) == kIOPMBatteryPowerKey
  }
}
