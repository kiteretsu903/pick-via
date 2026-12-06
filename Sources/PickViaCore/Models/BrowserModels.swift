import Foundation

public enum BrowserFamily: String, Codable, Sendable {
  case safari
  case duckDuckGo
  case chromium
  case firefox
  case opera
  case arc
  case orion
}

public enum BrowserMode: String, Codable, Sendable {
  case normal
  case `private`
}

public enum TargetOrigin: String, Codable, Sendable {
  case detected
  case manual
}

public enum TargetAvailability: String, Codable, Sendable {
  case available
  case unavailable
}

extension RoutedApplication {
  public init(
    id: ID,
    family: BrowserFamily,
    displayName: String,
    bundleIdentifier: String,
    applicationURL: URL,
    executableURL: URL?,
    isAvailable: Bool
  ) {
    self.init(
      id: id,
      displayName: displayName,
      bundleIdentifier: bundleIdentifier,
      capabilities: [.browser(family: family, isAvailable: isAvailable)],
      applicationURL: applicationURL,
      browserExecutableURL: executableURL
    )
  }

  public var family: BrowserFamily { browserFamily! }
  public var executableURL: URL? { browserExecutableURL }
  public var isAvailable: Bool { isAvailable(for: .web) }
}

extension RouteTarget {
  public init(
    id: ID,
    browserID: RoutedApplication.ID,
    label: String,
    profileIdentifier: String?,
    profileDisplayName: String?,
    profileIdentity: String? = nil,
    profileLaunchPath: String? = nil,
    mode: BrowserMode,
    isEnabled: Bool,
    sortOrder: Int,
    origin: TargetOrigin,
    availability: TargetAvailability,
    validationError: String? = nil,
    opensInNewWindow: Bool = false,
    profileDirectoryBinding: String? = nil
  ) {
    self.init(
      id: id,
      applicationID: browserID,
      label: label,
      isEnabled: isEnabled,
      sortOrder: sortOrder,
      origin: origin,
      availability: availability,
      capability: .browser(
        BrowserTargetOptions(
          profileIdentifier: profileIdentifier,
          profileDisplayName: profileDisplayName,
          profileIdentity: profileIdentity,
          profileLaunchPath: profileLaunchPath,
          mode: mode,
          validationError: validationError,
          opensInNewWindow: opensInNewWindow,
          profileDirectoryBinding: profileDirectoryBinding
        )
      )
    )
  }

  public var profileIdentifier: String? { browserOptions?.profileIdentifier }
  public var profileDisplayName: String? { browserOptions?.profileDisplayName }
  public var profileIdentity: String? { browserOptions?.profileIdentity }
  public var profileLaunchPath: String? { browserOptions?.profileLaunchPath }
  public var mode: BrowserMode { browserOptions!.mode }
  public var opensInNewWindow: Bool { browserOptions?.opensInNewWindow ?? false }
  public var profileDirectoryBinding: String? { browserOptions?.profileDirectoryBinding }
  public var validationError: String? { browserOptions?.validationError }

  func authorizesChromiumProfile(of target: RouteTarget) -> Bool {
    guard origin == .detected, availability == .available,
      applicationID == target.applicationID,
      let source = browserOptions, let destination = target.browserOptions,
      let path = source.profileLaunchPath, let identifier = source.profileIdentifier
    else { return false }
    return path == destination.profileLaunchPath && identifier == destination.profileIdentifier
      && source.profileIdentity == destination.profileIdentity
  }
}

// Stored labels remain unchanged. Only an untouched detected private label gets
// a translated suffix; names and user-edited labels are never translated.
extension RouteTarget {
  public func localizedLabel(applicationName: String) -> String {
    guard origin == .detected, let options = browserOptions, options.mode == .private else {
      return label
    }
    let base = options.profileDisplayName ?? applicationName
    guard label == "\(base) Private" else { return label }
    return L10n.tr("{0} Private", base)
  }
}
