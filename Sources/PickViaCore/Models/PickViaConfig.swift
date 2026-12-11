import Foundation

public struct PickViaConfig: Codable, Equatable, Sendable {
  public static let currentSchemaVersion = 3

  public let schemaVersion: Int
  public let applications: [RoutedApplication]
  public let targets: [RouteTarget]

  public init(
    schemaVersion: Int,
    applications: [RoutedApplication],
    targets: [RouteTarget]
  ) {
    self.schemaVersion = schemaVersion
    self.applications = applications
    self.targets = targets
  }

  public var browsers: [RoutedApplication] {
    applications.filter { $0.supports(.web) }
  }

  public var mailApplications: [RoutedApplication] {
    applications.filter { $0.supports(.mail) }
  }

  public static let initial = PickViaConfig(
    schemaVersion: currentSchemaVersion,
    applications: [],
    targets: []
  )

  private enum CodingKeys: String, CodingKey {
    case schemaVersion
    case applications
    case browsers
    case targets
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)

    if schemaVersion == 2 {
      let legacy = try LegacyPickViaConfig(from: decoder)
      self.init(
        schemaVersion: legacy.schemaVersion,
        applications: legacy.browsers.map { browser in
          RoutedApplication(
            id: browser.id,
            displayName: browser.displayName,
            bundleIdentifier: browser.bundleIdentifier,
            capabilities: [
              .browser(family: browser.family, isAvailable: browser.isAvailable)
            ],
            applicationURL: URL(fileURLWithPath: "/", isDirectory: true)
          )
        },
        targets: legacy.targets.map { target in
          RouteTarget(
            id: target.id,
            applicationID: target.browserID,
            label: target.label,
            isEnabled: target.isEnabled,
            sortOrder: target.sortOrder,
            origin: target.origin,
            availability: target.availability,
            capability: .browser(
              BrowserTargetOptions(
                profileIdentifier: target.profileIdentifier,
                profileDisplayName: target.profileDisplayName,
                profileIdentity: target.profileIdentity,
                profileLaunchPath: nil,
                mode: target.mode,
                validationError: target.validationError
              )
            )
          )
        }
      )
    } else {
      self.init(
        schemaVersion: schemaVersion,
        applications: try container.decode([RoutedApplication].self, forKey: .applications),
        targets: try container.decode([RouteTarget].self, forKey: .targets)
      )
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(schemaVersion, forKey: .schemaVersion)
    try container.encode(applications, forKey: .applications)
    try container.encode(targets, forKey: .targets)
  }

  public func validatedAndMigrated(
    descriptors: [BrowserDescriptor] = BrowserDescriptor.supported
  ) throws -> PickViaConfig {
    // v1.0 wrote schema 2; v1.1 and later releases wrote schema 3.
    guard (2...Self.currentSchemaVersion).contains(schemaVersion) else {
      throw ConfigDocumentError.unsupportedSchema
    }

    let descriptorByBundleIdentifier = Dictionary(
      descriptors.map { ($0.bundleIdentifier, $0) },
      uniquingKeysWith: { first, _ in first }
    )

    var validApplications: [RoutedApplication] = []
    var seenApplicationIDs = Set<RoutedApplication.ID>()
    var seenBundleIdentifiers = Set<String>()
    for application in applications {
      guard application.id == application.bundleIdentifier,
        !application.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        !seenApplicationIDs.contains(application.id),
        !seenBundleIdentifiers.contains(application.bundleIdentifier)
      else { continue }

      var seenKinds = Set<RouteKind>()
      let uniqueCapabilities = application.capabilities.filter { seenKinds.insert($0.routeKind).inserted }
      guard !uniqueCapabilities.isEmpty else { continue }

      let browserFamily = uniqueCapabilities.lazy.compactMap { capability -> BrowserFamily? in
        guard case .browser(let family, _) = capability else { return nil }
        return family
      }.first
      if let browserFamily {
        guard let descriptor = descriptorByBundleIdentifier[application.bundleIdentifier],
          descriptor.family == browserFamily
        else { continue }
      }

      seenApplicationIDs.insert(application.id)
      seenBundleIdentifiers.insert(application.bundleIdentifier)
      validApplications.append(
        RoutedApplication(
          id: application.id,
          displayName: application.displayName,
          bundleIdentifier: application.bundleIdentifier,
          capabilities: uniqueCapabilities,
          applicationURL: application.applicationURL,
          browserExecutableURL: application.browserExecutableURL
        )
      )
    }

    let applicationsByID = Dictionary(uniqueKeysWithValues: validApplications.map { ($0.id, $0) })
    var seenTargetIDs = Set<RouteTarget.ID>()
    var migratedTargets: [RouteTarget] = []
    for target in targets {
      guard !seenTargetIDs.contains(target.id),
        let application = applicationsByID[target.applicationID],
        application.supports(target.routeKind),
        !target.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        !target.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        target.sortOrder >= 0
      else { continue }

      switch target.capability {
      case .webmail, .file:
        continue
      case .mail:
        guard target.origin == .detected,
          target.id == RouteTarget.mailID(bundleIdentifier: application.bundleIdentifier)
        else { continue }
        seenTargetIDs.insert(target.id)
        migratedTargets.append(target)
      case .browser(let options):
        guard let descriptor = descriptorByBundleIdentifier[application.bundleIdentifier],
          isValidBrowserTargetOptions(options, descriptor: descriptor)
        else { continue }
        if case .firefox = descriptor.profileStrategy,
          !FirefoxPersistencePolicy.isPersistenceSafe(target)
        {
          continue
        }
        seenTargetIDs.insert(target.id)
        if !descriptor.supportsRoute(hasProfile: options.hasProfile, mode: options.mode) {
          migratedTargets.append(
            RouteTarget(
              id: target.id,
              applicationID: target.applicationID,
              label: target.label,
              isEnabled: false,
              sortOrder: target.sortOrder,
              origin: target.origin,
              availability: .unavailable,
              capability: .browser(
                BrowserTargetOptions(
                  profileIdentifier: options.profileIdentifier,
                  profileDisplayName: options.profileDisplayName,
                  profileIdentity: options.profileIdentity,
                  profileLaunchPath: options.profileLaunchPath,
                  mode: options.mode,
                  validationError: descriptor.family == .safari
                    ? "Safari Private destinations are no longer supported. Choose Safari or another browser."
                    : options.validationError,
                  opensInNewWindow: options.opensInNewWindow
                )
              )
            )
          )
        } else {
          migratedTargets.append(target)
        }
      }
    }

    return PickViaConfig(
      schemaVersion: Self.currentSchemaVersion,
      applications: validApplications,
      targets: migratedTargets
    )
  }

  private func isValidBrowserTargetOptions(
    _ options: BrowserTargetOptions,
    descriptor: BrowserDescriptor
  ) -> Bool {
    if let profileIdentifier = options.profileIdentifier,
      profileIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      return false
    }
    if let profileDisplayName = options.profileDisplayName,
      profileDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      return false
    }
    if let profileIdentity = options.profileIdentity,
      profileIdentity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      return false
    }
    switch descriptor.profileStrategy {
    case .chromium, .firefox:
      return true
    case .safariAccessibility:
      return !options.hasProfile
        || options.profileIdentifier.flatMap(SafariProfileMenuItem.init(identifier:)) != nil
    case .none:
      return !options.hasProfile
    }
  }
}

private struct LegacyBrowserApplication: Decodable {
  let id: String
  let family: BrowserFamily
  let displayName: String
  let bundleIdentifier: String
  let isAvailable: Bool

  private enum CodingKeys: String, CodingKey {
    case id
    case family
    case displayName
    case bundleIdentifier
    case isAvailable
  }
}

private struct LegacyBrowserTarget: Decodable {
  let id: String
  let browserID: String
  let label: String
  let profileIdentifier: String?
  let profileDisplayName: String?
  let profileIdentity: String?
  let mode: BrowserMode
  let isEnabled: Bool
  let sortOrder: Int
  let origin: TargetOrigin
  let availability: TargetAvailability
  let validationError: String?

  private enum CodingKeys: String, CodingKey {
    case id
    case browserID
    case label
    case profileIdentifier
    case profileDisplayName
    case profileIdentity
    case mode
    case isEnabled
    case sortOrder
    case origin
    case availability
    case validationError
  }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    browserID = try container.decode(String.self, forKey: .browserID)
    label = try container.decode(String.self, forKey: .label)
    profileIdentifier = try container.decodeIfPresent(String.self, forKey: .profileIdentifier)
    profileDisplayName = try container.decodeIfPresent(String.self, forKey: .profileDisplayName)
    profileIdentity = try container.decodeIfPresent(String.self, forKey: .profileIdentity)
    mode = try container.decode(BrowserMode.self, forKey: .mode)
    isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
    sortOrder = try container.decode(Int.self, forKey: .sortOrder)
    origin = try container.decode(TargetOrigin.self, forKey: .origin)
    availability = try container.decode(TargetAvailability.self, forKey: .availability)
    validationError = try container.decodeIfPresent(String.self, forKey: .validationError)
  }
}

private struct LegacyPickViaConfig: Decodable {
  let schemaVersion: Int
  let browsers: [LegacyBrowserApplication]
  let targets: [LegacyBrowserTarget]

  private enum CodingKeys: String, CodingKey {
    case schemaVersion
    case browsers
    case targets
  }
}

enum ConfigDocumentError: Error {
  case unsupportedSchema
}
