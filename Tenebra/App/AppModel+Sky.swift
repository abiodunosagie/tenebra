import Foundation

// The sky over Lagos: night dimming and weather-aware pictures (Sky, NightCurve, WeatherPick).
extension AppModel {
  var dimsAtNight: Bool { UserDefaults.standard.object(forKey: Key.dimAtNight) as? Bool ?? true }
  var followsWeather: Bool { UserDefaults.standard.object(forKey: Key.followWeather) as? Bool ?? true }

  func setDimsAtNight(_ enabled: Bool) {
    UserDefaults.standard.set(enabled, forKey: Key.dimAtNight)
    updateNightDim()
  }

  func setFollowsWeather(_ enabled: Bool) {
    UserDefaults.standard.set(enabled, forKey: Key.followWeather)
    // Starting again: the weather now counts as new.
    UserDefaults.standard.removeObject(forKey: Key.lastWeatherMood)
    if enabled { refreshSky() }
  }

  // Asks for the sky at most once an hour (Sky caches), then dims and follows the weather.
  func refreshSky() {
    guard beginAskingSky() else { return }
    let sky = skyService
    Task {
      let report = await Task.detached(priority: .utility) { await sky.report() }.value
      endAskingSky()
      updateNightDim()
      if let report { followWeather(report) }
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
  // change carries on as usual.
  private func followWeather(_ report: Sky.Report) {
    let mood = WeatherPick.mood(weatherCode: report.weatherCode, isDay: report.isDay)
    let last = UserDefaults.standard.string(forKey: Key.lastWeatherMood)
    UserDefaults.standard.set(mood?.rawValue, forKey: Key.lastWeatherMood)
    guard followsWeather, let mood, mood.rawValue != last else { return }
    reload()
    let pool = choices.rotationIDs(from: wallpapers.map(\.id))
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
