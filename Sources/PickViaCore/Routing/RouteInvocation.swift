import Foundation

public enum RoutingIntent: Equatable, Sendable { case applyRules, choose }

public struct RouteInvocation: Equatable, Sendable {
  public let route: ValidatedRoute
  public let intent: RoutingIntent

  public init(nativeFileURL url: URL) throws {
    guard RoutedFile.isLocalURL(url) else { throw URLValidationError.unsupportedURL }
    route = ValidatedRoute(kind: .file, url: url)
    intent = .applyRules
  }

  public init(url: URL) throws {
    guard url.scheme?.lowercased() == "pickvia" else {
      route = try URLValidator.validate(url)
      intent = .applyRules
      return
    }
    switch url.absoluteString.prefix(while: { $0 != "?" }).lowercased() {
    case "pickvia://open": intent = .applyRules
    case "pickvia://choose": intent = .choose
    default: throw URLValidationError.invalidInvocation
    }
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      components.percentEncodedFragment == nil,
      let items = components.queryItems, items.count == 1, let item = items.first, item.name == "url",
      let payload = item.value, !payload.isEmpty,
      !payload.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
      let destination = URL(string: payload, encodingInvalidCharacters: false),
      let validated = try? URLValidator.validate(destination)
    else { throw URLValidationError.invalidInvocation }
    route = validated
  }
}
