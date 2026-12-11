import Foundation
import XCTest

@testable import PickVia
@testable import PickViaCore

@MainActor
final class AppModelTests: XCTestCase {
  func makeModel(
    store: any ConfigStoring = AppModelTestConfigStoreStub(config: .initial),
    catalog: AppModelTestBrowserCatalogStub = AppModelTestBrowserCatalogStub(),
    mailCatalog: AppModelTestMailCatalogStub = .missing,
    preferences: AppModelTestPreferencesStub = AppModelTestPreferencesStub(),
    defaultBrowser: AppModelTestDefaultBrowserSpy = AppModelTestDefaultBrowserSpy(),
    loginItem: AppModelTestLoginItemStub = AppModelTestLoginItemStub(),
    routing: AppModelTestRoutingSpy = AppModelTestRoutingSpy(),
    targetSnapshot: MutableTargetSnapshot? = nil,
    routingPolicySettings: RoutingPolicySettings = RoutingPolicySettings(),
    safariProfilePreferences: SafariProfilePreferences = SafariProfilePreferences(
      readBool: { _ in false },
      writeBool: { _, _ in },
      readStrings: { _ in nil },
      writeStrings: { _, _ in },
      isAccessibilityTrusted: { false }
    ),
    safariProfileRouter: any SafariProfileRouting = AppModelIsolatedSafariRouterStub()
  ) -> AppModel {
    AppModel(
      configStore: store,
      browserCatalog: catalog,
      mailCatalog: mailCatalog,
      preferences: preferences,
      defaultBrowser: defaultBrowser,
      loginItem: loginItem,
      routing: routing,
      targetSnapshot: targetSnapshot,
      routingPolicySettings: routingPolicySettings,
      safariProfilePreferences: safariProfilePreferences,
      safariProfileRouter: safariProfileRouter
    )
  }

  func persistedDocument(in directory: URL) throws -> String {
    try XCTUnwrap(
      String(
        data: Data(contentsOf: directory.appending(path: "PickViaConfig.json")),
        encoding: .utf8
      )
    )
  }

  func assertStartupFirefoxMigrationSaveFailure(_ saveError: any Error) throws {
    let path = URL(fileURLWithPath: "/Users/private-user/Firefox/Profiles/work", isDirectory: true)
    let identity = FirefoxProfileIdentity.identifier(for: path)
    let target = RouteTarget(
      id: BrowserCatalog.targetID(bundleIdentifier: AppModelTestFixtures.firefox.id, profileIdentifier: identity, mode: .normal),
      browserID: AppModelTestFixtures.firefox.id, label: "Pinned Work", profileIdentifier: "Team/Work",
      profileDisplayName: "Team/Work", profileIdentity: identity, profileLaunchPath: path.path,
      mode: .normal, isEnabled: true, sortOrder: 0, origin: .detected, availability: .available)
    let loaded = PickViaConfig(schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [AppModelTestFixtures.firefox], targets: [target])
    let discovered = AppModelTestFixtures.discoveredFirefox(profiles: [DiscoveredProfile(
      identifier: identity, displayName: "Team/Work", directoryURL: path, launchIdentifier: "Team/Work")])
    let scan = BrowserScanResult(browsers: [discovered])
    let store = AppModelTestConfigStoreStub(config: loaded, saveError: saveError)
    let snapshot = MutableTargetSnapshot()
    let catalog = AppModelTestBrowserCatalogStub(scanResult: scan, reconciler: {
      BrowserCatalog.reconcile(discovered: scan.browsers, with: $0)
    })
    let model = makeModel(store: store, catalog: catalog, targetSnapshot: snapshot)
    model.load()
    XCTAssertEqual(store.saveAttemptCount, 1)
    XCTAssertTrue(store.saved.isEmpty)
    XCTAssertEqual(store.config, loaded)
    XCTAssertNotNil(model.errorMessage)
    let runtime = try XCTUnwrap(model.targets.first { $0.id == target.id })
    XCTAssertEqual(runtime.profileIdentity, identity)
    XCTAssertEqual(runtime.availability, .available)
    XCTAssertEqual(runtime.profileIdentifier, "Team/Work")
    XCTAssertEqual(runtime.profileDisplayName, "Team/Work")
    XCTAssertEqual(runtime.profileLaunchPath, path.path)
    XCTAssertTrue(snapshot.availableSnapshot(for: .web).targets.contains { $0.id == target.id })
    let document = try XCTUnwrap(String(data: JSONEncoder().encode(model.config), encoding: .utf8))
    XCTAssertFalse(document.contains("private-user"))
  }

}

private struct AppModelIsolatedSafariRouterStub: SafariProfileRouting {
  func refresh() async throws -> [SafariProfileMenuItem] {
    throw SafariProfileError.disabled
  }

  func refreshIfRunning() async throws -> [SafariProfileMenuItem]? {
    nil
  }

  func open(url: URL, applicationURL: URL, menuIdentifier: String) async throws -> Int32 {
    throw SafariProfileError.disabled
  }
}
