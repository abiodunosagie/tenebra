import Foundation

// Gives each 24 Hour Wallpaper frame a sun position, so macOS can pick the frame closest to the
// real sun where the Mac is. The scenes carry no positions, only a phase and a time-ordered
// number, so the positions follow the shape Apple uses in Monterey Graphic.heic: morning frames
// in the east (azimuth below 180), evening frames in the west (above 180).
//
// This is a fit, not a measurement: the brightest daytime frame lands at the sun's highest point
// and dawn and dusk frames sit near the horizon, which is what nearest-match needs.
enum SolarPlan {
  struct Plan: Equatable, Sendable {
    // Frame paths in image index order.
    let paths: [String]
    let positions: [DynamicHEIC.SunPosition]
    let light: Int
    let dark: Int
  }

  static func make(frames: [Wallpaper.Frame], light: String, dark: String) -> Plan? {
    var paths: [String] = []
    var positions: [DynamicHEIC.SunPosition] = []
    for phase in SunPhase.allCases {
      let group = frames.filter { $0.phase == phase }
      for (k, frame) in group.enumerated() {
        // Fraction through the phase, never exactly 0 or 1, so neighbours never share a spot.
        let t = (Double(k) + 0.5) / Double(group.count)
        let (altitude, azimuth) = position(phase: phase, t: t)
        positions.append(.init(index: paths.count, altitude: altitude, azimuth: azimuth))
        paths.append(frame.path)
      }
    }
    guard paths.count >= 3,
          let lightIndex = paths.firstIndex(of: light),
          let darkIndex = paths.firstIndex(of: dark)
    else { return nil }
    return Plan(paths: paths, positions: positions, light: lightIndex, dark: darkIndex)
  }

  // Altitude in degrees above the horizon, azimuth in degrees clockwise from north.
  static func position(phase: SunPhase, t: Double) -> (Double, Double) {
    switch phase {
    case .sunrise:
      // Climbs from just below the horizon to just above it, in the east.
      return (-10 + 20 * t, 85 + 10 * t)
    case .day:
      // An arc from the east through the south to the west, highest in the middle.
      return (15 + 60 * sin(.pi * t), 100 + 160 * t)
    case .sunset:
      // Sinks from just above the horizon to just below it, in the west.
      return (10 - 20 * t, 265 + 10 * t)
    case .night:
      // Below the horizon, deepest at midnight, moving from the west round to the east.
      return (-15 - 50 * sin(.pi * t), (280 + 160 * t).truncatingRemainder(dividingBy: 360))
    }
  }
}
