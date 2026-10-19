import XCTest
@testable import Tenebra

final class RotationTests: XCTestCase {
  private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Africa/Lagos")!
    return calendar
  }()

  private func date(_ day: Int, _ hour: Int) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour))!
  }

  func testDueWhenNothingShownYet() {
    XCTAssertTrue(Rotation.isDue(RotationState(), now: date(19, 9), calendar: calendar))
  }

  func testNotDueLaterTheSameDay() {
    let state = RotationState(currentID: "a", changedAt: date(19, 0), bag: [])
    XCTAssertFalse(Rotation.isDue(state, now: date(19, 23), calendar: calendar))
  }

  func testDueOnTheNextDay() {
    let state = RotationState(currentID: "a", changedAt: date(19, 23), bag: [])
    XCTAssertTrue(Rotation.isDue(state, now: date(20, 0), calendar: calendar))
  }

  func testEveryWallpaperShowsOnceBeforeAnyRepeats() {
    let ids = ["a", "b", "c", "d"]
    var state = RotationState()
    var seen: [String] = []
    for _ in ids {
      state = Rotation.advance(state, ids: ids, now: date(19, 9))
      seen.append(state.currentID!)
    }
    XCTAssertEqual(Set(seen), Set(ids))
  }

  func testRefilledBagNeverRepeatsTheCurrentWallpaper() {
    // The cycle is finished: every id is known and the bag is empty.
    let state = RotationState(currentID: "a", changedAt: nil, bag: [], known: ["a", "b", "c"])
    let next = Rotation.advance(state, ids: ["a", "b", "c"], now: date(19, 9), shuffle: { $0 })
    XCTAssertEqual(next.currentID, "c")
    // "a" is still dealt later in the cycle, just not twice in a row.
    XCTAssertEqual(next.bag, ["b", "a"])
  }

  func testRemovedWallpapersLeaveTheBag() {
    let state = RotationState(currentID: "a", changedAt: nil, bag: ["gone", "b"], known: ["a", "b", "gone"])
    let next = Rotation.advance(state, ids: ["a", "b"], now: date(19, 9))
    XCTAssertEqual(next.currentID, "b")
    XCTAssertFalse(next.bag.contains("gone"))
  }

  func testSingleWallpaperStaysPut() {
    let state = RotationState(currentID: "a", changedAt: nil, bag: [])
    XCTAssertEqual(Rotation.advance(state, ids: ["a"], now: date(19, 9)).currentID, "a")
  }

  func testEmptyLibraryKeepsTheCycle() {
    let state = RotationState(currentID: "a", changedAt: date(19, 9), bag: ["b"], known: ["a", "b"])
    XCTAssertEqual(Rotation.advance(state, ids: [], now: date(20, 9)), state)
  }

  func testWallpapersAddedMidCycleJoinTheBag() {
    // "b" was already shown this cycle; "c" is new.
    let state = RotationState(currentID: "a", changedAt: nil, bag: [], known: ["a", "b"])
    let next = Rotation.advance(state, ids: ["a", "b", "c"], now: date(19, 9), shuffle: { $0 })
    XCTAssertEqual(next.currentID, "c")
    XCTAssertEqual(next.known, ["a", "b", "c"])
  }

  func testShownWallpapersDoNotRejoinMidCycle() {
    let state = RotationState(currentID: "a", changedAt: nil, bag: ["c"], known: ["a", "b", "c"])
    let next = Rotation.advance(state, ids: ["a", "b", "c"], now: date(19, 9), shuffle: { $0 })
    XCTAssertEqual(next.currentID, "c")
    XCTAssertEqual(next.bag, [])
  }

  func testStateSavedBeforeKnownExistedStillDecodes() throws {
    let json = #"{"currentID":"a","bag":["b"]}"#
    let state = try JSONDecoder().decode(RotationState.self, from: Data(json.utf8))
    XCTAssertEqual(state, RotationState(currentID: "a", bag: ["b"]))
  }

  func testLegacyStateDoesNotRepeatShownWallpapers() {
    // Saved before `known` existed: "b" was already shown this cycle, "c" is still to come.
    let state = RotationState(currentID: "a", changedAt: nil, bag: ["c"])
    let next = Rotation.advance(state, ids: ["a", "b", "c"], now: date(19, 9), shuffle: { $0 })
    XCTAssertEqual(next.currentID, "c")
    XCTAssertEqual(next.bag, [])
  }

  func testDeletedCurrentWallpaperRefillsWithoutIt() {
    let state = RotationState(currentID: "gone", changedAt: nil, bag: [], known: ["gone", "a", "b"])
    let next = Rotation.advance(state, ids: ["a", "b"], now: date(19, 9), shuffle: { $0 })
    XCTAssertEqual(next.currentID, "a")
    XCTAssertEqual(next.bag, ["b"])
  }

  @MainActor
  func testOtherScreensShowTheUpcomingWallpapers() {
    XCTAssertEqual(AppModel.upcomingIDs(after: "a", bag: ["b", "c"], pool: ["a", "b", "c", "d"], count: 1), ["b"])
    XCTAssertEqual(AppModel.upcomingIDs(after: "a", bag: ["b"], pool: ["a", "b", "c"], count: 2), ["b", "c"])
    // The bag is empty at the end of a cycle: the pool fills in, never the current one.
    XCTAssertEqual(AppModel.upcomingIDs(after: "a", bag: [], pool: ["a", "c"], count: 1), ["c"])
    // Only one wallpaper in the library: every screen shows it.
    XCTAssertEqual(AppModel.upcomingIDs(after: "a", bag: [], pool: ["a"], count: 2), ["a", "a"])
    // A bag entry outside the pool (removed, or not a favourite with Favourites Only on) is
    // skipped, never shown on the other screen.
    XCTAssertEqual(AppModel.upcomingIDs(after: "a", bag: ["x", "c"], pool: ["a", "b", "c"], count: 1), ["c"])
    XCTAssertEqual(AppModel.upcomingIDs(after: "a", bag: ["x"], pool: ["a", "b"], count: 1), ["b"])
  }
}

final class FocusRoomTests: XCTestCase {
  private func art(_ id: String, room: String) -> Wallpaper {
    let credit = Credit(id: id, title: "t", artist: "", date: "", source: "", license: "", page: "")
    return Wallpaper(id: id, title: room, source: "Art", light: "p", dark: "p", credits: .init(light: credit, dark: credit))
  }

  // A Focus room narrows the rotation to that room; a room with nothing in it (or none) leaves
  // the usual rules, Favourites Only included.
  @MainActor
  func testFocusRoomNarrowsTheRotation() {
    let wallpapers = [art("a", room: "Nocturnes"), art("b", room: "Quiet Interiors"), art("c", room: "Nocturnes")]
    let ids = wallpapers.map(\.id)
    var choices = LibraryChoices()
    XCTAssertEqual(AppModel.rotationPool(from: ids, wallpapers: wallpapers, choices: choices, focusRoom: "Nocturnes"), ["a", "c"])
    XCTAssertEqual(AppModel.rotationPool(from: ids, wallpapers: wallpapers, choices: choices, focusRoom: "Loops"), ids)
    choices.favourites = ["b"]
    choices.favouritesOnly = true
    XCTAssertEqual(AppModel.rotationPool(from: ids, wallpapers: wallpapers, choices: choices, focusRoom: nil), ["b"])
    XCTAssertEqual(AppModel.rotationPool(from: ids, wallpapers: wallpapers, choices: choices, focusRoom: "Favourites"), ["b"])
    XCTAssertNil(AppModel.focusPool(from: ids, wallpapers: wallpapers, choices: choices, focusRoom: nil))
  }

  // Every calm room a Focus can pick is a room the library really has, and the names shown in
  // System Settings are the room names.
  func testFocusRoomsExist() {
    let rooms = Set(ArtCollection.all.map(\.name) + [VideoLoops.roomName, LibraryRooms.favouritesName])
    for room in FocusRoom.allCases {
      XCTAssertTrue(rooms.contains(room.roomName), room.roomName)
      XCTAssertEqual(String(localized: FocusRoom.caseDisplayRepresentations[room]!.title), room.roomName)
    }
  }
}
