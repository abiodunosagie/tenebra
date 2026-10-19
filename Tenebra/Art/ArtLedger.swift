import Foundation
import os

// What Tenebra remembers between art runs: pieces it turned down, the brightness of pieces it
// judged but has not used yet (so their previews are never downloaded twice), and which
// collection is next.
struct ArtLedger: Sendable {
  // Each memory is capped so the file can't grow without end.
  static let maxEntries = 5000

  // What a preview showed, so a later run (of either kind) can judge it again without fetching
  // it. Every memory carries the time it was made, so trimming drops the oldest first.
  struct Tone: Codable, Equatable, Sendable {
    let luminance: Double
    // Width over height; nil in ledgers written before shape was remembered (judged afresh).
    let aspect: Double?
    let at: Date
  }

  struct State: Codable, Equatable, Sendable {
    private(set) var rejected: [String: Date] = [:]
    private(set) var tones: [String: Tone] = [:]
    // Portraits that downloaded but would not compose, counted; after a few tries one is given up.
    private(set) var composeFailures: [String: Int] = [:]
    var nextCollection = 0

    init() {}

    // A rejection holds for one kind of collection only ("pairs:met-1"): a portrait is wrong for
    // a light/dark pair and right for the portraits collection, and the other way round. Older
    // ledgers kept rejections without a kind, mixing both; those are dropped (the previews are
    // simply judged again).
    init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let dated = (try? container.decodeIfPresent([String: Date].self, forKey: .rejected)) ?? [:]
      rejected = dated.filter { $0.key.contains(":") }
      tones = (try? container.decodeIfPresent([String: Tone].self, forKey: .tones)) ?? [:]
      composeFailures = (try? container.decodeIfPresent([String: Int].self, forKey: .composeFailures)) ?? [:]
      nextCollection = try container.decodeIfPresent(Int.self, forKey: .nextCollection) ?? 0
    }

    private static func key(_ id: String, _ kind: ArtCollection.Kind) -> String {
      "\(kind == .pairs ? "pairs" : "portraits"):\(id)"
    }

    func isRejected(_ id: String, for kind: ArtCollection.Kind) -> Bool { rejected[Self.key(id, kind)] != nil }

    func tone(of id: String) -> Tone? { tones[id] }

    mutating func reject(_ id: String, for kind: ArtCollection.Kind, at now: Date = .now) {
      rejected[Self.key(id, kind)] = now
    }

    mutating func remember(_ id: String, luminance: Double, aspect: Double, at now: Date = .now) {
      tones[id] = Tone(luminance: luminance, aspect: aspect, at: now)
    }

    mutating func forget(_ id: String) {
      tones[id] = nil
      composeFailures[id] = nil
    }

    static let maxComposeTries = 3

    // A failure may pass (memory); a piece that keeps failing is rejected for portraits.
    mutating func composeFailed(_ id: String) {
      let tries = (composeFailures[id] ?? 0) + 1
      if tries >= Self.maxComposeTries {
        composeFailures[id] = nil
        reject(id, for: .portraits)
      } else {
        composeFailures[id] = tries
      }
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
