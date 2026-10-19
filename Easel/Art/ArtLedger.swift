import Foundation
import os

// What Easel remembers between art runs: pieces it looked at and turned down (so their
// previews are never downloaded again) and which collection is next.
struct ArtLedger: Sendable {
  private static let log = Logger(subsystem: "com.abiodunosagie.Easel", category: "Art")

  struct State: Codable, Equatable, Sendable {
    var rejected: Set<String> = []
    var nextCollection = 0
  }

  let file: URL

  static var standard: ArtLedger {
    ArtLedger(file: WallpaperLibrary.standard.root.deletingLastPathComponent().appending(path: "art-ledger.json"))
  }

  func load() -> State {
    guard let data = try? Data(contentsOf: file) else { return State() }
    do {
      return try JSONDecoder().decode(State.self, from: data)
    } catch {
      Self.log.error("Art ledger unreadable, starting fresh: \(error.localizedDescription, privacy: .public)")
      return State()
    }
  }

  func save(_ state: State) {
    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys]
      try encoder.encode(state).write(to: file, options: .atomic)
    } catch {
      Self.log.error("Saving art ledger failed: \(error.localizedDescription, privacy: .public)")
    }
  }

  // The next collection in turn, advancing the ledger so runs cycle through all of them.
  func takeNextCollection(from collections: [ArtCollection]) -> ArtCollection {
    var state = load()
    let collection = collections[state.nextCollection % collections.count]
    state.nextCollection = (state.nextCollection + 1) % collections.count
    save(state)
    return collection
  }
}
