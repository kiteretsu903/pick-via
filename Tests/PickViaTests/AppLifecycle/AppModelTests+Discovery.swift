import Foundation
import XCTest

@testable import PickVia
@testable import PickViaCore

@MainActor
extension AppModelTests {
  func testStartupRescansLoadedConfigurationAndPreservesCustomization() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let reconciled = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: AppModelTestFixtures.editableConfig.browsers,
      targets: AppModelTestFixtures.editableConfig.targets.map {
        $0.id == "work" ? AppModelTestFixtures.copy($0, label: "Client Work") : $0
      }
    )
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [AppModelTestFixtures.discoveredChrome], reconciled: reconciled)
    let model = makeModel(store: store, catalog: catalog)

    try model.load()

    XCTAssertEqual(model.config, reconciled)
    XCTAssertEqual(catalog.reconcileInputs, [AppModelTestFixtures.editableConfig])
    XCTAssertEqual(store.saved, [reconciled])
  }

  func testLoadPublishesOneFinalSnapshotContainingBothRouteKinds() throws {
    let snapshot = MutableTargetSnapshot()
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.browserConfig),
      mailCatalog: .authoritative([AppModelTestFixtures.appleMailDiscovery]),
      targetSnapshot: snapshot
    )

    try model.load()

    XCTAssertFalse(snapshot.availableSnapshot(for: .web).targets.isEmpty)
    XCTAssertEqual(
      snapshot.availableSnapshot(for: .mail).targets.map(\.id),
      [AppModelTestFixtures.appleMailTarget.id]
    )
  }

  func testInvalidStartupReconciliationPreservesLastValidConfigAndSnapshot() throws {
    let valid = AppModelTestFixtures.editableConfig
    let invalid = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: valid.browsers,
      targets: [valid.targets[0], valid.targets[0]]
    )
    let store = AppModelTestConfigStoreStub(config: valid)
    let snapshot = MutableTargetSnapshot()
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [AppModelTestFixtures.discoveredChrome],
      reconciled: invalid
    )
    let model = makeModel(store: store, catalog: catalog, targetSnapshot: snapshot)

    try model.load()

    XCTAssertEqual(model.config, valid)
    XCTAssertEqual(snapshot.availableSnapshot(for: .web).targets.map(\.id), ["work"])
    XCTAssertTrue(store.saved.isEmpty)
    XCTAssertNotNil(model.errorMessage)
  }

  func testTransientDiscoveryFailurePreservesCurrentAvailability() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let catalog = AppModelTestBrowserCatalogStub(
      scanResult: BrowserScanResult(browsers: [], profileAccessIssues: [], isAuthoritative: false)
    )
    let model = makeModel(store: store, catalog: catalog)

    try model.load()

    XCTAssertEqual(model.config, AppModelTestFixtures.editableConfig)
    XCTAssertTrue(store.saved.isEmpty)
    XCTAssertNotNil(model.errorMessage)
  }

  func testNonAuthoritativeRescanPreservesBrowserSettingsIssueSummary() throws {
    let discovered = AppModelTestFixtures.installedBrowser(
      "com.google.Chrome", status: .accessRequired)
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [discovered.application],
      targets: []
    )
    let catalog = AppModelTestBrowserCatalogStub(
      reconciled: config,
      scanResult: BrowserScanResult(
        browsers: [discovered],
        profileAccessIssues: [
          .accessRequired(bundleIdentifier: discovered.application.bundleIdentifier)
        ]
      )
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: config),
      catalog: catalog
    )
    try model.load()
    XCTAssertEqual(model.browserSettingsIssueSummary.accessIssueBrowserCount, 1)

    catalog.setScanResult(
      BrowserScanResult(
        browsers: [], profileAccessIssues: [], isAuthoritative: false)
    )
    try model.rescan()

    XCTAssertEqual(model.browserSettingsIssueSummary.accessIssueBrowserCount, 1)
  }

  func testRescanReconcilesAndPersistsConfiguration() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let reconciled = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: AppModelTestFixtures.editableConfig.browsers,
      targets: AppModelTestFixtures.editableConfig.targets.map {
        $0.id == "work" ? AppModelTestFixtures.copy($0, label: "Reconciled") : $0
      }
    )
    let catalog = AppModelTestBrowserCatalogStub(discovered: [], reconciled: reconciled)
    let model = makeModel(store: store, catalog: catalog)
    try model.load()
    store.resetSaved()
    catalog.resetReconcileInputs()

    try model.rescan()

    XCTAssertEqual(model.config, reconciled)
    XCTAssertEqual(catalog.reconcileInputs, [reconciled])
    XCTAssertEqual(store.saved, [reconciled])
  }

  func testWebChooserSettingsDefersBrowserRescanRefreshUntilSettingsClose() throws {
    let routing = AppModelTestRoutingSpy()
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig),
      catalog: AppModelTestBrowserCatalogStub(
        discovered: [AppModelTestFixtures.discoveredChrome],
        reconciled: AppModelTestFixtures.webAndMailConfig
      ),
      mailCatalog: .nonAuthoritative,
      routing: routing
    )
    try model.load()
    let navigation = SettingsNavigation()
    let settingsHandler = AppComposition.makeChooserSettingsHandler(
      navigation: navigation,
      openSettings: {},
      chooserSettingsDidOpen: { model.chooserSettingsDidOpen(for: $0) }
    )
    let chooser = ChooserPanelController(openSettings: settingsHandler)

    chooser.showSettings(for: .web)
    try model.rescan()

    XCTAssertEqual(navigation.destination, .browsers)
    XCTAssertEqual(routing.refreshCallCount, 0)

    model.settingsDidClose()

    XCTAssertEqual(routing.refreshCallCount, 1)
  }

  func testBrowserRescanOutsideContextualSettingsRefreshesImmediately() throws {
    let routing = AppModelTestRoutingSpy()
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig),
      catalog: AppModelTestBrowserCatalogStub(
        discovered: [AppModelTestFixtures.discoveredChrome],
        reconciled: AppModelTestFixtures.webAndMailConfig
      ),
      mailCatalog: .nonAuthoritative,
      routing: routing
    )
    try model.load()

    try model.rescan()

    XCTAssertEqual(routing.refreshCallCount, 1)
  }

  func testDisabledDetectedTargetRemainsDisabledAfterRescan() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [],
      reconciler: { BrowserCatalog.reconcile(discovered: [AppModelTestFixtures.discoveredChrome], with: $0) }
    )
    let model = makeModel(store: store, catalog: catalog)
    try model.load()

    try model.setTargetEnabled(id: "work", isEnabled: false)
    try model.rescan()

    XCTAssertFalse(try XCTUnwrap(model.targets.first { $0.id == "work" }).isEnabled)
  }

}
