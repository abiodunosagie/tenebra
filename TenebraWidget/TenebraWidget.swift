import SwiftUI
import WidgetKit

// The museum placard for the picture on the desktop: the painting small, its title in serif,
// the artist and date, and the room. The app updates it whenever the wallpaper changes.
struct PlacardEntry: TimelineEntry {
  let date: Date
  let placard: Placard?
  let image: NSImage?
}

struct PlacardProvider: TimelineProvider {
  func placeholder(in context: Context) -> PlacardEntry {
    PlacardEntry(date: .now, placard: Placard(wallpaperID: "", title: "Self-Portrait", byline: "Rembrandt van Rijn, 1659",
                                              room: "Your Picks"), image: nil)
  }

  func getSnapshot(in context: Context, completion: @escaping (PlacardEntry) -> Void) {
    completion(entry())
  }

  // The app asks for a reload on every change; the hourly refresh is only a backstop.
  func getTimeline(in context: Context, completion: @escaping (Timeline<PlacardEntry>) -> Void) {
    completion(Timeline(entries: [entry()], policy: .after(.now.addingTimeInterval(60 * 60))))
  }

  private func entry() -> PlacardEntry {
    PlacardEntry(date: .now, placard: Placard.read(), image: Placard.imageURL.flatMap { NSImage(contentsOf: $0) })
  }
}

// The library's wall-label colours: ivory card, dark ink, in light and dark mode alike.
private enum Label {
  static let card = Color(red: 0.953, green: 0.933, blue: 0.894)
  static let ink = Color(red: 0.118, green: 0.102, blue: 0.082)
  static let muted = Color(red: 0.357, green: 0.325, blue: 0.290)
}

struct PlacardView: View {
  @Environment(\.widgetFamily) private var family
  let entry: PlacardEntry

  var body: some View {
    Group {
      if let placard = entry.placard {
        if family == .systemSmall {
          text(placard)
        } else {
          HStack(spacing: 14) {
            if let image = entry.image {
              Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                .frame(width: 128).frame(maxHeight: .infinity).clipped()
            }
            text(placard)
          }
        }
      } else {
        Text("Open Tenebra to hang a picture.").font(.system(size: 12)).foregroundStyle(Label.muted)
      }
    }
    .containerBackground(Label.card, for: .widget)
  }

  private func text(_ placard: Placard) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Spacer(minLength: 0)
      Text(placard.title)
        .font(.system(size: family == .systemSmall ? 15 : 17, weight: .semibold, design: .serif))
        .foregroundStyle(Label.ink)
        .lineLimit(3)
      if !placard.byline.isEmpty {
        Text(placard.byline).font(.system(size: 11)).foregroundStyle(Label.muted).lineLimit(2)
      }
      Text(placard.room).font(.system(size: 11)).foregroundStyle(Label.muted).lineLimit(1)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

@main
struct TenebraWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "TenebraPlacard", provider: PlacardProvider()) { entry in
      PlacardView(entry: entry)
    }
    .configurationDisplayName("Today's Painting")
    .description("The wall label for the picture on your desktop.")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}
