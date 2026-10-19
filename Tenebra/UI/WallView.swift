import SwiftUI

// The piece on the wall: hung large, with a museum label below it, a light/dark switch for
// pairs, and what can be done with it.
struct WallView: View {
  let model: AppModel
  let wallpaper: Wallpaper
  let onRemoved: () -> Void
  @Environment(\.colorScheme) private var scheme
  // Which version is on the wall; starts with the one the system appearance shows.
  @State private var showsDark: Bool?
  @State private var confirmingRemove = false
  // The phone version of the piece on the wall, made in the background for "Send to iPhone".
  @State private var phoneFile: URL?
  // The story starts short so the painting stays large; "Read more" opens the rest.
  @State private var storyOpen = false

  private var dark: Bool { showsDark ?? (scheme == .dark) }

  var body: some View {
    VStack(spacing: 22) {
      LibraryImage(url: model.library.url(of: wallpaper, prefersDark: dark), maxPixels: 1800)
        .shadow(color: .black.opacity(scheme == .dark ? 0.55 : 0.28), radius: 18, y: 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(dark)
      VStack(alignment: .leading, spacing: 14) {
        label
        controls
      }
      .frame(maxWidth: 560)
    }
    .padding(.horizontal, 36)
    .padding(.vertical, 28)
    .task(id: dark) {
      phoneFile = nil
      phoneFile = await PhoneShare.file(for: wallpaper, dark: dark, library: model.library)
    }
  }

  private var credit: Credit? { wallpaper.credit(dark: dark) }

  private var isCurrent: Bool { model.current?.id == wallpaper.id }

  private var isFavourite: Bool { model.choices.favourites.contains(wallpaper.id) }

  // The wall label: who, what, when, where it came from. The actions sit below it, on the wall.
  private var label: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let credit {
        if !credit.artist.isEmpty {
          Text(credit.artist).font(.system(size: 15, weight: .semibold))
        }
        Text(titleLine(credit.displayTitle, credit.date)).font(GalleryStyle.serif(17).italic())
        Text(credit.license)
          .font(.system(size: 12)).foregroundStyle(GalleryStyle.labelMuted)
        if let about = credit.about {
          // The museum label's paragraph, credited to where it came from.
          Text(about)
            .font(GalleryStyle.serif(13.5))
            .lineSpacing(3)
            .lineLimit(storyOpen ? nil : 4)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 6)
          HStack(spacing: 10) {
            if let source = credit.aboutSource {
              Text("From \(source)").font(.system(size: 11)).foregroundStyle(GalleryStyle.labelMuted)
            }
            Button(storyOpen ? "Show less" : "Read more") { storyOpen.toggle() }
              .buttonStyle(.borderless)
              .font(.system(size: 11, weight: .medium))
          }
        }
      } else {
        Text(wallpaper.title).font(GalleryStyle.serif(17, .semibold))
        Text(wallpaper.source).font(.system(size: 12)).foregroundStyle(GalleryStyle.labelMuted)
      }
      Text(roomLine).font(.system(size: 12)).foregroundStyle(GalleryStyle.labelMuted)
    }
    .foregroundStyle(GalleryStyle.labelInk)
    .padding(18)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(GalleryStyle.label)
    .overlay(Rectangle().stroke(GalleryStyle.labelEdge, lineWidth: 1))
    .environment(\.colorScheme, .light)
  }

  private var roomLine: String {
    let place: String
    if wallpaper.credits != nil {
      place = wallpaper.title
    } else if wallpaper.source == SundialImporter.sourceName {
      place = "Your 24 Hour scenes"
    } else {
      // The owner's own videos: the title is the file's name, already shown above.
      place = wallpaper.source
    }
    return isCurrent ? "\(place). On your desktop now." : place
  }

  @ViewBuilder private var controls: some View {
    if confirmingRemove {
      VStack(alignment: .leading, spacing: 8) {
        Text("Move this to the Trash? It won't come back to the library.")
          .font(.system(size: 13, weight: .medium))
        HStack {
          Button("Remove") {
            confirmingRemove = false
            model.remove(wallpaper.id)
            onRemoved()
          }
          .tint(GalleryStyle.warning(.light))
          .buttonStyle(.borderedProminent)
          Button("Keep") { confirmingRemove = false }
        }
      }
    } else {
      VStack(spacing: 10) {
        HStack(spacing: 10) {
          if wallpaper.hasDarkVersion {
            Picker("Version", selection: Binding(get: { dark }, set: { showsDark = $0 })) {
              Text("Light").tag(false)
              Text("Dark").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
          }
          Spacer(minLength: 0)
          Button(isFavourite ? "★ Favourite" : "☆ Favourite") { model.toggleFavourite(wallpaper.id) }
          if !isCurrent {
            Button("Show on Desktop") { model.show(wallpaper.id) }
              .buttonStyle(.borderedProminent)
          }
        }
        // Secondary actions, quieter, on their own line.
        HStack(spacing: 16) {
          Spacer(minLength: 0)
          if !wallpaper.isVideo {
            Button("Look Closer") {
              let credit = wallpaper.credit(dark: dark)
              LookCloser.show(wallpaper, credit: credit, picture: model.library.url(of: wallpaper, prefersDark: dark))
            }
            .buttonStyle(.borderless)
          }
          if let phoneFile {
            // macOS's own share menu: AirDrop to the iPhone, Messages, Photos, and so on.
            ShareLink(item: phoneFile) { Text("Send to iPhone…") }
              .buttonStyle(.borderless)
          }
          Button("Remove…") { confirmingRemove = true }
            .buttonStyle(.borderless)
            .foregroundStyle(GalleryStyle.warning(scheme))
        }
      }
    }
  }

  private func titleLine(_ title: String, _ date: String) -> String {
    date.isEmpty ? title : "\(title), \(date)"
  }
}
