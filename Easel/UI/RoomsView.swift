import SwiftUI

// The rest of the library, in rooms: Favourites, each art collection, then the 24 Hour scenes.
// Each room is one row that scrolls sideways. Click a piece to hang it on the wall, double-click
// to put it on the desktop.
struct RoomsView: View {
  let model: AppModel
  let selectedID: String?
  let select: (String) -> Void
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let byID = Dictionary(model.wallpapers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    ScrollView(.vertical) {
      LazyVStack(alignment: .leading, spacing: 30) {
        ForEach(LibraryRooms.rooms(model.wallpapers, favourites: model.choices.favourites)) { room in
          VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
              Text(room.name).font(GalleryStyle.serif(18, .semibold))
              Text("\(room.wallpaperIDs.count)").font(.system(size: 13)).foregroundStyle(GalleryStyle.muted(scheme))
            }
            .padding(.horizontal, 28)
            ScrollView(.horizontal, showsIndicators: false) {
              LazyHStack(alignment: .top, spacing: 16) {
                ForEach(room.wallpaperIDs, id: \.self) { id in
                  if let wallpaper = byID[id] {
                    Button { select(id) } label: {
                      Tile(model: model, wallpaper: wallpaper, selected: id == selectedID)
                    }
                    .buttonStyle(.plain)
                    .simultaneousGesture(TapGesture(count: 2).onEnded { model.show(id) })
                    .contextMenu {
                      Button("Show on Desktop") { model.show(id) }
                      Button(model.choices.favourites.contains(id) ? "Remove from Favourites" : "Add to Favourites") {
                        model.toggleFavourite(id)
                      }
                    }
                  }
                }
              }
              .padding(.horizontal, 28)
              .padding(.vertical, 4)
            }
          }
        }
      }
      .padding(.vertical, 24)
    }
  }
}

private struct Tile: View {
  let model: AppModel
  let wallpaper: Wallpaper
  let selected: Bool
  @Environment(\.colorScheme) private var scheme

  private var credit: Credit? {
    wallpaper.credits.map { scheme == .dark ? $0.dark : $0.light }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      LibraryImage(url: model.library.url(of: wallpaper, dark: scheme == .dark && wallpaper.hasDarkVersion),
                   maxPixels: 480, fill: true)
        .frame(width: 208, height: 132)
        .clipped()
        .overlay(Rectangle().stroke(selected ? GalleryStyle.ink(scheme) : GalleryStyle.rule(scheme),
                                    lineWidth: selected ? 2 : 1))
      HStack(spacing: 4) {
        Text(credit?.displayTitle ?? wallpaper.title)
          .font(.system(size: 12, weight: .medium))
          .lineLimit(1)
        if model.choices.favourites.contains(wallpaper.id) {
          Text("★").font(.system(size: 11)).accessibilityLabel("Favourite")
        }
      }
      Text(byline)
        .font(.system(size: 11))
        .foregroundStyle(GalleryStyle.muted(scheme))
        .lineLimit(1)
    }
    .frame(width: 208, alignment: .leading)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  private var byline: String {
    let who = credit?.byline ?? wallpaper.source
    return model.current?.id == wallpaper.id ? "On desktop · \(who)" : who
  }
}
