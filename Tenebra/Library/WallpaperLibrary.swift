import Foundation

// The on-disk library: one folder per wallpaper under Application Support/Tenebra/Library, each
// holding a meta.json and its images. Folders without a readable meta.json, or whose images are
// gone, are skipped, so a folder deleted or half-copied by hand never reaches the desktop.
struct WallpaperLibrary: Sendable {
  static let metaFile = "meta.json"

  let root: URL

  static var standard: WallpaperLibrary {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return WallpaperLibrary(root: support.appending(path: "Tenebra/Library", directoryHint: .isDirectory))
  }

  // Always a direct child of the library: an id can never name a path outside it.
  func folder(for id: String) -> URL {
    let name = id == "." || id == ".." || id.isEmpty ? "_" : id.replacingOccurrences(of: "/", with: "_")
    return root.appending(path: name, directoryHint: .isDirectory)
  }

  // Only a readable meta.json counts; a damaged one is treated as missing so it gets re-imported.
  func contains(_ id: String) -> Bool {
    wallpaper(id: id) != nil
  }

  // Sorted by id so the order is stable between launches.
  func load() -> [Wallpaper] {
    let folders = (try? FileManager.default.contentsOfDirectory(
      at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
    return folders
      .compactMap { folder -> Wallpaper? in
        guard var wallpaper = wallpaper(id: folder.lastPathComponent),
              [false, true].allSatisfy({ imageIsUsable(url(of: wallpaper, dark: $0), in: folder) })
        else { return nil }
        // A frame list with any missing or out-of-folder frame is dropped as a whole; the
        // wallpaper still works, it just can't follow the sun.
        if let frames = wallpaper.frames,
           !frames.allSatisfy({ imageIsUsable(url(of: wallpaper, path: $0.path), in: folder) }) {
          wallpaper.frames = nil
        }
        // The same for a video: only Tenebra's own file names (they go into the page WebKit
        // plays), and the file must be there. Otherwise the poster shows as a still picture.
        if let video = wallpaper.video,
           !OwnVideo.videoFiles.contains(video) || !imageIsUsable(url(of: wallpaper, path: video), in: folder) {
          wallpaper.video = nil
        }
        return wallpaper
      }
      .sorted { $0.id < $1.id }
  }

  // The wallpaper described by a folder's meta.json, if it is readable and names that folder.
  func wallpaper(id: String) -> Wallpaper? {
    guard let data = try? Data(contentsOf: folder(for: id).appending(path: Self.metaFile)),
          let wallpaper = try? JSONDecoder().decode(Wallpaper.self, from: data),
          wallpaper.id == id
    else { return nil }
    return wallpaper
  }

  // A file inside a wallpaper's folder, resolved the same way as its images.
  func url(of wallpaper: Wallpaper, path: String) -> URL {
    folder(for: wallpaper.id).appending(path: path)
  }

  // An image must exist and stay inside its wallpaper's folder once "../" and symlinks are
  // resolved, so a hand-edited meta.json can't point the desktop at an arbitrary file.
  private func imageIsUsable(_ file: URL, in folder: URL) -> Bool {
    let resolved = file.resolvingSymlinksInPath().path
    return resolved.hasPrefix(folder.resolvingSymlinksInPath().path + "/")
      && FileManager.default.fileExists(atPath: resolved)
  }

  // The dark image when one exists and dark is wanted, otherwise the light one.
  func url(of wallpaper: Wallpaper, prefersDark: Bool) -> URL {
    url(of: wallpaper, dark: prefersDark && wallpaper.hasDarkVersion)
  }

  func url(of wallpaper: Wallpaper, dark: Bool) -> URL {
    url(of: wallpaper, path: dark ? wallpaper.dark : wallpaper.light)
  }

  // Tenebra was called Easel while it was built; scratch folders from then carry this prefix.
  private static let legacyScratchPrefix = ".easel-"
  private static let scratchPrefixes = [DynamicHEIC.scratchPrefix, legacyScratchPrefix]

  private static let metaEncoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return encoder
  }()

  private static func isScratch(_ name: String) -> Bool {
    scratchPrefixes.contains { name.hasPrefix($0) }
  }

  // Removes the scratch folders a dynamic file build or an art download leaves when Tenebra
  // quits part way (under either name): in the library itself and inside each wallpaper folder.
  func removeScratchFolders() {
    let folders = (try? FileManager.default.contentsOfDirectory(
      at: root, includingPropertiesForKeys: nil, options: [])) ?? []
    for folder in folders {
      if Self.isScratch(folder.lastPathComponent) {
        try? FileManager.default.removeItem(at: folder)
        continue
      }
      let items = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
      for item in items where Self.isScratch(item) {
        try? FileManager.default.removeItem(at: folder.appending(path: item))
      }
    }
  }

  // Writes a new wallpaper's files and meta.json into a scratch folder, then moves the folder into
  // place in one step, so the library never sees a half-written wallpaper.
  // `copies` are files copied in from disk (an owner's video), not read into memory.
  func install(_ wallpaper: Wallpaper, files: [String: Data], copies: [String: URL] = [:]) throws {
    let scratch = root.appending(path: "\(DynamicHEIC.scratchPrefix)\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    for (name, data) in files { try data.write(to: scratch.appending(path: name)) }
    for (name, source) in copies { try FileManager.default.copyItem(at: source, to: scratch.appending(path: name)) }
    try Self.metaEncoder.encode(wallpaper).write(to: scratch.appending(path: Self.metaFile))
    try FileManager.default.moveItem(at: scratch, to: folder(for: wallpaper.id))
  }

  // Writes meta.json last, so a half-copied folder never shows up in load().
  func writeMeta(_ wallpaper: Wallpaper) throws {
    try Self.metaEncoder.encode(wallpaper).write(to: folder(for: wallpaper.id).appending(path: Self.metaFile), options: .atomic)
  }
}
