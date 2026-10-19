import Foundation

// The on-disk library: one folder per wallpaper under Application Support/Easel/Library, each
// holding a meta.json and its images. Folders without a readable meta.json, or whose images are
// gone, are skipped, so a folder deleted or half-copied by hand never reaches the desktop.
struct WallpaperLibrary: Sendable {
  static let metaFile = "meta.json"

  let root: URL

  static var standard: WallpaperLibrary {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return WallpaperLibrary(root: support.appending(path: "Easel/Library", directoryHint: .isDirectory))
  }

  func folder(for id: String) -> URL {
    root.appending(path: id, directoryHint: .isDirectory)
  }

  func contains(_ id: String) -> Bool {
    FileManager.default.fileExists(atPath: folder(for: id).appending(path: Self.metaFile).path)
  }

  // Sorted by id so the order is stable between launches.
  func load() -> [Wallpaper] {
    let folders = (try? FileManager.default.contentsOfDirectory(
      at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
    let decoder = JSONDecoder()
    return folders
      .compactMap { folder -> Wallpaper? in
        guard let data = try? Data(contentsOf: folder.appending(path: Self.metaFile)),
              let wallpaper = try? decoder.decode(Wallpaper.self, from: data),
              wallpaper.id == folder.lastPathComponent,
              isInside(self.folder(for: wallpaper.id), url(of: wallpaper, dark: false)),
              isInside(self.folder(for: wallpaper.id), url(of: wallpaper, dark: true)),
              FileManager.default.fileExists(atPath: url(of: wallpaper, dark: false).path),
              FileManager.default.fileExists(atPath: url(of: wallpaper, dark: true).path)
        else { return nil }
        return wallpaper
      }
      .sorted { $0.id < $1.id }
  }

  // meta.json paths must stay inside the wallpaper's folder ("../" is rejected).
  private func isInside(_ folder: URL, _ file: URL) -> Bool {
    file.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path + "/")
  }

  func url(of wallpaper: Wallpaper, dark: Bool) -> URL {
    folder(for: wallpaper.id).appending(path: dark ? wallpaper.dark : wallpaper.light)
  }

  // Writes meta.json last, so a half-copied folder never shows up in load().
  func writeMeta(_ wallpaper: Wallpaper) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(wallpaper).write(to: folder(for: wallpaper.id).appending(path: Self.metaFile), options: .atomic)
  }
}
