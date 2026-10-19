import Foundation

// Phone versions of library pieces, made off the main thread and kept in a temporary folder
// so the share menu has a file to hand to AirDrop.
enum PhoneShare {
  static func file(for wallpaper: Wallpaper, dark: Bool, library: WallpaperLibrary) async -> URL? {
    let source = library.url(of: wallpaper, prefersDark: dark)
    let keepWhole = wallpaper.keepsWholeOnPhone
    let name = "\(wallpaper.id)-\(dark && wallpaper.hasDarkVersion ? "dark" : "light")-iPhone.jpg"
    return await Task.detached(priority: .userInitiated) { () -> URL? in
      let folder = FileManager.default.temporaryDirectory.appending(path: "Tenebra iPhone", directoryHint: .isDirectory)
      let destination = folder.appending(path: name)
      if FileManager.default.fileExists(atPath: destination.path) { return destination }
      guard let data = PhoneComposer.compose(source, keepWhole: keepWhole) else { return nil }
      try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      return (try? data.write(to: destination, options: .atomic)) == nil ? nil : destination
    }.value
  }
}
