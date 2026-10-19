import Foundation

protocol Fetching: Sendable {
  // The body of a GET, refused past `limit` bytes.
  func data(from url: URL, limit: Int) async throws -> Data
}

// Every request Easel makes to the art sources goes through here: https only, to the hosts the
// sources document, with a descriptive User-Agent (Wikimedia requires one with a contact),
// timeouts, and a size cap enforced while streaming, so a wrong or hostile response can't
// fill the disk or hang a download.
struct WebFetcher: Fetching {
  static let userAgent = "Easel/0.1 (personal macOS wallpaper app; abiodunosagie8@gmail.com)"

  static let allowedHosts: Set<String> = [
    "collectionapi.metmuseum.org", "images.metmuseum.org",
    "openaccess-api.clevelandart.org", "openaccess-cdn.clevelandart.org",
    "api.smk.dk", "iip.smk.dk", "iip-thumb.smk.dk",
    "commons.wikimedia.org", "upload.wikimedia.org", "thumb.wikimedia.org",
  ]

  enum FetchError: Error, Equatable {
    case hostNotAllowed(String)
    case status(Int)
    case tooLarge
  }

  private let session: URLSession

  init() {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 30
    // SMK renders 3840 px images on request, which can take a minute.
    configuration.timeoutIntervalForResource = 180
    configuration.httpAdditionalHeaders = ["User-Agent": Self.userAgent]
    session = URLSession(configuration: configuration)
  }

  static func check(_ url: URL) throws {
    guard url.scheme == "https", let host = url.host, allowedHosts.contains(host) else {
      throw FetchError.hostNotAllowed(url.host ?? url.absoluteString)
    }
  }

  func data(from url: URL, limit: Int) async throws -> Data {
    try Self.check(url)
    let (bytes, response) = try await session.bytes(from: url)
    // A redirect could have left the allowed hosts.
    if let final = response.url { try Self.check(final) }
    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
      throw FetchError.status((response as? HTTPURLResponse)?.statusCode ?? 0)
    }
    if response.expectedContentLength > Int64(limit) { throw FetchError.tooLarge }
    var data = Data()
    data.reserveCapacity(Int(max(0, min(response.expectedContentLength, Int64(limit)))))
    for try await byte in bytes {
      data.append(byte)
      if data.count > limit { throw FetchError.tooLarge }
    }
    return data
  }
}
