import Foundation

// Paintings the owner adds by name (the Add a Painting panel).
extension AppModel {
  func artPicks() -> ArtPicks {
    ArtPicks(fetcher: WebFetcher(), library: library, screen: Self.largestScreen(), canvasAspect: Self.widestAspect())
  }

  // Hangs a painting the owner chose by name and puts it on the desktop straight away. Returns
  // what went wrong, or nil. A painting removed before comes back once it is hung; if hanging it
  // fails, it stays removed.
  func addPick(_ candidate: ArtCandidate) async -> String? {
    let wasRemoved = choices.removed.contains(ArtDiscovery.wallpaperID(for: candidate))
      || choices.removedArt.contains(candidate.id)
    let picks = artPicks()
    let id: String
    do {
      id = try await Task.detached(priority: .userInitiated) { try await picks.add(candidate) }.value
    } catch ArtPicks.PickError.alreadyInLibrary where wasRemoved {
      // Its folder never made it to the Trash; taking it off the removed list shows it again.
      id = ArtDiscovery.wallpaperID(for: candidate)
    } catch let error as ArtPicks.PickError {
      return error.userMessage
    } catch {
      return ArtPicks.PickError.unreadable.userMessage
    }
    if wasRemoved { restore(id, artID: candidate.id) }
    reload()
    show(id)
    refreshNotes()
    return nil
  }
}
