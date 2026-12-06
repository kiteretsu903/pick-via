import Foundation

public enum URLValidationError: Error, Equatable, Sendable { case unsupportedURL, invalidInvocation }

public struct ValidatedRoute: Equatable, Sendable {
  public let kind: RouteKind
  public let url: URL

  public init(kind: RouteKind, url: URL) { self.kind = kind; self.url = url }
}

public enum URLValidator {
  public static func hasValidExplicitPort(_ url: URL) -> Bool {
    if let port = url.port { return (1...65_535).contains(port) }
    return URLComponents(url: url, resolvingAgainstBaseURL: false)?.rangeOfPort == nil
  }

  public static func validate(_ url: URL) throws -> ValidatedRoute {
    switch url.scheme?.lowercased() {
    case "http", "https":
      guard let host = url.host, !host.isEmpty, hasValidExplicitPort(url) else { throw URLValidationError.unsupportedURL }
      return ValidatedRoute(kind: .web, url: url)
    case "mailto": return ValidatedRoute(kind: .mail, url: url)
    default: throw URLValidationError.unsupportedURL
    }
  }
}
