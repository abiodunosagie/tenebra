import Foundation

// Look Closer's tiles, kept in Caches (macOS may clear them; they are made again on the next
// look). One folder per painting holds the full scan's pyramid. Every build works in its own
// temporary place and moves in only when finished, so two looks at once never meet.
struct ScanStore: Sendable {
  // A scan that couldn't be fetched isn't asked for again for a day.
  static let retryAfter: TimeInterval = 24 * 60 * 60

  let fetcher: Fetching
  let root: URL

  static var standardRoot: URL {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appending(path: "com.abiodunosagie.Tenebra/LookCloser", directoryHint: .isDirectory)
  }

  func folder(for key: String) -> URL {
    root.appending(path: ArtDiscovery.safeID(key), directoryHint: .isDirectory)
  }

  private func failureMark(for key: String) -> URL {
    root.appending(path: "\(ArtDiscovery.safeID(key)).failed")
  }

  private func scratch(_ name: String) -> URL {
    root.appending(path: "\(DynamicHEIC.scratchPrefix)\(name)-\(UUID().uuidString)")
  }

  // Temporary builds left by a quit part way through.
  func removeLeftovers() {
    let items = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
    for item in items where item.hasPrefix(DynamicHEIC.scratchPrefix) {
      try? FileManager.default.removeItem(at: root.appending(path: item))
    }
  }

  func cached(_ key: String) -> TilePyramid? {
    TilePyramid.read(from: folder(for: key))
  }

  func recentlyFailed(_ key: String, now: Date = .now) -> Bool {
    let mark = failureMark(for: key)
    guard let date = (try? mark.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    else { return false }
    return now.timeIntervalSince(date) < Self.retryAfter
  }

  // Tiles of the library's own copy, for the moment the window opens. The caller deletes the
  // returned folder when the full scan replaces it.
  func cutPreview(of picture: URL) async throws -> (pyramid: TilePyramid, folder: URL) {
    let folder = scratch("preview")
    let pyramid = try await Task.detached(priority: .userInitiated) {
      try TilePyramid.build(from: picture, into: folder, maxSide: Originals.maxSide)
    }.value
    return (pyramid, folder)
  }

  // The museum's full scan, fetched, cut and moved into place. A failure is remembered.
  func fetchAndCut(creditID: String, key: String) async throws -> TilePyramid {
    do {
      let scan = try await download(creditID: creditID)
      let built = scratch("tiles")
      let destination = folder(for: key)
      return try await Task.detached(priority: .userInitiated) {
        defer {
          try? FileManager.default.removeItem(at: scan)
          try? FileManager.default.removeItem(at: built)
        }
        let pyramid = try TilePyramid.build(from: scan, into: built, maxSide: Originals.maxSide)
        // Another look may have finished first; either result is the same picture.
        if TilePyramid.read(from: destination) == nil {
          try? FileManager.default.removeItem(at: destination)
          try FileManager.default.moveItem(at: built, to: destination)
        }
        return pyramid
      }.value
    } catch {
      try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      try? Data().write(to: failureMark(for: key))
      throw error
    }
  }

  // Writes the scan to a temporary file and lets the downloaded bytes go before the cut.
  private func download(creditID: String) async throws -> URL {
    guard let lookup = Originals.lookupURL(for: creditID) else { throw CocoaError(.fileNoSuchFile) }
    let answer = try await fetcher.data(from: lookup, limit: Originals.lookupLimit)
    guard let image = try Originals.imageURL(for: creditID, in: answer) else { throw CocoaError(.fileNoSuchFile) }
    let data = try await fetcher.data(from: image, limit: Originals.downloadLimit)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let scan = scratch("scan")
    try data.write(to: scan)
    return scan
  }
}
