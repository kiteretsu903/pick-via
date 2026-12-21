import AppKit
import Foundation
import PickViaCore
import ServiceManagement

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
    self.applicationURL = applicationURL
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
    case .notRegistered: .off
    case .requiresApproval: .needsApproval
    case .notFound: .unavailable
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
  func set(_ value: Bool, forKey key: String)
  func set(_ value: Int, forKey key: String)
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

  public func set(_ value: Bool, forKey key: String) {
    defaults.set(value, forKey: key)
  }

  public func set(_ value: Int, forKey key: String) {
    defaults.set(value, forKey: key)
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
