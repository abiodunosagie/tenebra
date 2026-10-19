import Foundation
import os

// What Easel remembers between art runs: pieces it turned down, the brightness of pieces it
// judged but has not used yet (so their previews are never downloaded twice), and which
// collection is next.
struct ArtLedger: Sendable {
  // Each memory is capped so the file can't grow without end.
  static let maxEntries = 5000

  // Every memory carries the time it was made, so trimming drops the oldest first.
  struct Tone: Codable, Equatable, Sendable {
    let luminance: Double
    let at: Date
  }

  struct State: Codable, Equatable, Sendable {
    private(set) var rejected: [String: Date] = [:]
    private(set) var tones: [String: Tone] = [:]
    var nextCollection = 0

    init() {}

    // Older ledgers stored `rejected` as a list of ids and had no tones; they load as dated
    // long ago, so they are the first to go when trimming.
    init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      if let dated = try? container.decodeIfPresent([String: Date].self, forKey: .rejected) {
        rejected = dated
      } else if let ids = try? container.decodeIfPresent([String].self, forKey: .rejected) {
        rejected = Dictionary(ids.map { ($0, Date.distantPast) }, uniquingKeysWith: { first, _ in first })
      }
      tones = (try? container.decodeIfPresent([String: Tone].self, forKey: .tones)) ?? [:]
      nextCollection = try container.decodeIfPresent(Int.self, forKey: .nextCollection) ?? 0
    }

    func isRejected(_ id: String) -> Bool { rejected[id] != nil }

    func tone(of id: String) -> Double? { tones[id]?.luminance }

    mutating func reject(_ id: String, at now: Date = .now) {
      rejected[id] = now
      tones[id] = nil
    }

    mutating func remember(_ id: String, luminance: Double, at now: Date = .now) {
      tones[id] = Tone(luminance: luminance, at: now)
    }

    mutating func forget(_ id: String) {
      tones[id] = nil
    }

    mutating func trim(to limit: Int = ArtLedger.maxEntries) {
      if rejected.count > limit {
        rejected = Dictionary(uniqueKeysWithValues: rejected.sorted { $0.value > $1.value }.prefix(limit).map { ($0.key, $0.value) })
      }
      if tones.count > limit {
        tones = Dictionary(uniqueKeysWithValues: tones.sorted { $0.value.at > $1.value.at }.prefix(limit).map { ($0.key, $0.value) })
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
