import Foundation

protocol Fetching: Sendable {
  // The body of a GET, refused past `limit` bytes.
  func data(from url: URL, limit: Int) async throws -> Data
}

// Every request Tenebra makes to the art sources goes through here: https only, to the hosts the
// sources document, redirects checked BEFORE they are followed (so nothing is ever sent to
// another host), timeouts, and a size cap enforced on every chunk as it arrives, so a wrong or
// hostile response can't fill memory or hang a download.
struct WebFetcher: Fetching {
  static let userAgent = "Tenebra/0.1 (personal macOS wallpaper app)"
  // The Wikimedia projects (Commons, Wikidata, Wikipedia) ask for a contact in the User-Agent;
  // the museums get no email.
  static let wikimediaUserAgent = "Tenebra/0.1 (personal macOS wallpaper app; abiodunosagie8@gmail.com)"

  static let allowedHosts: Set<String> = [
    "collectionapi.metmuseum.org", "images.metmuseum.org",
    "openaccess-api.clevelandart.org", "openaccess-cdn.clevelandart.org",
    "api.smk.dk", "iip.smk.dk", "iip-thumb.smk.dk",
    "commons.wikimedia.org", "upload.wikimedia.org", "thumb.wikimedia.org",
    // Painting stories and artist birthdays (ArtNotes).
    "www.wikidata.org", "en.wikipedia.org",
    // Sunrise, sunset and the weather in Lagos (Sky).
    "api.open-meteo.com",
  ]

  enum FetchError: Error, Equatable {
    case hostNotAllowed(String)
    case status(Int)
    case tooLarge
  }

  private let configuration: URLSessionConfiguration

  // Tests pass a configuration with a stub URLProtocol.
  // `resourceTimeout` is how long a whole download may take: 3 minutes covers a painting (SMK
  // renders 3840 px images on request, which can take a minute); a video loop gets longer.
  init(configuration: URLSessionConfiguration = .ephemeral, resourceTimeout: TimeInterval = 180) {
    configuration.timeoutIntervalForRequest = 30
    configuration.timeoutIntervalForResource = resourceTimeout
    self.configuration = configuration
  }

  static func check(_ url: URL) throws {
    guard url.scheme == "https", let host = url.host, allowedHosts.contains(host) else {
      throw FetchError.hostNotAllowed(url.host ?? url.absoluteString)
    }
  }

  static func userAgent(for url: URL) -> String {
    let host = url.host ?? ""
    let wikimedia = ["wikimedia.org", "wikidata.org", "wikipedia.org"]
      .contains { host == $0 || host.hasSuffix(".\($0)") }
    return wikimedia ? wikimediaUserAgent : userAgent
  }

  func data(from url: URL, limit: Int) async throws -> Data {
    try Self.check(url)
    var request = URLRequest(url: url)
    request.setValue(Self.userAgent(for: url), forHTTPHeaderField: "User-Agent")
    let loader = Loader(limit: limit)
    // One session per request: the delegate holds this request's state.
    let session = URLSession(configuration: configuration, delegate: loader, delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        loader.start(session.dataTask(with: request), continuation: continuation)
      }
    } onCancel: {
      loader.cancel()
    }
  }
}

// Collects one response, checking each redirect, the status and the running size.
private final class Loader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private let limit: Int
  private let lock = NSLock()
  private var received = Data()
  private var failure: Error?
  private var continuation: CheckedContinuation<Data, Error>?
  private var task: URLSessionDataTask?
  private var cancelled = false

  init(limit: Int) {
    self.limit = limit
  }

  func start(_ task: URLSessionDataTask, continuation: CheckedContinuation<Data, Error>) {
    let cancelledEarly = lock.withLock { () -> Bool in
      self.task = task
      self.continuation = continuation
      return cancelled
    }
    task.resume()
    if cancelledEarly { task.cancel() }
  }

  // The caller's task was cancelled; may arrive before start().
  func cancel() {
    lock.withLock { () -> URLSessionDataTask? in
      cancelled = true
      return task
    }?.cancel()
  }

  private func fail(_ error: Error, _ task: URLSessionTask) {
    lock.withLock { if failure == nil { failure = error } }
    task.cancel()
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
    guard let url = request.url, (try? WebFetcher.check(url)) != nil else {
      fail(WebFetcher.FetchError.hostNotAllowed(request.url?.host ?? ""), task)
      completionHandler(nil)
      return
    }
    var next = request
    next.setValue(WebFetcher.userAgent(for: url), forHTTPHeaderField: "User-Agent")
    completionHandler(next)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                  completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    if status != 200 {
      fail(WebFetcher.FetchError.status(status), dataTask)
      completionHandler(.cancel)
    } else if response.expectedContentLength > Int64(limit) {
      fail(WebFetcher.FetchError.tooLarge, dataTask)
      completionHandler(.cancel)
    } else {
      completionHandler(.allow)
    }
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    let overLimit = lock.withLock { () -> Bool in
      received.append(data)
      return received.count > limit
    }
    if overLimit { fail(WebFetcher.FetchError.tooLarge, dataTask) }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    let (continuation, result): (CheckedContinuation<Data, Error>?, Result<Data, Error>) = lock.withLock {
      defer { self.continuation = nil }
      if let failure { return (self.continuation, .failure(failure)) }
      if let error { return (self.continuation, .failure(error)) }
      return (self.continuation, .success(received))
    }
    continuation?.resume(with: result)
  }
}
