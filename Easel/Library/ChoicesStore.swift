import Foundation
import os

struct ChoicesStore: Sendable {
  let file: URL

  static var standard: ChoicesStore {
    ChoicesStore(file: WallpaperLibrary.standard.root.deletingLastPathComponent().appending(path: "choices.json"))
  }

  func load() -> LibraryChoices {
    guard let data = try? Data(contentsOf: file) else { return LibraryChoices() }
    do {
      return try JSONDecoder().decode(LibraryChoices.self, from: data)
    } catch {
      Logger.app.error("Library choices unreadable, starting fresh: \(error.localizedDescription, privacy: .public)")
      return LibraryChoices()
    }
  }

  func save(_ choices: LibraryChoices) {
    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      try encoder.encode(choices).write(to: file, options: .atomic)
    } catch {
      Logger.app.error("Saving library choices failed: \(error.localizedDescription, privacy: .public)")
    }
  }
}
