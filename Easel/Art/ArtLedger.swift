import Foundation
import os

extension Logger {
  static let art = Logger(subsystem: "com.abiodunosagie.Easel", category: "Art")
}

// What Easel remembers between art runs: pieces it turned down, the brightness of pieces it
// judged but has not used yet (so their previews are never downloaded twice), and which
// collection is next.
struct ArtLedger: Sendable {
  // Each memory is capped so the file can't grow without end.
  static let maxEntries = 5000

  struct State: Codable, Equatable, Sendable {
    var rejected: Set<String> = []
    var tones: [String: Double] = [:]
    var nextCollection = 0

    init() {}

    // `tones` was added after the first saved ledgers; those decode with it empty.
    init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      rejected = try container.decodeIfPresent(Set<String>.self, forKey: .rejected) ?? []
      tones = try container.decodeIfPresent([String: Double].self, forKey: .tones) ?? [:]
      nextCollection = try container.decodeIfPresent(Int.self, forKey: .nextCollection) ?? 0
    }

    mutating func trim() {
      if rejected.count > ArtLedger.maxEntries {
        rejected = Set(rejected.sorted().suffix(ArtLedger.maxEntries))
      }
      if tones.count > ArtLedger.maxEntries {
        let keep = Set(tones.keys.sorted().suffix(ArtLedger.maxEntries))
        tones = tones.filter { keep.contains($0.key) }
      }
    }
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
      Logger.art.error("Art ledger unreadable, starting fresh: \(error.localizedDescription, privacy: .public)")
      return State()
    }
  }

  func save(_ state: State) {
    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys]
      try encoder.encode(state).write(to: file, options: .atomic)
    } catch {
      Logger.art.error("Saving art ledger failed: \(error.localizedDescription, privacy: .public)")
    }
  }

  // The collection whose turn it is. It only moves on after a run that reached the sources, so
  // a run without network doesn't skip a collection.
  func nextCollection(from collections: [ArtCollection]) -> ArtCollection {
    collections[load().nextCollection % collections.count]
  }

  func advanceCollection(count: Int) {
    var state = load()
    state.nextCollection = (state.nextCollection + 1) % count
    save(state)
  }
}

// When Easel fetches art on its own, and how much.
enum ArtSchedule {
  // The library keeps at least this many art pairs; below it Easel fetches more on its own.
  static let target = 24
  // "Add Art Now" stops here, so the library can't grow without end.
  static let maximum = 60
  static let pairsPerRun = 4
  // Automatic runs wait this long after the last one that reached the sources.
  static let interval: TimeInterval = 6 * 60 * 60

  static func shouldTopUp(artCount: Int, lastRun: Date?, now: Date) -> Bool {
    artCount < target && now.timeIntervalSince(lastRun ?? .distantPast) >= interval
  }
}
