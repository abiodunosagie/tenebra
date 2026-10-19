import AppKit
import SwiftUI

// "Add a Painting": search Wikimedia Commons by name, pick a result, and it hangs in Your Picks
// and goes on the desktop. Only public-domain scans are offered.
struct AddPaintingView: View {
  let model: AppModel
  let done: () -> Void
  @Environment(\.colorScheme) private var scheme
  @State private var text = ""
  @State private var results: [ArtCandidate] = []
  @State private var searching = false
  @State private var adding: String?
  @State private var note: String?
  // Counts searches, so an older one that answers late can't replace newer results.
  @State private var searchNumber = 0
  // Typing goes to the search box from the moment the panel opens.
  @FocusState private var fieldFocused: Bool

  private let columns = [GridItem(.adaptive(minimum: 150), spacing: 14)]

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Add a painting").font(GalleryStyle.serif(18, .semibold))
      HStack {
        TextField("Painting or artist, for example Vermeer Girl with a Pearl Earring", text: $text)
          .textFieldStyle(.roundedBorder)
          .focused($fieldFocused)
          .onSubmit(search)
        Button("Search", action: search)
          .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || searching)
      }
      if let note {
        Text(note).font(.system(size: 12)).foregroundStyle(GalleryStyle.muted(scheme))
      }
      ScrollView {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
          ForEach(results, id: \.id) { candidate in
            Button { add(candidate) } label: { result(candidate) }
              .buttonStyle(.plain)
              .disabled(adding != nil)
          }
        }
      }
      .frame(minHeight: 120)
      if searching { ProgressView().controlSize(.small) }
    }
    .padding(20)
    .frame(width: 560, height: 520)
    .onAppear { fieldFocused = true }
    // Solid, so the rooms behind don't show through the results.
    .background(GalleryStyle.wall(scheme))
    .foregroundStyle(GalleryStyle.ink(scheme))
  }

  private func result(_ candidate: ArtCandidate) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      RemoteImage(url: candidate.preview)
        .frame(width: 150, height: 110)
        .clipped()
        .overlay(alignment: .center) {
          if adding == candidate.id { ProgressView().controlSize(.small) }
        }
      Text(candidate.title).font(.system(size: 12, weight: .medium)).lineLimit(2)
      Text([candidate.artist, candidate.date].filter { !$0.isEmpty }.joined(separator: ", "))
        .font(.system(size: 11)).foregroundStyle(GalleryStyle.muted(scheme)).lineLimit(1)
    }
    .frame(width: 150, alignment: .leading)
    .contentShape(Rectangle())
  }

  private func search() {
    let query = text
    searchNumber += 1
    let number = searchNumber
    searching = true
    note = nil
    Task {
      do {
        let found = try await model.artPicks().search(query)
        guard number == searchNumber else { return }
        results = found
        note = found.isEmpty ? "No public-domain scans found. Try the painting's title and the artist's surname." : nil
      } catch {
        guard number == searchNumber else { return }
        results = []
        note = ArtPicks.PickError.unreachable.userMessage
      }
      searching = false
    }
  }

  private func add(_ candidate: ArtCandidate) {
    adding = candidate.id
    Task {
      if let problem = await model.addPick(candidate) {
        note = problem
        adding = nil
      } else {
        done()
      }
    }
  }
}

// A remote preview, fetched through the art fetcher (https, allowed hosts, size cap).
struct RemoteImage: View {
  let url: URL
  @State private var image: NSImage?

  var body: some View {
    ZStack {
      Rectangle().fill(Color.black.opacity(0.06))
      if let image {
        Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
      }
    }
    .task(id: url) {
      guard let data = try? await WebFetcher().data(from: url, limit: 4 * 1024 * 1024),
            ImageCheck.inspect(data) != nil, !Task.isCancelled
      else { return }
      image = NSImage(data: data)
    }
  }
}
