import XCTest
@testable import Tenebra

final class SolarPlanTests: XCTestCase {
  private func frames(_ counts: [SunPhase: Int]) -> [Wallpaper.Frame] {
    SunPhase.allCases.flatMap { phase in
      (0..<(counts[phase] ?? 0)).map { Wallpaper.Frame(path: "\(phase.rawValue)_\($0 + 1)", phase: phase) }
    }
  }

  func testFullDayPlan() throws {
    let all = frames([.sunrise: 4, .day: 8, .sunset: 4, .night: 4])
    let plan = try XCTUnwrap(SolarPlan.make(frames: all, light: "day_4", dark: "night_2"))

    XCTAssertEqual(plan.paths.count, 20)
    XCTAssertEqual(plan.positions.map(\.index), Array(0..<20))
    XCTAssertEqual(plan.paths[plan.light], "day_4")
    XCTAssertEqual(plan.paths[plan.dark], "night_2")

    let byPhase = Dictionary(grouping: zip(all, plan.positions), by: { $0.0.phase }).mapValues { $0.map(\.1) }
    // Sunrise climbs through the horizon in the east; sunset sinks through it in the west.
    XCTAssertEqual(byPhase[.sunrise]!.map(\.altitude), byPhase[.sunrise]!.map(\.altitude).sorted())
    XCTAssertTrue(byPhase[.sunrise]!.allSatisfy { $0.azimuth < 180 && abs($0.altitude) <= 10 })
    XCTAssertEqual(byPhase[.sunset]!.map(\.altitude), byPhase[.sunset]!.map(\.altitude).sorted(by: >))
    XCTAssertTrue(byPhase[.sunset]!.allSatisfy { $0.azimuth > 180 && abs($0.altitude) <= 10 })
    // Day frames are all above the horizon and sweep east to west; night frames are all below.
    XCTAssertTrue(byPhase[.day]!.allSatisfy { $0.altitude >= 15 })
    XCTAssertEqual(byPhase[.day]!.map(\.azimuth), byPhase[.day]!.map(\.azimuth).sorted())
    XCTAssertTrue(byPhase[.night]!.allSatisfy { $0.altitude < -10 && (0..<360).contains($0.azimuth) })
  }

  func testNoTwoFramesShareAPosition() throws {
    let plan = try XCTUnwrap(SolarPlan.make(frames: frames([.sunrise: 5, .day: 9, .sunset: 8, .night: 4]),
                                            light: "day_5", dark: "night_2"))
    let spots = Set(plan.positions.map { "\($0.altitude),\($0.azimuth)" })
    XCTAssertEqual(spots.count, plan.positions.count)
  }

  func testTooFewFramesOrUnknownPicksGiveNoPlan() {
    XCTAssertNil(SolarPlan.make(frames: frames([.day: 1, .night: 1]), light: "day_1", dark: "night_1"))
    XCTAssertNil(SolarPlan.make(frames: frames([.day: 3, .night: 1]), light: "day_9", dark: "night_1"))
  }
}
