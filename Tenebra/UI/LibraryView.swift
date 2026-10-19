import SwiftUI

// The library window, laid out like a gallery: the chosen piece hangs large on the wall with
// its label beside it, and the rest of the library waits in rooms on the right.
struct LibraryView: View {
  let model: AppModel
  @Environment(\.colorScheme) private var scheme
  // The piece on the wall; nil follows whatever is on the desktop.
  @State private var selectedID: String?
  @State private var addingPainting = false
  @State private var editingShortcuts = false

  private var shown: Wallpaper? {
    model.wallpapers.first { $0.id == selectedID } ?? model.current
  }

  var body: some View {
    VStack(spacing: 0) {
      header
      HStack(spacing: 0) {
        Group {
          if let shown {
            WallView(model: model, wallpaper: shown, onRemoved: { selectedID = nil })
              .id(shown.id)
          } else {
            emptyWall
          }
        }
        .frame(minWidth: 460, idealWidth: 560, maxWidth: 720, maxHeight: .infinity)
        Rectangle().fill(GalleryStyle.rule(scheme)).frame(width: 1)
        RoomsView(model: model, selectedID: shown?.id) { selectedID = $0 }
      }
    }
    .background(GalleryStyle.wall(scheme))
    .foregroundStyle(GalleryStyle.ink(scheme))
    // The gallery's ink instead of the system blue, so controls belong to the wall.
    .tint(GalleryStyle.ink(scheme))
  }

  private var header: some View {
    HStack(alignment: .firstTextBaseline, spacing: 14) {
      Text("Tenebra").font(GalleryStyle.serif(22, .semibold))
      Text(status).font(.system(size: 13)).foregroundStyle(GalleryStyle.muted(scheme))
      Spacer()
      if !model.choices.favourites.isEmpty {
        Toggle("Favourites only", isOn: Binding(
          get: { model.choices.favouritesOnly },
          set: { model.setFavouritesOnly($0) }))
          .toggleStyle(.checkbox)
      }
      Button("Add a Painting…") { addingPainting = true }
        .popover(isPresented: $addingPainting, arrowEdge: .bottom) {
          AddPaintingView(model: model) { addingPainting = false; selectedID = nil }
        }
      Button(model.isFindingArt ? "Finding art…" : "Add Art Now") { model.addArtNow() }
        .disabled(!model.canAddArt)
      Button("Next Wallpaper") { model.next() }
        .disabled(model.wallpapers.count < 2)
      Button("Shortcuts…") { editingShortcuts = true }
        .popover(isPresented: $editingShortcuts, arrowEdge: .bottom) { ShortcutsView() }
    }
    .padding(.horizontal, 24)
    // Clears the traffic lights, since the window draws under its title bar.
    .padding(.top, 30)
    .padding(.bottom, 14)
  }

  private var status: String {
    if let message = model.message { return message }
    let art = model.artCount, loops = model.videoCount
    let scenes = model.wallpapers.count - art - loops
    var parts = ["\(art) artwork\(art == 1 ? "" : "s")", "\(scenes) scene\(scenes == 1 ? "" : "s")"]
    if loops > 0 { parts.append("\(loops) loop\(loops == 1 ? "" : "s")") }
    return parts.joined(separator: ", ")
  }

  private var emptyWall: some View {
    VStack(spacing: 8) {
      Text("Nothing on the wall yet").font(GalleryStyle.serif(20, .semibold))
      Text("Add Art Now fetches paintings from the museums.")
        .font(.system(size: 13)).foregroundStyle(GalleryStyle.muted(scheme))
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

// A library image, loaded in the background and faded in.
struct LibraryImage: View {
  let url: URL
  let maxPixels: Int
  var fill = false
  @State private var image: NSImage?

  var body: some View {
    ZStack {
      if let image {
        Image(nsImage: image)
          .resizable()
          .aspectRatio(contentMode: fill ? .fill : .fit)
          .transition(.opacity)
      }
    }
    .animation(.easeOut(duration: 0.25), value: image != nil)
    .task(id: url) {
      // A new picture starts blank, never showing the previous one while it decodes.
      image = Thumbnails.shared.cached(url, maxPixels: maxPixels)
      guard image == nil else { return }
      let decoded = await Thumbnails.shared.image(url, maxPixels: maxPixels)
      // A slower decode for a picture the view no longer shows must not land on top.
      if !Task.isCancelled { image = decoded }
    }
  }
}
