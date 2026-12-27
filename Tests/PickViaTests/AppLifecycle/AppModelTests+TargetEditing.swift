import Foundation
import XCTest

@testable import PickViaRuntime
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
      preferences: AppModelTestPreferencesStub(integers: [
        PreferenceKey.onboardingVersion: Onboarding.currentVersion,
        PreferenceKey.onboardingStep: Onboarding.browserReviewStep,
      ]),
      defaultBrowser: defaults
    )
    model.load()

    model.goBackInOnboarding()
    XCTAssertEqual(model.onboardingStep, Onboarding.defaultBrowserStep)
    XCTAssertTrue(model.setupOwnsWebDefault)
    model.continueWithCurrentWebDefault()
    XCTAssertEqual(model.onboardingStep, Onboarding.browserReviewStep)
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
      preferences: AppModelTestPreferencesStub(integers: [
        PreferenceKey.onboardingVersion: Onboarding.currentVersion,
        PreferenceKey.onboardingStep: Onboarding.defaultBrowserStep,
      ]),
      defaultBrowser: defaults
    )
    model.load()

    XCTAssertTrue(model.setupOwnsWebDefault)
    model.continueWithCurrentWebDefault()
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

  func testCancelledDefaultConsentRefreshesStatusWithoutReportingFailure() async throws {
    let defaults = AppModelTestDefaultBrowserSpy(
      status: .init(http: .notDefault, https: .notDefault),
      requestError: CocoaError(.userCancelled)
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      defaultBrowser: defaults
    )
    model.load()

    await model.requestDefaultBrowser()

    XCTAssertEqual(model.defaultStatus, .init(http: .notDefault, https: .notDefault))
    XCTAssertNil(model.errorMessage)
    XCTAssertEqual(model.onboardingStep, Onboarding.defaultBrowserStep)
    XCTAssertEqual(defaults.statusCallCount, 2)
    defaults.requestError = NSError(domain: NSOSStatusErrorDomain, code: -128)
    await model.requestDefaultBrowser()
    XCTAssertNil(model.errorMessage)

    defaults.requestError = CocoaError(.featureUnsupported)
    await model.requestDefaultBrowser()
    XCTAssertNotNil(model.errorMessage)
    XCTAssertNotEqual(model.errorMessage, AppModel.webDefaultUnconfirmed)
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

    XCTAssertEqual(model.onboardingStep, Onboarding.completedStep)
    XCTAssertTrue(model.isOnboardingComplete)
    XCTAssertEqual(preferences.setIntegers[PreferenceKey.onboardingVersion], Onboarding.currentVersion)
    XCTAssertEqual(preferences.setIntegers[PreferenceKey.onboardingStep], Onboarding.completedStep)
  }

  func testIncompleteLegacyStepsStartAtDefaultBrowserDuringVersionMigration() throws {
    for step in 1...3 {
      let preferences = AppModelTestPreferencesStub(integers: ["onboardingStep": step])
      let model = makeModel(preferences: preferences)

      model.load()

      XCTAssertEqual(model.onboardingStep, Onboarding.defaultBrowserStep)
      XCTAssertEqual(preferences.setIntegers[PreferenceKey.onboardingVersion], Onboarding.currentVersion)
      XCTAssertEqual(preferences.setIntegers[PreferenceKey.onboardingStep], Onboarding.defaultBrowserStep)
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

  func testAddManualTargetValidatesAgainstLatestPersistedConfigUnderConcurrentRemoval() async throws {
    let directory = FileManager.default.temporaryDirectory
      .appending(path: "pickvia-manual-race-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let store = JSONConfigStore(directory: directory)
    let seeded = BrowserCatalog.reconcile(
      discovered: [AppModelTestFixtures.discoveredChrome],
      with: .initial
    )
    try store.save(seeded)

    let chromeDiscovered = [AppModelTestFixtures.discoveredChrome]
    let chromeCatalog = AppModelTestBrowserCatalogStub(
      discovered: chromeDiscovered,
      reconciler: { BrowserCatalog.reconcile(discovered: chromeDiscovered, with: $0) }
    )
    let model = AppModel(
      configStore: store,
      browserCatalog: chromeCatalog,
      preferences: AppModelTestPreferencesStub(),
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
      routing: AppModelTestRoutingSpy()
    )
    model.load()

    // Helper process removes Profile 1 on disk while resident still holds it in memory.
    let chromeWithoutProfiles = [DiscoveredBrowser(application: AppModelTestFixtures.chrome, profiles: [])]
    let helper = AppModel(
      configStore: store,
      browserCatalog: AppModelTestBrowserCatalogStub(
        discovered: chromeWithoutProfiles,
        reconciler: { BrowserCatalog.reconcile(discovered: chromeWithoutProfiles, with: $0) }
      ),
      preferences: AppModelTestPreferencesStub(),
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
      routing: AppModelTestRoutingSpy()
    )
    helper.load()
    _ = try await helper.userRequestedRescan()
    let persistedWithoutProfile = try store.load()

    XCTAssertThrowsError(
      try model.addManualTarget(
        browserID: AppModelTestFixtures.chrome.id,
        profileIdentifier: "Profile 1",
        label: "Late Profile",
        mode: .normal
      )
    ) { error in
      XCTAssertEqual(error as? TargetEditingError, .invalidProfileIdentity)
    }
    XCTAssertEqual(try store.load(), persistedWithoutProfile)

    // Helper process removes Chrome itself on disk while resident still holds Chrome in memory.
    let emptyCatalog = AppModelTestBrowserCatalogStub(
      discovered: [],
      reconciler: { BrowserCatalog.reconcile(discovered: [], with: $0) }
    )
    let scannerWithoutChrome = AppModel(
      configStore: store,
      browserCatalog: emptyCatalog,
      preferences: AppModelTestPreferencesStub(),
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
      routing: AppModelTestRoutingSpy()
    )
    scannerWithoutChrome.load()
    _ = try await scannerWithoutChrome.userRequestedRescan()
    let persistedWithoutChrome = try store.load()

    XCTAssertThrowsError(
      try model.addManualTarget(
        browserID: AppModelTestFixtures.chrome.id,
        profileIdentifier: nil,
        label: "Late Browser",
        mode: .normal
      )
    ) { error in
      XCTAssertEqual(error as? TargetEditingError, .browserUnavailableOrUnsupported)
    }
    XCTAssertEqual(try store.load(), persistedWithoutChrome)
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

  func testConcurrentPolicyEditsAndPruningPreserveBothProcessesChanges() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = RoutingPolicyStore(directory: directory)
    let seed = RoutingPolicySettings(store: store)
    try seed.savePickerCustomization(
      key: "R",
      style: .init(name: "Stale"),
      for: "removed-target",
      kind: .web,
      retaining: ["removed-target", "kept-target"]
    )
    try seed.savePickerCustomization(
      key: "K",
      style: .init(name: "Kept"),
      for: "kept-target",
      kind: .web,
      retaining: ["removed-target", "kept-target"]
    )

    let resident = RoutingPolicySettings(store: store)
    let helper = RoutingPolicySettings(store: store)

    // Helper saves a web routing rule while resident still holds the pre-edit policies in memory.
    let rule = RoutingRule(
      id: UUID(),
      name: "Work",
      conditions: [.host("example.com", includeSubdomains: false)],
      action: .open("kept-target")
    )
    try helper.save(RoutingPolicy(rules: [rule]), for: .web)

    // Resident prunes stale target customizations; helper's newly saved web rule must survive.
    try resident.prunePickerCustomizations(retaining: ["kept-target"])
    XCTAssertEqual(resident.policies.web.rules, [rule])
    XCTAssertNil(resident.policies.pickerKeys?.assignments(for: .web)["removed-target"])
    XCTAssertEqual(resident.policies.pickerKeys?.assignments(for: .web)["kept-target"], "K")

    // Reverse: helper (still holding unpruned policies in memory) saves a FileHandler;
    // resident's pruning and web rule remain intact on disk and in helper.policies.
    let handler = FileHandler(
      id: UUID(),
      name: "Markdown",
      matches: [.fileExtension("md")],
      applications: [FileApplicationChoice(bundleIdentifier: "dev.fixture.Editor")]
    )
    try helper.saveFileHandler(handler)
    let persisted = try store.load()
    XCTAssertEqual(persisted.web.rules, [rule])
    XCTAssertEqual(persisted.fileHandlers, [handler])
    XCTAssertNil(persisted.pickerKeys?.assignments(for: .web)["removed-target"])
    XCTAssertEqual(persisted.pickerKeys?.assignments(for: .web)["kept-target"], "K")
    XCTAssertNil(helper.policies.pickerKeys?.assignments(for: .web)["removed-target"])
  }

  func testBrowserMasterToggleOffAndOnRestoresExactSnapshotInOneAtomicSave() throws {
    let chrome = AppModelTestFixtures.chrome
    let safari = RoutedApplication(
      id: "com.apple.Safari",
      family: .safari,
      displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"),
      executableURL: nil,
      isAvailable: true
    )
    let defaultTarget = RouteTarget(
      id: "com.google.Chrome|Default|normal",
      browserID: chrome.id,
      label: "Default",
      profileIdentifier: "Default",
      profileDisplayName: "Default",
      profileIdentity: "Default",
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let workTarget = RouteTarget(
      id: "com.google.Chrome|Profile 1|normal",
      browserID: chrome.id,
      label: "Work",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      profileIdentity: "Profile 1",
      mode: .normal,
      isEnabled: false,
      sortOrder: 1,
      origin: .detected,
      availability: .available
    )
    let privateTarget = RouteTarget(
      id: "com.google.Chrome||private",
      browserID: chrome.id,
      label: "Google Chrome Private",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .private,
      isEnabled: true,
      sortOrder: 2,
      origin: .detected,
      availability: .available
    )
    let safariTarget = RouteTarget(
      id: "com.apple.Safari||normal",
      browserID: safari.id,
      label: "Safari",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 3,
      origin: .detected,
      availability: .available
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome, safari],
      targets: [defaultTarget, workTarget, privateTarget, safariTarget]
    )
    let store = AppModelTestConfigStoreStub(config: config)
    let preferences = AppModelTestPreferencesStub()
    let model = makeModel(store: store, preferences: preferences)
    model.load()

    XCTAssertTrue(model.hasToggleableBrowserTargets(for: chrome.id))
    XCTAssertTrue(model.isBrowserSectionEnabled(for: chrome.id))

    try model.setBrowserTargetsEnabled(browserID: chrome.id, isEnabled: false)

    XCTAssertEqual(store.saved.count, 1)
    XCTAssertFalse(model.isBrowserSectionEnabled(for: chrome.id))
    XCTAssertTrue(
      model.targets
        .filter { $0.applicationID == chrome.id }
        .allSatisfy { !$0.isEnabled }
    )
    XCTAssertEqual(
      model.targets.first(where: { $0.id == safariTarget.id })?.isEnabled,
      true
    )
    XCTAssertEqual(
      Set(preferences.stringArray(forKey: PreferenceKey.browserDisabledSnapshotKey(for: chrome.id)) ?? []),
      [defaultTarget.id, privateTarget.id]
    )

    // Calling OFF again while already OFF must not clobber the saved snapshot.
    try model.setBrowserTargetsEnabled(browserID: chrome.id, isEnabled: false)
    XCTAssertEqual(
      Set(preferences.stringArray(forKey: PreferenceKey.browserDisabledSnapshotKey(for: chrome.id)) ?? []),
      [defaultTarget.id, privateTarget.id]
    )

    let savesBeforeReenable = store.saved.count
    try model.setBrowserTargetsEnabled(browserID: chrome.id, isEnabled: true)

    XCTAssertEqual(store.saved.count, savesBeforeReenable + 1)
    XCTAssertTrue(model.isBrowserSectionEnabled(for: chrome.id))
    XCTAssertEqual(model.targets.first(where: { $0.id == defaultTarget.id })?.isEnabled, true)
    XCTAssertEqual(model.targets.first(where: { $0.id == workTarget.id })?.isEnabled, false)
    XCTAssertEqual(model.targets.first(where: { $0.id == privateTarget.id })?.isEnabled, true)
    XCTAssertNil(preferences.stringArray(forKey: PreferenceKey.browserDisabledSnapshotKey(for: chrome.id)))
  }

  func testBrowserMasterToggleSnapshotPersistsAcrossReopenViaUserDefaults() throws {
    let suiteName = "dev.bozhenpeng.PickVia.Tests.BrowserMasterToggle.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let chrome = AppModelTestFixtures.chrome
    let defaultTarget = RouteTarget(
      id: "com.google.Chrome|Default|normal",
      browserID: chrome.id,
      label: "Default",
      profileIdentifier: "Default",
      profileDisplayName: "Default",
      profileIdentity: "Default",
      mode: .normal,
      isEnabled: false,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let workTarget = RouteTarget(
      id: "com.google.Chrome|Profile 1|normal",
      browserID: chrome.id,
      label: "Work",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      profileIdentity: "Profile 1",
      mode: .normal,
      isEnabled: true,
      sortOrder: 1,
      origin: .detected,
      availability: .available
    )
    let privateTarget = RouteTarget(
      id: "com.google.Chrome||private",
      browserID: chrome.id,
      label: "Google Chrome Private",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .private,
      isEnabled: true,
      sortOrder: 2,
      origin: .detected,
      availability: .available
    )
    let initialConfig = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome],
      targets: [defaultTarget, workTarget, privateTarget]
    )

    let firstStore = AppModelTestConfigStoreStub(config: initialConfig)
    let firstModel = AppModel(
      configStore: firstStore,
      browserCatalog: AppModelTestBrowserCatalogStub(),
      preferences: UserDefaultsPreferences(defaults: defaults),
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
      routing: AppModelTestRoutingSpy()
    )
    firstModel.load()
    try firstModel.setBrowserTargetsEnabled(browserID: chrome.id, isEnabled: false)

    let persistedOffConfig = try XCTUnwrap(firstStore.saved.last)
    let reopenedModel = AppModel(
      configStore: AppModelTestConfigStoreStub(config: persistedOffConfig),
      browserCatalog: AppModelTestBrowserCatalogStub(),
      preferences: UserDefaultsPreferences(defaults: defaults),
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
      routing: AppModelTestRoutingSpy()
    )
    reopenedModel.load()
    XCTAssertFalse(reopenedModel.isBrowserSectionEnabled(for: chrome.id))

    try reopenedModel.setBrowserTargetsEnabled(browserID: chrome.id, isEnabled: true)
    XCTAssertEqual(reopenedModel.targets.first(where: { $0.id == defaultTarget.id })?.isEnabled, false)
    XCTAssertEqual(reopenedModel.targets.first(where: { $0.id == workTarget.id })?.isEnabled, true)
    XCTAssertEqual(reopenedModel.targets.first(where: { $0.id == privateTarget.id })?.isEnabled, true)
  }

  func testBrowserMasterToggleOnWithoutValidSnapshotEnablesOnlyEligibleNormalTargets() throws {
    let chrome = AppModelTestFixtures.chrome
    let defaultTarget = RouteTarget(
      id: "com.google.Chrome|Default|normal",
      browserID: chrome.id,
      label: "Default",
      profileIdentifier: "Default",
      profileDisplayName: "Default",
      profileIdentity: "Default",
      mode: .normal,
      isEnabled: false,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let workTarget = RouteTarget(
      id: "com.google.Chrome|Profile 1|normal",
      browserID: chrome.id,
      label: "Work",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      profileIdentity: "Profile 1",
      mode: .normal,
      isEnabled: false,
      sortOrder: 1,
      origin: .detected,
      availability: .available
    )
    let missingNormal = RouteTarget(
      id: "com.google.Chrome|Profile 2|normal",
      browserID: chrome.id,
      label: "Missing",
      profileIdentifier: "Profile 2",
      profileDisplayName: "Missing",
      profileIdentity: "Profile 2",
      mode: .normal,
      isEnabled: false,
      sortOrder: 2,
      origin: .detected,
      availability: .unavailable
    )
    let privateTarget = RouteTarget(
      id: "com.google.Chrome||private",
      browserID: chrome.id,
      label: "Google Chrome Private",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .private,
      isEnabled: false,
      sortOrder: 3,
      origin: .detected,
      availability: .available
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome],
      targets: [defaultTarget, workTarget, missingNormal, privateTarget]
    )

    // No snapshot: enables only eligible normal targets, never private or unavailable targets.
    let noSnapshotModel = makeModel(
      store: AppModelTestConfigStoreStub(config: config),
      preferences: AppModelTestPreferencesStub(booleans: [PreferenceKey.autoRescanAndClean: false])
    )
    noSnapshotModel.load()
    try noSnapshotModel.setBrowserTargetsEnabled(browserID: chrome.id, isEnabled: true)
    XCTAssertEqual(noSnapshotModel.targets.first(where: { $0.id == defaultTarget.id })?.isEnabled, true)
    XCTAssertEqual(noSnapshotModel.targets.first(where: { $0.id == workTarget.id })?.isEnabled, true)
    XCTAssertEqual(noSnapshotModel.targets.first(where: { $0.id == missingNormal.id })?.isEnabled, false)
    XCTAssertEqual(noSnapshotModel.targets.first(where: { $0.id == privateTarget.id })?.isEnabled, false)

    // Stale snapshot (points only to removed or unavailable target): falls back to eligible normal targets and clears snapshot.
    let stalePrefs = AppModelTestPreferencesStub(
      booleans: [PreferenceKey.autoRescanAndClean: false],
      stringArrays: [
        PreferenceKey.browserDisabledSnapshotKey(for: chrome.id): ["com.google.Chrome|Deleted|normal", missingNormal.id]
      ]
    )
    let staleSnapshotModel = makeModel(
      store: AppModelTestConfigStoreStub(config: config),
      preferences: stalePrefs
    )
    staleSnapshotModel.load()
    try staleSnapshotModel.setBrowserTargetsEnabled(browserID: chrome.id, isEnabled: true)
    XCTAssertEqual(staleSnapshotModel.targets.first(where: { $0.id == defaultTarget.id })?.isEnabled, true)
    XCTAssertEqual(staleSnapshotModel.targets.first(where: { $0.id == workTarget.id })?.isEnabled, true)
    XCTAssertEqual(staleSnapshotModel.targets.first(where: { $0.id == missingNormal.id })?.isEnabled, false)
    XCTAssertEqual(staleSnapshotModel.targets.first(where: { $0.id == privateTarget.id })?.isEnabled, false)
    XCTAssertNil(stalePrefs.stringArray(forKey: PreferenceKey.browserDisabledSnapshotKey(for: chrome.id)))
  }

  func testManualChildReenableClearsBrowserMasterRestoreSnapshot() throws {
    let chrome = AppModelTestFixtures.chrome
    let defaultTarget = RouteTarget(
      id: "com.google.Chrome|Default|normal",
      browserID: chrome.id,
      label: "Default",
      profileIdentifier: "Default",
      profileDisplayName: "Default",
      profileIdentity: "Default",
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let workTarget = RouteTarget(
      id: "com.google.Chrome|Profile 1|normal",
      browserID: chrome.id,
      label: "Work",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      profileIdentity: "Profile 1",
      mode: .normal,
      isEnabled: false,
      sortOrder: 1,
      origin: .detected,
      availability: .available
    )
    let privateTarget = RouteTarget(
      id: "com.google.Chrome||private",
      browserID: chrome.id,
      label: "Google Chrome Private",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .private,
      isEnabled: true,
      sortOrder: 2,
      origin: .detected,
      availability: .available
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome],
      targets: [defaultTarget, workTarget, privateTarget]
    )
    let preferences = AppModelTestPreferencesStub()
    let model = makeModel(store: AppModelTestConfigStoreStub(config: config), preferences: preferences)
    model.load()

    try model.setBrowserTargetsEnabled(browserID: chrome.id, isEnabled: false)
    XCTAssertNotNil(preferences.stringArray(forKey: PreferenceKey.browserDisabledSnapshotKey(for: chrome.id)))

    // User manually re-enables one child row while the browser was OFF.
    try model.setTargetEnabled(id: workTarget.id, isEnabled: true)
    XCTAssertNil(preferences.stringArray(forKey: PreferenceKey.browserDisabledSnapshotKey(for: chrome.id)))
    XCTAssertTrue(model.isBrowserSectionEnabled(for: chrome.id))

    // User then manually disables that child row (not via master toggle), then flips master ON:
    // because the old snapshot was cleared, it must enable all eligible normal targets and NOT Private.
    try model.setTargetEnabled(id: workTarget.id, isEnabled: false)
    XCTAssertFalse(model.isBrowserSectionEnabled(for: chrome.id))

    try model.setBrowserTargetsEnabled(browserID: chrome.id, isEnabled: true)
    XCTAssertEqual(model.targets.first(where: { $0.id == defaultTarget.id })?.isEnabled, true)
    XCTAssertEqual(model.targets.first(where: { $0.id == workTarget.id })?.isEnabled, true)
    XCTAssertEqual(model.targets.first(where: { $0.id == privateTarget.id })?.isEnabled, false)
  }

  func testMutedBrowserStaysOffWhenRescanDiscoversNewProfileAndRestoresSnapshotOnMasterToggleOn() async throws {
    let chrome = AppModelTestFixtures.chrome
    let initialDiscovered = [
      DiscoveredBrowser(
        application: chrome,
        profiles: [
          DiscoveredProfile(
            identifier: "Default",
            displayName: "Personal",
            directoryURL: URL(fileURLWithPath: "/Users/example/Chrome/Default", isDirectory: true),
            isDefault: true
          ),
          DiscoveredProfile(
            identifier: "Profile 1",
            displayName: "Work",
            directoryURL: URL(fileURLWithPath: "/Users/example/Chrome/Profile 1", isDirectory: true)
          ),
        ]
      )
    ]
    let withNewProfileDiscovered = [
      DiscoveredBrowser(
        application: chrome,
        profiles: [
          DiscoveredProfile(
            identifier: "Default",
            displayName: "Personal",
            directoryURL: URL(fileURLWithPath: "/Users/example/Chrome/Default", isDirectory: true),
            isDefault: true
          ),
          DiscoveredProfile(
            identifier: "Profile 1",
            displayName: "Work",
            directoryURL: URL(fileURLWithPath: "/Users/example/Chrome/Profile 1", isDirectory: true)
          ),
          DiscoveredProfile(
            identifier: "Profile 2",
            displayName: "Client",
            directoryURL: URL(fileURLWithPath: "/Users/example/Chrome/Profile 2", isDirectory: true)
          ),
        ]
      )
    ]
    let withFourthProfileDiscovered = [
      DiscoveredBrowser(
        application: chrome,
        profiles: withNewProfileDiscovered[0].profiles + [
          DiscoveredProfile(
            identifier: "Profile 3",
            displayName: "Lab",
            directoryURL: URL(fileURLWithPath: "/Users/example/Chrome/Profile 3", isDirectory: true)
          )
        ]
      )
    ]

    var currentDiscovered = initialDiscovered
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: initialDiscovered,
      reconciler: { BrowserCatalog.reconcile(discovered: currentDiscovered, with: $0) }
    )
    let store = AppModelTestConfigStoreStub(config: .initial)
    let preferences = AppModelTestPreferencesStub()
    let model = makeModel(store: store, catalog: catalog, preferences: preferences)
    model.load()

    // Customize initial state: Default ON, Work OFF, Private ON.
    let defaultID = "com.google.Chrome|Default|normal"
    let workID = "com.google.Chrome|Profile 1|normal"
    let privateID = "com.google.Chrome||private"
    let clientID = "com.google.Chrome|Profile 2|normal"
    let labID = "com.google.Chrome|Profile 3|normal"
    try model.setTargetEnabled(id: workID, isEnabled: false)
    try model.setTargetEnabled(id: privateID, isEnabled: true)

    // Master toggle OFF mutes Chrome and persists the snapshot.
    try model.setBrowserTargetsEnabled(browserID: chrome.id, isEnabled: false)
    XCTAssertFalse(model.isBrowserSectionEnabled(for: chrome.id))

    // Rescan discovers a new Chrome profile ("Client"): muted browser must remain OFF.
    currentDiscovered = withNewProfileDiscovered
    catalog.discovered = withNewProfileDiscovered
    _ = try await model.userRequestedRescan()
    XCTAssertFalse(model.isBrowserSectionEnabled(for: chrome.id))
    let clientTarget = try XCTUnwrap(model.targets.first { $0.id == clientID })
    XCTAssertFalse(clientTarget.isEnabled)
    XCTAssertTrue(
      model.targets
        .filter { $0.applicationID == chrome.id }
        .allSatisfy { !$0.isEnabled }
    )

    // Flipping master toggle back ON restores the exact previous snapshot and clears mute state.
    try model.setBrowserTargetsEnabled(browserID: chrome.id, isEnabled: true)
    XCTAssertTrue(model.isBrowserSectionEnabled(for: chrome.id))
    XCTAssertEqual(model.targets.first { $0.id == defaultID }?.isEnabled, true)
    XCTAssertEqual(model.targets.first { $0.id == workID }?.isEnabled, false)
    XCTAssertEqual(model.targets.first { $0.id == privateID }?.isEnabled, true)
    XCTAssertEqual(model.targets.first { $0.id == clientID }?.isEnabled, false)
    XCTAssertNil(preferences.stringArray(forKey: PreferenceKey.browserDisabledSnapshotKey(for: chrome.id)))

    // After unmuting, a later rescan discovering another new profile ("Lab") enables it normally.
    currentDiscovered = withFourthProfileDiscovered
    catalog.discovered = withFourthProfileDiscovered
    _ = try await model.userRequestedRescan()
    XCTAssertEqual(model.targets.first { $0.id == labID }?.isEnabled, true)
  }

  func testBrowserMasterToggleDisabledWhenBrowserHasNoToggleableTargets() throws {
    let safari = RoutedApplication(
      id: "com.apple.Safari",
      family: .safari,
      displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"),
      executableURL: nil,
      isAvailable: true
    )
    let retiredSafariPrivate = RouteTarget(
      id: "com.apple.Safari||private",
      browserID: safari.id,
      label: "Safari Private",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .private,
      isEnabled: false,
      sortOrder: 0,
      origin: .detected,
      availability: .unavailable
    )
    let emptyChrome = AppModelTestFixtures.chrome
    let missingFirefox = RoutedApplication(
      id: "org.mozilla.firefox",
      family: .firefox,
      displayName: "Firefox",
      bundleIdentifier: "org.mozilla.firefox",
      applicationURL: URL(fileURLWithPath: "/Applications/Firefox.app"),
      executableURL: URL(fileURLWithPath: "/Applications/Firefox.app/Contents/MacOS/firefox"),
      isAvailable: false
    )
    let missingFirefoxTarget = RouteTarget(
      id: "org.mozilla.firefox||normal",
      browserID: missingFirefox.id,
      label: "Firefox",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 1,
      origin: .detected,
      availability: .unavailable
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [safari, emptyChrome, missingFirefox],
      targets: [retiredSafariPrivate, missingFirefoxTarget]
    )
    let model = makeModel(store: AppModelTestConfigStoreStub(config: config))
    model.load()

    XCTAssertFalse(model.hasToggleableBrowserTargets(for: safari.id))
    XCTAssertFalse(model.isBrowserSectionEnabled(for: safari.id))
    XCTAssertFalse(model.hasToggleableBrowserTargets(for: emptyChrome.id))
    XCTAssertFalse(model.isBrowserSectionEnabled(for: emptyChrome.id))
    XCTAssertFalse(model.hasToggleableBrowserTargets(for: missingFirefox.id))
    XCTAssertFalse(model.isBrowserSectionEnabled(for: missingFirefox.id))
  }

  func testFastLaunchKeepsRegularBrowserAlongsideExplicitProfile() throws {
    let chrome = AppModelTestFixtures.chrome
    let persistedNormal = RouteTarget(
      id: "com.google.Chrome||normal",
      browserID: chrome.id,
      label: "Google Chrome",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let persistedWork = RouteTarget(
      id: "com.google.Chrome|Profile 1|normal",
      browserID: chrome.id,
      label: "Work",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      profileIdentity: "Profile 1",
      profileLaunchPath: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 1,
      origin: .detected,
      availability: .available
    )
    let persistedConfig = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome],
      targets: [persistedNormal, persistedWork]
    )
    let chromeMulti = DiscoveredBrowser(
      application: chrome,
      profiles: [
        DiscoveredProfile(
          identifier: "Default",
          displayName: "Personal",
          directoryURL: URL(fileURLWithPath: "/Users/example/Chrome/Default", isDirectory: true),
          isDefault: true
        ),
        DiscoveredProfile(
          identifier: "Profile 1",
          displayName: "Work",
          directoryURL: URL(fileURLWithPath: "/Users/example/Chrome/Profile 1", isDirectory: true)
        ),
      ]
    )
    let snapshot = MutableTargetSnapshot()
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [chromeMulti],
      targeted: [chrome.bundleIdentifier: chromeMulti],
      reconciler: { BrowserCatalog.reconcile(discovered: [chromeMulti], with: $0) }
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: persistedConfig),
      catalog: catalog,
      targetSnapshot: snapshot
    )
    model.loadForFastLaunch()
    XCTAssertFalse(model.hasCompletedStartupDiscovery)

    model.accept(url: URL(string: "https://example.com/fast-launch")!)

    let availableTargets = snapshot.availableSnapshot(for: .web).targets
    XCTAssertTrue(availableTargets.contains { $0.id == "com.google.Chrome||normal" })
    let work = try XCTUnwrap(availableTargets.first { $0.id == persistedWork.id })
    XCTAssertEqual(work.profileLaunchPath, "/Users/example/Chrome/Profile 1")
  }

  func testMoveBrowserReordersBrowsersContiguousTargetsAndChooserShortcuts() throws {
    let safari = RoutedApplication(
      id: "com.apple.Safari",
      family: .safari,
      displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"),
      executableURL: nil,
      isAvailable: true
    )
    let appleMail = RoutedApplication(
      id: "com.apple.mail",
      displayName: "Mail",
      bundleIdentifier: "com.apple.mail",
      capabilities: [.mail(isAvailable: true)],
      applicationURL: URL(fileURLWithPath: "/System/Applications/Mail.app")
    )
    let chrome = AppModelTestFixtures.chrome
    let firefox = RoutedApplication(
      id: "org.mozilla.firefox",
      family: .firefox,
      displayName: "Firefox",
      bundleIdentifier: "org.mozilla.firefox",
      applicationURL: URL(fileURLWithPath: "/Applications/Firefox.app"),
      executableURL: URL(fileURLWithPath: "/Applications/Firefox.app/Contents/MacOS/firefox"),
      isAvailable: true
    )

    let safariNormal = RouteTarget(
      id: "com.apple.Safari||normal",
      browserID: safari.id,
      label: "Safari",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let chromeWork = RouteTarget(
      id: "com.google.Chrome|Profile 1|normal",
      browserID: chrome.id,
      label: "Work",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      profileIdentity: "Profile 1",
      mode: .normal,
      isEnabled: true,
      sortOrder: 1,
      origin: .detected,
      availability: .available
    )
    let chromePersonal = RouteTarget(
      id: "com.google.Chrome|Default|normal",
      browserID: chrome.id,
      label: "Personal",
      profileIdentifier: "Default",
      profileDisplayName: "Personal",
      profileIdentity: "Default",
      mode: .normal,
      isEnabled: true,
      sortOrder: 2,
      origin: .detected,
      availability: .available
    )
    let chromePrivate = RouteTarget(
      id: "com.google.Chrome||private",
      browserID: chrome.id,
      label: "Google Chrome Private",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .private,
      isEnabled: false,
      sortOrder: 3,
      origin: .detected,
      availability: .available
    )
    let firefoxNormal = RouteTarget(
      id: "org.mozilla.firefox||normal",
      browserID: firefox.id,
      label: "Firefox",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 4,
      origin: .detected,
      availability: .available
    )
    let mailTarget = RouteTarget(
      id: RouteTarget.mailID(bundleIdentifier: appleMail.bundleIdentifier),
      applicationID: appleMail.id,
      label: "Mail",
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available,
      capability: .mail
    )

    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [safari, appleMail, chrome, firefox],
      targets: [safariNormal, chromeWork, chromePersonal, chromePrivate, firefoxNormal, mailTarget]
    )
    let store = AppModelTestConfigStoreStub(config: config)
    let model = makeModel(
      store: store,
      mailCatalog: AppModelTestMailCatalogStub(
        scan: MailScanResult(
          applications: [
            DiscoveredMailApplication(
              bundleIdentifier: appleMail.bundleIdentifier,
              displayName: appleMail.displayName,
              applicationURL: appleMail.applicationURL
            )
          ]
        )
      )
    )
    model.load()

    // Move Chrome earlier (above Safari), leaving non-web Apple Mail at index 1.
    try model.moveBrowser(id: chrome.id, direction: .earlier)

    XCTAssertEqual(store.saved.count, 1)
    XCTAssertEqual(model.config.applications.map(\.id), [chrome.id, appleMail.id, safari.id, firefox.id])
    XCTAssertEqual(model.browsers.map(\.id), [chrome.id, safari.id, firefox.id])
    let webTargets = model.targets.filter { $0.routeKind == .web }
    XCTAssertEqual(
      webTargets.map(\.id),
      [chromeWork.id, chromePersonal.id, chromePrivate.id, safariNormal.id, firefoxNormal.id]
    )
    XCTAssertEqual(webTargets.map(\.sortOrder), [0, 1, 2, 3, 4])
    XCTAssertEqual(model.mailTargets, [mailTarget])

    // Chooser reflects new browser order and assigns sequential automatic shortcuts.
    let presentation = ChooserPresentation.make(
      request: RoutingRequest(kind: .web, url: URL(string: "https://example.com")!),
      applications: model.browsers,
      targets: model.targets
    )
    XCTAssertEqual(presentation.groups.map(\.browserID), [chrome.id, safari.id, firefox.id])
    XCTAssertEqual(
      presentation.rows,
      [
        .target(chromeWork.id, shortcut: .number(1)),
        .target(chromePersonal.id, shortcut: .number(2)),
        .target(safariNormal.id, shortcut: .number(3)),
        .target(firefoxNormal.id, shortcut: .number(4)),
      ]
    )

    // Move Chrome back down (later).
    try model.moveBrowser(id: chrome.id, direction: .later)
    XCTAssertEqual(store.saved.count, 2)
    XCTAssertEqual(model.browsers.map(\.id), [safari.id, chrome.id, firefox.id])
    XCTAssertEqual(
      model.targets.filter { $0.routeKind == .web }.map(\.id),
      [safariNormal.id, chromeWork.id, chromePersonal.id, chromePrivate.id, firefoxNormal.id]
    )
    XCTAssertEqual(
      model.targets.filter { $0.routeKind == .web }.map(\.sortOrder),
      [0, 1, 2, 3, 4]
    )

    // Out-of-bounds and unknown/non-browser IDs reject without saving.
    let savesBeforeErrors = store.saved.count
    XCTAssertThrowsError(try model.moveBrowser(id: safari.id, direction: .earlier)) { error in
      XCTAssertEqual(error as? TargetEditingError, .invalidMove)
    }
    XCTAssertThrowsError(try model.moveBrowser(id: firefox.id, direction: .later)) { error in
      XCTAssertEqual(error as? TargetEditingError, .invalidMove)
    }
    XCTAssertThrowsError(try model.moveBrowser(id: appleMail.id, direction: .earlier)) { error in
      XCTAssertEqual(error as? TargetEditingError, .invalidMove)
    }
    XCTAssertThrowsError(try model.moveBrowser(id: "com.example.unknown", direction: .later)) { error in
      XCTAssertEqual(error as? TargetEditingError, .invalidMove)
    }
    XCTAssertEqual(store.saved.count, savesBeforeErrors)
  }

  func testBrowserOrderPersistsAcrossRescanAndRestart() async throws {
    let safari = RoutedApplication(
      id: "com.apple.Safari",
      family: .safari,
      displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"),
      executableURL: nil,
      isAvailable: true
    )
    let chrome = AppModelTestFixtures.chrome
    let firefox = RoutedApplication(
      id: "org.mozilla.firefox",
      family: .firefox,
      displayName: "Firefox",
      bundleIdentifier: "org.mozilla.firefox",
      applicationURL: URL(fileURLWithPath: "/Applications/Firefox.app"),
      executableURL: URL(fileURLWithPath: "/Applications/Firefox.app/Contents/MacOS/firefox"),
      isAvailable: true
    )

    var discovered = [
      DiscoveredBrowser(application: safari, profiles: []),
      DiscoveredBrowser(application: chrome, profiles: []),
    ]
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: discovered,
      reconciler: { BrowserCatalog.reconcile(discovered: discovered, with: $0) }
    )
    let store = AppModelTestConfigStoreStub(config: .initial)
    let model = makeModel(store: store, catalog: catalog)
    model.load()

    XCTAssertEqual(model.browsers.map(\.id), [safari.id, chrome.id])

    try model.moveBrowser(id: chrome.id, direction: .earlier)
    XCTAssertEqual(model.browsers.map(\.id), [chrome.id, safari.id])

    // Rescan returns browsers in default descriptor order plus a newly installed browser.
    discovered = [
      DiscoveredBrowser(application: safari, profiles: []),
      DiscoveredBrowser(application: chrome, profiles: []),
      DiscoveredBrowser(application: firefox, profiles: []),
    ]
    catalog.discovered = discovered
    _ = try await model.userRequestedRescan()
    XCTAssertEqual(model.browsers.map(\.id), [chrome.id, safari.id, firefox.id])

    // Simulate app restart loading the persisted config and running startup discovery.
    let persisted = try XCTUnwrap(store.saved.last)
    let restarted = makeModel(
      store: AppModelTestConfigStoreStub(config: persisted),
      catalog: catalog
    )
    restarted.load()
    XCTAssertEqual(restarted.browsers.map(\.id), [chrome.id, safari.id, firefox.id])

    let presentation = ChooserPresentation.make(
      request: RoutingRequest(kind: .web, url: URL(string: "https://example.com")!),
      applications: restarted.browsers,
      targets: restarted.targets
    )
    XCTAssertEqual(presentation.groups.map(\.browserID), [chrome.id, safari.id, firefox.id])
  }

  func testMovingProfilesWithinOneBrowserDoesNotScrambleBrowserOrder() throws {
    let chrome = AppModelTestFixtures.chrome
    let safari = RoutedApplication(
      id: "com.apple.Safari",
      family: .safari,
      displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"),
      executableURL: nil,
      isAvailable: true
    )
    // Simulate an interleaved sortOrder (e.g., manual/newly-discovered Chrome target after Safari).
    let chromeDefault = RouteTarget(
      id: "com.google.Chrome|Default|normal",
      browserID: chrome.id,
      label: "Default",
      profileIdentifier: "Default",
      profileDisplayName: "Default",
      profileIdentity: "Default",
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let safariNormal = RouteTarget(
      id: "com.apple.Safari||normal",
      browserID: safari.id,
      label: "Safari",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 1,
      origin: .detected,
      availability: .available
    )
    let chromeManual = RouteTarget(
      id: "manual-chrome",
      browserID: chrome.id,
      label: "Work Manual",
      profileIdentifier: "Default",
      profileDisplayName: "Default",
      profileIdentity: "Default",
      mode: .private,
      isEnabled: true,
      sortOrder: 2,
      origin: .manual,
      availability: .available
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome, safari],
      targets: [chromeDefault, safariNormal, chromeManual]
    )
    let store = AppModelTestConfigStoreStub(config: config)
    let model = makeModel(store: store)
    model.load()

    // Drag Chrome's first target past its second target.
    try model.moveBrowserTargets(
      browserID: chrome.id,
      fromOffsets: IndexSet(integer: 0),
      toOffset: 2
    )

    XCTAssertEqual(model.browsers.map(\.id), [chrome.id, safari.id])
    let webTargets = model.targets.filter { $0.routeKind == .web }
    XCTAssertEqual(webTargets.map(\.id), [chromeManual.id, chromeDefault.id, safariNormal.id])
    XCTAssertEqual(webTargets.map(\.sortOrder), [0, 1, 2])

    let presentation = ChooserPresentation.make(
      request: RoutingRequest(kind: .web, url: URL(string: "https://example.com")!),
      applications: model.browsers,
      targets: model.targets
    )
    XCTAssertEqual(presentation.groups.map(\.browserID), [chrome.id, safari.id])
    XCTAssertEqual(
      presentation.rows,
      [
        .target(chromeManual.id, shortcut: .number(1)),
        .target(chromeDefault.id, shortcut: .number(2)),
        .target(safariNormal.id, shortcut: .number(3)),
      ]
    )
  }

  func testWebChooserFollowsBrowserOrderWhenTopBrowserOnlyHasNewerManualTargetEnabled() throws {
    let chrome = AppModelTestFixtures.chrome
    let safari = RoutedApplication(
      id: "com.apple.Safari",
      family: .safari,
      displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"),
      executableURL: nil,
      isAvailable: true
    )
    let chromeDisabled = RouteTarget(
      id: "com.google.Chrome||normal",
      browserID: chrome.id,
      label: "Google Chrome",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .normal,
      isEnabled: false,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let safariNormal = RouteTarget(
      id: "com.apple.Safari||normal",
      browserID: safari.id,
      label: "Safari",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 1,
      origin: .detected,
      availability: .available
    )
    let chromeManual = RouteTarget(
      id: "manual-chrome",
      browserID: chrome.id,
      label: "Custom Chrome",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 2,
      origin: .manual,
      availability: .available
    )

    let presentation = ChooserPresentation.make(
      request: RoutingRequest(kind: .web, url: URL(string: "https://example.com")!),
      applications: [chrome, safari],
      targets: [chromeDisabled, safariNormal, chromeManual]
    )
    XCTAssertEqual(presentation.groups.map(\.browserID), [chrome.id, safari.id])
    XCTAssertEqual(
      presentation.rows,
      [
        .target(chromeManual.id, shortcut: .number(1)),
        .target(safariNormal.id, shortcut: .number(2)),
      ]
    )
  }

}
