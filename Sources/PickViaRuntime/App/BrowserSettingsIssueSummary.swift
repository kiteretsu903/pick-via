import PickViaCore

public enum BrowserSettingsIssueKind: Hashable, Sendable {
  case missingProfile
}

public struct BrowserSettingsIssueSegment: Equatable, Identifiable, Sendable {
  public let kind: BrowserSettingsIssueKind
  public let count: Int

  public init(kind: BrowserSettingsIssueKind, count: Int) {
    self.kind = kind
    self.count = count
  }

  public var id: BrowserSettingsIssueKind { kind }

  public var text: String {
    switch kind {
    case .missingProfile: L10n.tr("Missing profiles: {0}", String(count))
    }
  }
}

public struct BrowserSettingsIssueSummary: Equatable, Sendable {
  public let missingEnabledProfileCount: Int

  public init(missingEnabledProfileCount: Int) {
    self.missingEnabledProfileCount = missingEnabledProfileCount
  }

  public var segments: [BrowserSettingsIssueSegment] {
    guard missingEnabledProfileCount > 0 else { return [] }
    return [.init(kind: .missingProfile, count: missingEnabledProfileCount)]
  }
}

package func makeBrowserSettingsIssueSummary(
  authoritativeScan: BrowserScanResult?,
  safariProfilesVerified: Bool,
  config: PickViaConfig
) -> BrowserSettingsIssueSummary {
  guard let authoritativeScan else {
    return .init(missingEnabledProfileCount: 0)
  }
  let statusByBundleID = Dictionary(
    uniqueKeysWithValues: authoritativeScan.browsers.map {
      ($0.application.bundleIdentifier, $0.metadataStatus)
    }
  )
  let installedByID = Dictionary(
    uniqueKeysWithValues: config.browsers.map { ($0.id, $0) }
  )

  let missingCount = config.targets.filter { target in
    guard target.routeKind == .web,
      target.isEnabled, target.availability == .unavailable,
      let browser = installedByID[target.applicationID], browser.isAvailable(for: .web),
      browser.bundleIdentifier != MacOSControlPermission.safariBundleIdentifier || safariProfilesVerified,
      BrowserDescriptor.descriptor(
        forBundleIdentifier: browser.bundleIdentifier
      ) != nil,
      statusByBundleID[browser.bundleIdentifier]?.preservesExistingTargets != true
    else { return false }
    return target.profileIdentifier != nil
      || target.profileDisplayName != nil
      || target.profileIdentity != nil
      || target.profileLaunchPath != nil
  }.count

  return .init(missingEnabledProfileCount: missingCount)
}
