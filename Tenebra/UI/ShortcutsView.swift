import KeyboardShortcuts
import SwiftUI

// The global shortcuts, changed by clicking a field and pressing new keys (or cleared with its x).
struct ShortcutsView: View {
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Keyboard shortcuts").font(GalleryStyle.serif(18, .semibold))
      Text("They work from any app.").font(.system(size: 12)).foregroundStyle(GalleryStyle.muted(scheme))
      Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
        row("Next wallpaper", .nextWallpaper)
        row("Favourite the wallpaper on the desktop", .toggleFavourite)
        row("Open the library", .openLibrary)
      }
    }
    .padding(20)
    .background(GalleryStyle.wall(scheme))
    .foregroundStyle(GalleryStyle.ink(scheme))
  }

  private func row(_ title: String, _ name: KeyboardShortcuts.Name) -> some View {
    GridRow {
      Text(title).font(.system(size: 13))
      KeyboardShortcuts.Recorder(for: name)
    }
  }
}
