import XCTest
@testable import Tenebra

// The real fetcher against a stub URL loader: redirects, status codes, size cap, User-Agent.
final class WebFetcherTests: XCTestCase {
  // Answers each request from a table: a body, a status, or a redirect. Records what was asked.
  final class StubProtocol: URLProtocol, @unchecked Sendable {
    enum Reply { case body(Data, status: Int), redirect(URL) }
    nonisolated(unsafe) static var replies: [URL: Reply] = [:]
    nonisolated(unsafe) static var requested: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
      Self.requested.append(request)
      guard let url = request.url, let reply = Self.replies[url] else {
        client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
        return
      }
      switch reply {
      case let .body(data, status):
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Length": "\(data.count)"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
      case let .redirect(target):
        let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": target.absoluteString])!
        client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
      }
    }

    override func stopLoading() {}
  }

  private var fetcher: WebFetcher!
  private let met = URL(string: "https://collectionapi.metmuseum.org/a")!
  private let image = URL(string: "https://images.metmuseum.org/b.jpg")!
  private let wikimedia = URL(string: "https://commons.wikimedia.org/w/api.php")!

  override func setUp() {
    StubProtocol.replies = [:]
    StubProtocol.requested = []
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubProtocol.self]
    fetcher = WebFetcher(configuration: configuration)
  }

  func testReturnsTheBody() async throws {
    StubProtocol.replies[met] = .body(Data("ok".utf8), status: 200)
    let data = try await fetcher.data(from: met, limit: 10)
    XCTAssertEqual(String(decoding: data, as: UTF8.self), "ok")
  }

  func testNon200IsAnError() async {
    StubProtocol.replies[met] = .body(Data(), status: 404)
    await XCTAssertThrowsErrorAsync(try await fetcher.data(from: met, limit: 10), WebFetcher.FetchError.status(404))
  }

  func testBodyOverTheLimitIsRefused() async {
    StubProtocol.replies[met] = .body(Data(count: 100), status: 200)
    await XCTAssertThrowsErrorAsync(try await fetcher.data(from: met, limit: 10), WebFetcher.FetchError.tooLarge)
  }

  func testRedirectToAnAllowedHostIsFollowed() async throws {
    StubProtocol.replies[met] = .redirect(image)
    StubProtocol.replies[image] = .body(Data("img".utf8), status: 200)
    let data = try await fetcher.data(from: met, limit: 10)
    XCTAssertEqual(String(decoding: data, as: UTF8.self), "img")
  }

  func testRedirectElsewhereIsNeverRequested() async {
    let evil = URL(string: "https://evil.example.com/x")!
    StubProtocol.replies[met] = .redirect(evil)
    StubProtocol.replies[evil] = .body(Data("x".utf8), status: 200)
    await XCTAssertThrowsErrorAsync(try await fetcher.data(from: met, limit: 10), WebFetcher.FetchError.hostNotAllowed("evil.example.com"))
    XCTAssertFalse(StubProtocol.requested.contains { $0.url == evil })
  }

  func testContactOnlyGoesToWikimedia() async throws {
    StubProtocol.replies[met] = .body(Data(), status: 200)
    StubProtocol.replies[wikimedia] = .body(Data(), status: 200)
    _ = try await fetcher.data(from: met, limit: 10)
    _ = try await fetcher.data(from: wikimedia, limit: 10)
    let agents = StubProtocol.requested.map { $0.value(forHTTPHeaderField: "User-Agent") ?? "" }
    XCTAssertFalse(agents[0].contains("@"))
    XCTAssertTrue(agents[1].contains("@"))
  }

  func testDisallowedHostIsNeverRequested() async {
    await XCTAssertThrowsErrorAsync(try await fetcher.data(from: URL(string: "https://evil.example.com/x")!, limit: 10),
                                    WebFetcher.FetchError.hostNotAllowed("evil.example.com"))
    XCTAssertTrue(StubProtocol.requested.isEmpty)
  }
}

private func XCTAssertThrowsErrorAsync<T>(_ expression: @autoclosure () async throws -> T,
                                          _ expected: WebFetcher.FetchError,
                                          file: StaticString = #filePath, line: UInt = #line) async {
  do {
    _ = try await expression()
    XCTFail("expected \(expected)", file: file, line: line)
  } catch {
    XCTAssertEqual(error as? WebFetcher.FetchError, expected, file: file, line: line)
  }
}
