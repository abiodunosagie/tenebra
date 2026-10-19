import AppIntents

// The calm rooms a Focus can switch Tenebra to (System Settings > Focus > a Focus > Focus
// Filters > Tenebra).
enum FocusRoom: String, AppEnum {
  case nocturnes
  case quietInteriors
  case candlelight
  case loops
  case favourites

  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Room"
  // Literal names here (App Intents reads them at build time); FocusRoomTests checks they match
  // roomName.
  static let caseDisplayRepresentations: [FocusRoom: DisplayRepresentation] = [
    .nocturnes: "Nocturnes",
    .quietInteriors: "Quiet Interiors",
    .candlelight: "Candlelight and Shadow",
    .loops: "Loops",
    .favourites: "Favourites",
  ]

  // The room's name in the library (LibraryRooms).
  var roomName: String {
    switch self {
    case .nocturnes: "Nocturnes"
    case .quietInteriors: "Quiet Interiors"
    case .candlelight: "Candlelight and Shadow"
    case .loops: VideoLoops.roomName
    case .favourites: LibraryRooms.favouritesName
    }
  }
}

// When a Focus with this filter turns on, macOS calls perform() with the room chosen for it;
// when the Focus turns off, it calls perform() again with the room cleared, and the wallpaper
// from before the Focus comes back.
struct TenebraFocusFilter: SetFocusFilterIntent {
  static let title: LocalizedStringResource = "Switch to a Calm Room"
  static let description: IntentDescription? = "While this Focus is on, Tenebra shows art from one room."

  @Parameter(title: "Room")
  var room: FocusRoom?

  var displayRepresentation: DisplayRepresentation {
    guard let room else { return "Tenebra" }
    return DisplayRepresentation(title: "Tenebra", subtitle: "\(room.roomName)")
  }

  func perform() async throws -> some IntentResult {
    let name = room?.roomName
    await MainActor.run { AppModel.shared.setFocusRoom(name) }
    return .result()
  }
}
