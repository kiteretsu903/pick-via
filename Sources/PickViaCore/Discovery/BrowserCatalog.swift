import AppKit
import Foundation

public struct DiscoveredBrowser: Equatable, Sendable {
  public let application: RoutedApplication
  public let profiles: [DiscoveredProfile]
  public let metadataStatus: ProfileMetadataStatus
  let profileMetadataUsesSavedGrant: Bool
  let profilesUsedByOtherEditions: [DiscoveredProfile]
  public let privateModeIsAvailable: Bool
  public let descriptor: BrowserDescriptor?

  public init(
    application: RoutedApplication,
    profiles: [DiscoveredProfile],
    metadataStatus: ProfileMetadataStatus = .loaded,
    privateModeIsAvailable: Bool = true,
    descriptor: BrowserDescriptor? = nil
  ) {
    self.init(
      application: application,
      profiles: profiles,
      metadataStatus: metadataStatus,
      profileMetadataUsesSavedGrant: false,
      privateModeIsAvailable: privateModeIsAvailable,
      descriptor: descriptor
    )
  }

  init(
    application: RoutedApplication,
    profiles: [DiscoveredProfile],
    metadataStatus: ProfileMetadataStatus,
    profileMetadataUsesSavedGrant: Bool,
    profilesUsedByOtherEditions: [DiscoveredProfile] = [],
    privateModeIsAvailable: Bool,
    descriptor: BrowserDescriptor?
  ) {
    self.application = application
    self.profiles = profiles
    self.metadataStatus = metadataStatus
    self.profileMetadataUsesSavedGrant = profileMetadataUsesSavedGrant
    self.profilesUsedByOtherEditions = profilesUsedByOtherEditions
    self.privateModeIsAvailable = privateModeIsAvailable
    self.descriptor =
      descriptor
      ?? BrowserDescriptor.descriptor(forBundleIdentifier: application.bundleIdentifier)
  }
}

public enum ProfileMetadataStatus: Equatable, Sendable {
  case notApplicable
  case metadataAbsent
  case loaded
  case accessRequired
  case accessRevoked
  case metadataDamaged
}

public enum BrowserProfileAccessIssue: Equatable, Sendable {
  case accessRequired(bundleIdentifier: String)
  case accessRevoked(bundleIdentifier: String)
  case metadataDamaged(bundleIdentifier: String)
}

public struct BrowserScanResult: Equatable, Sendable {
  public let browsers: [DiscoveredBrowser]
  public let profileAccessIssues: [BrowserProfileAccessIssue]
  public let isAuthoritative: Bool

  public init(
    browsers: [DiscoveredBrowser],
    profileAccessIssues: [BrowserProfileAccessIssue],
    isAuthoritative: Bool = true
  ) {
    self.browsers = browsers
    self.profileAccessIssues = profileAccessIssues
    self.isAuthoritative = isAuthoritative
  }
}

public protocol ApplicationLocating: Sendable {
  func applicationURL(forBundleIdentifier bundleIdentifier: String) -> URL?
  func matchesBrowserInstallation(at application: URL, bundleIdentifier: String) -> Bool
}

extension ApplicationLocating {
  public func matchesBrowserInstallation(at application: URL, bundleIdentifier: String) -> Bool {
    installedBrowserBundleIdentifier(at: application) == bundleIdentifier
  }
}

public struct WorkspaceApplicationLocator: ApplicationLocating {
  public init() {}

  public func applicationURL(forBundleIdentifier bundleIdentifier: String) -> URL? {
    NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
  }
}

public protocol BrowserDiscovering: Sendable {
  func scanResult() -> BrowserScanResult
  func scanResult(for bundleIdentifier: String) -> DiscoveredBrowser?
  func reconcile(discovered: [DiscoveredBrowser], with config: PickViaConfig) -> PickViaConfig
}

extension BrowserDiscovering {
  public func scanResult(for bundleIdentifier: String) -> DiscoveredBrowser? {
    scanResult().browsers.first {
      $0.application.bundleIdentifier == bundleIdentifier
    }
  }
}

public struct BrowserCatalog: BrowserDiscovering, Sendable {
  private let descriptors: [BrowserDescriptor]
  private let applicationLocator: any ApplicationLocating
  private let fileSystem: any FileSystem
  private let profileRootAccess: any ProfileRootAccessProviding
  private let duckDuckGoCompatibilityChecker: any DuckDuckGoBuildCompatibilityChecking
  private let preservesGrantedChromiumProfileRootPath: Bool
  private let homeDirectory: URL

  public init(
    descriptors: [BrowserDescriptor] = BrowserDescriptor.supported,
    applicationLocator: any ApplicationLocating = WorkspaceApplicationLocator(),
    fileSystem: any FileSystem = FoundationFileSystem(),
    profileRootAccess: any ProfileRootAccessProviding = MissingProfileAccessManager(),
    duckDuckGoCompatibilityChecker: any DuckDuckGoBuildCompatibilityChecking =
      DuckDuckGoBuildCompatibilityChecker(),
    preservesGrantedChromiumProfileRootPath: Bool = false,
    homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
  ) {
    self.descriptors = descriptors
    self.applicationLocator = applicationLocator
    self.fileSystem = fileSystem
    self.profileRootAccess = profileRootAccess
    self.duckDuckGoCompatibilityChecker = duckDuckGoCompatibilityChecker
    self.preservesGrantedChromiumProfileRootPath = preservesGrantedChromiumProfileRootPath
    self.homeDirectory = homeDirectory
  }

  public func scanResult() -> BrowserScanResult {
    var issues: [BrowserProfileAccessIssue] = []
    let browsers = descriptors.compactMap { descriptor -> DiscoveredBrowser? in
      guard let result = discover(descriptor) else { return nil }
      if let issue = result.issue { issues.append(issue) }
      return result.browser
    }
    return BrowserScanResult(
      browsers: browsers,
      profileAccessIssues: issues,
      isAuthoritative: true
    )
  }

  public func scanResult(for bundleIdentifier: String) -> DiscoveredBrowser? {
    guard
      let descriptor = descriptors.first(where: {
        $0.bundleIdentifier == bundleIdentifier
      })
    else {
      return nil
    }
    return discover(descriptor)?.browser
  }

  public func reconcile(discovered: [DiscoveredBrowser], with config: PickViaConfig) -> PickViaConfig {
    Self.reconcile(discovered: discovered, with: config)
  }

  public static func reconcile(
    discovered: [DiscoveredBrowser],
    with config: PickViaConfig
  ) -> PickViaConfig {
    let discoveredApplications = discovered.map { browser in
      replacingBrowserCapability(
        in: config.applications.first { $0.id == browser.application.id },
        with: browser.application
      )
    }
    let discoveredApplicationIDs = Set(discoveredApplications.map(\.id))
    let missingApplications = config.applications
      .filter { !discoveredApplicationIDs.contains($0.id) }
      .map { application in
        guard let family = application.browserFamily else { return application }
        let unavailableBrowser = RoutedApplication(
          id: application.id,
          displayName: application.displayName,
          bundleIdentifier: application.bundleIdentifier,
          capabilities: [.browser(family: family, isAvailable: false)],
          applicationURL: application.applicationURL,
          browserExecutableURL: application.browserExecutableURL
        )
        return replacingBrowserCapability(in: application, with: unavailableBrowser)
      }
    let applications = discoveredApplications + missingApplications
    let browserTargets = config.targets.filter { $0.routeKind == .web }
    let mailTargets = config.targets.filter { $0.routeKind == .mail }

    let existingByID = Dictionary(
      browserTargets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    var nextSortOrder = (browserTargets.map(\.sortOrder).max() ?? -1) + 1
    var reconciled: [RouteTarget] = []
    var consumedExistingIDs = Set<RouteTarget.ID>()
    for browser in discovered {
      for target in browserTargets
      where target.applicationID == browser.application.id
        && target.origin == .detected
      {
        if browser.profilesUsedByOtherEditions.contains(where: { profile in
          target.profileIdentity == profile.identifier
            || (target.profileLaunchPath != nil
              && target.profileLaunchPath == profile.directoryURL?.path)
        }) {
          consumedExistingIDs.insert(target.id)
          reconciled.append(copying(target, availability: .unavailable, profileLaunchPath: nil))
        }
      }
    }

    for browser in discovered {
      let candidates = targetCandidates(for: browser)
      for candidate in candidates {
        let canonicalExisting = existingByID[candidate.id]
        if let existing = canonicalExisting {
          consumedExistingIDs.insert(existing.id)
          reconciled.append(
            merging(
              candidate,
              preserving: existing
            ))
        } else {
          reconciled.append(
            RouteTarget(
              id: candidate.id,
              browserID: candidate.applicationID,
              label: candidate.label,
              profileIdentifier: candidate.profileIdentifier,
              profileDisplayName: candidate.profileDisplayName,
              profileIdentity: candidate.profileIdentity,
              profileLaunchPath: candidate.profileLaunchPath,
              mode: candidate.mode,
              isEnabled: candidate.isEnabled,
              sortOrder: nextSortOrder,
              origin: candidate.origin,
              availability: candidate.availability,
              validationError: nil,
              profileDirectoryBinding: candidate.profileDirectoryBinding
            ))
          nextSortOrder += 1
        }
      }
    }

    let reconciledIDs = Set(reconciled.map(\.id))
    reconciled.append(
      contentsOf: config.targets
        .filter {
          $0.routeKind == .web
            && !reconciledIDs.contains($0.id)
            && !consumedExistingIDs.contains($0.id)
        }
        .map { target in
          preservingAvailability(target, discovered: discovered)
        })

    reconciled.sort {
      if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
      return $0.id < $1.id
    }
    return PickViaConfig(
      schemaVersion: config.schemaVersion,
      applications: applications,
      targets: reconciled + mailTargets
    )
  }

  private static func replacingBrowserCapability(
    in existing: RoutedApplication?,
    with discovered: RoutedApplication
  ) -> RoutedApplication {
    guard let existing else { return discovered }
    guard
      let browserCapability = discovered.capabilities.first(where: {
        $0.routeKind == .web
      })
    else { return existing }

    var replacedBrowserCapability = false
    var capabilities = existing.capabilities.map { capability in
      guard capability.routeKind == .web else { return capability }
      replacedBrowserCapability = true
      return browserCapability
    }
    if !replacedBrowserCapability {
      capabilities.append(browserCapability)
    }
    return RoutedApplication(
      id: discovered.id,
      displayName: discovered.displayName,
      bundleIdentifier: discovered.bundleIdentifier,
      capabilities: capabilities,
      applicationURL: discovered.applicationURL,
      browserExecutableURL: discovered.browserExecutableURL
    )
  }

  public static func targetID(
    bundleIdentifier: String,
    profileIdentifier: String?,
    mode: BrowserMode
  ) -> String {
    [bundleIdentifier, profileIdentifier ?? "", mode.rawValue]
      .joined(separator: "|")
  }

  public static func runtimeSanitizedFallback(_ config: PickViaConfig) -> PickViaConfig {
    let firefoxApplicationIDs: Set<RoutedApplication.ID> = Set(
      config.applications.compactMap { application in
        guard
          let descriptor = BrowserDescriptor.descriptor(
            forBundleIdentifier: application.bundleIdentifier
          ),
          case .firefox = descriptor.profileStrategy
        else { return nil }
        return application.id
      }
    )
    let targets = config.targets.compactMap { target -> RouteTarget? in
      guard target.routeKind == .web, firefoxApplicationIDs.contains(target.applicationID) else {
        return target
      }
      guard FirefoxPersistencePolicy.hasValidProfileIdentity(target) else { return nil }
      let sanitized = runtimeSanitizedFirefoxTarget(target)
      return FirefoxPersistencePolicy.isPersistenceSafe(sanitized) ? sanitized : nil
    }
    return PickViaConfig(
      schemaVersion: config.schemaVersion,
      applications: config.applications,
      targets: targets
    )
  }

  private static func isBrowserLevelTarget(_ target: RouteTarget) -> Bool {
    target.browserOptions?.hasProfile == false
  }

  private func discover(
    _ descriptor: BrowserDescriptor
  ) -> (browser: DiscoveredBrowser, issue: BrowserProfileAccessIssue?)? {
    guard
      let locatedApplicationURL = applicationLocator.applicationURL(
        forBundleIdentifier: descriptor.bundleIdentifier
      )
    else {
      return nil
    }
    let applicationURL = locatedApplicationURL.standardizedFileURL.resolvingSymlinksInPath()

    let privateModeIsAvailable: Bool
    if descriptor.privateStrategy == .duckDuckGoFire {
      switch duckDuckGoCompatibilityChecker.compatibility(of: applicationURL) {
      case .unsupported, .ordinaryOnly:
        privateModeIsAvailable = false
      case .fire:
        privateModeIsAvailable = true
      }
    } else {
      privateModeIsAvailable =
        descriptor.supportsRoute(hasProfile: false, mode: .private)
        || descriptor.supportsRoute(hasProfile: true, mode: .private)
    }

    let application = RoutedApplication(
      id: descriptor.bundleIdentifier,
      displayName: descriptor.displayName,
      bundleIdentifier: descriptor.bundleIdentifier,
      capabilities: [.browser(family: descriptor.family, isAvailable: true)],
      applicationURL: applicationURL,
      browserExecutableURL: descriptor.executableRelativePath.map {
        applicationURL.appending(path: $0)
      }
    )
    let metadata = readProfiles(for: descriptor, applicationURL: applicationURL)
    return (
      DiscoveredBrowser(
        application: application,
        profiles: metadata.profiles,
        metadataStatus: metadata.status,
        profileMetadataUsesSavedGrant: metadata.usesSavedGrant,
        profilesUsedByOtherEditions: metadata.excluded,
        privateModeIsAvailable: privateModeIsAvailable,
        descriptor: descriptor
      ),
      issue(for: metadata.status, bundleIdentifier: descriptor.bundleIdentifier)
    )
  }

  private func readProfiles(
    for descriptor: BrowserDescriptor,
    applicationURL: URL
  ) -> (
    profiles: [DiscoveredProfile],
    status: ProfileMetadataStatus,
    usesSavedGrant: Bool,
    excluded: [DiscoveredProfile]
  ) {
    let profileRoot: String
    switch descriptor.profileStrategy {
    case .none:
      return ([], .notApplicable, false, [])
    case .chromium(let root), .firefox(let root):
      profileRoot = root
    }
    let conventionalRoot = homeDirectory.appending(
      path: profileRoot,
      directoryHint: .isDirectory
    )
    let access = profileRootAccess.beginAccess(for: descriptor.bundleIdentifier)
    switch access {
    case .revoked:
      return ([], .accessRevoked, false, [])
    case .granted(let lease, _):
      defer { lease.end() }
      let metadata = readProfiles(
        at: lease.root,
        for: descriptor,
        usesSavedGrant: true
      )
      let partition = partitionFirefoxProfiles(
        metadata.profiles, descriptor: descriptor, applicationURL: applicationURL)
      return (partition.included, metadata.status, true, partition.excluded)
    case .missing:
      let metadata = readProfiles(
        at: conventionalRoot,
        for: descriptor,
        usesSavedGrant: false
      )
      let partition = partitionFirefoxProfiles(
        metadata.profiles, descriptor: descriptor, applicationURL: applicationURL)
      return (partition.included, metadata.status, false, partition.excluded)
    }
  }

  // Associate initialized Gecko profiles using the app path Gecko recorded.
  private func partitionFirefoxProfiles(
    _ profiles: [DiscoveredProfile],
    descriptor: BrowserDescriptor,
    applicationURL: URL
  ) -> (included: [DiscoveredProfile], excluded: [DiscoveredProfile]) {
    guard case .firefox = descriptor.profileStrategy else { return (profiles, []) }
    let installedPath = applicationURL.resolvingSymlinksInPath().standardizedFileURL.path
    var included: [DiscoveredProfile] = []
    var excluded: [DiscoveredProfile] = []
    for profile in profiles {
      guard let directory = profile.directoryURL else {
        included.append(profile)
        continue
      }
      let marker = directory.appending(path: "compatibility.ini")
      let owner =
        fileSystem.fileExists(at: marker)
        ? (try? fileSystem.read(from: marker)).flatMap(FirefoxProfileAssociation.applicationURL)
        : nil
      if let owner, owner.resolvingSymlinksInPath().standardizedFileURL.path != installedPath {
        excluded.append(profile)
      } else {
        included.append(profile)
      }
    }
    return (included, excluded)
  }

  private func readProfiles(
    at root: URL,
    for descriptor: BrowserDescriptor,
    usesSavedGrant: Bool
  ) -> (profiles: [DiscoveredProfile], status: ProfileMetadataStatus) {
    guard let marker = descriptor.requiredProfileMarker else {
      return ([], .notApplicable)
    }
    let data: Data
    do {
      data = try fileSystem.read(from: root.appending(path: marker))
    } catch {
      switch ProfileMetadataReadError(error) {
      case .absent:
        return ([], usesSavedGrant ? .accessRevoked : .metadataAbsent)
      case .accessDenied:
        return ([], usesSavedGrant ? .accessRevoked : .accessRequired)
      case .other:
        return ([], .metadataDamaged)
      }
    }

    do {
      switch descriptor.profileStrategy {
      case .none:
        return ([], .notApplicable)
      case .chromium:
        let profiles = try ChromiumProfileParser.parse(data: data, baseDirectory: root)
        guard usesSavedGrant, preservesGrantedChromiumProfileRootPath else {
          return (profiles, .loaded)
        }
        return (
          profiles.map { profile in
            DiscoveredProfile(
              identifier: profile.identifier,
              displayName: profile.displayName,
              directoryURL: root.appending(
                path: profile.identifier,
                directoryHint: .isDirectory
              ),
              launchIdentifier: profile.launchIdentifier,
              isDefault: profile.isDefault
            )
          },
          .loaded
        )
      case .firefox:
        guard let text = String(data: data, encoding: .utf8) else {
          return ([], .metadataDamaged)
        }
        return (
          try FirefoxProfileParser.parse(text: text, baseDirectory: root),
          .loaded
        )
      }
    } catch {
      return ([], .metadataDamaged)
    }
  }

  private func issue(
    for status: ProfileMetadataStatus,
    bundleIdentifier: String
  ) -> BrowserProfileAccessIssue? {
    switch status {
    case .notApplicable, .metadataAbsent, .loaded:
      nil
    case .accessRequired:
      .accessRequired(bundleIdentifier: bundleIdentifier)
    case .accessRevoked:
      .accessRevoked(bundleIdentifier: bundleIdentifier)
    case .metadataDamaged:
      .metadataDamaged(bundleIdentifier: bundleIdentifier)
    }
  }

  private static func targetCandidates(for browser: DiscoveredBrowser) -> [RouteTarget] {
    guard let descriptor = descriptor(for: browser) else { return [] }
    var defaults: [RouteTarget] = []
    if descriptor.supportsRoute(hasProfile: false, mode: .normal) {
      defaults.append(candidate(browser: browser.application, profile: nil, mode: .normal))
    }
    if supportsBrowserPrivateMode(browser) {
      defaults.append(candidate(browser: browser.application, profile: nil, mode: .private))
    }
    let explicitProfiles: [DiscoveredProfile]
    switch (supportsProfiles(browser), browser.metadataStatus) {
    case (false, _):
      explicitProfiles = []
    case (true, .notApplicable), (true, .metadataAbsent), (true, .loaded):
      let profiles = uniqueProfiles(browser.profiles)
      let markedDefaults = profiles.filter(\.isDefault)
      let preservesGrantedFirefoxDefault =
        browser.profileMetadataUsesSavedGrant
        && {
          if case .firefox = descriptor.profileStrategy { return true }
          return false
        }()
      let absorbedID =
        markedDefaults.count == 1 && !preservesGrantedFirefoxDefault
        ? markedDefaults[0].identifier : nil
      explicitProfiles = profiles.filter { $0.identifier != absorbedID }
    case (true, .accessRequired), (true, .accessRevoked), (true, .metadataDamaged):
      explicitProfiles = []
    }

    return defaults
      + explicitProfiles.flatMap { profile in
        var candidates: [RouteTarget] = []
        if descriptor.supportsRoute(hasProfile: true, mode: .normal) {
          candidates.append(
            candidate(browser: browser.application, profile: profile, mode: .normal))
        }
        if supportsProfilePrivateMode(browser) {
          candidates.append(
            candidate(browser: browser.application, profile: profile, mode: .private))
        }
        return candidates
      }
  }

  private static func descriptor(
    for browser: DiscoveredBrowser
  ) -> BrowserDescriptor? {
    guard
      browser.descriptor?.bundleIdentifier
        == browser.application.bundleIdentifier
    else { return nil }
    return browser.descriptor
  }

  private static func supportsProfiles(_ browser: DiscoveredBrowser) -> Bool {
    descriptor(for: browser)?.supportsProfiles == true
  }

  private static func supportsBrowserPrivateMode(_ browser: DiscoveredBrowser) -> Bool {
    descriptor(for: browser)?.supportsRoute(hasProfile: false, mode: .private) == true
      && browser.privateModeIsAvailable
  }

  private static func supportsProfilePrivateMode(_ browser: DiscoveredBrowser) -> Bool {
    guard let descriptor = descriptor(for: browser) else { return false }
    return descriptor.supportsRoute(hasProfile: true, mode: .private)
      && browser.privateModeIsAvailable
  }

  private static func candidate(
    browser: RoutedApplication,
    profile: DiscoveredProfile?,
    mode: BrowserMode
  ) -> RouteTarget {
    let baseLabel = profile?.displayName ?? browser.displayName
    let label = mode == .private ? "\(baseLabel) Private" : baseLabel
    let launchPath = profile?.directoryURL?.path
    return RouteTarget(
      id: targetID(
        bundleIdentifier: browser.bundleIdentifier,
        profileIdentifier: profile?.identifier,
        mode: mode
      ),
      browserID: browser.id,
      label: label,
      profileIdentifier: profile?.launchIdentifier,
      profileDisplayName: profile?.displayName,
      profileIdentity: profile?.identifier,
      profileLaunchPath: launchPath,
      mode: mode,
      isEnabled: profile == nil || mode == .normal,
      sortOrder: 0,
      origin: .detected,
      availability: .available,
      profileDirectoryBinding: profile?.directoryBinding
    )
  }

  private static func merging(
    _ discovered: RouteTarget,
    preserving existing: RouteTarget
  ) -> RouteTarget {
    RouteTarget(
      id: discovered.id,
      browserID: discovered.applicationID,
      label: existing.label,
      profileIdentifier: discovered.profileIdentifier,
      profileDisplayName: discovered.profileDisplayName,
      profileIdentity: discovered.profileIdentity,
      profileLaunchPath: discovered.profileLaunchPath,
      mode: discovered.mode,
      isEnabled: existing.isEnabled,
      sortOrder: existing.sortOrder,
      origin: existing.origin,
      availability: .available,

      validationError: nil,
      opensInNewWindow: existing.opensInNewWindow,
      profileDirectoryBinding: existing.profileDirectoryBinding
    )
  }

  private static func preservingAvailability(
    _ target: RouteTarget,
    discovered: [DiscoveredBrowser]
  ) -> RouteTarget {
    let browser = discovered.first { $0.application.id == target.applicationID }
    let targetDescriptor =
      browser.flatMap(descriptor(for:))
      ?? BrowserDescriptor.descriptor(forBundleIdentifier: target.applicationID)
    let availability: TargetAvailability
    var resolvedProfile: DiscoveredProfile?
    var refreshesMutableLaunchSelector = false
    if let browser,
      browser.application.isAvailable(for: .web),
      let targetDescriptor
    {
      if isBrowserLevelTarget(target) {
        let capabilityIsAvailable =
          targetDescriptor.supportsRoute(
            hasProfile: false,
            mode: target.mode
          ) && (target.mode == .normal || supportsBrowserPrivateMode(browser))
        availability = capabilityIsAvailable ? .available : .unavailable
      } else {
        switch browser.metadataStatus {
        case .metadataDamaged, .accessRequired, .accessRevoked:
          return preservingWithoutAuthoritativeMetadata(
            target,
            descriptor: targetDescriptor,
            privateModeIsAvailable: supportsBrowserPrivateMode(browser)
          )
        case .notApplicable, .metadataAbsent, .loaded:
          let profileCapabilityIsAvailable =
            targetDescriptor.supportsRoute(
              hasProfile: true,
              mode: target.mode
            ) && (target.mode == .normal || supportsProfilePrivateMode(browser))
          guard profileCapabilityIsAvailable else {
            return copying(
              target,
              availability: .unavailable,
              profileLaunchPath: target.profileLaunchPath,
              isEnabled: false
            )
          }
          let profiles = uniqueProfiles(browser.profiles)
          if let profileIdentity = target.profileIdentity {
            resolvedProfile = profiles.first { $0.identifier == profileIdentity }
          } else if case .firefox = targetDescriptor.profileStrategy {
            resolvedProfile = nil
          } else {
            resolvedProfile = profiles.first { $0.identifier == target.profileIdentifier }
          }
          if case .firefox = targetDescriptor.profileStrategy {
            refreshesMutableLaunchSelector = true
          }
          availability = resolvedProfile == nil ? .unavailable : .available
        }
      }
    } else {
      availability = .unavailable
    }

    return RouteTarget(
      id: target.id,
      browserID: target.applicationID,
      label: target.label,
      profileIdentifier: refreshesMutableLaunchSelector
        ? (resolvedProfile?.launchIdentifier ?? target.profileIdentifier)
        : target.profileIdentifier,
      profileDisplayName: refreshesMutableLaunchSelector
        ? (resolvedProfile?.displayName ?? target.profileDisplayName)
        : target.profileDisplayName,
      profileIdentity: target.profileIdentity,
      profileLaunchPath: availability == .available
        ? (resolvedProfile?.directoryURL?.path ?? target.profileLaunchPath)
        : target.profileLaunchPath,
      mode: target.mode,
      isEnabled: targetDescriptor?.supportsRoute(
        hasProfile: !isBrowserLevelTarget(target),
        mode: target.mode
      ) == true ? target.isEnabled : false,
      sortOrder: target.sortOrder,
      origin: target.origin,
      availability: availability,

      validationError: target.validationError,
      opensInNewWindow: target.opensInNewWindow,
      profileDirectoryBinding: target.profileDirectoryBinding
    )
  }

  private static func preservingWithoutAuthoritativeMetadata(
    _ target: RouteTarget,
    descriptor: BrowserDescriptor,
    privateModeIsAvailable: Bool
  ) -> RouteTarget {
    let browserLevelIsAvailable =
      isBrowserLevelTarget(target)
      && descriptor.supportsRoute(hasProfile: false, mode: target.mode)
      && (target.mode == .normal || privateModeIsAvailable)
    return copying(
      target,
      availability: browserLevelIsAvailable ? .available : .unavailable,
      profileLaunchPath: target.profileLaunchPath,
      isEnabled: descriptor.supportsRoute(
        hasProfile: !isBrowserLevelTarget(target),
        mode: target.mode
      ) ? target.isEnabled : false
    )
  }

  private static func uniqueProfiles(_ profiles: [DiscoveredProfile]) -> [DiscoveredProfile] {
    let sorted = profiles.sorted {
      if $0.identifier != $1.identifier { return $0.identifier < $1.identifier }
      if $0.launchIdentifier != $1.launchIdentifier {
        return $0.launchIdentifier < $1.launchIdentifier
      }
      return $0.displayName < $1.displayName
    }
    var indexByIdentifier: [String: Int] = [:]
    var unique: [DiscoveredProfile] = []
    for profile in sorted {
      if let index = indexByIdentifier[profile.identifier] {
        guard profile.isDefault, !unique[index].isDefault else { continue }
        let representative = unique[index]
        unique[index] = DiscoveredProfile(
          identifier: representative.identifier,
          displayName: representative.displayName,
          directoryURL: representative.directoryURL,
          launchIdentifier: representative.launchIdentifier,
          isDefault: true,
          directoryBinding: representative.directoryBinding
        )
      } else {
        indexByIdentifier[profile.identifier] = unique.count
        unique.append(profile)
      }
    }
    return unique
  }

  private static func runtimeSanitizedFirefoxTarget(_ target: RouteTarget) -> RouteTarget {
    let wasProfiled = !isBrowserLevelTarget(target)
    return RouteTarget(
      id: target.id,
      browserID: target.applicationID,
      label: target.label,
      profileIdentifier: target.profileIdentifier,
      profileDisplayName: target.profileDisplayName,
      profileIdentity: target.profileIdentity,
      profileLaunchPath: nil,
      mode: target.mode,
      isEnabled: target.isEnabled,
      sortOrder: target.sortOrder,
      origin: target.origin,
      availability: wasProfiled ? .unavailable : target.availability,
      validationError: nil,
      opensInNewWindow: target.opensInNewWindow,
      profileDirectoryBinding: target.profileDirectoryBinding
    )
  }

  private static func copying(
    _ target: RouteTarget,
    availability: TargetAvailability,
    profileLaunchPath: String?,
    isEnabled: Bool? = nil
  ) -> RouteTarget {
    RouteTarget(
      id: target.id,
      browserID: target.applicationID,
      label: target.label,
      profileIdentifier: target.profileIdentifier,
      profileDisplayName: target.profileDisplayName,
      profileIdentity: target.profileIdentity,
      profileLaunchPath: profileLaunchPath,
      mode: target.mode,
      isEnabled: isEnabled ?? target.isEnabled,
      sortOrder: target.sortOrder,
      origin: target.origin,
      availability: availability,

      validationError: target.validationError,
      opensInNewWindow: target.opensInNewWindow,
      profileDirectoryBinding: target.profileDirectoryBinding
    )
  }

}
