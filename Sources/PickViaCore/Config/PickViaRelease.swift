import Foundation

public struct PickViaReleaseVersion: Comparable, Sendable {
  private let components: [Int]

  public init?(_ value: String) {
    let parts = value.split(separator: ".", omittingEmptySubsequences: false)
    guard (1...3).contains(parts.count) else { return nil }
    var components: [Int] = []
    for part in parts {
      guard (1...9).contains(part.utf8.count), part.utf8.allSatisfy({ (48...57).contains($0) }),
        part == "0" || part.first != "0", let number = Int(part) else { return nil }
      components.append(number)
    }
    self.components = components + Array(repeating: 0, count: 3 - components.count)
  }

  public var label: String { components.map(String.init).joined(separator: ".") }

  public static func < (lhs: Self, rhs: Self) -> Bool {
    lhs.components.lexicographicallyPrecedes(rhs.components)
  }
}

public struct PickViaRelease: Equatable, Sendable {
  public static let releasesPage = URL(string: "https://github.com/kiteretsu903/pick-via/releases")!
  private static let endpoint = URL(string: "https://api.github.com/repos/kiteretsu903/pick-via/releases/latest")!
  public let version: PickViaReleaseVersion
  public let versionLabel: String
  public let page: URL

  public enum CheckError: Error, Equatable, Sendable {
    case connection, busy, unavailable
  }

  public static func notes(forInstalledVersion value: String) -> URL? {
    guard PickViaReleaseVersion(value) != nil, value.contains(".") else { return nil }
    return releasesPage.appending(path: "tag/v\(value)")
  }

  public static func latest() async throws -> Self {
    try await fetchLatest(from: endpoint)
  }

  #if PICKVIA_E2E_AUTOMATION
    public static func fixtureLatest(port: UInt16) async throws -> Self {
      let url = URL(string: "http://127.0.0.1:\(port)/repos/kiteretsu903/pick-via/releases/latest")!
      return try await fetchLatest(from: url)
    }
  #endif

  private static func fetchLatest(from endpoint: URL) async throws -> Self {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.urlCredentialStorage = nil
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.timeoutIntervalForRequest = 8
    configuration.timeoutIntervalForResource = 8
    configuration.waitsForConnectivity = false
    let session = URLSession(configuration: configuration, delegate: ReleaseRequestDelegate(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(url: endpoint)
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    request.setValue("PickVia-Release-Check/1", forHTTPHeaderField: "User-Agent")
    request.setValue("*", forHTTPHeaderField: "Accept-Language")
    do {
      let (bytes, response) = try await session.bytes(for: request)
      guard let http = response as? HTTPURLResponse, http.url == endpoint else { throw CheckError.unavailable }
      let remaining = http.value(forHTTPHeaderField: "X-RateLimit-Remaining")
      let retryAfter = http.value(forHTTPHeaderField: "Retry-After")
      if http.statusCode != 403 || remaining == "0" || retryAfter != nil {
        try validateStatus(http.statusCode, rateLimitRemaining: remaining, retryAfter: retryAfter)
      }
      guard http.expectedContentLength <= maximumBytes else { throw CheckError.unavailable }
      var data = Data()
      for try await byte in bytes {
        guard data.count < maximumBytes else { throw CheckError.unavailable }
        data.append(byte)
      }
      if http.statusCode == 403 { try validateStatus(403, rateLimitRemaining: remaining, body: data) }
      return try decode(data)
    } catch let error as CheckError {
      throw error
    } catch {
      try Task.checkCancellation()
      throw CheckError.connection
    }
  }

  private static let maximumBytes = 262_144

  static func validateStatus(_ status: Int, rateLimitRemaining: String?, retryAfter: String? = nil, body: Data? = nil) throws {
    struct ErrorBody: Decodable { let message: String }
    if status == 429 { throw CheckError.busy }
    if status == 403 {
      let message = body.flatMap { try? JSONDecoder().decode(ErrorBody.self, from: $0) }?.message
      if rateLimitRemaining == "0" || retryAfter != nil || message?.localizedCaseInsensitiveContains("secondary rate limit") == true {
        throw CheckError.busy
      }
    }
    guard status == 200 else { throw CheckError.unavailable }
  }

  static func decode(_ data: Data) throws -> Self {
    struct Metadata: Decodable {
      let tag_name: String
      let draft: Bool
      let prerelease: Bool
    }
    guard data.count <= maximumBytes, let metadata = try? JSONDecoder().decode(Metadata.self, from: data),
      !metadata.draft, !metadata.prerelease, metadata.tag_name.hasPrefix("v") else { throw CheckError.unavailable }
    let displayVersion = String(metadata.tag_name.dropFirst())
    guard let version = PickViaReleaseVersion(displayVersion), let page = notes(forInstalledVersion: displayVersion)
    else { throw CheckError.unavailable }
    return Self(version: version, versionLabel: displayVersion, page: page)
  }
}

private final class ReleaseRequestDelegate: NSObject, URLSessionTaskDelegate {
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest) async -> URLRequest? { nil }

  func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge)
    async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
    Self.disposition(for: challenge)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge)
    async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
    Self.disposition(for: challenge)
  }

  private static func disposition(for challenge: URLAuthenticationChallenge)
    -> (URLSession.AuthChallengeDisposition, URLCredential?) {
    challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
      ? (.performDefaultHandling, nil) : (.cancelAuthenticationChallenge, nil)
  }
}
