import Foundation
import os
import WidgetKit

// Keeps the desktop widget's placard in step with the picture on the desktop: the label text
// and a small copy of the picture, in the container the app shares with the widget. Writes run
// one after another, so a quick change can't be overtaken by the one before it.
@MainActor
enum PlacardWriter {
  // A small picture is all a widget shows; it stays a few hundred kilobytes.
  nonisolated static let imageSize = CGSize(width: 640, height: 640)
  private static var written: String?
  private static var lastWrite: Task<Void, Never>?
  // A missing shared folder is a signing problem that never clears, so it is logged once.
  private static var reportedNoFolder = false

  static func update(_ wallpaper: Wallpaper, image: URL, credit: Credit?) {
    let key = "\(wallpaper.id)|\(image.path)"
    guard key != written else { return }
    guard let folder = Placard.folder else {
      guard !reportedNoFolder else { return }
      reportedNoFolder = true
      Logger.app.error("The widget's shared folder isn't available; check the app group entitlement")
      return
    }
    written = key
    let placard = Placard(
      wallpaperID: wallpaper.id,
      title: credit?.displayTitle ?? wallpaper.title,
      byline: credit?.byline ?? "",
      // Art hangs in a room (its collection); scenes and own videos say where they came from.
      room: credit != nil ? wallpaper.title : wallpaper.source)
    let previous = lastWrite
    lastWrite = Task {
      await previous?.value
      let saved = await Task.detached(priority: .utility) { write(placard, image: image, to: folder) }.value
      if saved {
        // Private: a video of the owner's own carries its file name in its id.
        Logger.app.notice("Widget placard written for \(placard.wallpaperID, privacy: .private)")
        WidgetCenter.shared.reloadAllTimelines()
      } else if written == key {
        written = nil
      }
    }
  }

  // The picture first, then the label; a picture that can't be read leaves no old one behind.
  nonisolated private static func write(_ placard: Placard, image: URL, to folder: URL) -> Bool {
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let imageFile = folder.appending(path: Placard.image)
      if let small = DesktopImage.decode(image, filling: imageSize), let jpeg = PhoneComposer.jpeg(small) {
        try jpeg.write(to: imageFile, options: .atomic)
      } else {
        try? FileManager.default.removeItem(at: imageFile)
      }
      try JSONEncoder().encode(placard).write(to: folder.appending(path: Placard.file), options: .atomic)
      return true
    } catch {
      Logger.app.error("Writing the widget placard failed: \(error.localizedDescription, privacy: .public)")
      return false
    }
  }
}
