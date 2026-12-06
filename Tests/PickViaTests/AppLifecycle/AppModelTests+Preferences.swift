import Foundation
import XCTest

@testable import PickVia
@testable import PickViaCore

@MainActor
extension AppModelTests {
  func testDensityUsesCompactForMissingAndInvalidPreference() throws {
    let missingModel = makeModel(preferences: AppModelTestPreferencesStub())
    try missingModel.load()
    XCTAssertEqual(missingModel.chooserDensity, .compact)

    let invalidModel = makeModel(preferences: AppModelTestPreferencesStub(integers: ["chooserDensity": 99]))
    try invalidModel.load()
    XCTAssertEqual(invalidModel.chooserDensity, .compact)
  }

  func testDensityLoadsAndPersistsEveryPreset() throws {
    for density in ChooserDensity.allCases {
      let restorationPreferences = AppModelTestPreferencesStub(
        integers: ["chooserDensity": density.rawValue]
      )
      let restoredModel = makeModel(preferences: restorationPreferences)
      try restoredModel.load()
      XCTAssertEqual(restoredModel.chooserDensity, density)

      let persistencePreferences = AppModelTestPreferencesStub()
      let persistenceModel = makeModel(preferences: persistencePreferences)
      try persistenceModel.load()
      persistenceModel.chooserDensity = density
      XCTAssertEqual(persistencePreferences.setIntegers["chooserDensity"], density.rawValue)
    }
  }

  func testDensityDisplayOrderAndNames() {
    XCTAssertEqual(ChooserDensity.allCases, [.compact, .balanced, .spacious])
    XCTAssertEqual(ChooserDensity.allCases.map(\.title), ["Compact", "Balanced", "Spacious"])
  }

  func testLoadPublishesPersistedConfigAndSystemPreferencesOnlyOnce() throws {
    let config = AppModelTestFixtures.config
    let store = AppModelTestConfigStoreStub(config: config)
    let preferences = AppModelTestPreferencesStub(
      booleans: ["showsURLInChooser": false],
      integers: ["onboardingStep": 2]
    )
    let defaults = AppModelTestDefaultBrowserSpy(status: .init(http: .isDefault, https: .notDefault))
    let login = AppModelTestLoginItemStub(isEnabled: true)
    let model = makeModel(
      store: store,
      preferences: preferences,
      defaultBrowser: defaults,
      loginItem: login
    )

    try model.load()
    try model.load()

    XCTAssertEqual(model.config, config)
    XCTAssertEqual(model.browsers, config.browsers)
    XCTAssertEqual(model.targets, config.targets)
    XCTAssertFalse(model.showsURLInChooser)
    XCTAssertTrue(model.launchesAtLogin)
    XCTAssertEqual(model.onboardingStep, 2)
    XCTAssertEqual(model.defaultStatus, .init(http: .isDefault, https: .notDefault))
    XCTAssertEqual(store.loadCallCount, 1)
    XCTAssertEqual(defaults.statusCallCount, 1)
  }

  func testThirdOnboardingStepIsDisabledWithoutValidEnabledTarget() throws {
    let unavailable = AppModelTestFixtures.target(
      isEnabled: true,
      availability: .unavailable
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: AppModelTestFixtures.config.browsers,
      targets: [unavailable]
    )
    let model = makeModel(store: AppModelTestConfigStoreStub(config: config))

    try model.load()

    XCTAssertFalse(model.canRequestDefaultBrowser)
  }

  func testProfileAccessRemainsOptionalWhenOnboardingReviewAdvances()
    async throws
  {
    let defaults = AppModelTestDefaultBrowserSpy()
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig),
      catalog: AppModelTestBrowserCatalogStub(
        reconciled: AppModelTestFixtures.editableConfig,
        scanResult: profileAccessRequiredScan
      ),
      preferences: AppModelTestPreferencesStub(integers: ["onboardingStep": 2]),
      defaultBrowser: defaults
    )
    try model.load()
    try model.userRequestedRescan()

    XCTAssertTrue(model.canContinueOnboardingReview)
    XCTAssertTrue(model.canRequestDefaultBrowser)

    model.advanceOnboarding()
    await model.requestDefaultBrowser()

    XCTAssertEqual(model.onboardingStep, 3)
    XCTAssertEqual(model.profileAccessPresentation, .idle)
    XCTAssertEqual(defaults.requestedSchemes, ["http", "https"])
  }

  func testQueuedManagerDoesNotBlockDefaultBrowserBeforePresentation()
    async throws
  {
    let defaults = AppModelTestDefaultBrowserSpy()
    let scan = BrowserScanResult(
      browsers: [
        AppModelTestFixtures.installedBrowser("com.google.Chrome", status: .accessRequired),
        AppModelTestFixtures.installedBrowser("org.mozilla.firefox", status: .loaded),
      ],
      profileAccessIssues: [.accessRequired(bundleIdentifier: "com.google.Chrome")]
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig),
      catalog: AppModelTestBrowserCatalogStub(
        reconciled: AppModelTestFixtures.editableConfig,
        scanResult: scan
      ),
      preferences: AppModelTestPreferencesStub(integers: ["onboardingStep": 3]),
      defaultBrowser: defaults
    )
    try model.load()
    try model.userRequestedRescan()
    let availableRows = model.profileAccessRows

    model.openProfileAccessManager()
    await model.requestDefaultBrowser()

    XCTAssertEqual(model.profileAccessPresentation, .manualPending)
    XCTAssertEqual(model.profileAccessRows, availableRows)
    XCTAssertEqual(model.profileAccessRows.map(\.bundleIdentifier), ["com.google.Chrome", "org.mozilla.firefox"])
    XCTAssertTrue(model.canRequestDefaultBrowser)
    XCTAssertEqual(defaults.requestedSchemes, ["http", "https"])
  }

  func testNonthrowingDefaultRequestThatRemainsNotDefaultDoesNotCompleteOnboarding() async throws {
    let incomplete = DefaultHandlerStatus(http: .notDefault, https: .notDefault)
    let preferences = AppModelTestPreferencesStub(integers: ["onboardingStep": 3])
    let defaults = AppModelTestDefaultBrowserSpy(statuses: [incomplete, incomplete])
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      preferences: preferences,
      defaultBrowser: defaults
    )
    try model.load()

    await model.requestDefaultBrowser()

    XCTAssertEqual(model.onboardingStep, 3)
    XCTAssertFalse(model.isOnboardingComplete)
    XCTAssertNotNil(model.errorMessage)
  }

  func testPartialDefaultStatusDoesNotCompleteOnboarding() async throws {
    let incomplete = DefaultHandlerStatus(http: .notDefault, https: .notDefault)
    let partial = DefaultHandlerStatus(http: .isDefault, https: .notDefault)
    let preferences = AppModelTestPreferencesStub(integers: ["onboardingStep": 3])
    let defaults = AppModelTestDefaultBrowserSpy(statuses: [incomplete, partial])
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      preferences: preferences,
      defaultBrowser: defaults
    )
    try model.load()

    await model.requestDefaultBrowser()

    XCTAssertEqual(model.defaultStatus, partial)
    XCTAssertEqual(model.onboardingStep, 3)
    XCTAssertFalse(model.isOnboardingComplete)
    XCTAssertNotNil(model.errorMessage)
  }

  func testDualSchemeDefaultStatusAdvancesToMailReview() async throws {
    let incomplete = DefaultHandlerStatus(http: .notDefault, https: .notDefault)
    let complete = DefaultHandlerStatus(http: .isDefault, https: .isDefault)
    let preferences = AppModelTestPreferencesStub(integers: [
      "onboardingVersion": 2,
      "onboardingStep": 3,
    ])
    let defaults = AppModelTestDefaultBrowserSpy(statuses: [incomplete, complete])
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      preferences: preferences,
      defaultBrowser: defaults
    )
    try model.load()

    await model.requestDefaultBrowser()

    XCTAssertEqual(model.defaultStatus, complete)
    XCTAssertEqual(model.onboardingStep, 4)
    XCTAssertFalse(model.isOnboardingComplete)
    XCTAssertNil(model.errorMessage)
    XCTAssertEqual(preferences.setIntegers["onboardingStep"], 4)
  }

  func testLegacyCompletionWithoutConfirmedBrowserReturnsToDefaultBrowserStep() throws {
    let preferences = AppModelTestPreferencesStub(integers: ["onboardingStep": 4])
    let defaults = AppModelTestDefaultBrowserSpy(
      status: .init(http: .isDefault, https: .notDefault)
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      preferences: preferences,
      defaultBrowser: defaults
    )

    try model.load()

    XCTAssertEqual(model.onboardingStep, 3)
    XCTAssertFalse(model.isOnboardingComplete)
    XCTAssertEqual(preferences.setIntegers["onboardingStep"], 3)
  }

  func testVersionTwoMailReviewWithoutConfirmedBrowserReturnsToDefaultBrowserStep() throws {
    let preferences = AppModelTestPreferencesStub(integers: [
      "onboardingVersion": 2,
      "onboardingStep": 4,
    ])
    let defaults = AppModelTestDefaultBrowserSpy(
      status: .init(http: .isDefault, https: .notDefault, mailto: .notDefault)
    )
    let model = makeModel(
      preferences: preferences,
      defaultBrowser: defaults
    )

    try model.load()

    XCTAssertEqual(model.onboardingStep, 3)
    XCTAssertFalse(model.isOnboardingComplete)
    XCTAssertEqual(preferences.setIntegers["onboardingStep"], 3)

    model.skipMailSetup()

    XCTAssertEqual(model.onboardingStep, 3)
    XCTAssertFalse(model.isOnboardingComplete)
    XCTAssertTrue(defaults.requestedSchemes.isEmpty)
  }

  func testVersionTwoDefaultMailWithoutConfirmedBrowserReturnsToDefaultBrowserStep()
    async throws
  {
    let unconfirmed = DefaultHandlerStatus(
      http: .notDefault,
      https: .isDefault,
      mailto: .notDefault
    )
    let mailConfirmed = DefaultHandlerStatus(
      http: .notDefault,
      https: .isDefault,
      mailto: .isDefault
    )
    let preferences = AppModelTestPreferencesStub(integers: [
      "onboardingVersion": 2,
      "onboardingStep": 5,
    ])
    let defaults = AppModelTestDefaultBrowserSpy(statuses: [unconfirmed, mailConfirmed])
    let model = makeModel(
      preferences: preferences,
      defaultBrowser: defaults
    )

    try model.load()

    XCTAssertEqual(model.onboardingStep, 3)
    XCTAssertFalse(model.isOnboardingComplete)
    XCTAssertEqual(preferences.setIntegers["onboardingStep"], 3)

    await model.requestDefaultMail()

    XCTAssertEqual(defaults.requestedSchemes, ["mailto"])
    XCTAssertEqual(model.onboardingStep, 3)
    XCTAssertFalse(model.isOnboardingComplete)
  }

  func testRefreshLosingBrowserDefaultFromMailReviewPreventsSkipCompletingOnboarding()
    throws
  {
    let confirmed = DefaultHandlerStatus(
      http: .isDefault,
      https: .isDefault,
      mailto: .notDefault
    )
    let browserUnconfirmed = DefaultHandlerStatus(
      http: .isDefault,
      https: .notDefault,
      mailto: .notDefault
    )
    let defaults = AppModelTestDefaultBrowserSpy(statuses: [confirmed, browserUnconfirmed])
    let model = makeModel(
      preferences: AppModelTestPreferencesStub(integers: [
        "onboardingVersion": 2,
        "onboardingStep": 4,
      ]),
      defaultBrowser: defaults
    )
    try model.load()
    XCTAssertEqual(model.onboardingStep, 4)

    model.refreshDefaultStatus()
    model.skipMailSetup()

    XCTAssertEqual(model.defaultStatus, browserUnconfirmed)
    XCTAssertEqual(model.onboardingStep, 3)
    XCTAssertFalse(model.isOnboardingComplete)
    XCTAssertTrue(defaults.requestedSchemes.isEmpty)
  }

  func testRefreshLosingBrowserDefaultFromDefaultMailPreventsMailConfirmationCompletingOnboarding()
    async throws
  {
    let confirmed = DefaultHandlerStatus(
      http: .isDefault,
      https: .isDefault,
      mailto: .notDefault
    )
    let browserUnconfirmed = DefaultHandlerStatus(
      http: .notDefault,
      https: .isDefault,
      mailto: .notDefault
    )
    let mailConfirmedWithoutBrowser = DefaultHandlerStatus(
      http: .notDefault,
      https: .isDefault,
      mailto: .isDefault
    )
    let defaults = AppModelTestDefaultBrowserSpy(
      statuses: [confirmed, browserUnconfirmed, mailConfirmedWithoutBrowser]
    )
    let model = makeModel(
      preferences: AppModelTestPreferencesStub(integers: [
        "onboardingVersion": 2,
        "onboardingStep": 5,
      ]),
      defaultBrowser: defaults
    )
    try model.load()
    XCTAssertEqual(model.onboardingStep, 5)

    model.refreshDefaultStatus()
    await model.requestDefaultMail()

    XCTAssertEqual(model.defaultStatus, mailConfirmedWithoutBrowser)
    XCTAssertEqual(defaults.requestedSchemes, ["mailto"])
    XCTAssertEqual(model.onboardingStep, 3)
    XCTAssertFalse(model.isOnboardingComplete)
  }

  func testMailDefaultRequestOutsideOnboardingRefreshesWithoutChangingCompletion() async throws {
    let before = DefaultHandlerStatus(
      http: .isDefault,
      https: .isDefault,
      mailto: .notDefault
    )
    let refreshed = DefaultHandlerStatus(
      http: .isDefault,
      https: .isDefault,
      mailto: .isDefault
    )
    let defaults = AppModelTestDefaultBrowserSpy(statuses: [before, refreshed])
    let model = makeModel(
      preferences: AppModelTestPreferencesStub(integers: [
        "onboardingVersion": 2,
        "onboardingStep": 6,
      ]),
      defaultBrowser: defaults
    )
    try model.load()

    await model.requestDefaultMail()

    XCTAssertEqual(defaults.requestedSchemes, ["mailto"])
    XCTAssertEqual(model.defaultStatus, refreshed)
    XCTAssertEqual(model.onboardingStep, 6)
    XCTAssertTrue(model.isOnboardingComplete)
  }

  func testConfirmedMailDefaultCompletesOnboarding() async throws {
    let before = DefaultHandlerStatus(
      http: .isDefault,
      https: .isDefault,
      mailto: .notDefault
    )
    let confirmed = DefaultHandlerStatus(
      http: .isDefault,
      https: .isDefault,
      mailto: .isDefault
    )
    let defaults = AppModelTestDefaultBrowserSpy(statuses: [before, confirmed])
    let model = makeModel(
      preferences: AppModelTestPreferencesStub(integers: [
        "onboardingVersion": 2,
        "onboardingStep": 5,
      ]),
      defaultBrowser: defaults
    )
    try model.load()

    await model.requestDefaultMail()

    XCTAssertEqual(defaults.requestedSchemes, ["mailto"])
    XCTAssertEqual(model.onboardingStep, 6)
    XCTAssertTrue(model.isOnboardingComplete)
    XCTAssertNil(model.mailErrorMessage)
  }

  func testMailRegistrationDespiteReportedErrorDefaultCompletesOnboarding() async throws {
    let before = DefaultHandlerStatus(
      http: .isDefault,
      https: .isDefault,
      mailto: .notDefault
    )
    let confirmed = DefaultHandlerStatus(
      http: .isDefault,
      https: .isDefault,
      mailto: .isDefault
    )
    let defaults = AppModelTestDefaultBrowserSpy(statuses: [before, confirmed], requestError: AppModelTestTestError.declined)
    let model = makeModel(
      preferences: AppModelTestPreferencesStub(integers: [
        "onboardingVersion": 2,
        "onboardingStep": 5,
      ]),
      defaultBrowser: defaults
    )
    try model.load()

    await model.requestDefaultMail()

    XCTAssertEqual(defaults.requestedSchemes, ["mailto"])
    XCTAssertEqual(model.onboardingStep, 6)
    XCTAssertTrue(model.isOnboardingComplete)
    XCTAssertNil(model.mailErrorMessage)
  }

  func testDeclinedMailDefaultRequestRefreshesAndRemainsAtDefaultMailStep() async throws {
    let status = DefaultHandlerStatus(
      http: .isDefault,
      https: .isDefault,
      mailto: .notDefault
    )
    let defaults = AppModelTestDefaultBrowserSpy(
      statuses: [status, status],
      requestError: AppModelTestTestError.declined
    )
    let model = makeModel(
      preferences: AppModelTestPreferencesStub(integers: [
        "onboardingVersion": 2,
        "onboardingStep": 5,
      ]),
      defaultBrowser: defaults
    )
    try model.load()

    await model.requestDefaultMail()

    XCTAssertEqual(defaults.requestedSchemes, ["mailto"])
    XCTAssertEqual(defaults.statusCallCount, 2)
    XCTAssertEqual(model.onboardingStep, 5)
    XCTAssertFalse(model.isOnboardingComplete)
    XCTAssertNotNil(model.mailErrorMessage)
  }

  func testUnknownMailConfirmationRemainsAtDefaultMailStep() async throws {
    let before = DefaultHandlerStatus(
      http: .isDefault,
      https: .isDefault,
      mailto: .notDefault
    )
    let unknown = DefaultHandlerStatus(
      http: .isDefault,
      https: .isDefault,
      mailto: .unknown
    )
    let model = makeModel(
      preferences: AppModelTestPreferencesStub(integers: [
        "onboardingVersion": 2,
        "onboardingStep": 5,
      ]),
      defaultBrowser: AppModelTestDefaultBrowserSpy(statuses: [before, unknown])
    )
    try model.load()

    await model.requestDefaultMail()

    XCTAssertEqual(model.defaultStatus.mailto, .unknown)
    XCTAssertEqual(model.onboardingStep, 5)
    XCTAssertFalse(model.isOnboardingComplete)
    XCTAssertNotNil(model.mailErrorMessage)
  }

  func testAdvanceOnboardingAllowsOrdinaryEarlierStepProgression() throws {
    let preferences = AppModelTestPreferencesStub(integers: ["onboardingStep": 1])
    let model = makeModel(preferences: preferences)
    try model.load()

    model.advanceOnboarding()

    XCTAssertEqual(model.onboardingStep, 2)
    XCTAssertEqual(preferences.setIntegers["onboardingStep"], 2)
  }

  func testLoginToggleRollsBackWhenServiceThrows() throws {
    let login = AppModelTestLoginItemStub(isEnabled: false, setError: AppModelTestTestError.denied)
    let model = makeModel(loginItem: login)
    try model.load()

    model.setLaunchAtLogin(true)

    XCTAssertFalse(model.launchesAtLogin)
    XCTAssertNotNil(model.errorMessage)
    XCTAssertEqual(login.requestedValues, [true])
  }

  func testLoginStatusReadsPendingApprovalAndExternalRevocation() throws {
    let login = AppModelTestLoginItemStub()
    login.nextStatus = .needsApproval
    let model = makeModel(loginItem: login)
    try model.load()
    let priorError = model.errorMessage
    model.setLaunchAtLogin(true)
    XCTAssertEqual(model.loginItemStatus, .needsApproval)
    XCTAssertFalse(model.launchesAtLogin)
    XCTAssertEqual(model.errorMessage, priorError)
    model.openLoginItems()
    XCTAssertEqual(login.openCalls, 1)

    login.nextStatus = .enabled
    model.refreshLoginItemStatus()
    XCTAssertTrue(model.launchesAtLogin)
    login.nextStatus = .needsApproval
    model.refreshLoginItemStatus()
    XCTAssertFalse(model.launchesAtLogin)
    XCTAssertEqual(model.loginItemStatus, .needsApproval)
    login.nextStatus = nil
    model.setLaunchAtLogin(false)
    XCTAssertEqual(model.loginItemStatus, .off)
    XCTAssertEqual(login.requestedValues, [true, false])
  }

  func testNewWindowPreferenceSurvivesPersistenceRenameAndRediscovery() throws {
    let directory = URL(fileURLWithPath: "/private/tmp/PickViaWindowPreference-\(UUID())", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = JSONConfigStore(directory: directory)
    let profile = directory.appending(path: "Profile 1", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
    let discovered = [
      DiscoveredBrowser(
        application: AppModelTestFixtures.chrome,
        profiles: [
          DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: profile)
        ])
    ]
    let scanned = BrowserCatalog.reconcile(discovered: discovered, with: .initial)
    try store.save(scanned)
    let model = makeModel(store: store, catalog: AppModelTestBrowserCatalogStub(discovered: discovered) {
      BrowserCatalog.reconcile(discovered: discovered, with: $0)
    })
    try model.load()
    let target = try XCTUnwrap(model.targets.first {
      $0.origin == .detected && $0.profileIdentifier == "Profile 1"
    })
    XCTAssertFalse(target.opensInNewWindow)
    try model.setTargetOpensInNewWindow(id: target.id, enabled: true)
    try model.renameTarget(id: target.id, label: "Work in a new window")
    let binding = try XCTUnwrap(BrowserProfileDirectoryIdentity.identifier(forProfilePath: profile.path))

    let manualID = try model.addManualTarget(
      browserID: AppModelTestFixtures.chrome.id, profileIdentifier: "Profile 1", label: "Manual Work", mode: .normal)
    let manual = try XCTUnwrap(model.targets.first { $0.id == manualID })
    XCTAssertFalse(manual.opensInNewWindow)
    XCTAssertEqual(manual.profileDirectoryBinding, binding)

    let saved = try store.load()
    let refreshed = BrowserCatalog.reconcile(discovered: discovered, with: saved)
    let updated = try XCTUnwrap(refreshed.targets.first { $0.id == target.id })
    XCTAssertTrue(updated.opensInNewWindow)
    XCTAssertEqual(updated.label, "Work in a new window")
    XCTAssertEqual(updated.profileIdentifier, "Profile 1")
    XCTAssertEqual(updated.profileDirectoryBinding, binding)
    XCTAssertEqual(refreshed.targets.first { $0.id == manualID }?.profileDirectoryBinding, binding)
  }

}
