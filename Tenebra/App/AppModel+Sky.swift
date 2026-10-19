import Foundation

// The sky over Lagos: night dimming and weather-aware pictures (Sky, NightCurve, WeatherPick).
extension AppModel {
  // Asks for the sky at most once an hour (Sky caches), then dims and follows the weather. Not
  // at all while both are off.
  func refreshSky() {
    guard dimsAtNight || followsWeather, beginAskingSky() else { return }
    let sky = skyService
    Task {
      let report = await Task.detached(priority: .utility) { await sky.report() }.value
      endAskingSky()
      updateNightDim()
      if let report, Sky.isFresh(report, now: .now) { followWeather(report) }
    }
  }

  // Every minute, so the dusk and dawn changes are gradual.
  func startNightDim() {
    updateNightDim()
    scheduleNightDim()
  }

  func updateNightDim() {
    guard dimsAtNight, let report = skyService.cached() else {
      NightDim.shared.hide()
      return
    }
    NightDim.shared.show(NightCurve.dimming(at: .now, sunrises: report.sunrises, sunsets: report.sunsets))
  }

  // A new rainy spell, or a clear night falling, hangs a fitting picture once; the next daily
  // change carries on as usual. The weather is remembered even while not following it, so
  // turning following on acts only on a change from then (setFollowsWeather clears it).
  private func followWeather(_ report: Sky.Report) {
    let mood = WeatherPick.mood(weatherCode: report.weatherCode, isDay: report.isDay)
    let last = lastWeatherMood
    lastWeatherMood = mood?.rawValue
    guard followsWeather, let mood, mood.rawValue != last else { return }
    // The library may have changed since the last look.
    reload()
    let pool = rotationPool(from: wallpapers.map(\.id))
    let eligible = wallpapers.filter { pool.contains($0.id) }
    guard let id = WeatherPick.pick(eligible, order: rotationOrder, current: current?.id, mood: mood),
          let title = wallpapers.first(where: { $0.id == id }).map(displayTitle)
    else { return }
    show(id)
    say("\(mood.phrase), so: \(title). \(Sky.credit)")
  }

  private func displayTitle(_ wallpaper: Wallpaper) -> String {
    wallpaper.credits?.light.displayTitle ?? wallpaper.title
  }
}
