import CryptoKit
import Foundation

// What the desktop follows for wallpapers that have more than one picture.
enum FollowMode: String, CaseIterable, Sendable {
  case appearance
  case sun

  var title: String {
    switch self {
    case .appearance: "Light and Dark Mode"
    case .sun: "The Sun"
    }
  }

  // For the menu: "changes with <phrase>".
  var phrase: String {
    switch self {
    case .appearance: "light and dark mode"
    case .sun: "the sun"
    }
  }
}

// Plans the dynamic HEIC for a wallpaper: which frames go in it and where it lives. Building
// happens in AppModel, in the background, since a full day of 5K frames takes a few seconds.
//
// The file name carries a fingerprint of everything the file is built from (format version,
// frames, metadata), so any change to the wallpaper or to Easel's sun positions gives a new
// name and a fresh build, and the desktop never keeps a stale file.
struct DynamicFiles: Sendable {
  // Bump when the encoding or SolarPlan changes, so every wallpaper is rebuilt once.
  static let formatVersion = 1
  private static let filePrefix = "dynamic-"

  let library: WallpaperLibrary

  struct Job: Equatable, Sendable {
    let mode: FollowMode
    let frames: [URL]
    let kind: DynamicHEIC.Kind
    let destination: URL
  }

  // Sun mode only for wallpapers with a full day of frames; the rest follow light and dark mode.
  func mode(for wallpaper: Wallpaper, preferred: FollowMode) -> FollowMode {
    preferred == .sun && solarPlan(for: wallpaper) != nil ? .sun : .appearance
  }

  // The built file, if it is there; until then the desktop uses the plain light or dark image.
  func existing(for wallpaper: Wallpaper, preferred: FollowMode) -> URL? {
    guard let job = job(for: wallpaper, preferred: preferred),
          FileManager.default.fileExists(atPath: job.destination.path)
    else { return nil }
    return job.destination
  }

  // Nil when there is nothing to build: a single image needs no dynamic file.
  func job(for wallpaper: Wallpaper, preferred: FollowMode) -> Job? {
    let mode = mode(for: wallpaper, preferred: preferred)
    let frames: [URL]
    let kind: DynamicHEIC.Kind
    switch mode {
    case .appearance:
      guard wallpaper.hasDarkVersion else { return nil }
      frames = [library.url(of: wallpaper, dark: false), library.url(of: wallpaper, dark: true)]
      kind = .appearance
    case .sun:
      guard let plan = solarPlan(for: wallpaper) else { return nil }
      frames = plan.paths.map { library.url(of: wallpaper, path: $0) }
      kind = .solar(positions: plan.positions, light: plan.light, dark: plan.dark)
    }
    let name = "\(Self.filePrefix)\(mode.rawValue)-\(Self.fingerprint(frames: frames, kind: kind)).heic"
    return Job(mode: mode, frames: frames, kind: kind, destination: library.url(of: wallpaper, path: name))
  }

  // Removes this wallpaper's older files for the same mode once a new one is built.
  func removeStale(keeping job: Job) {
    let folder = job.destination.deletingLastPathComponent()
    let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    for file in files
    where file.hasPrefix("\(Self.filePrefix)\(job.mode.rawValue)") && file != job.destination.lastPathComponent {
      try? FileManager.default.removeItem(at: folder.appending(path: file))
    }
  }

  private func solarPlan(for wallpaper: Wallpaper) -> SolarPlan.Plan? {
    wallpaper.frames.flatMap { SolarPlan.make(frames: $0, light: wallpaper.light, dark: wallpaper.dark) }
  }

  static func fingerprint(frames: [URL], kind: DynamicHEIC.Kind) -> String {
    var hasher = SHA256()
    hasher.update(data: Data("v\(formatVersion)".utf8))
    for frame in frames { hasher.update(data: Data(frame.path.utf8)) }
    hasher.update(data: (try? DynamicHEIC.metadataPlist(for: kind)) ?? Data())
    return hasher.finalize().prefix(6).map { String(format: "%02x", $0) }.joined()
  }
}
