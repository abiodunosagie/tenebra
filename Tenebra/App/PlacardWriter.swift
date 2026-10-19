import Foundation
import os
import WidgetKit

// Keeps the desktop widget's placard in step with the picture on the desktop: the label text
// and a small copy of the picture, in the container the app shares with the widget.
@MainActor
enum PlacardWriter {
  // A small picture is all a widget shows; it stays a few hundred kilobytes.
  static let imageSize = CGSize(width: 640, height: 640)
  private static var written: String?

  static func update(_ wallpaper: Wallpaper, image: URL, credit: Credit?) {
    let key = "\(wallpaper.id)|\(image.path)"
    guard key != written, let folder = Placard.folder else { return }
    written = key
    let placard = Placard(
      wallpaperID: wallpaper.id,
      title: credit?.displayTitle ?? wallpaper.title,
      byline: credit?.byline ?? "",
      // Art hangs in a room (its collection); scenes and own videos say where they came from.
      room: credit != nil ? wallpaper.title : wallpaper.source)
    Task {
      let saved = await Task.detached(priority: .utility) { () -> Bool in
        do {
          try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
          if let small = DesktopImage.decode(image, filling: imageSize), let jpeg = PhoneComposer.jpeg(small) {
            try jpeg.write(to: folder.appending(path: Placard.image), options: .atomic)
          }
          try JSONEncoder().encode(placard).write(to: folder.appending(path: Placard.file), options: .atomic)
          return true
        } catch {
          Logger.app.error("Writing the widget placard failed: \(error.localizedDescription, privacy: .public)")
          return false
        }
      }.value
      if saved { WidgetCenter.shared.reloadAllTimelines() } else { written = nil }
    }
  }
}
