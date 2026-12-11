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

    model.load()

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
    model.load()

    model.accept(url: URL(string: "https://example.com/recovered")!)

    XCTAssertEqual(routing.acceptedURLs, [URL(string: "https://example.com/recovered")!])
    XCTAssertNotNil(model.configurationRecoveryMessage)
  }

  func testConfigurationReadFailureDoesNotPublishOrOverwriteDefaults() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig, loadOutcome: .failure(.readFailed))
    let catalog = AppModelTestBrowserCatalogStub(discovered: [AppModelTestFixtures.discoveredChrome])
    let model = makeModel(store: store, catalog: catalog)

    model.load()

    XCTAssertEqual(model.config, .initial)
    XCTAssertEqual(model.configurationRecovery, .loadFailed)
    XCTAssertTrue(catalog.reconcileInputs.isEmpty)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testSetupCanBackUpAndContinueWithCurrentWebDefaultWithoutRequestingOwnership() throws {
    let current = DefaultHandlerStatus(http: .isDefault, https: .isDefault)
    let defaults = AppModelTestDefaultBrowserSpy(status: current)
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      preferences: AppModelTestPreferencesStub(integers: ["onboardingVersion": 2, "onboardingStep": 3]),
      defaultBrowser: defaults
    )
    model.load()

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
    model.load()

    XCTAssertTrue(model.setupOwnsWebDefault)
    model.continueWithCurrentDefault(.web)
    XCTAssertFalse(model.setupOwnsWebDefault)
    XCTAssertEqual(model.onboardingStep, Onboarding.defaultBrowserStep)
    XCTAssertTrue(defaults.requestedSchemes.isEmpty)
  }

  func testDefaultRequestCoversHTTPAndHTTPSOnlyWhenTargetExists() async throws {
    let defaults = AppModelTestDefaultBrowserSpy(status: .init(http: .notDefault, https: .notDefault))
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      defaultBrowser: defaults
    )
    model.load()

    await model.requestDefaultBrowser()

    XCTAssertEqual(defaults.requestedSchemes, ["http", "https"])
  }

  func testDefaultRequestDoesNothingWithoutValidEnabledTarget() async throws {
    let defaults = AppModelTestDefaultBrowserSpy()
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: .initial),
      defaultBrowser: defaults
    )
    model.load()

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
    model.load()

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

    model.load()

    XCTAssertEqual(model.onboardingStep, 6)
    XCTAssertTrue(model.isOnboardingComplete)
    XCTAssertEqual(preferences.setIntegers["onboardingVersion"], 2)
    XCTAssertEqual(preferences.setIntegers["onboardingStep"], 6)
  }

  func testIncompleteLegacyStepsArePreservedDuringVersionMigration() throws {
    for step in 1...3 {
      let preferences = AppModelTestPreferencesStub(integers: ["onboardingStep": step])
      let model = makeModel(preferences: preferences)

      model.load()

      XCTAssertEqual(model.onboardingStep, step)
      XCTAssertEqual(preferences.setIntegers["onboardingVersion"], 2)
      XCTAssertEqual(preferences.setIntegers["onboardingStep"], step)
    }
  }

  func testURLVisibilityChangePersistsImmediately() throws {
    let preferences = AppModelTestPreferencesStub()
    let model = makeModel(preferences: preferences)
    model.load()

    model.showsURLInChooser = false

    XCTAssertEqual(preferences.setBooleans["showsURLInChooser"], false)
  }

  func testAcceptValidatesBeforeRouting() throws {
    let routing = AppModelTestRoutingSpy()
    let model = makeModel(routing: routing)
    model.load()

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
    model.load()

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
    model.load()

    model.previewChooser(kind: .web)

    XCTAssertEqual(routing.previewedURLs.count, 1)
    XCTAssertTrue(routing.acceptedURLs.isEmpty)
  }

  func testDuplicateLabelsAreAllowedAndPersisted() throws {
    let config = AppModelTestFixtures.editableConfig
    let store = AppModelTestConfigStoreStub(config: config)
    let model = makeModel(store: store)
    model.load()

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
    model.load()

    try model.renameTarget(id: "work", label: "Client Work")

    XCTAssertEqual(routing.refreshCallCount, 0)
  }

  func testBlankLabelIsRejectedWithoutMutatingConfig() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let model = makeModel(store: store)
    model.load()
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
    model.load()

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
    model.load()
    let original = model.config

    XCTAssertThrowsError(try model.setTargetMode(id: "work", mode: .private))

    XCTAssertEqual(model.config, original)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testValidManualTargetCanBeAddedAndRemoved() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let model = makeModel(store: store)
    model.load()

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
    model.load()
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
    restarted.load()
    try restarted.savePickerCustomization(key: "W", style: .init(), for: retained)
    XCTAssertEqual(try policies.load().pickerKeys?.assignments(for: .web)[retained.id], "W")
  }

  func testRemovingDetectedTargetIsRejectedWithoutMutation() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let model = makeModel(store: store)
    model.load()

    XCTAssertThrowsError(try model.removeManualTarget(id: "work"))
    XCTAssertEqual(model.config, AppModelTestFixtures.editableConfig)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testReorderingPersistsContiguousSortPositions() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let model = makeModel(store: store)
    model.load()

    try model.moveTargets(fromOffsets: IndexSet(integer: 0), toOffset: 2)

    XCTAssertEqual(model.targets.map(\.id), ["work-private", "work"])
    XCTAssertEqual(model.targets.map(\.sortOrder), [0, 1])
    XCTAssertEqual(store.saved.last, model.config)
  }

  func testSaveFailureLeavesPublishedConfigUnchanged() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig, saveError: AppModelTestTestError.denied)
    let model = makeModel(store: store)
    model.load()

    XCTAssertThrowsError(try model.renameTarget(id: "work", label: "Renamed"))
    XCTAssertEqual(model.config, AppModelTestFixtures.editableConfig)
  }

  func testRoutingPolicySettingsRefusesToOverwriteUnreadablePolicyFile() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = RoutingPolicyStore(directory: directory)
    let original = Data("{not-json".utf8)
    try original.write(to: store.file)

    let settings = RoutingPolicySettings(store: store)
    XCTAssertTrue(settings.couldNotLoad)
    XCTAssertThrowsError(try settings.save(RoutingPolicy(usualAction: .open("work")), for: .web)) { error in
      XCTAssertEqual(error as? RoutingPolicyError, .couldNotLoad)
    }
    XCTAssertTrue(settings.couldNotLoad)
    XCTAssertEqual(try Data(contentsOf: store.file), original)
  }

}
