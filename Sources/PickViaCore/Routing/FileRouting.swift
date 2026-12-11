import Foundation
import UniformTypeIdentifiers

public enum FileMatch: Hashable, Codable, Identifiable, Sendable {
  case fileExtension(String)
  case contentType(String)

  public var id: Self { self }

  public init?(extension value: String) {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    let text = (trimmed.hasPrefix(".") ? String(trimmed.dropFirst()) : trimmed).lowercased()
    guard !text.isEmpty, text.utf8.count <= 64,
      text.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "-+_".unicodeScalars.contains($0) })
    else { return nil }
    self = .fileExtension(text)
  }

  public var title: String {
    switch self {
    case .fileExtension(let value): ".\(value)"
    case .contentType(let value): UTType(value)?.localizedDescription ?? value
    }
  }

  var isValid: Bool {
    switch self {
    case .fileExtension(let value): return FileMatch(extension: value) == self
    case .contentType(let value):
      if let type = UTType(value) {
        return type.conforms(to: .data) && !type.conforms(to: .executable)
          && !type.conforms(to: .directory) && !type.conforms(to: .package)
      }
      // Keep saved rules loadable when the app defining a custom UTType is uninstalled.
      return !value.isEmpty && value.utf8.count <= 256 && value.contains(".")
        && !value.hasPrefix(".") && !value.hasSuffix(".") && !value.contains("..")
        && value.utf8.allSatisfy {
          (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
            || $0 == 45 || $0 == 46 || $0 == 95
        }
    }
  }
}

public struct RoutedFile: Equatable, Sendable {
  public let url: URL
  public let matchKeys: [FileMatch]
  public let contentType: UTType?

  public static func isLocalURL(_ url: URL) -> Bool {
    guard url.isFileURL, let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      components.percentEncodedQuery == nil, components.percentEncodedFragment == nil,
      components.percentEncodedUser == nil, components.percentEncodedPassword == nil, components.port == nil,
      url.path(percentEncoded: false).hasPrefix("/"), !url.path(percentEncoded: false).contains("\0")
    else { return false }
    let host = components.percentEncodedHost?.lowercased() ?? ""
    return host.isEmpty || host == "localhost"
  }

  public init?(url: URL) {
    guard Self.isLocalURL(url) else { return nil }
    let resolved = url.resolvingSymlinksInPath()
    guard let values = try? resolved.resourceValues(forKeys: [.isRegularFileKey, .contentTypeKey]),
      values.isRegularFile == true, FileManager.default.isReadableFile(atPath: resolved.path),
      values.contentType?.conforms(to: .executable) != true
    else { return nil }
    self.url = url
    contentType = values.contentType
    var keys: [FileMatch] = []
    if let suffix = FileMatch(extension: url.pathExtension) { keys.append(suffix) }
    if let type = contentType { keys.append(.contentType(type.identifier)) }
    matchKeys = keys
  }

  public var suggestedMatch: FileMatch? { matchKeys.first }
}

public struct FileApplicationChoice: Codable, Equatable, Identifiable, Sendable {
  public var id: String { bundleIdentifier }
  public let bundleIdentifier: String
  public let applicationPath: String?
  public var isIncluded: Bool

  public init(bundleIdentifier: String, applicationPath: String? = nil, isIncluded: Bool = true) {
    self.bundleIdentifier = bundleIdentifier
    self.applicationPath = applicationPath
    self.isIncluded = isIncluded
  }
}

public struct FileHandler: Codable, Equatable, Identifiable, Sendable {
  public let id: UUID
  public var name: String
  public var matches: [FileMatch]
  public var applications: [FileApplicationChoice]
  public var policy: RoutingPolicy
  public var pickerOrder: [RoutedApplication.ID]?

  public init(id: UUID = UUID(), name: String, matches: [FileMatch] = [],
    applications: [FileApplicationChoice] = [], policy: RoutingPolicy = RoutingPolicy()) {
    self.id = id
    self.name = name
    self.matches = matches
    self.applications = applications
    self.policy = policy
  }

  public static func matching(_ file: RoutedFile, in handlers: [Self]) -> Self? {
    match(file, in: handlers)?.handler
  }

  package static func match(_ file: RoutedFile, in handlers: [Self]) -> (handler: Self, type: FileMatch)? {
    for key in file.matchKeys {
      if let handler = handlers.first(where: { $0.matches.contains(key) }) { return (handler, key) }
    }
    if let type = file.contentType {
      for handler in handlers {
        for match in handler.matches {
          if case .contentType(let identifier) = match, let ancestor = UTType(identifier), type.conforms(to: ancestor) {
            return (handler, match)
          }
        }
      }
    }
    return nil
  }

  public mutating func applyPolicy(_ policy: RoutingPolicy, pinning candidates: [RoutedApplication]) {
    if case .open(let id) = policy.usualAction,
      let app = candidates.first(where: { FileCatalog.targetID(handlerID: self.id, appID: $0.id) == id }) {
      if let index = applications.firstIndex(where: { $0.id == app.id }) {
        let choice = applications[index]
        if choice.applicationPath == nil {
          applications[index] = FileApplicationChoice(bundleIdentifier: app.id,
            applicationPath: app.applicationURL.path, isIncluded: choice.isIncluded)
        }
      } else {
        applications.append(FileApplicationChoice(bundleIdentifier: app.id, applicationPath: app.applicationURL.path))
      }
    }
    self.policy = policy
  }

  static func validate(_ handlers: [Self]) throws {
    let keys = handlers.flatMap(\.matches)
    guard Set(handlers.map(\.id)).count == handlers.count, Set(keys).count == keys.count,
      keys.allSatisfy(\.isValid)
    else { throw RoutingPolicyError.invalidFileHandler }
    for handler in handlers {
      guard !handler.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        handler.name.utf8.count <= 256, !handler.matches.isEmpty,
        PickerApplicationOrder.isValid(handler.pickerOrder),
        Set(handler.applications.map(\.id)).count == handler.applications.count,
        handler.applications.allSatisfy({ choice in
          RoutingCondition.acceptsSourceApplicationIdentifier(choice.id)
            && (choice.applicationPath.map { $0.hasPrefix("/") && !$0.contains("\0") } ?? true)
        }), handler.policy.rules.isEmpty
      else { throw RoutingPolicyError.invalidFileHandler }
      try handler.policy.validate()
    }
  }
}
