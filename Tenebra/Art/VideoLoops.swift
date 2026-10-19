import AVFoundation
import Foundation
import UniformTypeIdentifiers

// Looping videos from Wikimedia Commons: a short set chosen by eye for the gallery, each under a
// licence that allows showing it with credit (the credit shows in the menu and the library).
// Commons publishes WebM, which AVFoundation can't open on macOS 27, so every loop plays through
// WebKit (VideoContent).
struct VideoLoops: Sendable {
  static let roomName = "Loops"
  static let source = "Video"
  // Commons' largest file among the chosen loops is 99 MB; anything far past that isn't one of
  // them.
  static let videoLimit = 120 * 1024 * 1024
  static let posterLimit = 20 * 1024 * 1024
  static let infoLimit = 2 * 1024 * 1024
  // A 99 MB loop on a slow connection: half an hour before giving up.
  static let downloadTimeout: TimeInterval = 30 * 60
  static let posterWidth = 3840
  static let posterFile = "poster.jpg"

  // Dark, slow, no text or logos in the picture.
  static let curated: [(pageID: Int, title: String)] = [
    (52_040_283, "Aurora over Saguenay"),
    (197_917_900, "Aurora over Alaska"),
    (109_645_780, "Star Trails"),
    (76_138_323, "Freezing Fog in the Okanagan"),
    (33_649_328, "Rain on a Window"),
    (68_311_894, "Clouds"),
  ]

  let fetcher: Fetching
  let library: WallpaperLibrary

  enum LoopError: Error, Equatable {
    case unreachable, unexpectedAnswer, unusable

    var userMessage: String {
      switch self {
      case .unreachable: "Couldn't reach Wikimedia Commons. Check the connection and try again."
      case .unexpectedAnswer: "Wikimedia Commons answered in a way Tenebra didn't expect. Try again later."
      case .unusable: "A video loop couldn't be used. Try again later."
      }
    }
  }

  struct Candidate: Equatable, Sendable {
    let pageID: Int
    let title: String
    let video: URL
    let fileExtension: String
    let poster: URL
    let page: URL?
    let artist: String
    let license: String
  }

  static func wallpaperID(pageID: Int) -> String { "video-wm-\(pageID)" }
  // Not an ArtSource id, so ArtNotes never looks it up.
  static func creditID(pageID: Int) -> String { "video-\(pageID)" }

  static func infoURL(pageIDs: [Int]) -> URL? {
    ArtQueries.components("https://commons.wikimedia.org/w/api.php", [
      "action": "query", "format": "json", "formatversion": "2", "prop": "imageinfo",
      "iiprop": "url|size|mime|extmetadata", "iiurlwidth": "\(posterWidth)",
      "iiextmetadatafilter": "LicenseShortName|License|Artist",
      "pageids": pageIDs.map(String.init).joined(separator: "|"),
    ])
  }

  // The curated loops in the answer: videos in a format WebKit plays, small enough, under a
  // licence that allows them.
  static func parse(_ data: Data) throws -> [Candidate] {
    struct Field: Decodable { let value: String? }
    struct Info: Decodable {
      let url: String?
      let thumburl: String?
      let descriptionurl: String?
      let mime: String?
      let size: Int?
      let extmetadata: [String: Field]?
    }
    struct Page: Decodable { let pageid: Int?; let imageinfo: [Info]? }
    struct Query: Decodable { let pages: [Page]? }
    struct Response: Decodable { let query: Query? }
    let pages = try JSONDecoder().decode(Response.self, from: data).query?.pages ?? []
    return pages.compactMap { page in
      guard let pageID = page.pageid, let title = curated.first(where: { $0.pageID == pageID })?.title,
            let info = page.imageinfo?.first,
            let fileExtension = videoExtension(info.mime), (info.size ?? .max) <= videoLimit,
            let video = info.url.flatMap(URL.init(string:)), video.scheme == "https",
            let poster = info.thumburl.flatMap(URL.init(string:)), poster.scheme == "https",
            let license = SourceParsers.creditedLicense(info.extmetadata?["LicenseShortName"]?.value)
      else { return nil }
      return Candidate(pageID: pageID, title: title, video: video, fileExtension: fileExtension, poster: poster,
                       page: SourceParsers.pageURL(info.descriptionurl),
                       artist: SourceParsers.stripHTML(info.extmetadata?["Artist"]?.value), license: license)
    }
  }

  static func videoExtension(_ mime: String?) -> String? {
    switch mime {
    case "video/webm": "webm"
    case "video/mp4": "mp4"
    default: nil
    }
  }

  // The curated loops not in the library and not removed by the owner, in the curated order.
  func missing(skipping removed: Set<String>) async throws -> [Candidate] {
    let wanted = Self.curated.map(\.pageID).filter {
      let id = Self.wallpaperID(pageID: $0)
      return !library.contains(id) && !removed.contains(id)
    }
    guard !wanted.isEmpty, let url = Self.infoURL(pageIDs: wanted) else { return [] }
    let data: Data
    do { data = try await fetcher.data(from: url, limit: Self.infoLimit) } catch { throw LoopError.unreachable }
    let found: [Candidate]
    do { found = try Self.parse(data) } catch { throw LoopError.unexpectedAnswer }
    return wanted.compactMap { id in found.first { $0.pageID == id } }
  }

  // Downloads one loop and its poster and hangs it in the Loops room.
  func add(_ candidate: Candidate) async throws -> String {
    let poster: Data, video: Data
    do {
      poster = try await fetcher.data(from: candidate.poster, limit: Self.posterLimit)
      video = try await fetcher.data(from: candidate.video, limit: Self.videoLimit)
    } catch {
      throw LoopError.unreachable
    }
    guard ImageCheck.inspect(poster) != nil else { throw LoopError.unusable }
    let credit = Credit(id: Self.creditID(pageID: candidate.pageID), title: candidate.title, artist: candidate.artist,
                        date: "", source: ArtSource.wikimedia.name, license: candidate.license,
                        page: candidate.page?.absoluteString ?? "")
    let videoFile = OwnVideo.videoFile(extension: candidate.fileExtension)
    let id = Self.wallpaperID(pageID: candidate.pageID)
    let wallpaper = Wallpaper(id: id, title: Self.roomName, source: Self.source, light: Self.posterFile, dark: Self.posterFile,
                              credits: .init(light: credit, dark: credit), video: videoFile)
    try library.install(wallpaper, files: [Self.posterFile: poster, videoFile: video])
    return id
  }
}

// The owner's own MP4 or MOV: copied into the library, with a frame from a second in as its
// poster, in the "Your Videos" room.
enum OwnVideo {
  static let source = "Your Videos"
  static let types: [UTType] = [.mpeg4Movie, .quickTimeMovie]
  // A desktop loop, not a film: anything bigger is refused rather than filling the disk.
  static let sizeLimit = 2 * 1024 * 1024 * 1024
  // Folder names stay well inside the file system's 255-byte limit.
  static let nameLength = 40

  enum OwnError: Error, Equatable {
    case tooLarge, unreadable

    var userMessage: String {
      switch self {
      case .tooLarge: "That video is over 2 GB. Choose a shorter loop."
      case .unreadable: "That video couldn't be read. Try an MP4 or MOV file."
      }
    }
  }

  // Tenebra's own names for the video in a wallpaper folder; nothing else is ever played.
  static let videoFiles: Set<String> = ["loop.webm", "loop.mp4", "loop.mov"]

  static func videoFile(extension fileExtension: String) -> String {
    switch fileExtension.lowercased() {
    case "webm": "loop.webm"
    case "mov": "loop.mov"
    default: "loop.mp4"
    }
  }

  static func wallpaperID(name: String) -> String {
    ArtDiscovery.safeID("video-own-\(name.prefix(nameLength))-\(UUID().uuidString.prefix(8))")
  }

  static func add(_ chosen: URL, to library: WallpaperLibrary) async throws -> String {
    // The file itself, not a link to it (a copied link would point outside the library).
    let file = chosen.resolvingSymlinksInPath()
    let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
    guard size <= sizeLimit else { throw OwnError.tooLarge }
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: VideoLoops.posterWidth, height: VideoLoops.posterWidth)
    guard let frame = try? await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image,
          let poster = PhoneComposer.jpeg(frame)
    else { throw OwnError.unreadable }
    let name = chosen.deletingPathExtension().lastPathComponent
    let id = wallpaperID(name: name)
    let videoFile = videoFile(extension: file.pathExtension)
    let wallpaper = Wallpaper(id: id, title: String(name.prefix(80)), source: source, light: VideoLoops.posterFile,
                              dark: VideoLoops.posterFile, video: videoFile)
    try library.install(wallpaper, files: [VideoLoops.posterFile: poster], copies: [videoFile: file])
    return id
  }
}
