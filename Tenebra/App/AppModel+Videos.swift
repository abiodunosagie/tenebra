import Foundation
import os

// Video loops: the curated set from Wikimedia Commons, and the owner's own files.
extension AppModel {
  // Downloads the curated loops not yet in the library, one at a time, saying how it goes.
  func addVideoLoops() {
    guard beginAddingVideos() else { return }
    say("Looking for video loops…")
    let loops = VideoLoops(fetcher: WebFetcher(resourceTimeout: VideoLoops.downloadTimeout), library: library)
    let removed = choices.removed
    Task {
      do {
        let missing = try await loops.missing(skipping: removed)
        if missing.isEmpty {
          say("All the video loops are in your library.")
        } else {
          let added = await download(missing, with: loops)
          say(added == missing.count ? "Added \(added) video loop\(added == 1 ? "" : "s") to \(VideoLoops.roomName)."
            : "Added \(added) of \(missing.count) video loops. Try again later for the rest.")
        }
      } catch {
        say((error as? VideoLoops.LoopError ?? .unexpectedAnswer).userMessage)
      }
      endAddingVideos()
    }
  }

  // Returns how many were added; each appears in the library as soon as it is in.
  private func download(_ candidates: [VideoLoops.Candidate], with loops: VideoLoops) async -> Int {
    var added = 0
    for (number, candidate) in candidates.enumerated() {
      say("Downloading video loop \(number + 1) of \(candidates.count)…")
      do {
        _ = try await Task.detached(priority: .utility) { try await loops.add(candidate) }.value
        added += 1
        reload()
      } catch {
        Logger.app.error("Adding video loop \(candidate.pageID, privacy: .public) failed: \(String(describing: error), privacy: .public)")
      }
    }
    return added
  }

  // Copies the owner's own MP4 or MOV into the library and puts it on the desktop.
  func addOwnVideo(_ file: URL) {
    let library = library
    say("Adding \(file.lastPathComponent)…")
    Task {
      do {
        let id = try await Task.detached(priority: .userInitiated) { try await OwnVideo.add(file, to: library) }.value
        reload()
        show(id)
        say("Added \(file.deletingPathExtension().lastPathComponent) to \(OwnVideo.source).")
      } catch let error as OwnVideo.OwnError {
        say(error.userMessage)
      } catch {
        // The copy into the library failed (disk full, say). The path stays out of the log.
        Logger.app.error("Adding a video failed: \(error.localizedDescription, privacy: .private)")
        say("Tenebra couldn't copy that video into its library.")
      }
    }
  }
}
