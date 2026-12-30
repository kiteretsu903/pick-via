import Foundation
import XCTest

@testable import PickViaRuntime
@testable import PickViaCore

@MainActor
extension AppModelTests {
  func testLiquidGlassDefaultsToTrueAndLoadsAndPersistsBothChoices() throws {
    let defaultModel = makeModel()
    defaultModel.load()
    XCTAssertTrue(defaultModel.usesLiquidGlass)

    for saved in [false, true] {
      let preferences = AppModelTestPreferencesStub(booleans: [PreferenceKey.usesLiquidGlass: saved])
      let model = makeModel(preferences: preferences)
      model.load()
      XCTAssertEqual(model.usesLiquidGlass, saved)
      model.usesLiquidGlass = !saved
      XCTAssertEqual(model.usesLiquidGlass, !saved)
      XCTAssertEqual(preferences.setBooleans[PreferenceKey.usesLiquidGlass], !saved)
      let restored = makeModel(preferences: preferences)
      restored.load()
      XCTAssertEqual(restored.usesLiquidGlass, !saved)
    }
  }

  func testDensityUsesCompactForMissingAndInvalidPreference() throws {
    let missingModel = makeModel(preferences: AppModelTestPreferencesStub())
    missingModel.load()
    XCTAssertEqual(missingModel.chooserDensity, .compact)

    let invalidModel = makeModel(preferences: AppModelTestPreferencesStub(integers: ["chooserDensity": 99]))
    invalidModel.load()
    XCTAssertEqual(invalidModel.chooserDensity, .compact)
  }

  func testDensityLoadsAndPersistsEveryPreset() throws {
    for density in ChooserDensity.allCases {
      let restorationPreferences = AppModelTestPreferencesStub(
        integers: ["chooserDensity": density.rawValue]
      )
      let restoredModel = makeModel(preferences: restorationPreferences)
      restoredModel.load()
      XCTAssertEqual(restoredModel.chooserDensity, density)

      let persistencePreferences = AppModelTestPreferencesStub()
      let persistenceModel = makeModel(preferences: persistencePreferences)
      persistenceModel.load()
      persistenceModel.chooserDensity = density
      XCTAssertEqual(persistencePreferences.setIntegers["chooserDensity"], density.rawValue)
    }
  }

  func testLoadPublishesPersistedConfigAndSystemPreferencesOnlyOnce() throws {
    let config = AppModelTestFixtures.config
    let store = AppModelTestConfigStoreStub(config: config)
    let preferences = AppModelTestPreferencesStub(
      booleans: ["showsURLInChooser": false],
      integers: [
        PreferenceKey.onboardingVersion: Onboarding.currentVersion,
        PreferenceKey.onboardingStep: Onboarding.browserReviewStep,
      ]
    )
    let defaults = AppModelTestDefaultBrowserSpy(status: .init(http: .isDefault, https: .notDefault))
    let login = AppModelTestLoginItemStub(isEnabled: true)
    let model = makeModel(
      store: store,
      preferences: preferences,
      defaultBrowser: defaults,
      loginItem: login
    )

    model.load()
    model.load()

    XCTAssertEqual(model.config, config)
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

    model.load()

    XCTAssertFalse(model.canRequestDefaultBrowser)
  }

  func testIncompleteBrowserRegistrationDoesNotAdvanceOnboarding() async {
    let incomplete = DefaultHandlerStatus(http: .notDefault, https: .notDefault)
    let partial = DefaultHandlerStatus(http: .isDefault, https: .notDefault)
    for result in [incomplete, partial] {
      let model = makeModel(
        store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
        defaultBrowser: AppModelTestDefaultBrowserSpy(statuses: [incomplete, result])
      )
      model.load()
      await model.requestDefaultBrowser()

      XCTAssertEqual(model.defaultStatus, result)
      XCTAssertEqual(model.onboardingStep, Onboarding.defaultBrowserStep)
      XCTAssertEqual(model.errorMessage, AppModel.webDefaultUnconfirmed)
    }
  }

  func testConfirmedBrowserRegistrationAdvancesEvenIfSystemReportedAnError() async {
    let incomplete = DefaultHandlerStatus(http: .notDefault, https: .notDefault)
    let confirmed = DefaultHandlerStatus(http: .isDefault, https: .isDefault, mailto: .notDefault)
    for error in [nil, AppModelTestTestError.declined] {
      let preferences = AppModelTestPreferencesStub()
      let defaults = AppModelTestDefaultBrowserSpy(statuses: [incomplete, confirmed], requestError: error)
      let model = makeModel(
        store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
        preferences: preferences, defaultBrowser: defaults
      )
      model.load()
      await model.requestDefaultBrowser()

      XCTAssertEqual(defaults.requestedSchemes, ["http", "https"])
      XCTAssertEqual(model.defaultStatus, confirmed)
      XCTAssertEqual(model.onboardingStep, Onboarding.browserReviewStep)
      XCTAssertFalse(model.isOnboardingComplete)
      XCTAssertNil(model.errorMessage)
      XCTAssertEqual(preferences.setIntegers[PreferenceKey.onboardingStep], Onboarding.browserReviewStep)
    }
  }

  func testExternalDefaultBrowserGrantAutoAdvancesFromStepOne() throws {
    let incomplete = DefaultHandlerStatus(http: .isDefault, https: .notDefault)
    let complete = DefaultHandlerStatus(http: .isDefault, https: .isDefault)
    let preferences = AppModelTestPreferencesStub(integers: [
      PreferenceKey.onboardingVersion: Onboarding.currentVersion,
      PreferenceKey.onboardingStep: Onboarding.defaultBrowserStep,
    ])
    let defaults = AppModelTestDefaultBrowserSpy(statuses: [incomplete, complete])
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      preferences: preferences,
      defaultBrowser: defaults
    )
    model.load()
    XCTAssertEqual(model.onboardingStep, Onboarding.defaultBrowserStep)

    model.refreshDefaultStatus()

    XCTAssertEqual(model.onboardingStep, Onboarding.browserReviewStep)
    XCTAssertEqual(preferences.setIntegers[PreferenceKey.onboardingStep], Onboarding.browserReviewStep)
  }

  func testCompletedUsersStayCompleteAfterMigrationWithoutDefaultBrowser() {
    for saved in [
      [PreferenceKey.onboardingStep: 4],
      [PreferenceKey.onboardingVersion: 2, PreferenceKey.onboardingStep: 6],
    ] {
      let preferences = AppModelTestPreferencesStub(integers: saved)
      let model = makeModel(
        preferences: preferences,
        defaultBrowser: AppModelTestDefaultBrowserSpy(status: .init(http: .notDefault, https: .notDefault))
      )
      model.load()

      XCTAssertTrue(model.isOnboardingComplete)
      XCTAssertEqual(preferences.setIntegers[PreferenceKey.onboardingVersion], Onboarding.currentVersion)
      XCTAssertEqual(preferences.setIntegers[PreferenceKey.onboardingStep], Onboarding.completedStep)
    }
  }

  func testPublishedVersionTwoMailStepsMigrateToReadyStep() throws {
    for legacyMailStep in [4, 5] {
      let preferences = AppModelTestPreferencesStub(integers: [
        PreferenceKey.onboardingVersion: 2,
        PreferenceKey.onboardingStep: legacyMailStep,
      ])
      let model = makeModel(preferences: preferences)

      model.load()

      XCTAssertEqual(model.onboardingStep, Onboarding.readyStep)
      XCTAssertFalse(model.isOnboardingComplete)
      XCTAssertEqual(preferences.setIntegers[PreferenceKey.onboardingVersion], Onboarding.currentVersion)
      XCTAssertEqual(preferences.setIntegers[PreferenceKey.onboardingStep], Onboarding.readyStep)
    }
  }

  func testMailDefaultRequestUsesRefreshedStatusWithoutChangingCompletion() async {
    let before = DefaultHandlerStatus(http: .isDefault, https: .isDefault, mailto: .notDefault)
    let confirmed = DefaultHandlerStatus(http: .isDefault, https: .isDefault, mailto: .isDefault)
    let unknown = DefaultHandlerStatus(http: .isDefault, https: .isDefault, mailto: .unknown)
    let declined = AppModelTestTestError.declined
    let cases: [(DefaultHandlerStatus, AppModelTestTestError?, Bool)] = [
      (confirmed, nil, true), (confirmed, declined, true),
      (before, declined, false), (unknown, nil, false),
    ]
    for (result, error, succeeds) in cases {
      let defaults = AppModelTestDefaultBrowserSpy(statuses: [before, result], requestError: error)
      let model = makeModel(
        preferences: AppModelTestPreferencesStub(integers: [
          PreferenceKey.onboardingVersion: Onboarding.currentVersion,
          PreferenceKey.onboardingStep: Onboarding.completedStep,
        ]),
        defaultBrowser: defaults
      )
      model.load()
      await model.requestDefaultMail()

      XCTAssertEqual(defaults.requestedSchemes, ["mailto"])
      XCTAssertEqual(model.defaultStatus, result)
      XCTAssertTrue(model.isOnboardingComplete)
      XCTAssertEqual(model.mailErrorMessage == nil, succeeds)
    }
  }

  func testThreeStepOrientationAdvancesAndGoesBackCleanly() throws {
    let preferences = AppModelTestPreferencesStub(integers: [
      PreferenceKey.onboardingVersion: Onboarding.currentVersion,
      PreferenceKey.onboardingStep: Onboarding.defaultBrowserStep,
    ])
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      preferences: preferences
    )
    model.load()

    // Step 1 ("Set Up Later") -> Step 2
    model.advanceOnboarding()
    XCTAssertEqual(model.onboardingStep, Onboarding.browserReviewStep)
    XCTAssertEqual(preferences.setIntegers[PreferenceKey.onboardingStep], Onboarding.browserReviewStep)

    // Step 2 ("Continue") -> Step 3
    model.advanceOnboarding()
    XCTAssertEqual(model.onboardingStep, Onboarding.readyStep)
    XCTAssertEqual(preferences.setIntegers[PreferenceKey.onboardingStep], Onboarding.readyStep)

    // Back from Step 3 -> Step 2 -> Step 1
    model.goBackInOnboarding()
    XCTAssertEqual(model.onboardingStep, Onboarding.browserReviewStep)
    model.goBackInOnboarding()
    XCTAssertEqual(model.onboardingStep, Onboarding.defaultBrowserStep)
    model.goBackInOnboarding()
    XCTAssertEqual(model.onboardingStep, Onboarding.defaultBrowserStep)

    // Step 1 -> 2 -> 3 -> Done (4)
    model.advanceOnboarding()
    model.advanceOnboarding()
    model.advanceOnboarding()
    XCTAssertEqual(model.onboardingStep, Onboarding.completedStep)
    XCTAssertTrue(model.isOnboardingComplete)
  }

  func testLoginToggleRollsBackWhenServiceThrows() throws {
    let login = AppModelTestLoginItemStub(isEnabled: false, setError: AppModelTestTestError.denied)
    let model = makeModel(loginItem: login)
    model.load()

    model.setLaunchAtLogin(true)

    XCTAssertFalse(model.launchesAtLogin)
    XCTAssertNotNil(model.errorMessage)
    XCTAssertEqual(login.requestedValues, [true])
  }

  func testLoginStatusReadsPendingApprovalAndExternalRevocation() throws {
    let login = AppModelTestLoginItemStub()
    login.nextStatus = .needsApproval
    let model = makeModel(loginItem: login)
    model.load()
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
    model.load()
    let target = try XCTUnwrap(model.targets.first {
      $0.origin == .detected && $0.profileIdentifier == "Profile 1"
    })
    XCTAssertFalse(target.opensInNewWindow)
    try model.setTargetOpensInNewWindow(id: target.id, enabled: true)
    try model.renameTarget(id: target.id, label: "Work in a new window")

    let manualID = try model.addManualTarget(
      browserID: AppModelTestFixtures.chrome.id, profileIdentifier: "Profile 1", label: "Manual Work", mode: .normal)
    let manual = try XCTUnwrap(model.targets.first { $0.id == manualID })
    XCTAssertFalse(manual.opensInNewWindow)

    let saved = try store.load()
    let refreshed = BrowserCatalog.reconcile(discovered: discovered, with: saved)
    let updated = try XCTUnwrap(refreshed.targets.first { $0.id == target.id })
    XCTAssertTrue(updated.opensInNewWindow)
    XCTAssertEqual(updated.label, "Work in a new window")
    XCTAssertEqual(updated.profileIdentifier, "Profile 1")
  }

  func testCompletedOnboardingStaysCompleteWhenDefaultBrowserChanges() throws {
    let confirmed = DefaultHandlerStatus(http: .isDefault, https: .isDefault, mailto: .isDefault)
    let switchedAway = DefaultHandlerStatus(http: .notDefault, https: .notDefault, mailto: .notDefault)
    let defaults = AppModelTestDefaultBrowserSpy(statuses: [confirmed, switchedAway])
    let model = makeModel(
      preferences: AppModelTestPreferencesStub(integers: [
        PreferenceKey.onboardingVersion: Onboarding.currentVersion,
        PreferenceKey.onboardingStep: Onboarding.completedStep,
      ]),
      defaultBrowser: defaults
    )
    model.load()
    XCTAssertTrue(model.isOnboardingComplete)

    model.refreshDefaultStatus()
    XCTAssertEqual(model.onboardingStep, Onboarding.completedStep)
    XCTAssertTrue(model.isOnboardingComplete)
  }

}
