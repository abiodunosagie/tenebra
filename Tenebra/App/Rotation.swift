import Foundation

// Daily rotation without repeats: a shuffled "bag" of ids is dealt one by one, and refilled
// once it runs out, so every wallpaper shows once before any shows twice.
struct RotationState: Codable, Equatable {
  var currentID: String?
  var changedAt: Date?
  var bag: [String] = []
  // Every id the current cycle knows about, so wallpapers added mid-cycle can join the bag
  // instead of waiting for the next cycle.
  var known: [String] = []

  init(currentID: String? = nil, changedAt: Date? = nil, bag: [String] = [], known: [String] = []) {
    self.currentID = currentID
    self.changedAt = changedAt
    self.bag = bag
    self.known = known
  }

  // `known` was added after the first saved states; those decode with it empty.
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    currentID = try container.decodeIfPresent(String.self, forKey: .currentID)
    changedAt = try container.decodeIfPresent(Date.self, forKey: .changedAt)
    bag = try container.decodeIfPresent([String].self, forKey: .bag) ?? []
    known = try container.decodeIfPresent([String].self, forKey: .known) ?? []
  }
}

enum Rotation {
  // Due when nothing has been shown yet or the last change was on an earlier calendar day.
  static func isDue(_ state: RotationState, now: Date, calendar: Calendar = .current) -> Bool {
    guard let changedAt = state.changedAt, state.currentID != nil else { return true }
    return !calendar.isDate(changedAt, inSameDayAs: now)
  }

  // Deals the next id. Ids no longer in the library drop out of the bag and new ones join it.
  // A refilled bag never starts with the wallpaper that is already showing, so Next always
  // changes the picture. An empty library leaves the state alone, so a library that is briefly
  // unreadable does not wipe the cycle.
  static func advance(
    _ state: RotationState,
    ids: [String],
    now: Date,
    shuffle: ([String]) -> [String] = { $0.shuffled() }
  ) -> RotationState {
    guard !ids.isEmpty else { return state }
    let available = Set(ids)
    let known = Set(state.known)
    var bag = state.bag.filter { available.contains($0) && $0 != state.currentID }
    // A state saved before `known` existed has it empty and can't tell new ids from ones already
    // shown; those wait for the next cycle instead of risking a repeat.
    let added = known.isEmpty ? [] : ids.filter { !known.contains($0) && $0 != state.currentID && !bag.contains($0) }
    if !added.isEmpty {
      bag = shuffle(bag + added)
    }
    if bag.isEmpty {
      bag = shuffle(ids)
      if bag.count > 1, bag.first == state.currentID {
        bag.swapAt(0, bag.count - 1)
      }
    }
    let next = bag.removeFirst()
    return RotationState(currentID: next, changedAt: now, bag: bag, known: ids)
  }
}
