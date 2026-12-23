import Foundation
import UniformTypeIdentifiers

public enum FileMatch: Hashable, Codable, Identifiable, Sendable {
  case fileExtension(String)

  public var id: Self { self }

  public init?(extension value: String) {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    let text = (trimmed.hasPrefix(".") ? String(trimmed.dropFirst()) : trimmed).lowercased()
    guard !text.isEmpty, text.utf8.count <= 64,
      text.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "-+_".unicodeScalars.contains($0) }),
      UTType(filenameExtension: text)?.conforms(to: .executable) != true
    else { return nil }
    self = .fileExtension(text)
  }

  public var extensionName: String {
    switch self {
    case .fileExtension(let value): value
    }
  }

  public var title: String {
    ".\(extensionName)"
  }

  public var contentType: UTType? {
    UTType(filenameExtension: extensionName)
  }

  var isValid: Bool {
    switch self {
    case .fileExtension(let value): return FileMatch(extension: value) == self
    }
  }

  public struct ExtensionParseResult: Equatable, Sendable {
    public let matches: [FileMatch]
    public let invalidTokens: [String]

    public init(matches: [FileMatch], invalidTokens: [String]) {
      self.matches = matches
      self.invalidTokens = invalidTokens
    }
  }

  public static func parseExtensionInput(_ input: String) -> ExtensionParseResult {
    let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;"))
    var seen: Set<FileMatch> = []
    var matches: [FileMatch] = []
    var invalidTokens: [String] = []
    for raw in input.components(separatedBy: separators) {
      let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !token.isEmpty else { continue }
      if let match = FileMatch(extension: token) {
        if seen.insert(match).inserted {
          matches.append(match)
        }
      } else {
        invalidTokens.append(token)
      }
    }
    return ExtensionParseResult(matches: matches, invalidTokens: invalidTokens)
  }
}

public enum FileTypeCategory: String, CaseIterable, Identifiable, Sendable {
  case documents
  case images
  case textAndCode
  case audio
  case video
  case archives

  public var id: Self { self }

  public var titleKey: String {
    switch self {
    case .documents: "Documents"
    case .images: "Images"
    case .textAndCode: "Text & Code"
    case .audio: "Audio"
    case .video: "Video"
    case .archives: "Archives"
    }
  }

  public var systemImage: String {
    switch self {
    case .documents: "doc.richtext"
    case .images: "photo"
    case .textAndCode: "doc.text"
    case .audio: "waveform"
    case .video: "film"
    case .archives: "doc.zipper"
    }
  }

  public var extensions: [String] {
    switch self {
    case .documents: ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "epub"]
    case .images: ["png", "jpg", "jpeg", "webp", "heic", "gif", "svg", "tiff"]
    case .textAndCode: ["txt", "md", "json", "yaml", "xml", "csv", "html", "log", "swift", "py", "ts"]
    case .audio: ["mp3", "wav", "m4a", "flac", "aac", "ogg"]
    case .video: ["mp4", "mov", "mkv", "avi", "webm"]
    case .archives: ["zip", "tar", "gz", "7z", "rar"]
    }
  }

  public var matches: [FileMatch] {
    extensions.compactMap { FileMatch(extension: $0) }
  }

  public static func category(for match: FileMatch) -> Self? {
    let ext = match.extensionName
    return allCases.first { $0.extensions.contains(ext) }
  }
}

public struct FileDefaultApplication: Codable, Equatable, Sendable {
  public let bundleIdentifier: String
  public let applicationPath: String
  public let displayName: String

  public init(bundleIdentifier: String, applicationPath: String, displayName: String) {
    self.bundleIdentifier = bundleIdentifier
    self.applicationPath = applicationPath
    self.displayName = displayName
  }

  var isValid: Bool {
    RoutingCondition.acceptsSourceApplicationIdentifier(bundleIdentifier)
      && applicationPath.hasPrefix("/") && !applicationPath.contains("\0")
      && !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && displayName.utf8.count <= 256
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
    matchKeys = FileMatch(extension: url.pathExtension).map { [$0] } ?? []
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
  public var previousDefaultApplication: FileDefaultApplication?

  public init(
    id: UUID = UUID(),
    name: String,
    matches: [FileMatch] = [],
    applications: [FileApplicationChoice] = [],
    policy: RoutingPolicy = RoutingPolicy(),
    pickerOrder: [RoutedApplication.ID]? = nil,
    previousDefaultApplication: FileDefaultApplication? = nil
  ) {
    self.id = id
    self.name = name
    self.matches = matches
    self.applications = applications
    self.policy = policy
    self.pickerOrder = pickerOrder
    self.previousDefaultApplication = previousDefaultApplication
  }

  public static func matching(_ file: RoutedFile, in handlers: [Self]) -> Self? {
    match(file, in: handlers)?.handler
  }

  package static func match(_ file: RoutedFile, in handlers: [Self]) -> (handler: Self, type: FileMatch)? {
    for key in file.matchKeys {
      if let handler = handlers.first(where: { $0.matches.contains(key) }) { return (handler, key) }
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
        handler.previousDefaultApplication.map(\.isValid) ?? true,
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
