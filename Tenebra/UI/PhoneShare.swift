import Foundation

// Phone versions of library pieces, made off the main thread and kept in a temporary folder
// so the share menu has a file to hand to AirDrop.
enum PhoneShare {
  static func file(for wallpaper: Wallpaper, dark: Bool, library: WallpaperLibrary) async -> URL? {
    let source = library.url(of: wallpaper, prefersDark: dark)
    let keepWhole = wallpaper.keepsWholeOnPhone
    // The source's modification time is in the name, so a re-made image never shares a stale copy.
    let modified = (try? source.resourceValues(forKeys: [.contentModificationDateKey]))?
      .contentModificationDate.map { Int($0.timeIntervalSince1970) } ?? 0
    let prefix = "\(wallpaper.id)-\(dark && wallpaper.hasDarkVersion ? "dark" : "light")-"
    let name = "\(prefix)\(modified)-iPhone.jpg"
    return await Task.detached(priority: .userInitiated) { () -> URL? in
      let folder = FileManager.default.temporaryDirectory.appending(path: "Tenebra iPhone", directoryHint: .isDirectory)
      let destination = folder.appending(path: name)
      if FileManager.default.fileExists(atPath: destination.path) { return destination }
      guard let data = PhoneComposer.compose(source, keepWhole: keepWhole) else { return nil }
      try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      // Copies made from an older version of the same image are no longer needed.
      let stale = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        .filter { $0.hasPrefix(prefix) && $0 != name && $0.dropFirst(prefix.count).first?.isNumber == true }
      for file in stale { try? FileManager.default.removeItem(at: folder.appending(path: file)) }
      return (try? data.write(to: destination, options: .atomic)) == nil ? nil : destination
    }.value
  }
}
