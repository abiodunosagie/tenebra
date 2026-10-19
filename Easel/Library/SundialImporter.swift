import Foundation
import os

// Imports the scenes 24 Hour Wallpaper has downloaded. A scene is a folder named
// `<name>.sundialScene` holding `images/<width>x<height>/{day,night,sunrise,sunset}_<n>.heic`.
// The whole scene is copied (APFS clones it, so it costs almost no disk space) so it survives
// 24 Hour Wallpaper being removed, and every frame stays available for a later sun-following mode.
struct SundialImporter: Sendable {
  static var defaultScenesFolder: URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appending(path: "Library/Application Support/24 Hour Wallpaper/Scenes", directoryHint: .isDirectory)
  }

  static let sourceName = "24 Hour Wallpaper"
  private static let sceneExtension = "sundialScene"
  private static let idPrefix = "sundial-"
  private static let log = Logger(subsystem: "com.abiodunosagie.Easel", category: "Import")
  private static let frameExtension = ".heic"
  // Trailing words in scene names that are 24 Hour Wallpaper labels, not part of the place name.
  private static let nameLabels: Set<String> = ["24h", "mix"]

  let scenesFolder: URL
  let library: WallpaperLibrary

  struct ImportSummary: Equatable, Sendable {
    var imported = 0
    var skipped = 0
    var failed = 0

    // The status line shown in the menu after an import.
    var text: String {
      if self == ImportSummary() { return "No \(SundialImporter.sourceName) scenes found" }
      if imported == 0, failed == 0 { return "All \(skipped) scenes already in library" }
      var parts = ["Imported \(imported) scene\(imported == 1 ? "" : "s")"]
      if skipped > 0 { parts.append("\(skipped) already in library") }
      if failed > 0 { parts.append("\(failed) failed") }
      return parts.joined(separator: ", ")
    }
  }

  enum ImportError: Error { case noFrames }

  func importAll() -> ImportSummary {
    var result = ImportSummary()
    let scenes = (try? FileManager.default.contentsOfDirectory(
      at: scenesFolder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
    for scene in scenes where scene.pathExtension == Self.sceneExtension {
      let id = Self.idPrefix + scene.deletingPathExtension().lastPathComponent
      if library.contains(id) {
        result.skipped += 1
        continue
      }
      // A folder without meta.json is left over from an interrupted import; start it over.
      try? FileManager.default.removeItem(at: library.folder(for: id))
      do {
        try importScene(scene, id: id)
        result.imported += 1
      } catch {
        try? FileManager.default.removeItem(at: library.folder(for: id))
        Self.log.error("Importing \(scene.lastPathComponent, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        result.failed += 1
      }
    }
    return result
  }

  private func importScene(_ scene: URL, id: String) throws {
    let images = scene.appending(path: "images", directoryHint: .isDirectory)
    let sizes = try FileManager.default.contentsOfDirectory(atPath: images.path)
    guard let size = Self.largestSize(sizes) else { throw ImportError.noFrames }
    let frames = try FileManager.default.contentsOfDirectory(atPath: images.appending(path: size).path)
    guard let pick = Self.pickFrames(frames) else { throw ImportError.noFrames }

    let folder = library.folder(for: id)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: scene, to: folder.appending(path: scene.lastPathComponent))

    let base = "\(scene.lastPathComponent)/images/\(size)/"
    try library.writeMeta(Wallpaper(
      id: id,
      title: Self.title(fromSceneName: scene.deletingPathExtension().lastPathComponent),
      source: Self.sourceName,
      light: base + pick.light,
      dark: base + pick.dark
    ))
  }

  // "5120x2880" style folder names; the one with the most pixels wins.
  static func largestSize(_ names: [String]) -> String? {
    names
      .compactMap { name -> (String, Int)? in
        let parts = name.split(separator: "x")
        guard parts.count == 2, let width = Int(parts[0]), let height = Int(parts[1]) else { return nil }
        return (name, width * height)
      }
      .max { $0.1 < $1.1 }?
      .0
  }

  // Light mode gets the middle daytime frame (full daylight, away from sunrise and sunset) and
  // dark mode the middle night frame. A scene with no night frames uses its light frame for both.
  static func pickFrames(_ files: [String]) -> (light: String, dark: String)? {
    func middle(_ phase: String) -> String? {
      let prefix = phase + "_"
      let numbered = files.compactMap { file -> (String, Int)? in
        guard file.hasPrefix(prefix), file.hasSuffix(frameExtension),
              let n = Int(file.dropFirst(prefix.count).dropLast(frameExtension.count))
        else { return nil }
        return (file, n)
      }
      .sorted { $0.1 < $1.1 }
      guard !numbered.isEmpty else { return nil }
      return numbered[(numbered.count - 1) / 2].0
    }
    guard let light = middle("day") ?? middle("sunset") ?? middle("sunrise") else { return nil }
    return (light, middle("night") ?? light)
  }

  // "utah_canyonlands_green-river-overlook_24h" -> "Utah Canyonlands Green River Overlook".
  // A name that is nothing but labels falls back to the raw name rather than an empty title.
  static func title(fromSceneName name: String) -> String {
    var words = name.split(whereSeparator: { $0 == "_" || $0 == "-" }).map(String.init)
    if let last = words.last, nameLabels.contains(last.lowercased()) { words.removeLast() }
    if let last = words.last, Int(last) != nil { words.removeLast() }
    guard !words.isEmpty else { return name }
    return words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
  }
}
