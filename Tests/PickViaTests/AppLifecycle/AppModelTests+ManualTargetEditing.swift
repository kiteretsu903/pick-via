import Foundation
import XCTest

@testable import PickVia
@testable import PickViaCore

@MainActor
final class AppModelManualTargetEditingTests: XCTestCase {
  func testManualTargetInlineProfileAndModeEditingUpdatesAvailabilityNewWindowAndPersists() throws {
    let chrome = AppModelTestFixtures.chrome
    let edge = RoutedApplication(
      id: "com.microsoft.edgemac",
      family: .chromium,
      displayName: "Microsoft Edge",
      bundleIdentifier: "com.microsoft.edgemac",
      applicationURL: URL(fileURLWithPath: "/Applications/Microsoft Edge.app"),
      executableURL: URL(fileURLWithPath: "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"),
      isAvailable: true
    )
    let detected = [
      RouteTarget(
        id: "chrome-default", browserID: chrome.id, label: "Google Chrome",
        profileIdentifier: nil, profileDisplayName: nil, profileIdentity: nil,
        mode: .normal, isEnabled: true, sortOrder: 0, origin: .detected, availability: .available
      ),
      RouteTarget(
        id: "chrome-p1", browserID: chrome.id, label: "Work",
        profileIdentifier: "Profile 1", profileDisplayName: "Work", profileIdentity: "Profile 1",
        mode: .normal, isEnabled: true, sortOrder: 1, origin: .detected, availability: .available
      ),
      RouteTarget(
        id: "chrome-p2", browserID: chrome.id, label: "Personal",
        profileIdentifier: "Profile 2", profileDisplayName: "Personal", profileIdentity: "Profile 2",
        mode: .normal, isEnabled: true, sortOrder: 2, origin: .detected, availability: .available
      ),
      RouteTarget(
        id: "edge-default", browserID: edge.id, label: "Microsoft Edge",
        profileIdentifier: nil, profileDisplayName: nil, profileIdentity: nil,
        mode: .normal, isEnabled: true, sortOrder: 3, origin: .detected, availability: .available
      ),
      RouteTarget(
        id: "edge-p1", browserID: edge.id, label: "Edge Work",
        profileIdentifier: "Profile 1", profileDisplayName: "Edge Work", profileIdentity: "Profile 1",
        mode: .normal, isEnabled: true, sortOrder: 4, origin: .detected, availability: .available
      ),
    ]
    let staleManualChrome = RouteTarget(
      id: "manual-chrome", browserID: chrome.id, label: "Custom Chrome",
      profileIdentifier: "Removed Profile", profileDisplayName: "Removed", profileIdentity: "Removed Profile",
      mode: .normal, isEnabled: true, sortOrder: 5, origin: .manual, availability: .unavailable,
      validationError: "Profile missing", opensInNewWindow: true
    )
    let manualEdge = RouteTarget(
      id: "manual-edge", browserID: edge.id, label: "Custom Edge",
      profileIdentifier: "Profile 1", profileDisplayName: "Edge Work", profileIdentity: "Profile 1",
      mode: .normal, isEnabled: true, sortOrder: 6, origin: .manual, availability: .available
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome, edge],
      targets: detected + [staleManualChrome, manualEdge]
    )
    let store = AppModelTestConfigStoreStub(config: config)
    let model = AppModel(
      configStore: store,
      browserCatalog: AppModelTestBrowserCatalogStub(scanResult: BrowserScanResult(browsers: []), reconciler: { $0 }),
      preferences: AppModelTestPreferencesStub(booleans: [PreferenceKey.autoRescanAndClean: false]),
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
      routing: AppModelTestRoutingSpy()
    )
    try model.load()

    // Repair unavailable manual Chrome target to Profile 2 and then switch to Private (clearing opensInNewWindow).
    try model.setTargetProfile(id: staleManualChrome.id, profileIdentifier: "Profile 2")
    let afterProfileEdit = try XCTUnwrap(model.targets.first { $0.id == staleManualChrome.id })
    XCTAssertEqual(afterProfileEdit.profileIdentifier, "Profile 2")
    XCTAssertEqual(afterProfileEdit.profileDisplayName, "Personal")
    XCTAssertEqual(afterProfileEdit.availability, .available)
    XCTAssertNil(afterProfileEdit.validationError)
    XCTAssertTrue(afterProfileEdit.opensInNewWindow)

    try model.setTargetMode(id: staleManualChrome.id, mode: .private)
    let afterModeEdit = try XCTUnwrap(model.targets.first { $0.id == staleManualChrome.id })
    XCTAssertEqual(afterModeEdit.mode, .private)
    XCTAssertTrue(afterModeEdit.opensInNewWindow)

    // Detected targets remain immutable.
    XCTAssertThrowsError(try model.setTargetProfile(id: "chrome-p1", profileIdentifier: "Profile 2")) { error in
      XCTAssertEqual(error as? TargetEditingError, .detectedTargetIdentityIsImmutable)
    }
    XCTAssertThrowsError(try model.setTargetMode(id: "chrome-p1", mode: .private)) { error in
      XCTAssertEqual(error as? TargetEditingError, .detectedTargetIdentityIsImmutable)
    }

    // Edge refuses profile + Private, but allows Private after switching to Browser Default.
    XCTAssertThrowsError(try model.setTargetMode(id: manualEdge.id, mode: .private)) { error in
      XCTAssertEqual(error as? TargetEditingError, .privateModeUnsupported)
    }
    try model.setTargetProfile(id: manualEdge.id, profileIdentifier: nil)
    try model.setTargetMode(id: manualEdge.id, mode: .private)
    let updatedEdge = try XCTUnwrap(model.targets.first { $0.id == manualEdge.id })
    XCTAssertNil(updatedEdge.profileIdentifier)
    XCTAssertEqual(updatedEdge.mode, .private)
  }

  func testSafariProfilesEnableAndRefreshRescanTargets() async throws {
    let suiteName = "dev.bozhenpeng.PickVia.Tests.AppModelSafari.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let prefs = SafariProfilePreferences(defaults: defaults, isAccessibilityTrusted: { true })
    let work = try XCTUnwrap(SafariProfileMenuItem(identifier: "NewWorkWindow?isDefaultProfile=false"))
    let personal = try XCTUnwrap(
      SafariProfileMenuItem(identifier: "NewMy%20PersonalWindow?isDefaultProfile=false")
    )
    let safariApp = AppModelTestFixtures.safariConfig.browsers[0]
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [],
      reconciler: { current in
        let discovered = DiscoveredBrowser(
          application: safariApp,
          profiles: prefs.discoveredProfiles,
          metadataStatus: .loaded,
          privateModeIsAvailable: false
        )
        return BrowserCatalog.reconcile(discovered: [discovered], with: current)
      }
    )
    catalog.setScanResult(
      BrowserScanResult(browsers: [
        DiscoveredBrowser(
          application: safariApp,
          profiles: prefs.discoveredProfiles,
          metadataStatus: .loaded,
          privateModeIsAvailable: false
        )
      ])
    )
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.safariConfig)
    let model = AppModel(
      configStore: store,
      browserCatalog: catalog,
      preferences: AppModelTestPreferencesStub(),
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
      routing: AppModelTestRoutingSpy(),
      safariProfilePreferences: prefs,
      safariProfileRouter: AppModelSafariRouterStub(items: [work, personal])
    )
    try model.load()
    XCTAssertFalse(model.safariProfilesEnabled)

    model.setSafariProfilesEnabled(true)
    XCTAssertTrue(model.safariProfilesEnabled)

    let refreshed = try await model.refreshSafariProfiles()
    XCTAssertEqual(refreshed, [work, personal])

    // Trigger rescan using updated preferences.
    catalog.setScanResult(
      BrowserScanResult(browsers: [
        DiscoveredBrowser(
          application: safariApp,
          profiles: prefs.discoveredProfiles,
          metadataStatus: .loaded,
          privateModeIsAvailable: false
        )
      ])
    )
    try model.rescan()

    let workTarget = try XCTUnwrap(model.targets.first { $0.profileIdentifier == work.identifier })
    XCTAssertEqual(workTarget.availability, .available)
    XCTAssertEqual(workTarget.profileDisplayName, "Work")

    // Safari rejects Private mode even on manual targets.
    let manualSafariID = try model.addManualTarget(
      browserID: safariApp.id,
      profileIdentifier: work.identifier,
      label: "Safari Work",
      mode: .normal
    )
    XCTAssertThrowsError(try model.setTargetMode(id: manualSafariID, mode: .private)) { error in
      XCTAssertEqual(error as? TargetEditingError, .privateModeUnsupported)
    }

    // Disabling keeps previously discovered Safari profiles marked unavailable.
    model.setSafariProfilesEnabled(false)
    catalog.setScanResult(
      BrowserScanResult(browsers: [
        DiscoveredBrowser(
          application: safariApp,
          profiles: prefs.discoveredProfiles,
          metadataStatus: .loaded,
          privateModeIsAvailable: false
        )
      ])
    )
    try model.rescan()
    XCTAssertFalse(model.safariProfilesEnabled)
    XCTAssertEqual(
      model.targets.first { $0.id == workTarget.id }?.availability,
      .unavailable
    )
  }
}

private struct AppModelSafariRouterStub: SafariProfileRouting {
  let items: [SafariProfileMenuItem]
  func refresh() async throws -> [SafariProfileMenuItem] { items }
  func open(url: URL, applicationURL: URL, menuIdentifier: String) async throws -> Int32 { 1 }
}
