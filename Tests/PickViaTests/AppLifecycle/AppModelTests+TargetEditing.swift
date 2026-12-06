import Foundation
import XCTest

@testable import PickVia
@testable import PickViaCore

@MainActor
extension AppModelTests {
  func testRecoveredCorruptionPublishesVisibleRecoveryState() throws {
    let store = AppModelTestConfigStoreStub(
      config: .initial,
      loadOutcome: .recoveredCorruption(.initial)
    )
    let model = makeModel(store: store)

    try model.load()

    XCTAssertEqual(model.configurationRecovery, .recoveredCorruption)
    XCTAssertNotNil(model.configurationRecoveryMessage)
    XCTAssertNil(model.errorMessage)
  }

  func testValidURLDoesNotClearPersistentConfigurationRecoveryMessage() throws {
    let routing = AppModelTestRoutingSpy()
    let model = makeModel(
      store: AppModelTestConfigStoreStub(
        config: .initial,
        loadOutcome: .recoveredCorruption(.initial)
      ),
      routing: routing
    )
    try model.load()

    model.accept(url: URL(string: "https://example.com/recovered")!)

    XCTAssertEqual(routing.acceptedURLs, [URL(string: "https://example.com/recovered")!])
    XCTAssertNotNil(model.configurationRecoveryMessage)
  }

  func testConfigurationReadFailureDoesNotPublishOrOverwriteDefaults() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig, loadOutcome: .failure(.readFailed))
    let catalog = AppModelTestBrowserCatalogStub(discovered: [AppModelTestFixtures.discoveredChrome])
    let model = makeModel(store: store, catalog: catalog)

    try model.load()

    XCTAssertEqual(model.config, .initial)
    XCTAssertEqual(model.configurationRecovery, .loadFailed)
    XCTAssertTrue(catalog.reconcileInputs.isEmpty)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testFinishPerformsOneAuthoritativeValidateSavePublishTransaction() throws {
    let accessRequired = BrowserScanResult(
      browsers: [AppModelTestFixtures.installedBrowser("com.google.Chrome", status: .accessRequired)],
      profileAccessIssues: [.accessRequired(bundleIdentifier: "com.google.Chrome")]
    )
    let loaded = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser(
          "com.google.Chrome",
          status: .loaded,
          profiles: AppModelTestFixtures.discoveredChromeWithProfiles.profiles
        )
      ],
      profileAccessIssues: []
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
    catalog.setScanResult(loaded)
    catalog.resetScanCalls()
    catalog.resetReconcileInputs()
    store.resetSaved()

    try model.finishProfileAccessAndRescan()

    XCTAssertEqual(catalog.scanResultCallCount, 1)
    XCTAssertEqual(catalog.reconcileInputs, [AppModelTestFixtures.editableConfig])
    XCTAssertEqual(store.saved, [AppModelTestFixtures.profileEditConfig])
    XCTAssertEqual(model.config, AppModelTestFixtures.profileEditConfig)
    XCTAssertEqual(
      snapshot.availableSnapshot(for: .web).targets.map(\.id),
      ["work", "personal"]
    )
    XCTAssertEqual(routing.refreshCallCount, 1)
    XCTAssertEqual(
      model.profileAccessRows.first?.state,
      .granted(profileCount: 2, persistence: .persistent)
    )
    XCTAssertEqual(model.profileAccessPresentation, .idle)
  }

  func testFinishSaveFailureLeavesPublishedStateAndPresentationUnchanged() throws {
    let loaded = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser(
          "com.google.Chrome",
          status: .loaded,
          profiles: AppModelTestFixtures.discoveredChromeWithProfiles.profiles
        )
      ],
      profileAccessIssues: []
    )
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig, saveError: AppModelTestTestError.denied)
    let snapshot = MutableTargetSnapshot()
    snapshot.publish(AppModelTestFixtures.editableConfig)
    let routing = AppModelTestRoutingSpy()
    let catalog = AppModelTestBrowserCatalogStub(
      reconciled: AppModelTestFixtures.profileEditConfig,
      scanResult: loaded
    )
    let model = makeModel(
      store: store,
      catalog: catalog,
      routing: routing,
      targetSnapshot: snapshot,
      access: AppModelTestProfileAccessManagerSpy(persistence: ["com.google.Chrome": .persistent])
    )
    try model.load()
    model.openProfileAccessManager()
    model.profileAccessDidPresent()

    XCTAssertThrowsError(try model.finishProfileAccessAndRescan())

    XCTAssertEqual(model.config, AppModelTestFixtures.editableConfig)
    XCTAssertEqual(
      snapshot.availableSnapshot(for: .web).targets.map(\.id),
      ["work"]
    )
    XCTAssertEqual(routing.refreshCallCount, 0)
    XCTAssertEqual(model.profileAccessPresentation, .presented)
    XCTAssertFalse(model.errorMessage?.contains("denied") ?? false)
  }

  func testRemovalSaveFailureRebuildsRowsWithoutPublishingStaleFallback() throws {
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
    catalog.reconciled = AppModelTestFixtures.profileEditConfig
    catalog.setScanResult(afterRemoval)
    store.saveError = AppModelTestTestError.denied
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
    XCTAssertFalse(model.errorMessage?.contains("denied") ?? false)
  }

  func testSetupCanBackUpAndContinueWithCurrentWebDefaultWithoutRequestingOwnership() throws {
    let current = DefaultHandlerStatus(http: .isDefault, https: .isDefault)
    let defaults = AppModelTestDefaultBrowserSpy(status: current)
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      preferences: AppModelTestPreferencesStub(integers: ["onboardingVersion": 2, "onboardingStep": 3]),
      defaultBrowser: defaults
    )
    try model.load()

    model.goBackInOnboarding()
    XCTAssertEqual(model.onboardingStep, Onboarding.browserReviewStep)
    model.advanceOnboarding()
    XCTAssertTrue(model.setupOwnsWebDefault)
    model.continueWithCurrentDefault(.web)
    XCTAssertEqual(model.onboardingStep, Onboarding.mailReviewStep)
    XCTAssertEqual(defaults.statusCallCount, 2)
    XCTAssertTrue(defaults.requestedSchemes.isEmpty)
  }

  func testSetupRechecksCurrentDefaultBeforeContinuing() throws {
    let defaults = AppModelTestDefaultBrowserSpy(statuses: [
      DefaultHandlerStatus(http: .isDefault, https: .isDefault),
      DefaultHandlerStatus(http: .isDefault, https: .notDefault),
    ])
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      preferences: AppModelTestPreferencesStub(integers: ["onboardingVersion": 2, "onboardingStep": 3]),
      defaultBrowser: defaults
    )
    try model.load()

    XCTAssertTrue(model.setupOwnsWebDefault)
    model.continueWithCurrentDefault(.web)
    XCTAssertFalse(model.setupOwnsWebDefault)
    XCTAssertEqual(model.onboardingStep, Onboarding.defaultBrowserStep)
    XCTAssertTrue(defaults.requestedSchemes.isEmpty)
  }

  func testSkipDoesNotEnableDefaultConsentUntilPhysicalSurfaceDismissal() async throws {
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

    model.skipProfileAccess()
    await model.requestDefaultBrowser()

    XCTAssertTrue(model.isProfileAccessSurfaceActive)
    XCTAssertFalse(model.canRequestDefaultBrowser)
    XCTAssertTrue(defaults.requestedSchemes.isEmpty)

    model.profileAccessDidDismiss()
    await model.requestDefaultBrowser()

    XCTAssertTrue(model.canRequestDefaultBrowser)
    XCTAssertEqual(defaults.requestedSchemes, ["http", "https"])
  }

  func testDefaultRequestCoversHTTPAndHTTPSOnlyWhenTargetExists() async throws {
    let defaults = AppModelTestDefaultBrowserSpy(status: .init(http: .notDefault, https: .notDefault))
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      defaultBrowser: defaults
    )
    try model.load()

    await model.requestDefaultBrowser()

    XCTAssertEqual(defaults.requestedSchemes, ["http", "https"])
  }

  func testDefaultRequestDoesNothingWithoutValidEnabledTarget() async throws {
    let defaults = AppModelTestDefaultBrowserSpy()
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: .initial),
      defaultBrowser: defaults
    )
    try model.load()

    await model.requestDefaultBrowser()

    XCTAssertTrue(defaults.requestedSchemes.isEmpty)
  }

  func testDeclinedDefaultConsentPublishesRecoveryAndRefreshesStatus() async throws {
    let defaults = AppModelTestDefaultBrowserSpy(
      status: .init(http: .notDefault, https: .notDefault),
      requestError: AppModelTestTestError.declined
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      defaultBrowser: defaults
    )
    try model.load()

    await model.requestDefaultBrowser()

    XCTAssertEqual(model.defaultStatus, .init(http: .notDefault, https: .notDefault))
    XCTAssertNotNil(model.errorMessage)
    XCTAssertEqual(defaults.statusCallCount, 2)
    defaults.requestError = nil
    await model.requestDefaultBrowser()
    XCTAssertNotNil(model.errorMessage)
  }

  func testLegacyCompletedUserMigratesDirectlyToNewCompletedStep() throws {
    let preferences = AppModelTestPreferencesStub(integers: ["onboardingStep": 4])
    let defaults = AppModelTestDefaultBrowserSpy(
      status: .init(http: .isDefault, https: .isDefault, mailto: .notDefault)
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      preferences: preferences,
      defaultBrowser: defaults
    )

    try model.load()

    XCTAssertEqual(model.onboardingStep, 6)
    XCTAssertTrue(model.isOnboardingComplete)
    XCTAssertEqual(preferences.setIntegers["onboardingVersion"], 2)
    XCTAssertEqual(preferences.setIntegers["onboardingStep"], 6)
  }

  func testIncompleteLegacyStepsArePreservedDuringVersionMigration() throws {
    for step in 1...3 {
      let preferences = AppModelTestPreferencesStub(integers: ["onboardingStep": step])
      let model = makeModel(preferences: preferences)

      try model.load()

      XCTAssertEqual(model.onboardingStep, step)
      XCTAssertEqual(preferences.setIntegers["onboardingVersion"], 2)
      XCTAssertEqual(preferences.setIntegers["onboardingStep"], step)
    }
  }

  func testURLVisibilityChangePersistsImmediately() throws {
    let preferences = AppModelTestPreferencesStub()
    let model = makeModel(preferences: preferences)
    try model.load()

    model.showsURLInChooser = false

    XCTAssertEqual(preferences.setBooleans["showsURLInChooser"], false)
  }

  func testAcceptValidatesBeforeRouting() throws {
    let routing = AppModelTestRoutingSpy()
    let model = makeModel(routing: routing)
    try model.load()

    model.accept(url: URL(string: "file:///tmp/private")!)
    XCTAssertTrue(routing.acceptedURLs.isEmpty)
    XCTAssertEqual(
      model.errorMessage,
      "Enter a valid link."
    )

    model.accept(url: URL(string: "https://example.com/path")!)
    model.accept(url: URL(string: "mailto:person@example.com?subject=Private")!)

    XCTAssertEqual(
      routing.acceptedURLs,
      [
        URL(string: "https://example.com/path")!,
        URL(string: "mailto:person@example.com?subject=Private")!,
      ]
    )
    XCTAssertNil(model.errorMessage)
  }

  func testMultiCharacterLabelPersistenceDoesNotRefreshChooserUntilSettingsClose() throws {
    let routing = AppModelTestRoutingSpy()
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig),
      routing: routing
    )
    try model.load()

    try model.renameTarget(id: "work", label: "C")
    try model.renameTarget(id: "work", label: "Cl")
    try model.renameTarget(id: "work", label: "Client")

    XCTAssertEqual(routing.refreshCallCount, 0)

    model.settingsDidClose()

    XCTAssertEqual(routing.refreshCallCount, 1)
  }

  func testChooserPreviewNeverUsesAcceptedURLPath() throws {
    let routing = AppModelTestRoutingSpy()
    let model = makeModel(routing: routing)
    try model.load()

    model.previewChooser(kind: .web)

    XCTAssertEqual(routing.previewedURLs.count, 1)
    XCTAssertTrue(routing.acceptedURLs.isEmpty)
  }

  func testDuplicateLabelsAreAllowedAndPersisted() throws {
    let config = AppModelTestFixtures.editableConfig
    let store = AppModelTestConfigStoreStub(config: config)
    let model = makeModel(store: store)
    try model.load()

    try model.renameTarget(id: "work-private", label: "Work")

    XCTAssertEqual(model.targets.map(\.label), ["Work", "Work"])
    XCTAssertEqual(store.saved.last, model.config)
  }

  func testTargetEditPersistsWithoutRefreshingChooserBeforeSettingsClose() throws {
    let routing = AppModelTestRoutingSpy()
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig),
      routing: routing
    )
    try model.load()

    try model.renameTarget(id: "work", label: "Client Work")

    XCTAssertEqual(routing.refreshCallCount, 0)
  }

  func testBlankLabelIsRejectedWithoutMutatingConfig() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let model = makeModel(store: store)
    try model.load()
    let original = model.config

    XCTAssertThrowsError(try model.renameTarget(id: "work", label: "  \n"))

    XCTAssertEqual(model.config, original)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testManualTargetRequiresInstalledSupportedBrowser() throws {
    let unsupported = RoutedApplication(
      id: "com.example.browser",
      family: .chromium,
      displayName: "Example",
      bundleIdentifier: "com.example.browser",
      applicationURL: URL(fileURLWithPath: "/Applications/Example.app"),
      executableURL: URL(fileURLWithPath: "/Applications/Example.app/Contents/MacOS/Example"),
      isAvailable: true
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion, applications: [unsupported], targets: [])
    let store = AppModelTestConfigStoreStub(config: config)
    let model = makeModel(store: store)
    try model.load()

    XCTAssertThrowsError(
      try model.addManualTarget(
        browserID: unsupported.id,
        profileIdentifier: "Default",
        label: "Example",
        mode: .normal
      ))
    XCTAssertEqual(model.config, config)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testDetectedTargetModeEditIsRejectedWithoutMutation() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.profileEditConfig)
    let model = makeModel(store: store)
    try model.load()
    let original = model.config

    XCTAssertThrowsError(try model.setTargetMode(id: "work", mode: .private))

    XCTAssertEqual(model.config, original)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testValidManualTargetCanBeAddedAndRemoved() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let model = makeModel(store: store)
    try model.load()

    let id = try model.addManualTarget(
      browserID: AppModelTestFixtures.chrome.id,
      profileIdentifier: "Profile 1",
      label: "Second Work",
      mode: .normal
    )

    XCTAssertEqual(model.targets.last?.id, id)
    XCTAssertEqual(model.targets.last?.origin, .manual)
    XCTAssertEqual(model.targets.last?.profileDisplayName, "Work")
    try model.removeManualTarget(id: id)
    XCTAssertEqual(model.config, AppModelTestFixtures.editableConfig)
    XCTAssertEqual(store.saved.count, 2)
  }

  func testRemovingManualTargetReleasesItsPickerKeyAcrossRestart() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let policies = RoutingPolicyStore(directory: directory)
    let config = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let model = makeModel(store: config, routingPolicySettings: RoutingPolicySettings(store: policies))
    try model.load()
    let id = try model.addManualTarget(
      browserID: AppModelTestFixtures.chrome.id, profileIdentifier: "Profile 1", label: "Second Work",
      mode: .normal)
    let manual = try XCTUnwrap(model.targets.first { $0.id == id })
    let retained = try XCTUnwrap(model.targets.first { $0.id != id })
    try model.savePickerCustomization(key: "W", style: .init(), for: manual)

    try model.removeManualTarget(id: id)
    let reloaded = RoutingPolicySettings(store: policies)
    XCTAssertNil(reloaded.policies.pickerKeys?.assignments(for: .web)[id])
    let restarted = makeModel(
      store: AppModelTestConfigStoreStub(config: try XCTUnwrap(config.saved.last)),
      routingPolicySettings: reloaded)
    try restarted.load()
    try restarted.savePickerCustomization(key: "W", style: .init(), for: retained)
    XCTAssertEqual(try policies.load().pickerKeys?.assignments(for: .web)[retained.id], "W")
  }

  func testRemovingDetectedTargetIsRejectedWithoutMutation() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let model = makeModel(store: store)
    try model.load()

    XCTAssertThrowsError(try model.removeManualTarget(id: "work"))
    XCTAssertEqual(model.config, AppModelTestFixtures.editableConfig)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testReorderingPersistsContiguousSortPositions() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let model = makeModel(store: store)
    try model.load()

    try model.moveTargets(fromOffsets: IndexSet(integer: 0), toOffset: 2)

    XCTAssertEqual(model.targets.map(\.id), ["work-private", "work"])
    XCTAssertEqual(model.targets.map(\.sortOrder), [0, 1])
    XCTAssertEqual(store.saved.last, model.config)
  }

  func testSaveFailureLeavesPublishedConfigUnchanged() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig, saveError: AppModelTestTestError.denied)
    let model = makeModel(store: store)
    try model.load()

    XCTAssertThrowsError(try model.renameTarget(id: "work", label: "Renamed"))
    XCTAssertEqual(model.config, AppModelTestFixtures.editableConfig)
  }

}
