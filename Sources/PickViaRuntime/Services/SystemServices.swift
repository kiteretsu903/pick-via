import AppKit
import Foundation
import PickViaCore
import ServiceManagement
import UniformTypeIdentifiers

public enum SchemeStatus: Equatable, Sendable {
  case isDefault, notDefault, unknown
}

package enum DefaultLinkGroup {
  case web, mail
  var schemes: [String] { self == .web ? ["http", "https"] : ["mailto"] }
}

public struct DefaultHandlerStatus: Equatable, Sendable {
  public let http: SchemeStatus
  public let https: SchemeStatus
  public let mailto: SchemeStatus

  public init(
    http: SchemeStatus,
    https: SchemeStatus,
    mailto: SchemeStatus = .unknown
  ) {
    self.http = http
    self.https = https
    self.mailto = mailto
  }

  public var isDefaultBrowser: Bool {
    http == .isDefault && https == .isDefault
  }

  public static let unknown = DefaultHandlerStatus(
    http: .unknown,
    https: .unknown,
    mailto: .unknown
  )
}

@MainActor
public protocol DefaultHandlerServicing: AnyObject {
  func status() -> DefaultHandlerStatus
  func requestDefault(for schemes: [String]) async throws
}

@MainActor
public final class MacOSDefaultHandlerService: DefaultHandlerServicing {
  private let workspace: NSWorkspace
  private let applicationURL: URL

  public init(workspace: NSWorkspace = .shared, applicationURL: URL = Bundle.main.bundleURL) {
    self.workspace = workspace
    self.applicationURL = Self.resolveMainApplicationBundleURL(from: applicationURL)
  }

  /// Resolves the enclosing main `.app` bundle URL when invoked from a helper binary
  /// inside `PickVia.app/Contents/...`, so Launch Services always registers `PickVia.app`.
  public nonisolated static func resolveMainApplicationBundleURL(from url: URL) -> URL {
    let standardized = url.standardizedFileURL
    var candidate = standardized
    var enclosingApp: URL?
    while candidate.path != "/" && !candidate.path.isEmpty {
      let parent = candidate.deletingLastPathComponent()
      if candidate.lastPathComponent == "Contents",
        parent.pathExtension.lowercased() == "app"
      {
        enclosingApp = parent
      }
      if parent == candidate { break }
      candidate = parent
    }
    return enclosingApp ?? standardized
  }

  public func status() -> DefaultHandlerStatus {
    DefaultHandlerStatus(http: status(for: "http"), https: status(for: "https"), mailto: status(for: "mailto"))
  }

  private func status(for scheme: String) -> SchemeStatus {
    let sample = URL(string: scheme == "mailto" ? "mailto:pickvia@invalid" : "\(scheme)://pickvia.invalid")!
    return Self.status(handlerURL: workspace.urlForApplication(toOpen: sample), applicationURL: applicationURL,
      bundleIdentifierForURL: { ApplicationInfoPlist.bundleIdentifier(at: $0) })
  }

  public func requestDefault(for schemes: [String]) async throws {
    for scheme in schemes {
      try await workspace.setDefaultApplication(at: applicationURL, toOpenURLsWithScheme: scheme)
    }
  }

  static func status(handlerURL: URL?, applicationURL: URL, bundleIdentifierForURL: (URL) -> String?) -> SchemeStatus {
    guard let handlerURL else { return .unknown }
    if handlerURL.standardizedFileURL.resolvingSymlinksInPath() == applicationURL.standardizedFileURL.resolvingSymlinksInPath() {
      return .isDefault
    }
    guard let handlerID = bundleIdentifierForURL(handlerURL), let ownID = bundleIdentifierForURL(applicationURL) else {
      return .notDefault
    }
    return handlerID == ownID ? .isDefault : .notDefault
  }
}

public enum FileDefaultStatus: Equatable, Sendable {
  case isPickVia
  case otherApp(FileDefaultApplication)
  case unknown
}

public enum FileDefaultHandlerError: Error, Equatable, Sendable {
  case unsupportedContentType
  case invalidApplicationURL
  case systemUpdateFailed
}

@MainActor
public protocol FileDefaultHandlerServicing: AnyObject {
  func status(for match: FileMatch) -> FileDefaultStatus
  func setPickViaAsDefault(for match: FileMatch) async throws
  func setDefaultApplication(at applicationURL: URL, for match: FileMatch) async throws
}

@MainActor
public final class MacOSFileDefaultHandlerService: FileDefaultHandlerServicing {
  public let applicationURL: URL
  private let bundleIdentifierForURL: (URL) -> String?
  private let displayNameForURL: (URL) -> String
  private let urlForContentType: (UTType) -> URL?
  private let applicationExists: (URL) -> Bool
  private let applyDefaultApplication: (URL, UTType) async throws -> Void

  public init(
    workspace: NSWorkspace = .shared,
    applicationURL: URL = Bundle.main.bundleURL
  ) {
    let resolvedAppURL = MacOSDefaultHandlerService.resolveMainApplicationBundleURL(from: applicationURL)
    self.applicationURL = resolvedAppURL
    self.bundleIdentifierForURL = { ApplicationInfoPlist.bundleIdentifier(at: $0) }
    self.displayNameForURL = Self.defaultDisplayName(at:)
    self.urlForContentType = { workspace.urlForApplication(toOpen: $0) }
    self.applicationExists = { FileManager.default.fileExists(atPath: $0.path) }
    self.applyDefaultApplication = { appURL, contentType in
      try await workspace.setDefaultApplication(at: appURL, toOpen: contentType)
    }
  }

  package init(
    applicationURL: URL,
    bundleIdentifierForURL: @escaping (URL) -> String?,
    displayNameForURL: @escaping (URL) -> String = MacOSFileDefaultHandlerService.defaultDisplayName(at:),
    urlForContentType: @escaping (UTType) -> URL?,
    applicationExists: @escaping (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
    applyDefaultApplication: @escaping (URL, UTType) async throws -> Void
  ) {
    self.applicationURL = MacOSDefaultHandlerService.resolveMainApplicationBundleURL(from: applicationURL)
    self.bundleIdentifierForURL = bundleIdentifierForURL
    self.displayNameForURL = displayNameForURL
    self.urlForContentType = urlForContentType
    self.applicationExists = applicationExists
    self.applyDefaultApplication = applyDefaultApplication
  }

  public func status(for match: FileMatch) -> FileDefaultStatus {
    guard let contentType = match.contentType, let handlerURL = urlForContentType(contentType) else {
      return .unknown
    }
    if MacOSDefaultHandlerService.status(
      handlerURL: handlerURL,
      applicationURL: applicationURL,
      bundleIdentifierForURL: bundleIdentifierForURL
    ) == .isDefault {
      return .isPickVia
    }
    let resolved = handlerURL.resolvingSymlinksInPath().standardizedFileURL
    guard let bundleID = bundleIdentifierForURL(resolved),
      RoutingCondition.acceptsSourceApplicationIdentifier(bundleID)
    else { return .unknown }
    let rawName = displayNameForURL(resolved).trimmingCharacters(in: .whitespacesAndNewlines)
    let fallbackName = resolved.deletingPathExtension().lastPathComponent
    let name = rawName.isEmpty ? (fallbackName.isEmpty ? bundleID : fallbackName) : rawName
    return .otherApp(
      FileDefaultApplication(
        bundleIdentifier: bundleID,
        applicationPath: resolved.path,
        displayName: name
      )
    )
  }

  public func setPickViaAsDefault(for match: FileMatch) async throws {
    guard let contentType = match.contentType, !contentType.conforms(to: .executable) else {
      throw FileDefaultHandlerError.unsupportedContentType
    }
    guard applicationURL.pathExtension.lowercased() == "app" else {
      throw FileDefaultHandlerError.invalidApplicationURL
    }
    do {
      try await applyDefaultApplication(applicationURL, contentType)
    } catch {
      throw FileDefaultHandlerError.systemUpdateFailed
    }
  }

  public func setDefaultApplication(at targetURL: URL, for match: FileMatch) async throws {
    guard let contentType = match.contentType, !contentType.conforms(to: .executable) else {
      throw FileDefaultHandlerError.unsupportedContentType
    }
    let resolved = targetURL.resolvingSymlinksInPath().standardizedFileURL
    guard resolved.pathExtension.lowercased() == "app", applicationExists(resolved) else {
      throw FileDefaultHandlerError.invalidApplicationURL
    }
    do {
      try await applyDefaultApplication(resolved, contentType)
    } catch {
      throw FileDefaultHandlerError.systemUpdateFailed
    }
  }

  private nonisolated static func defaultDisplayName(at url: URL) -> String {
    if let info = ApplicationInfoPlist.read(at: url) {
      if let displayName = info["CFBundleDisplayName"] as? String,
        !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        return displayName
      }
      if let bundleName = info["CFBundleName"] as? String,
        !bundleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        return bundleName
      }
    }
    return url.deletingPathExtension().lastPathComponent
  }
}

#if PICKVIA_E2E_AUTOMATION
  @MainActor
  package final class E2EFileDefaultHandlerService: FileDefaultHandlerServicing {
    private var defaults: [String: FileDefaultStatus] = [:]

    package init() {}

    private func key(for match: FileMatch) -> String {
      match.contentType?.identifier ?? "ext:\(match.extensionName)"
    }

    package func status(for match: FileMatch) -> FileDefaultStatus {
      defaults[key(for: match)] ?? .unknown
    }

    package func setPickViaAsDefault(for match: FileMatch) async throws {
      defaults[key(for: match)] = .isPickVia
    }

    package func setDefaultApplication(at applicationURL: URL, for match: FileMatch) async throws {
      let resolved = applicationURL.resolvingSymlinksInPath().standardizedFileURL
      let bundleID = ApplicationInfoPlist.bundleIdentifier(at: resolved) ?? resolved.lastPathComponent
      let name = resolved.deletingPathExtension().lastPathComponent
      defaults[key(for: match)] = .otherApp(
        FileDefaultApplication(bundleIdentifier: bundleID, applicationPath: resolved.path, displayName: name)
      )
    }
  }
#endif

@MainActor
public protocol LoginItemServicing: AnyObject {
  var isEnabled: Bool { get }
  var registrationStatus: LoginItemStatus { get }
  func setEnabled(_ enabled: Bool) throws
  func openLoginItems()
}

public enum LoginItemStatus: String, Codable, Equatable, Sendable {
  case off, enabled, needsApproval, unavailable

  package var isRegistered: Bool { self == .enabled || self == .needsApproval }
}

extension LoginItemServicing {
  public var registrationStatus: LoginItemStatus { isEnabled ? .enabled : .off }
  public func openLoginItems() {}
}

@MainActor
public final class MacOSLoginItemService: LoginItemServicing {
  private let service: SMAppService

  public init(service: SMAppService = .mainApp) {
    self.service = service
  }

  public var isEnabled: Bool {
    registrationStatus == .enabled
  }

  public var registrationStatus: LoginItemStatus {
    switch service.status {
    case .enabled: .enabled
    // A fresh main app can report notFound until its first successful registration.
    case .notRegistered, .notFound: .off
    case .requiresApproval: .needsApproval
    @unknown default: .unavailable
    }
  }

  public func setEnabled(_ enabled: Bool) throws {
    if enabled {
      try service.register()
    } else {
      try service.unregister()
    }
  }

  public func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }
}

@MainActor
public protocol PreferencesStoring: AnyObject {
  func bool(forKey key: String) -> Bool?
  func integer(forKey key: String) -> Int?
  func stringArray(forKey key: String) -> [String]?
  func set(_ value: Bool, forKey key: String)
  func set(_ value: Int, forKey key: String)
  func set(_ value: [String]?, forKey key: String)
}

extension PreferencesStoring {
  public func stringArray(forKey key: String) -> [String]? { nil }
  public func set(_ value: [String]?, forKey key: String) {}
}

@MainActor
public final class UserDefaultsPreferences: PreferencesStoring {
  private let defaults: UserDefaults

  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  public func bool(forKey key: String) -> Bool? {
    guard defaults.object(forKey: key) != nil else { return nil }
    return defaults.bool(forKey: key)
  }

  public func integer(forKey key: String) -> Int? {
    guard defaults.object(forKey: key) != nil else { return nil }
    return defaults.integer(forKey: key)
  }

  public func stringArray(forKey key: String) -> [String]? {
    defaults.stringArray(forKey: key)
  }

  public func set(_ value: Bool, forKey key: String) {
    defaults.set(value, forKey: key)
  }

  public func set(_ value: Int, forKey key: String) {
    defaults.set(value, forKey: key)
  }

  public func set(_ value: [String]?, forKey key: String) {
    if let value {
      defaults.set(value, forKey: key)
    } else {
      defaults.removeObject(forKey: key)
    }
  }
}

@MainActor
public protocol AppRouting: AnyObject {
  var hasActiveWork: Bool { get }
  var onWorkStateChange: (@MainActor (Bool) -> Void)? { get set }
  func accept(_ invocation: RouteInvocation, context: RoutingContext)
  func shortcutDestinations(for kind: RouteKind) -> RoutingTargetSnapshot
  func openShortcutURL(_ url: URL, in targetID: RouteTarget.ID, kind: RouteKind) async throws
  func preview(_ url: URL)
  func refreshCurrent()
  func setContextualChooserSettingsOpen(_ isOpen: Bool)
  func excludeNewChooserRule(_ ruleID: RoutingRule.ID, for requestID: UUID)
}

extension AppRouting {
  public var hasActiveWork: Bool { false }
  public var onWorkStateChange: (@MainActor (Bool) -> Void)? {
    get { nil }
    set {}
  }
}

extension RoutingCoordinator: AppRouting {
  public func accept(_ invocation: RouteInvocation, context: RoutingContext) {
    enqueue(invocation, context: context)
  }

  public func refreshCurrent() {
    refreshCurrentPresentation()
  }
}
