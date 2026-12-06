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
    access: AppModelTestProfileAccessManagerSpy = AppModelTestProfileAccessManagerSpy(),
    profileRootValidator: BrowserProfileRootValidator = BrowserProfileRootValidator(),
    routingPolicySettings: RoutingPolicySettings = RoutingPolicySettings()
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
      profileAccess: access,
      profileRootValidator: profileRootValidator,
      routingPolicySettings: routingPolicySettings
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
    let scan = BrowserScanResult(browsers: [discovered], profileAccessIssues: [])
    let store = AppModelTestConfigStoreStub(config: loaded, saveError: saveError)
    let snapshot = MutableTargetSnapshot()
    let catalog = AppModelTestBrowserCatalogStub(scanResult: scan, reconciler: {
      BrowserCatalog.reconcile(discovered: scan.browsers, with: $0)
    })
    let model = makeModel(store: store, catalog: catalog, targetSnapshot: snapshot)
    try model.load()
    XCTAssertEqual(store.saveAttemptCount, 1)
    XCTAssertTrue(store.saved.isEmpty)
    XCTAssertEqual(store.config, loaded)
    XCTAssertNotNil(model.errorMessage)
    let runtime = try XCTUnwrap(model.targets.first { $0.id == target.id })
    XCTAssertEqual(runtime.profileIdentity, identity)
    XCTAssertEqual(runtime.availability, .unavailable)
    XCTAssertEqual(runtime.profileIdentifier, "Team/Work")
    XCTAssertEqual(runtime.profileDisplayName, "Team/Work")
    XCTAssertNil(runtime.profileLaunchPath)
    XCTAssertTrue(snapshot.availableSnapshot(for: .web).targets.isEmpty)
    let document = try XCTUnwrap(String(data: JSONEncoder().encode(model.config), encoding: .utf8))
    XCTAssertFalse(document.contains("private-user"))
  }

  var profileAccessRequiredScan: BrowserScanResult {
    BrowserScanResult(
      browsers: [AppModelTestFixtures.installedBrowser("com.google.Chrome", status: .accessRequired)],
      profileAccessIssues: [.accessRequired(bundleIdentifier: "com.google.Chrome")]
    )
  }

  func profileRootValidator(validRoots: Set<String>) -> BrowserProfileRootValidator {
    let files = Dictionary(
      uniqueKeysWithValues: validRoots.flatMap { root in
        [
          (URL(fileURLWithPath: root).appending(path: "Local State"), Data()),
          (URL(fileURLWithPath: root).appending(path: "profiles.ini"), Data()),
        ]
      })
    return BrowserProfileRootValidator(fileSystem: AppModelTestProfileRootValidatorFileSystem(files: files))
  }
}
