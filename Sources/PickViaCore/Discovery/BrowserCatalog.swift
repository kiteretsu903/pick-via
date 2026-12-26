import AppKit
import Foundation

public struct DiscoveredBrowser: Equatable, Sendable {
  public let application: RoutedApplication
  public let profiles: [DiscoveredProfile]
  public let metadataStatus: ProfileMetadataStatus
  let profileMetadataUsesRootOverride: Bool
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
      profileMetadataUsesRootOverride: false,
      privateModeIsAvailable: privateModeIsAvailable,
      descriptor: descriptor
    )
  }

  init(
    application: RoutedApplication,
    profiles: [DiscoveredProfile],
    metadataStatus: ProfileMetadataStatus,
    profileMetadataUsesRootOverride: Bool,
    profilesUsedByOtherEditions: [DiscoveredProfile] = [],
    privateModeIsAvailable: Bool,
    descriptor: BrowserDescriptor?
  ) {
    self.application = application
    self.profiles = profiles
    self.metadataStatus = metadataStatus
    self.profileMetadataUsesRootOverride = profileMetadataUsesRootOverride
    self.profilesUsedByOtherEditions = profilesUsedByOtherEditions
    self.privateModeIsAvailable = privateModeIsAvailable
    self.descriptor =
      descriptor
      ?? BrowserDescriptor.descriptor(forBundleIdentifier: application.bundleIdentifier)
  }
}

public enum ProfileMetadataStatus: Equatable, Sendable {
  case notApplicable
  case notRequested
  case metadataAbsent
  case loaded
  case accessDenied
  case metadataDamaged

  public var preservesExistingTargets: Bool {
    self == .notRequested || self == .accessDenied || self == .metadataDamaged
  }
}

public struct BrowserScanResult: Equatable, Sendable {
  public let browsers: [DiscoveredBrowser]

  public init(browsers: [DiscoveredBrowser]) {
    self.browsers = browsers
  }
}

public struct BrowserPruneResult: Equatable, Sendable {
  public let config: PickViaConfig
  public let removedTargetIDs: Set<RouteTarget.ID>
  public let removedBrowserIDs: Set<RoutedApplication.ID>
  public let removedItemCount: Int

  public init(
    config: PickViaConfig,
    removedTargetIDs: Set<RouteTarget.ID>,
    removedBrowserIDs: Set<RoutedApplication.ID>,
    removedItemCount: Int
  ) {
    self.config = config
    self.removedTargetIDs = removedTargetIDs
    self.removedBrowserIDs = removedBrowserIDs
    self.removedItemCount = removedItemCount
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
  func fastApplicationLocation(
    forBundleIdentifier bundleIdentifier: String
  ) -> (applicationURL: URL, executableURL: URL?)?
  func reconcile(discovered: [DiscoveredBrowser], with config: PickViaConfig) -> PickViaConfig
}

extension BrowserDiscovering {
  public func scanResult(for bundleIdentifier: String) -> DiscoveredBrowser? {
    scanResult().browsers.first {
      $0.application.bundleIdentifier == bundleIdentifier
    }
  }

  public func fastApplicationLocation(
    forBundleIdentifier bundleIdentifier: String
  ) -> (applicationURL: URL, executableURL: URL?)? {
    nil
  }
}

public struct BrowserCatalog: BrowserDiscovering, Sendable {
  package var profileFolders: ProfileFolderAccess?
  private let descriptors: [BrowserDescriptor]
  private let applicationLocator: any ApplicationLocating
  private let fileSystem: any FileSystem
  private let profileRootOverrides: [String: URL]
  private let duckDuckGoCompatibilityChecker: any DuckDuckGoBuildCompatibilityChecking
  private let preservesGrantedChromiumProfileRootPath: Bool
  private let homeDirectory: URL
  private let shouldReadProfileFiles: @Sendable (String) -> Bool
  private let safariProfiles: @Sendable () -> [DiscoveredProfile]

  public init(
    descriptors: [BrowserDescriptor] = BrowserDescriptor.supported,
    applicationLocator: any ApplicationLocating = WorkspaceApplicationLocator(),
    fileSystem: any FileSystem = FoundationFileSystem(),
    profileRootOverrides: [String: URL] = [:],
    duckDuckGoCompatibilityChecker: any DuckDuckGoBuildCompatibilityChecking =
      DuckDuckGoBuildCompatibilityChecker(),
    preservesGrantedChromiumProfileRootPath: Bool = false,
    homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
    shouldReadProfileFiles: @escaping @Sendable (String) -> Bool = { _ in true },
    safariProfiles: @escaping @Sendable () -> [DiscoveredProfile] = {
      SafariProfilePreferences().discoveredProfiles
    }
  ) {
    self.descriptors = descriptors
    self.applicationLocator = applicationLocator
    self.fileSystem = fileSystem
    self.profileRootOverrides = profileRootOverrides
    self.duckDuckGoCompatibilityChecker = duckDuckGoCompatibilityChecker
    self.preservesGrantedChromiumProfileRootPath = preservesGrantedChromiumProfileRootPath
    self.homeDirectory = homeDirectory
    self.shouldReadProfileFiles = shouldReadProfileFiles
    self.safariProfiles = safariProfiles
  }

  public func scanResult() -> BrowserScanResult {
    BrowserScanResult(browsers: descriptors.compactMap { discover($0) })
  }

  public func scanResult(for bundleIdentifier: String) -> DiscoveredBrowser? {
    guard
      let descriptor = descriptors.first(where: {
        $0.bundleIdentifier == bundleIdentifier
      })
    else {
      return nil
    }
    return discover(descriptor)
  }

  public func fastApplicationLocation(
    forBundleIdentifier bundleIdentifier: String
  ) -> (applicationURL: URL, executableURL: URL?)? {
    guard
      let descriptor = descriptors.first(where: { $0.bundleIdentifier == bundleIdentifier }),
      let located = applicationLocator.applicationURL(forBundleIdentifier: bundleIdentifier)
    else {
      return nil
    }
    let applicationURL = located.standardizedFileURL.resolvingSymlinksInPath()
    let executableURL = descriptor.executableRelativePath.map {
      applicationURL.appending(path: $0)
    }
    return (applicationURL, executableURL)
  }

  public func reconcile(discovered: [DiscoveredBrowser], with config: PickViaConfig) -> PickViaConfig {
    Self.reconcile(discovered: discovered, with: config)
  }

  public static func reconcile(
    discovered: [DiscoveredBrowser],
    with config: PickViaConfig
  ) -> PickViaConfig {
    reconcile(discovered: discovered, with: config, limitedTo: nil)
  }

  package static func reconcile(
    discovered: [DiscoveredBrowser],
    with config: PickViaConfig,
    limitedTo scannedIDs: Set<RoutedApplication.ID>?
  ) -> PickViaConfig {
    var seenDiscoveredIDs = Set<RoutedApplication.ID>()
    let uniqueDiscovered = discovered.filter {
      seenDiscoveredIDs.insert($0.application.id).inserted
    }
    let discoveredByID = Dictionary(
      uniqueKeysWithValues: uniqueDiscovered.map { ($0.application.id, $0) }
    )
    let existingApplicationIDs = Set(config.applications.map(\.id))
    let existingApplications = config.applications.map { application in
      if let browser = discoveredByID[application.id] {
        return replacingBrowserCapability(in: application, with: browser.application)
      }
      if let scannedIDs, !scannedIDs.contains(application.id) { return application }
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
    let newlyDiscoveredApplications = uniqueDiscovered
      .filter { !existingApplicationIDs.contains($0.application.id) }
      .map(\.application)
    let applications = existingApplications + newlyDiscoveredApplications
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
          // v2.0.0 omitted the normal browser choice for multiple profiles. Use the saved
          // targets even if today's scan can't read profiles, so dormant rules stay inactive.
          let needsOptIn = candidate.mode == .normal && isBrowserLevelTarget(candidate)
            && browser.descriptor?.hasFileBackedProfiles == true
            && browserTargets.contains { $0.applicationID == candidate.applicationID && $0.profileIdentity != nil }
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
              isEnabled: candidate.isEnabled && !needsOptIn,
              sortOrder: nextSortOrder,
              origin: candidate.origin,
              availability: candidate.availability,
              validationError: nil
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
          if let scannedIDs, !scannedIDs.contains(target.applicationID) { return target }
          return preservingAvailability(target, discovered: discovered)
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

  public static func pruneUnavailable(
    from config: PickViaConfig,
    authoritativeScan: BrowserScanResult,
    preservingBrowserIDs: Set<RoutedApplication.ID> = []
  ) -> BrowserPruneResult {
    let protectedMetadataBrowserIDs = Set(
      authoritativeScan.browsers
        .filter { $0.metadataStatus.preservesExistingTargets }
        .map(\.application.id)
    )
    let protectedBrowserIDs = preservingBrowserIDs.union(protectedMetadataBrowserIDs)
    // SafariProfileMenuItem.unique rejects empty menus. An empty cache cannot prove deletion.
    let unverifiedSafariID = authoritativeScan.browsers.first {
      $0.application.bundleIdentifier == MacOSControlPermission.safariBundleIdentifier
        && $0.application.isAvailable(for: .web) && $0.profiles.isEmpty
    }?.application.id
    let browserByID = Dictionary(uniqueKeysWithValues: config.browsers.map { ($0.id, $0) })

    var removedTargetIDs = Set<RouteTarget.ID>()
    var removedTargetBrowserIDs = Set<RoutedApplication.ID>()
    let keptTargets = config.targets.filter { target in
      guard target.routeKind == .web else { return true }
      let keep = protectedBrowserIDs.contains(target.applicationID)
        || (target.applicationID == unverifiedSafariID && target.mode == .normal && !isBrowserLevelTarget(target))
        || (target.availability == .available
          && browserByID[target.applicationID]?.isAvailable(for: .web) == true)
      if !keep {
        removedTargetIDs.insert(target.id)
        removedTargetBrowserIDs.insert(target.applicationID)
      }
      return keep
    }

    var removedBrowserIDs = Set<RoutedApplication.ID>()
    let keptApplications = config.applications.compactMap { application -> RoutedApplication? in
      guard application.supports(.web),
        !protectedBrowserIDs.contains(application.id),
        !application.isAvailable(for: .web)
      else { return application }

      removedBrowserIDs.insert(application.id)
      let remaining = application.capabilities.filter { $0.routeKind != .web }
      guard !remaining.isEmpty else { return nil }
      return RoutedApplication(
        id: application.id,
        displayName: application.displayName,
        bundleIdentifier: application.bundleIdentifier,
        capabilities: remaining,
        applicationURL: application.applicationURL,
        browserExecutableURL: nil
      )
    }

    let removedBrowsersWithoutTargets = removedBrowserIDs.subtracting(removedTargetBrowserIDs).count
    let prunedConfig = PickViaConfig(
      schemaVersion: config.schemaVersion,
      applications: keptApplications,
      targets: keptTargets
    )
    return BrowserPruneResult(
      config: prunedConfig,
      removedTargetIDs: removedTargetIDs,
      removedBrowserIDs: removedBrowserIDs,
      removedItemCount: removedTargetIDs.count + removedBrowsersWithoutTargets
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

  private static func isBrowserLevelTarget(_ target: RouteTarget) -> Bool {
    target.browserOptions?.hasProfile == false
  }

  private func discover(
    _ descriptor: BrowserDescriptor
  ) -> DiscoveredBrowser? {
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
    return DiscoveredBrowser(
      application: application,
      profiles: metadata.profiles,
      metadataStatus: metadata.status,
      profileMetadataUsesRootOverride: metadata.usesRootOverride,
      profilesUsedByOtherEditions: metadata.excluded,
      privateModeIsAvailable: privateModeIsAvailable,
      descriptor: descriptor
    )
  }

  private func readProfiles(
    for descriptor: BrowserDescriptor,
    applicationURL: URL
  ) -> (
    profiles: [DiscoveredProfile],
    status: ProfileMetadataStatus,
    usesRootOverride: Bool,
    excluded: [DiscoveredProfile]
  ) {
    let profileRoot: String
    switch descriptor.profileStrategy {
    case .none:
      return ([], .notApplicable, false, [])
    case .safariAccessibility:
      return (safariProfiles(), .loaded, false, [])
    case .chromium(let root), .firefox(let root):
      // The very first read can trigger macOS consent, including on a background or targeted scan.
      guard shouldReadProfileFiles(descriptor.bundleIdentifier) else {
        return ([], .notRequested, false, [])
      }
      profileRoot = root
    }
    let overrideRoot = profileRootOverrides[descriptor.bundleIdentifier]
    let root = overrideRoot ?? homeDirectory.appending(
      path: profileRoot,
      directoryHint: .isDirectory
    )
    let access = profileFolders?.startAccess(for: descriptor.bundleIdentifier)
    defer { access?.stopAccessingSecurityScopedResource() }
    let metadata = readProfiles(
      at: root,
      for: descriptor,
      usesRootOverride: overrideRoot != nil
    )
    let partition = partitionFirefoxProfiles(
      metadata.profiles, descriptor: descriptor, applicationURL: applicationURL)
    return (partition.included, metadata.status, overrideRoot != nil, partition.excluded)
  }

  // Exclude only when compatibility.ini names a different installed Firefox-family browser.
  private func partitionFirefoxProfiles(
    _ profiles: [DiscoveredProfile],
    descriptor: BrowserDescriptor,
    applicationURL: URL
  ) -> (included: [DiscoveredProfile], excluded: [DiscoveredProfile]) {
    guard case .firefox = descriptor.profileStrategy else { return (profiles, []) }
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
      if let owner,
        let ownerBundleID = ownerBundleIdentifier(at: owner),
        BrowserDescriptor.descriptor(forBundleIdentifier: ownerBundleID)?.family == .firefox,
        ownerBundleID != descriptor.bundleIdentifier
      {
        excluded.append(profile)
      } else {
        included.append(profile)
      }
    }
    return (included, excluded)
  }

  private func ownerBundleIdentifier(at application: URL) -> String? {
    let infoURL = application.appending(path: "Contents/Info.plist")
    if let data = try? fileSystem.read(from: infoURL),
      let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
      let bundleID = info["CFBundleIdentifier"] as? String
    {
      return bundleID
    }
    return installedBrowserBundleIdentifier(at: application)
  }

  private func readProfiles(
    at root: URL,
    for descriptor: BrowserDescriptor,
    usesRootOverride: Bool
  ) -> (profiles: [DiscoveredProfile], status: ProfileMetadataStatus) {
    guard let marker = descriptor.requiredProfileMarker else {
      return ([], .notApplicable)
    }
    let data: Data
    do {
      data = try fileSystem.read(from: root.appending(path: marker))
    } catch {
      if Self.isFileAbsentError(error) {
        return ([], .metadataAbsent)
      }
      if Self.isPermissionDeniedError(error) {
        return ([], .accessDenied)
      }
      return ([], .metadataDamaged)
    }

    do {
      switch descriptor.profileStrategy {
      case .none, .safariAccessibility:
        return ([], .notApplicable)
      case .chromium:
        let profiles = try ChromiumProfileParser.parse(data: data, baseDirectory: root)
        guard usesRootOverride, preservesGrantedChromiumProfileRootPath else {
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

  private static func isFileAbsentError(_ error: any Error) -> Bool {
    let nsError = error as NSError
    if nsError.domain == NSCocoaErrorDomain {
      switch CocoaError.Code(rawValue: nsError.code) {
      case .fileNoSuchFile, .fileReadNoSuchFile: return true
      default: break
      }
    }
    if nsError.domain == NSPOSIXErrorDomain,
      POSIXErrorCode(rawValue: Int32(nsError.code)) == .ENOENT {
      return true
    }
    if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? any Error {
      return isFileAbsentError(underlying)
    }
    return false
  }

  private static func isPermissionDeniedError(_ error: any Error) -> Bool {
    let nsError = error as NSError
    if nsError.domain == NSCocoaErrorDomain,
      CocoaError.Code(rawValue: nsError.code) == .fileReadNoPermission
    {
      return true
    }
    if nsError.domain == NSPOSIXErrorDomain,
      let posix = POSIXErrorCode(rawValue: Int32(nsError.code)),
      posix == .EPERM || posix == .EACCES
    {
      return true
    }
    if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? any Error {
      return isPermissionDeniedError(underlying)
    }
    return false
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
      let absorbsUniqueDefault: Bool
      switch descriptor.profileStrategy {
      case .chromium:
        // Absorb the canonical Default directory only when it is the sole profile.
        // With multiple Chromium profiles, browser-level launches route to the last
        // active window instead of Default, so Default must remain selectable.
        absorbsUniqueDefault = profiles.count == 1
      case .firefox:
        // Absorb the marked default profile only when it is the sole profile and
        // no root override is active.
        absorbsUniqueDefault = profiles.count == 1 && !browser.profileMetadataUsesRootOverride
      case .none, .safariAccessibility:
        absorbsUniqueDefault = true
      }
      let absorbedID =
        markedDefaults.count == 1 && absorbsUniqueDefault
        ? markedDefaults[0].identifier : nil
      explicitProfiles = profiles.filter { $0.identifier != absorbedID }
    case (true, .notRequested), (true, .accessDenied), (true, .metadataDamaged):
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
      availability: .available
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
      opensInNewWindow: existing.opensInNewWindow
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
        case .notRequested, .accessDenied, .metadataDamaged:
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
      opensInNewWindow: target.opensInNewWindow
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
          isDefault: true
        )
      } else {
        indexByIdentifier[profile.identifier] = unique.count
        unique.append(profile)
      }
    }
    return unique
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
      opensInNewWindow: target.opensInNewWindow
    )
  }

}
