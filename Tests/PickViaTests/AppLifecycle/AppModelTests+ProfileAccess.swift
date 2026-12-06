import Foundation
import XCTest

@testable import PickVia
@testable import PickViaCore

@MainActor
extension AppModelTests {
  func testTargetedGrantClearsAccessWarningBeforeFullRescan() throws {
    let required = AppModelTestFixtures.installedBrowser(
      "com.google.Chrome", status: .accessRequired)
    let catalog = AppModelTestBrowserCatalogStub(
      reconciled: AppModelTestFixtures.editableConfig,
      scanResult: BrowserScanResult(
        browsers: [required],
        profileAccessIssues: [.accessRequired(bundleIdentifier: "com.google.Chrome")]
      ),
      targeted: ["com.google.Chrome": AppModelTestFixtures.discoveredChromeWithProfiles]
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig),
      catalog: catalog,
      profileRootValidator: profileRootValidator(validRoots: ["/Chrome"])
    )
    try model.load()
    XCTAssertEqual(model.browserSettingsIssueSummary.accessIssueBrowserCount, 1)

    try model.grantProfileAccess(
      for: "com.google.Chrome",
      root: URL(fileURLWithPath: "/Chrome")
    )

    XCTAssertEqual(model.browserSettingsIssueSummary.accessIssueBrowserCount, 0)
  }

  func testTargetedGrantKeepsPresentProfileOutOfMissingWarningUntilFinishRescan() throws {
    let required = AppModelTestFixtures.installedBrowser(
      "com.google.Chrome", status: .accessRequired)
    let unavailableWork = RouteTarget(
      id: "work",
      browserID: required.application.id,
      label: "Work",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .unavailable
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [required.application],
      targets: [unavailableWork]
    )
    let store = AppModelTestConfigStoreStub(config: config)
    let catalog = AppModelTestBrowserCatalogStub(
      reconciled: config,
      scanResult: BrowserScanResult(
        browsers: [required],
        profileAccessIssues: [.accessRequired(bundleIdentifier: "com.google.Chrome")]
      ),
      targeted: ["com.google.Chrome": AppModelTestFixtures.discoveredChrome]
    )
    let model = makeModel(
      store: store,
      catalog: catalog,
      profileRootValidator: profileRootValidator(validRoots: ["/Chrome"])
    )
    try model.load()
    store.resetSaved()

    try model.grantProfileAccess(
      for: "com.google.Chrome",
      root: URL(fileURLWithPath: "/Chrome")
    )

    XCTAssertEqual(
      model.browserSettingsIssueSummary,
      .init(accessIssueBrowserCount: 0, missingEnabledProfileCount: 0)
    )
    model.closeProfileAccess()

    XCTAssertEqual(
      model.browserSettingsIssueSummary,
      .init(accessIssueBrowserCount: 0, missingEnabledProfileCount: 0)
    )
    XCTAssertTrue(store.saved.isEmpty)
    XCTAssertEqual(model.config, config)
  }

  func testTargetedGrantMarksOnlyGenuinelyAbsentProfileMissingBeforeFinishRescan() throws {
    let required = AppModelTestFixtures.installedBrowser(
      "com.google.Chrome", status: .accessRequired)
    let unavailableWork = RouteTarget(
      id: "work",
      browserID: required.application.id,
      label: "Work",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .unavailable
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [required.application],
      targets: [unavailableWork]
    )
    let targetedWithoutWork = DiscoveredBrowser(
      application: required.application,
      profiles: [
        DiscoveredProfile(identifier: "Profile 2", displayName: "Personal", directoryURL: nil)
      ],
      metadataStatus: .loaded
    )
    let catalog = AppModelTestBrowserCatalogStub(
      reconciled: config,
      scanResult: BrowserScanResult(
        browsers: [required],
        profileAccessIssues: [.accessRequired(bundleIdentifier: "com.google.Chrome")]
      ),
      targeted: ["com.google.Chrome": targetedWithoutWork]
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: config),
      catalog: catalog,
      profileRootValidator: profileRootValidator(validRoots: ["/Chrome"])
    )
    try model.load()

    try model.grantProfileAccess(
      for: "com.google.Chrome",
      root: URL(fileURLWithPath: "/Chrome")
    )

    XCTAssertEqual(
      model.browserSettingsIssueSummary,
      .init(accessIssueBrowserCount: 0, missingEnabledProfileCount: 1)
    )
  }

  func testTargetedGrantAccessFailureStaysAccessOnlyWithoutMissingDoubleCount() throws {
    let required = AppModelTestFixtures.installedBrowser(
      "com.google.Chrome", status: .accessRequired)
    let unavailableWork = RouteTarget(
      id: "work",
      browserID: required.application.id,
      label: "Work",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .unavailable
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [required.application],
      targets: [unavailableWork]
    )
    let catalog = AppModelTestBrowserCatalogStub(
      reconciled: config,
      scanResult: BrowserScanResult(
        browsers: [required],
        profileAccessIssues: [.accessRequired(bundleIdentifier: "com.google.Chrome")]
      )
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: config),
      catalog: catalog,
      profileRootValidator: profileRootValidator(validRoots: ["/Chrome"])
    )
    try model.load()

    try model.grantProfileAccess(
      for: "com.google.Chrome",
      root: URL(fileURLWithPath: "/Chrome")
    )

    XCTAssertEqual(
      model.browserSettingsIssueSummary,
      .init(accessIssueBrowserCount: 1, missingEnabledProfileCount: 0)
    )
  }

  func testFirstLoadDoesNotRequireProfileAccessForOrdinaryBrowserUse() async throws {
    let defaults = AppModelTestDefaultBrowserSpy()
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig),
      catalog: AppModelTestBrowserCatalogStub(reconciled: AppModelTestFixtures.editableConfig, scanResult: profileAccessRequiredScan),
      preferences: AppModelTestPreferencesStub(integers: ["onboardingStep": 3]),
      defaultBrowser: defaults
    )
    try model.load()
    XCTAssertEqual(model.profileAccessPresentation, .idle)
    XCTAssertTrue(model.canRequestDefaultBrowser)

    await model.requestDefaultBrowser()
    XCTAssertEqual(defaults.requestedSchemes, ["http", "https"])

    model.openProfileAccessManager()
    XCTAssertEqual(model.profileAccessPresentation, .manualPending)
    XCTAssertFalse(model.profileAccessRows.isEmpty)
  }

  func testRescanUpdatesProfileAccessRowsWithoutOpeningTheManager() throws {
    let scan = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser("com.google.Chrome", status: .accessRequired),
        AppModelTestFixtures.installedBrowser("org.mozilla.firefox", status: .accessRevoked),
        AppModelTestFixtures.installedBrowser("com.microsoft.edgemac", status: .metadataAbsent),
        AppModelTestFixtures.installedBrowser("com.brave.Browser", status: .metadataDamaged),
      ],
      profileAccessIssues: [
        .accessRequired(bundleIdentifier: "com.google.Chrome"),
        .accessRevoked(bundleIdentifier: "org.mozilla.firefox"),
        .metadataDamaged(bundleIdentifier: "com.brave.Browser"),
      ],
      isAuthoritative: true
    )
    let access = AppModelTestProfileAccessManagerSpy(
      persistence: ["org.mozilla.firefox": .persistent]
    )
    let model = makeModel(
      catalog: AppModelTestBrowserCatalogStub(scanResult: scan),
      access: access
    )

    try model.load()
    try model.userRequestedRescan()

    XCTAssertEqual(
      model.profileAccessRows.map(\.bundleIdentifier),
      ["com.google.Chrome", "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser"]
    )
    XCTAssertEqual(model.profileAccessRows.map(\.state), [.accessNeeded, .accessRevoked, .accessNeeded, .metadataDamaged])
    XCTAssertEqual(model.profileAccessRows.map(\.hasStoredGrant), [false, true, false, false])
    XCTAssertEqual(model.profileAccessPresentation, .idle)

    model.openProfileAccessManager()
    XCTAssertEqual(model.profileAccessPresentation, .manualPending)
    model.skipProfileAccess()

    XCTAssertEqual(model.profileAccessPresentation, .idle)
  }

  func testClosedManagerDoesNotReopenAfterRescan() throws {
    let scan = BrowserScanResult(
      browsers: [AppModelTestFixtures.installedBrowser("com.google.Chrome", status: .accessRequired)],
      profileAccessIssues: [.accessRequired(bundleIdentifier: "com.google.Chrome")],
      isAuthoritative: true
    )
    let catalog = AppModelTestBrowserCatalogStub(scanResult: scan)
    let model = makeModel(catalog: catalog)
    try model.load()
    try model.userRequestedRescan()
    model.openProfileAccessManager()
    model.profileAccessDidPresent()

    model.closeProfileAccess()

    XCTAssertEqual(model.profileAccessPresentation, .idle)

    model.profileAccessDidDismiss()
    try model.userRequestedRescan()

    XCTAssertEqual(catalog.scanResultCallCount, 3)
    XCTAssertEqual(model.profileAccessPresentation, .idle)
  }

  func testManualManagerContainsEveryInstalledFileBackedBrowserWithApprovedCopy() throws {
    let scan = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser(
          "com.google.Chrome",
          status: .loaded,
          profiles: AppModelTestFixtures.discoveredChromeWithProfiles.profiles
        ),
        AppModelTestFixtures.installedBrowser("org.mozilla.firefox", status: .metadataDamaged),
        AppModelTestFixtures.installedBrowser("com.apple.Safari", status: .notApplicable),
      ],
      profileAccessIssues: [.metadataDamaged(bundleIdentifier: "org.mozilla.firefox")],
      isAuthoritative: true
    )
    let access = AppModelTestProfileAccessManagerSpy(
      persistence: ["com.google.Chrome": .persistent]
    )
    let model = makeModel(
      catalog: AppModelTestBrowserCatalogStub(scanResult: scan),
      access: access
    )
    try model.load()

    XCTAssertEqual(model.profileAccessPresentation, .idle)

    model.openProfileAccessManager()

    XCTAssertEqual(model.profileAccessPresentation, .manualPending)
    XCTAssertEqual(
      model.profileAccessRows.map(\.bundleIdentifier),
      ["com.google.Chrome", "org.mozilla.firefox"]
    )
    XCTAssertEqual(
      model.profileAccessRows.map(\.state),
      [
        .granted(profileCount: 2, persistence: .persistent),
        .metadataDamaged,
      ]
    )
    let chrome = try XCTUnwrap(model.profileAccessRows.first)
    XCTAssertEqual(chrome.displayName, "Google Chrome")
    XCTAssertEqual(chrome.family, .chromium)
    XCTAssertEqual(chrome.expectedRootSuffix, "Library/Application Support/Google/Chrome")
    XCTAssertEqual(chrome.requiredMarker, "Local State")
    XCTAssertTrue(chrome.hasStoredGrant)
  }

  func testProfileAccessRowsExistOnlyForFileBackedDescriptorStrategies() throws {
    let scan = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser("com.apple.Safari", status: .notApplicable),
        AppModelTestFixtures.installedBrowser(
          DuckDuckGoBuildCompatibilityChecker.bundleIdentifier,
          status: .notApplicable
        ),
        AppModelTestFixtures.installedBrowser("com.operasoftware.Opera", status: .notApplicable),
        AppModelTestFixtures.installedBrowser("company.thebrowser.Browser", status: .notApplicable),
        AppModelTestFixtures.installedBrowser("com.kagi.kagimacOS", status: .notApplicable),
        AppModelTestFixtures.installedBrowser("com.google.Chrome", status: .metadataAbsent),
        AppModelTestFixtures.installedBrowser("org.mozilla.firefox", status: .metadataAbsent),
      ],
      profileAccessIssues: [],
      isAuthoritative: true
    )
    let model = makeModel(catalog: AppModelTestBrowserCatalogStub(scanResult: scan))
    try model.load()

    model.openProfileAccessManager()

    XCTAssertEqual(
      model.profileAccessRows.map(\.bundleIdentifier),
      ["com.google.Chrome", "org.mozilla.firefox"]
    )
    XCTAssertEqual(
      model.profileAccessRows.map(\.expectedRootSuffix),
      [
        "Library/Application Support/Google/Chrome",
        "Library/Application Support/Firefox",
      ]
    )
    XCTAssertEqual(model.profileAccessRows.map(\.requiredMarker), ["Local State", "profiles.ini"])
  }

  func testFinishEligibilityRequiresAtLeastOneGrantedRow() throws {
    let scan = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser("com.google.Chrome", status: .loaded),
        AppModelTestFixtures.installedBrowser(
          "org.mozilla.firefox",
          status: .loaded,
          profiles: [
            DiscoveredProfile(identifier: "default", displayName: "Default", directoryURL: nil)
          ]
        ),
      ],
      profileAccessIssues: [],
      isAuthoritative: true
    )
    let access = AppModelTestProfileAccessManagerSpy(
      persistence: ["org.mozilla.firefox": .currentSessionOnly]
    )
    let model = makeModel(
      catalog: AppModelTestBrowserCatalogStub(scanResult: scan),
      access: access
    )
    try model.load()

    XCTAssertFalse(model.canFinishProfileAccess)

    model.openProfileAccessManager()

    XCTAssertTrue(model.canFinishProfileAccess)
    XCTAssertEqual(
      model.profileAccessRows.last?.state,
      .granted(profileCount: 1, persistence: .currentSessionOnly)
    )
  }

  func testWrongRootDoesNotInstallGrantOrDiscardAnotherGrantedRow() throws {
    let scan = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser("com.google.Chrome", status: .accessRequired),
        AppModelTestFixtures.installedBrowser("org.mozilla.firefox", status: .accessRequired),
      ],
      profileAccessIssues: [
        .accessRequired(bundleIdentifier: "com.google.Chrome"),
        .accessRequired(bundleIdentifier: "org.mozilla.firefox"),
      ]
    )
    let access = AppModelTestProfileAccessManagerSpy()
    let catalog = AppModelTestBrowserCatalogStub(
      reconciled: AppModelTestFixtures.editableConfig,
      scanResult: scan,
      targeted: ["com.google.Chrome": AppModelTestFixtures.discoveredChromeWithProfiles]
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig),
      catalog: catalog,
      access: access,
      profileRootValidator: profileRootValidator(validRoots: ["/Chrome"])
    )
    try model.load()
    model.openProfileAccessManager()
    try model.grantProfileAccess(
      for: "com.google.Chrome",
      root: URL(fileURLWithPath: "/Chrome")
    )

    try model.grantProfileAccess(
      for: "org.mozilla.firefox",
      root: URL(fileURLWithPath: "/Users/private/wrong-firefox-folder")
    )

    XCTAssertEqual(access.installed.map(\.bundleIdentifier), ["com.google.Chrome"])
    XCTAssertEqual(
      model.profileAccessRows.map(\.state),
      [
        .granted(profileCount: 2, persistence: .persistent),
        .invalidFolder(requiredMarker: "profiles.ini"),
      ]
    )
    XCTAssertTrue(model.canFinishProfileAccess)
    XCTAssertFalse(
      String(describing: model.profileAccessRows).contains("/Users/private")
    )
  }

  func testFailedGrantReplacementKeepsPriorGrantAndRowAuthoritative() throws {
    let scan = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser(
          "com.google.Chrome",
          status: .loaded,
          profiles: AppModelTestFixtures.discoveredChromeWithProfiles.profiles
        )
      ],
      profileAccessIssues: []
    )
    let access = AppModelTestProfileAccessManagerSpy(
      persistence: ["com.google.Chrome": .persistent],
      installError: NSError(
        domain: "secret replacement /Users/private/Chrome",
        code: 17
      )
    )
    let model = makeModel(
      catalog: AppModelTestBrowserCatalogStub(scanResult: scan),
      access: access,
      profileRootValidator: profileRootValidator(validRoots: ["/Replacement"])
    )
    try model.load()
    model.openProfileAccessManager()
    let priorRow = try XCTUnwrap(model.profileAccessRows.first)

    XCTAssertThrowsError(
      try model.grantProfileAccess(
        for: "com.google.Chrome",
        root: URL(fileURLWithPath: "/Replacement")
      )
    )

    XCTAssertEqual(model.profileAccessRows.first, priorRow)
    XCTAssertEqual(access.persistence(for: "com.google.Chrome"), .persistent)
    XCTAssertEqual(access.installed.map(\.bundleIdentifier), ["com.google.Chrome"])
    XCTAssertFalse(model.errorMessage?.contains("/Users/private") ?? false)
    XCTAssertFalse(model.errorMessage?.contains("secret replacement") ?? false)
  }

  func testInvalidFolderReplacementRetainsExistingGrantAndFinishEligibility() throws {
    let scan = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser(
          "com.google.Chrome",
          status: .loaded,
          profiles: AppModelTestFixtures.discoveredChromeWithProfiles.profiles
        )
      ],
      profileAccessIssues: []
    )
    let access = AppModelTestProfileAccessManagerSpy(
      persistence: ["com.google.Chrome": .persistent]
    )
    let model = makeModel(
      catalog: AppModelTestBrowserCatalogStub(scanResult: scan),
      access: access,
      profileRootValidator: profileRootValidator(validRoots: [])
    )
    try model.load()
    model.openProfileAccessManager()

    try model.grantProfileAccess(
      for: "com.google.Chrome",
      root: URL(fileURLWithPath: "/Users/private/wrong-chrome-folder")
    )

    XCTAssertEqual(
      model.profileAccessRows.first?.state,
      .invalidFolder(requiredMarker: "Local State")
    )
    XCTAssertTrue(model.profileAccessRows.first?.hasStoredGrant == true)
    XCTAssertTrue(model.canFinishProfileAccess)
    XCTAssertTrue(access.installed.isEmpty)
    XCTAssertEqual(access.persistence(for: "com.google.Chrome"), .persistent)
  }

  func testValidGrantUpdatesOnlyItsRowWithoutPublishingRoutingConfiguration() throws {
    let scan = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser("com.google.Chrome", status: .accessRequired),
        AppModelTestFixtures.installedBrowser("org.mozilla.firefox", status: .accessRequired),
      ],
      profileAccessIssues: [
        .accessRequired(bundleIdentifier: "com.google.Chrome"),
        .accessRequired(bundleIdentifier: "org.mozilla.firefox"),
      ]
    )
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let snapshot = MutableTargetSnapshot()
    snapshot.publish(AppModelTestFixtures.editableConfig)
    let routing = AppModelTestRoutingSpy()
    let catalog = AppModelTestBrowserCatalogStub(
      reconciled: AppModelTestFixtures.editableConfig,
      scanResult: scan,
      targeted: ["com.google.Chrome": AppModelTestFixtures.discoveredChromeWithProfiles]
    )
    let access = AppModelTestProfileAccessManagerSpy(installOutcome: .persistent)
    let model = makeModel(
      store: store,
      catalog: catalog,
      routing: routing,
      targetSnapshot: snapshot,
      access: access,
      profileRootValidator: profileRootValidator(validRoots: ["/Chrome"])
    )
    try model.load()
    store.resetSaved()
    catalog.resetTargetedScanCalls()
    let publishedTargetIDs = snapshot.availableSnapshot(for: .web).targets.map(\.id)

    try model.grantProfileAccess(
      for: "com.google.Chrome",
      root: URL(fileURLWithPath: "/Chrome")
    )

    XCTAssertEqual(
      model.profileAccessRows.map(\.state),
      [
        .granted(profileCount: 2, persistence: .persistent),
        .accessNeeded,
      ]
    )
    XCTAssertEqual(catalog.targetedScanBundleIdentifiers, ["com.google.Chrome"])
    XCTAssertTrue(store.saved.isEmpty)
    XCTAssertEqual(model.config, AppModelTestFixtures.editableConfig)
    XCTAssertEqual(
      snapshot.availableSnapshot(for: .web).targets.map(\.id),
      publishedTargetIDs
    )
    XCTAssertEqual(routing.refreshCallCount, 0)
  }

  func testSessionOnlyGrantCarriesAccuratePersistenceState() throws {
    let scan = BrowserScanResult(
      browsers: [AppModelTestFixtures.installedBrowser("com.google.Chrome", status: .accessRequired)],
      profileAccessIssues: [.accessRequired(bundleIdentifier: "com.google.Chrome")]
    )
    let catalog = AppModelTestBrowserCatalogStub(
      scanResult: scan,
      targeted: ["com.google.Chrome": AppModelTestFixtures.discoveredChrome]
    )
    let model = makeModel(
      catalog: catalog,
      access: AppModelTestProfileAccessManagerSpy(installOutcome: .currentSessionOnly),
      profileRootValidator: profileRootValidator(validRoots: ["/Chrome"])
    )
    try model.load()

    try model.grantProfileAccess(
      for: "com.google.Chrome",
      root: URL(fileURLWithPath: "/Chrome")
    )

    XCTAssertEqual(
      model.profileAccessRows.first?.state,
      .granted(profileCount: 1, persistence: .currentSessionOnly)
    )
    XCTAssertTrue(model.profileAccessRows.first?.hasStoredGrant == true)
  }

  func testPersistentGrantRemainsGrantedWhenManagerReopensBeforeFullScan() throws {
    let scan = BrowserScanResult(
      browsers: [AppModelTestFixtures.installedBrowser("com.google.Chrome", status: .accessRequired)],
      profileAccessIssues: [.accessRequired(bundleIdentifier: "com.google.Chrome")]
    )
    let catalog = AppModelTestBrowserCatalogStub(
      scanResult: scan,
      targeted: ["com.google.Chrome": AppModelTestFixtures.discoveredChromeWithProfiles]
    )
    let model = makeModel(
      catalog: catalog,
      access: AppModelTestProfileAccessManagerSpy(installOutcome: .persistent),
      profileRootValidator: profileRootValidator(validRoots: ["/Chrome"])
    )
    try model.load()
    model.profileAccessDidPresent()
    try model.grantProfileAccess(
      for: "com.google.Chrome",
      root: URL(fileURLWithPath: "/Chrome")
    )

    model.closeProfileAccess()
    model.profileAccessDidDismiss()
    model.openProfileAccessManager()

    XCTAssertEqual(
      model.profileAccessRows.first?.state,
      .granted(profileCount: 2, persistence: .persistent)
    )
    XCTAssertTrue(model.profileAccessRows.first?.hasStoredGrant == true)
    XCTAssertTrue(model.canFinishProfileAccess)
    XCTAssertEqual(model.profileAccessPresentation, .manualPending)
  }

  func testSessionOnlyGrantRemainsGrantedWhenManagerReopensBeforeFullScan() throws {
    let scan = BrowserScanResult(
      browsers: [AppModelTestFixtures.installedBrowser("com.google.Chrome", status: .accessRequired)],
      profileAccessIssues: [.accessRequired(bundleIdentifier: "com.google.Chrome")]
    )
    let catalog = AppModelTestBrowserCatalogStub(
      scanResult: scan,
      targeted: ["com.google.Chrome": AppModelTestFixtures.discoveredChrome]
    )
    let model = makeModel(
      catalog: catalog,
      access: AppModelTestProfileAccessManagerSpy(installOutcome: .currentSessionOnly),
      profileRootValidator: profileRootValidator(validRoots: ["/Chrome"])
    )
    try model.load()
    model.profileAccessDidPresent()
    try model.grantProfileAccess(
      for: "com.google.Chrome",
      root: URL(fileURLWithPath: "/Chrome")
    )

    model.closeProfileAccess()
    model.profileAccessDidDismiss()
    model.openProfileAccessManager()

    XCTAssertEqual(
      model.profileAccessRows.first?.state,
      .granted(profileCount: 1, persistence: .currentSessionOnly)
    )
    XCTAssertTrue(model.profileAccessRows.first?.hasStoredGrant == true)
    XCTAssertTrue(model.canFinishProfileAccess)
    XCTAssertEqual(model.profileAccessPresentation, .manualPending)
  }

  func testAuthoritativeFullScanReplacesTargetedGrantProfileCount() throws {
    let accessRequired = BrowserScanResult(
      browsers: [AppModelTestFixtures.installedBrowser("com.google.Chrome", status: .accessRequired)],
      profileAccessIssues: [.accessRequired(bundleIdentifier: "com.google.Chrome")]
    )
    let loaded = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser(
          "com.google.Chrome",
          status: .loaded,
          profiles: AppModelTestFixtures.discoveredChrome.profiles
        )
      ],
      profileAccessIssues: []
    )
    let catalog = AppModelTestBrowserCatalogStub(
      scanResult: accessRequired,
      targeted: ["com.google.Chrome": AppModelTestFixtures.discoveredChromeWithProfiles]
    )
    let model = makeModel(
      catalog: catalog,
      access: AppModelTestProfileAccessManagerSpy(installOutcome: .persistent),
      profileRootValidator: profileRootValidator(validRoots: ["/Chrome"])
    )
    try model.load()
    try model.grantProfileAccess(
      for: "com.google.Chrome",
      root: URL(fileURLWithPath: "/Chrome")
    )
    catalog.setScanResult(loaded)

    try model.rescan()
    model.openProfileAccessManager()

    XCTAssertEqual(
      model.profileAccessRows.first?.state,
      .granted(profileCount: 1, persistence: .persistent)
    )
    XCTAssertTrue(model.canFinishProfileAccess)
  }

  func testFinishSaveFailureRebuildsGrantedRowAsAuthoritativelyRevoked() throws {
    let accessRequired = BrowserScanResult(
      browsers: [AppModelTestFixtures.installedBrowser("com.google.Chrome", status: .accessRequired)],
      profileAccessIssues: [.accessRequired(bundleIdentifier: "com.google.Chrome")]
    )
    let revoked = BrowserScanResult(
      browsers: [AppModelTestFixtures.installedBrowser("com.google.Chrome", status: .accessRevoked)],
      profileAccessIssues: [.accessRevoked(bundleIdentifier: "com.google.Chrome")]
    )
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let snapshot = MutableTargetSnapshot()
    snapshot.publish(AppModelTestFixtures.editableConfig)
    let routing = AppModelTestRoutingSpy()
    let catalog = AppModelTestBrowserCatalogStub(
      reconciled: AppModelTestFixtures.editableConfig,
      scanResult: accessRequired,
      targeted: ["com.google.Chrome": AppModelTestFixtures.discoveredChromeWithProfiles]
    )
    let model = makeModel(
      store: store,
      catalog: catalog,
      routing: routing,
      targetSnapshot: snapshot,
      access: AppModelTestProfileAccessManagerSpy(),
      profileRootValidator: profileRootValidator(validRoots: ["/Chrome"])
    )
    try model.load()
    try model.grantProfileAccess(
      for: "com.google.Chrome",
      root: URL(fileURLWithPath: "/Chrome")
    )
    model.profileAccessDidPresent()
    catalog.reconciled = AppModelTestFixtures.profileEditConfig
    catalog.setScanResult(revoked)
    store.saveError = AppModelTestTestError.denied
    store.resetSaved()

    XCTAssertThrowsError(try model.finishProfileAccessAndRescan())

    XCTAssertEqual(model.profileAccessRows.first?.state, .accessRevoked)
    XCTAssertTrue(model.profileAccessRows.first?.hasStoredGrant == true)
    XCTAssertFalse(model.canFinishProfileAccess)
    XCTAssertEqual(model.config, AppModelTestFixtures.editableConfig)
    XCTAssertEqual(snapshot.availableSnapshot(for: .web).targets.map(\.id), ["work"])
    XCTAssertEqual(routing.refreshCallCount, 0)
    XCTAssertTrue(store.saved.isEmpty)
    XCTAssertEqual(model.profileAccessPresentation, .presented)
    XCTAssertNotNil(model.errorMessage)
    XCTAssertFalse(model.errorMessage?.contains("denied") ?? false)
  }

  func testRemovalCommitsFallbackAndPreservesOtherGrantedRows() throws {
    let initial = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser(
          "com.google.Chrome",
          status: .loaded,
          profiles: AppModelTestFixtures.discoveredChromeWithProfiles.profiles
        ),
        AppModelTestFixtures.installedBrowser(
          "org.mozilla.firefox",
          status: .loaded,
          profiles: [
            DiscoveredProfile(identifier: "default", displayName: "Default", directoryURL: nil)
          ]
        ),
      ],
      profileAccessIssues: []
    )
    let afterRemoval = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser("com.google.Chrome", status: .accessRequired),
        AppModelTestFixtures.installedBrowser(
          "org.mozilla.firefox",
          status: .loaded,
          profiles: [
            DiscoveredProfile(identifier: "default", displayName: "Default", directoryURL: nil)
          ]
        ),
      ],
      profileAccessIssues: [.accessRequired(bundleIdentifier: "com.google.Chrome")]
    )
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let routing = AppModelTestRoutingSpy()
    let access = AppModelTestProfileAccessManagerSpy(
      persistence: [
        "com.google.Chrome": .persistent,
        "org.mozilla.firefox": .persistent,
      ]
    )
    let catalog = AppModelTestBrowserCatalogStub(
      reconciled: AppModelTestFixtures.editableConfig,
      scanResult: initial
    )
    let model = makeModel(
      store: store,
      catalog: catalog,
      routing: routing,
      access: access
    )
    try model.load()
    model.openProfileAccessManager()
    model.profileAccessDidPresent()
    catalog.setScanResult(afterRemoval)
    catalog.resetScanCalls()
    store.resetSaved()

    try model.removeProfileAccess(for: "com.google.Chrome")

    XCTAssertEqual(access.removedBundleIdentifiers, ["com.google.Chrome"])
    XCTAssertEqual(catalog.scanResultCallCount, 1)
    XCTAssertEqual(store.saved, [AppModelTestFixtures.editableConfig])
    XCTAssertEqual(routing.refreshCallCount, 1)
    XCTAssertEqual(
      model.profileAccessRows.map(\.state),
      [
        .accessNeeded,
        .granted(profileCount: 1, persistence: .persistent),
      ]
    )
    XCTAssertEqual(model.profileAccessPresentation, .presented)
  }

  func testRemovalWithNonAuthoritativeScanRebuildsRowsFromActualGrantState() throws {
    let initial = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser(
          "com.google.Chrome",
          status: .loaded,
          profiles: AppModelTestFixtures.discoveredChromeWithProfiles.profiles
        ),
        AppModelTestFixtures.installedBrowser(
          "org.mozilla.firefox",
          status: .loaded,
          profiles: [
            DiscoveredProfile(identifier: "default", displayName: "Default", directoryURL: nil)
          ]
        ),
      ],
      profileAccessIssues: []
    )
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let snapshot = MutableTargetSnapshot()
    snapshot.publish(AppModelTestFixtures.editableConfig)
    let routing = AppModelTestRoutingSpy()
    let access = AppModelTestProfileAccessManagerSpy(
      persistence: [
        "com.google.Chrome": .persistent,
        "org.mozilla.firefox": .persistent,
      ]
    )
    let catalog = AppModelTestBrowserCatalogStub(
      reconciled: AppModelTestFixtures.editableConfig,
      scanResult: initial
    )
    let model = makeModel(
      store: store,
      catalog: catalog,
      routing: routing,
      targetSnapshot: snapshot,
      access: access
    )
    try model.load()
    model.openProfileAccessManager()
    model.profileAccessDidPresent()
    catalog.setScanResult(
      BrowserScanResult(browsers: [], profileAccessIssues: [], isAuthoritative: false)
    )
    store.resetSaved()

    XCTAssertThrowsError(try model.removeProfileAccess(for: "com.google.Chrome"))

    XCTAssertNil(access.persistence(for: "com.google.Chrome"))
    XCTAssertEqual(
      model.profileAccessRows.map(\.state),
      [
        .accessNeeded,
        .granted(profileCount: 1, persistence: .persistent),
      ]
    )
    XCTAssertEqual(model.profileAccessRows.map(\.hasStoredGrant), [false, true])
    XCTAssertTrue(model.canFinishProfileAccess)
    XCTAssertEqual(model.config, AppModelTestFixtures.editableConfig)
    XCTAssertEqual(snapshot.availableSnapshot(for: .web).targets.map(\.id), ["work"])
    XCTAssertTrue(store.saved.isEmpty)
    XCTAssertEqual(routing.refreshCallCount, 0)
    XCTAssertEqual(model.profileAccessPresentation, .presented)
  }

  func testNonAuthoritativeUserRescanRetainsManualManagerInventory() throws {
    let initial = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser(
          "com.google.Chrome",
          status: .loaded,
          profiles: AppModelTestFixtures.discoveredChromeWithProfiles.profiles
        )
      ],
      profileAccessIssues: []
    )
    let access = AppModelTestProfileAccessManagerSpy(
      persistence: ["com.google.Chrome": .persistent]
    )
    let catalog = AppModelTestBrowserCatalogStub(scanResult: initial)
    let model = makeModel(catalog: catalog, access: access)
    try model.load()
    catalog.setScanResult(
      BrowserScanResult(browsers: [], profileAccessIssues: [], isAuthoritative: false)
    )

    try model.userRequestedRescan()
    model.openProfileAccessManager()

    XCTAssertEqual(model.profileAccessRows.map(\.bundleIdentifier), ["com.google.Chrome"])
    XCTAssertEqual(
      model.profileAccessRows.first?.state,
      .granted(profileCount: 2, persistence: .persistent)
    )
    XCTAssertEqual(model.profileAccessPresentation, .manualPending)
  }

  func testPresentedProfileAccessBlocksDefaultRequestUntilDismissed() async throws {
    let defaults = AppModelTestDefaultBrowserSpy()
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig),
      catalog: AppModelTestBrowserCatalogStub(
        reconciled: AppModelTestFixtures.editableConfig,
        scanResult: profileAccessRequiredScan
      ),
      preferences: AppModelTestPreferencesStub(integers: ["onboardingStep": 3]),
      defaultBrowser: defaults
    )
    try model.load()
    try model.userRequestedRescan()
    model.openProfileAccessManager()
    model.profileAccessDidPresent()

    XCTAssertFalse(model.canRequestDefaultBrowser)
    await model.requestDefaultBrowser()
    XCTAssertTrue(defaults.requestedSchemes.isEmpty)

    model.skipProfileAccess()
    model.profileAccessDidDismiss()

    XCTAssertTrue(model.canRequestDefaultBrowser)
    await model.requestDefaultBrowser()
    XCTAssertEqual(defaults.requestedSchemes, ["http", "https"])
  }

  func testRepeatedManagerRequestKeepsThePresentedSurfaceExclusive() throws {
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig),
      catalog: AppModelTestBrowserCatalogStub(
        reconciled: AppModelTestFixtures.editableConfig,
        scanResult: profileAccessRequiredScan
      ),
      preferences: AppModelTestPreferencesStub(integers: ["onboardingStep": 3])
    )
    try model.load()
    try model.userRequestedRescan()
    model.openProfileAccessManager()
    model.profileAccessDidPresent()
    let rowsBeforeReentrantOpen = model.profileAccessRows

    model.openProfileAccessManager()

    XCTAssertEqual(model.profileAccessPresentation, .presented)
    XCTAssertEqual(model.profileAccessRows, rowsBeforeReentrantOpen)
    XCTAssertFalse(model.canRequestDefaultBrowser)
  }

  func testChooserPreviewIsBlockedOnlyWhileProfileAccessPanelIsPresented() throws {
    let routing = AppModelTestRoutingSpy()
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig),
      catalog: AppModelTestBrowserCatalogStub(
        reconciled: AppModelTestFixtures.editableConfig,
        scanResult: profileAccessRequiredScan
      ),
      routing: routing
    )
    try model.load()
    model.openProfileAccessManager()
    model.profileAccessDidPresent()

    model.previewChooser(kind: .web)
    XCTAssertTrue(routing.previewedURLs.isEmpty)

    model.closeProfileAccess()
    model.profileAccessDidDismiss()
    model.previewChooser(kind: .web)
    XCTAssertEqual(routing.previewedURLs.count, 1)
  }

  func testUserRescanCannotRewriteStateWhileProfileAccessSurfaceIsPhysicallyActive() throws {
    let catalog = AppModelTestBrowserCatalogStub(
      reconciled: AppModelTestFixtures.editableConfig,
      scanResult: profileAccessRequiredScan
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig),
      catalog: catalog,
      preferences: AppModelTestPreferencesStub(integers: ["onboardingStep": 3])
    )
    try model.load()
    try model.userRequestedRescan()
    model.openProfileAccessManager()
    model.profileAccessDidPresent()
    let rowsBeforeRescan = model.profileAccessRows
    catalog.resetScanCalls()

    try model.userRequestedRescan()

    XCTAssertEqual(catalog.scanResultCallCount, 0)
    XCTAssertEqual(model.profileAccessRows, rowsBeforeRescan)
    XCTAssertEqual(model.profileAccessPresentation, .presented)
    XCTAssertTrue(model.isProfileAccessSurfaceActive)
    XCTAssertFalse(model.canRequestDefaultBrowser)
  }

  func testProfileAccessSurfaceStopsBlockingDefaultAfterDismissal() async throws {
    let defaults = AppModelTestDefaultBrowserSpy()
    let scan = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser(
          "com.google.Chrome",
          status: .loaded,
          profiles: AppModelTestFixtures.discoveredChrome.profiles
        )
      ],
      profileAccessIssues: []
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      catalog: AppModelTestBrowserCatalogStub(reconciled: AppModelTestFixtures.config, scanResult: scan),
      preferences: AppModelTestPreferencesStub(integers: ["onboardingStep": 3]),
      defaultBrowser: defaults
    )
    try model.load()
    model.openProfileAccessManager()
    model.profileAccessDidPresent()

    XCTAssertFalse(model.canRequestDefaultBrowser)
    await model.requestDefaultBrowser()
    XCTAssertTrue(defaults.requestedSchemes.isEmpty)

    model.profileAccessDidDismiss()
    XCTAssertTrue(model.canRequestDefaultBrowser)
    await model.requestDefaultBrowser()

    XCTAssertEqual(defaults.requestedSchemes, ["http", "https"])
  }

}
