import XCTest
@testable import Tenebra

// The forecast parser against a real Open-Meteo answer for Lagos (saved 2026-10-19), and the pure
// dimming curve and weather choices.
final class SkyTests: XCTestCase {
  private func fixture() throws -> Data {
    try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "open-meteo-forecast", withExtension: "json")))
  }

  private func lagos(_ text: String) -> Date {
    let formatter = ISO8601DateFormatter()
    return formatter.date(from: text + ":00+01:00")!
  }

  func testForecastParses() throws {
    let report = try XCTUnwrap(Sky.parse(fixture(), fetchedAt: .distantPast))
    XCTAssertEqual(report.weatherCode, 51)
    XCTAssertTrue(report.isDay)
    // "2026-10-19T18:30" in Lagos (UTC+1) is 17:30 UTC.
    XCTAssertEqual(report.sunsets.first, lagos("2026-10-19T18:30"))
    XCTAssertEqual(report.sunrises.first, lagos("2026-10-19T06:32"))
    XCTAssertEqual(report.sunsets.count, 2)
    XCTAssertNoThrow(try WebFetcher.check(XCTUnwrap(Sky.forecastURL())))
  }

  func testDimmingFollowsTheSun() {
    let rises = [lagos("2026-10-19T06:32"), lagos("2026-10-20T06:32")]
    let sets = [lagos("2026-10-19T18:30"), lagos("2026-10-20T18:29")]
    func dim(_ time: String) -> Double { NightCurve.dimming(at: lagos(time), sunrises: rises, sunsets: sets) }
    XCTAssertEqual(dim("2026-10-19T12:00"), 0)
    XCTAssertEqual(dim("2026-10-19T18:30"), 0)
    // Half way through the dusk fade, half as dark as the night.
    XCTAssertEqual(dim("2026-10-19T18:52"), NightCurve.night * 22 / 45, accuracy: 0.01)
    XCTAssertEqual(dim("2026-10-19T23:00"), NightCurve.night)
    XCTAssertEqual(dim("2026-10-20T06:10"), NightCurve.night * 22 / 45, accuracy: 0.01)
    XCTAssertEqual(dim("2026-10-20T06:32"), 0)
    XCTAssertEqual(dim("2026-10-20T09:00"), 0)
    // After midnight the report starts at today: last night's sunset is today's, a day earlier.
    XCTAssertEqual(dim("2026-10-19T01:00"), NightCurve.night)
    XCTAssertEqual(dim("2026-10-19T06:10"), NightCurve.night * 22 / 45, accuracy: 0.01)
    // Days after the report (offline): the same times carry on, so midday stays clear.
    XCTAssertEqual(dim("2026-10-25T12:00"), 0)
    XCTAssertEqual(dim("2026-10-25T23:00"), NightCurve.night)
    XCTAssertEqual(NightCurve.dimming(at: lagos("2026-10-19T12:00"), sunrises: [], sunsets: sets), 0)
  }

  func testOldWeatherIsNotActedOn() {
    let report = Sky.Report(fetchedAt: lagos("2026-10-19T12:00"), weatherCode: 61, isDay: true, sunrises: [], sunsets: [])
    XCTAssertTrue(Sky.isFresh(report, now: lagos("2026-10-19T13:00")))
    XCTAssertFalse(Sky.isFresh(report, now: lagos("2026-10-19T15:00")))
  }

  func testWeatherMoods() {
    XCTAssertEqual(WeatherPick.mood(weatherCode: 51, isDay: true), .rain)
    XCTAssertEqual(WeatherPick.mood(weatherCode: 95, isDay: false), .rain)
    XCTAssertEqual(WeatherPick.mood(weatherCode: 0, isDay: false), .clearNight)
    XCTAssertEqual(WeatherPick.mood(weatherCode: 1, isDay: false), .clearNight)
    XCTAssertNil(WeatherPick.mood(weatherCode: 0, isDay: true))
    XCTAssertNil(WeatherPick.mood(weatherCode: 1, isDay: true))
    XCTAssertNil(WeatherPick.mood(weatherCode: 3, isDay: false))
    XCTAssertNil(WeatherPick.mood(weatherCode: 45, isDay: false))
  }

  func testWeatherPicksByTitle() {
    func art(_ id: String, room: String, title: String) -> Wallpaper {
      let credit = Credit(id: id, title: title, artist: "", date: "", source: "", license: "", page: "")
      return Wallpaper(id: id, title: room, source: "Art", light: "p", dark: "p", credits: .init(light: credit, dark: credit))
    }
    let storm = art("a", room: "The Sea", title: "Ships in a Storm")
    let moon = art("b", room: "Dutch Golden Age", title: "River Landscape by Moonlight")
    let nocturne = art("c", room: "Nocturnes", title: "Canal")
    let plain = art("d", room: "Quiet Interiors", title: "Woman Reading")
    // "Moonlight" is a whole word; "Stormont" or "Rainer" would not be.
    let name = art("e", room: "Portraits", title: "Portrait of Rainer Stormont")
    let all = [storm, moon, nocturne, plain, name]
    XCTAssertEqual(WeatherPick.pick(all, order: [], current: "d", mood: .rain), "a")
    XCTAssertEqual(WeatherPick.pick(all, order: ["c", "b"], current: "d", mood: .clearNight), "c")
    // Already fitting: nothing changes.
    XCTAssertNil(WeatherPick.pick(all, order: [], current: "a", mood: .rain))
    XCTAssertNil(WeatherPick.pick([plain, name], order: [], current: "d", mood: .rain))
  }
}
