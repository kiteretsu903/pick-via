import Foundation
import XCTest

@testable import PickViaRuntime
@testable import PickViaCore

final class BrowserSettingsIssueSummaryTests: XCTestCase {
  func testMissingOnlyRecognizesEachProfileSpecificIdentityField() {
    let chrome = issueBrowser(id: "com.google.Chrome", family: .chromium, available: true)
    let firefox = issueBrowser(id: "org.mozilla.firefox", family: .firefox, available: true)
    let scan = BrowserScanResult(
      browsers: [
        DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .loaded),
        DiscoveredBrowser(application: firefox, profiles: [], metadataStatus: .loaded),
      ]
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome, firefox],
      targets: [
        issueTarget(
          id: "identifier", browserID: chrome.id, profileIdentifier: "Profile 1"),
        issueTarget(
          id: "display-name", browserID: chrome.id, profileDisplayName: "Work"),
        issueTarget(
          id: "identity", browserID: firefox.id, profileIdentity: "opaque-identity"),
        issueTarget(
          id: "launch-path", browserID: firefox.id,
          profileLaunchPath: "/Profiles/personal"),
      ]
    )

    let summary = makeBrowserSettingsIssueSummary(
      authoritativeScan: scan,
      safariProfilesVerified: false,
      config: config
    )

    XCTAssertEqual(summary.missingEnabledProfileCount, 4)
    XCTAssertEqual(
      summary.segments,
      [BrowserSettingsIssueSegment(kind: .missingProfile, count: 4)]
    )
  }

  func testExclusionsIgnoreUnavailableUnsupportedDisabledBrowserLevelAndOrphanTargets() {
    let unavailableChrome = issueBrowser(
      id: "com.google.Chrome", family: .chromium, available: false)
    let unsupported = issueBrowser(
      id: "com.example.Unsupported", family: .chromium, available: true)
    let firefox = issueBrowser(id: "org.mozilla.firefox", family: .firefox, available: true)
    let scan = BrowserScanResult(
      browsers: [
        DiscoveredBrowser(
          application: unavailableChrome, profiles: [], metadataStatus: .metadataDamaged),
        DiscoveredBrowser(
          application: unsupported, profiles: [], metadataStatus: .metadataDamaged),
        DiscoveredBrowser(application: firefox, profiles: [], metadataStatus: .loaded),
      ]
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [unavailableChrome, unsupported, firefox],
      targets: [
        issueTarget(
          id: "unavailable-browser", browserID: unavailableChrome.id,
          profileIdentifier: "Work"),
        issueTarget(
          id: "unsupported-browser", browserID: unsupported.id,
          profileDisplayName: "Work"),
        issueTarget(
          id: "disabled-profile", browserID: firefox.id,
          profileIdentity: "disabled", enabled: false),
        issueTarget(id: "browser-default", browserID: firefox.id),
        issueTarget(
          id: "available-profile", browserID: firefox.id,
          profileIdentifier: "Available", available: true),
        issueTarget(
          id: "orphan-profile", browserID: "org.example.Uninstalled",
          profileLaunchPath: "/Profiles/orphan"),
      ]
    )

    let summary = makeBrowserSettingsIssueSummary(
      authoritativeScan: scan,
      safariProfilesVerified: false,
      config: config
    )

    XCTAssertEqual(summary, .init(missingEnabledProfileCount: 0))
    XCTAssertTrue(summary.segments.isEmpty)
    XCTAssertEqual(
      makeBrowserSettingsIssueSummary(
        authoritativeScan: nil,
        safariProfilesVerified: false,
        config: config
      ),
      .init(missingEnabledProfileCount: 0)
    )
  }

  func testUnavailableSafariProfilesRequireMenuVerificationWithoutSuppressingOtherBrowsers() {
    let safari = issueBrowser(id: "com.apple.Safari", family: .safari, available: true)
    let chrome = issueBrowser(id: "com.google.Chrome", family: .chromium, available: true)
    let scan = BrowserScanResult(browsers: [safari, chrome].map {
      DiscoveredBrowser(application: $0, profiles: [], metadataStatus: .loaded)
    })
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [safari, chrome],
      targets: [
        issueTarget(id: "safari-work", browserID: safari.id, profileIdentifier: "NewWorkWindow?isDefaultProfile=false"),
        issueTarget(id: "chrome-work", browserID: chrome.id, profileIdentifier: "Profile 1"),
      ]
    )

    let denied = makeBrowserSettingsIssueSummary(authoritativeScan: scan, safariProfilesVerified: false, config: config)
    XCTAssertEqual(denied.missingEnabledProfileCount, 1)
    let verified = makeBrowserSettingsIssueSummary(authoritativeScan: scan, safariProfilesVerified: true, config: config)
    XCTAssertEqual(verified.missingEnabledProfileCount, 2)
  }

  func testDamagedMetadataDoesNotCountUnavailableProfilesAsMissing() {
    let chrome = issueBrowser(id: "com.google.Chrome", family: .chromium, available: true)
    let scan = BrowserScanResult(
      browsers: [
        DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .metadataDamaged)
      ]
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome],
      targets: [issueTarget(id: "work", browserID: chrome.id, profileIdentifier: "Profile 1")]
    )

    let summary = makeBrowserSettingsIssueSummary(
      authoritativeScan: scan,
      safariProfilesVerified: false,
      config: config
    )

    XCTAssertEqual(summary.missingEnabledProfileCount, 0)
  }

  func testAccessDeniedDoesNotCountUnavailableProfilesAsMissing() {
    let edge = issueBrowser(id: "com.microsoft.edgemac", family: .chromium, available: true)
    let scan = BrowserScanResult(
      browsers: [
        DiscoveredBrowser(application: edge, profiles: [], metadataStatus: .accessDenied)
      ]
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [edge],
      targets: [issueTarget(id: "edge-work", browserID: edge.id, profileIdentifier: "Profile 1")]
    )

    let summary = makeBrowserSettingsIssueSummary(
      authoritativeScan: scan,
      safariProfilesVerified: false,
      config: config
    )

    XCTAssertEqual(summary.missingEnabledProfileCount, 0)
  }

  func testMissingProfileSummaryIgnoresMailTargetForDualCapabilityApplication() {
    let application = RoutedApplication(
      id: "com.google.Chrome",
      displayName: "Chrome",
      bundleIdentifier: "com.google.Chrome",
      capabilities: [
        .browser(family: .chromium, isAvailable: true),
        .mail(isAvailable: true),
      ],
      applicationURL: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
      browserExecutableURL: nil
    )
    let mailTarget = RouteTarget(
      id: RouteTarget.mailID(bundleIdentifier: application.bundleIdentifier),
      applicationID: application.id,
      label: "Chrome",
      isEnabled: true,
      sortOrder: 1,
      origin: .detected,
      availability: .unavailable,
      capability: .mail
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [application],
      targets: [mailTarget]
    )

    let summary = makeBrowserSettingsIssueSummary(
      authoritativeScan: BrowserScanResult(
        browsers: [
          DiscoveredBrowser(application: application, profiles: [], metadataStatus: .loaded)
        ]
      ),
      safariProfilesVerified: false,
      config: config
    )

    XCTAssertEqual(summary, .init(missingEnabledProfileCount: 0))
  }

  func testSegmentsUsePluralNeutralLocalizedCounts() {
    XCTAssertEqual(
      BrowserSettingsIssueSegment(kind: .missingProfile, count: 1).text,
      "Missing profiles: 1"
    )
    XCTAssertEqual(
      BrowserSettingsIssueSegment(kind: .missingProfile, count: 3).text,
      "Missing profiles: 3"
    )
  }
}

private func issueBrowser(
  id: String,
  family: BrowserFamily,
  available: Bool
) -> RoutedApplication {
  RoutedApplication(
    id: id,
    family: family,
    displayName: id,
    bundleIdentifier: id,
    applicationURL: URL(fileURLWithPath: "/Applications/\(id).app"),
    executableURL: nil,
    isAvailable: available
  )
}

private func issueTarget(
  id: String,
  browserID: String,
  profileIdentifier: String? = nil,
  profileDisplayName: String? = nil,
  profileIdentity: String? = nil,
  profileLaunchPath: String? = nil,
  enabled: Bool = true,
  available: Bool = false
) -> RouteTarget {
  RouteTarget(
    id: id,
    browserID: browserID,
    label: profileDisplayName ?? profileIdentifier ?? "Browser Default",
    profileIdentifier: profileIdentifier,
    profileDisplayName: profileDisplayName,
    profileIdentity: profileIdentity,
    profileLaunchPath: profileLaunchPath,
    mode: .normal,
    isEnabled: enabled,
    sortOrder: 0,
    origin: .detected,
    availability: available ? .available : .unavailable
  )
}
