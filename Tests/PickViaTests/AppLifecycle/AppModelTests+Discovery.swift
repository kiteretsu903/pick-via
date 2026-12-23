import Foundation
import XCTest

@testable import PickViaRuntime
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

    model.load()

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

    model.load()

    XCTAssertFalse(snapshot.availableSnapshot(for: .web).targets.isEmpty)
    XCTAssertEqual(
      snapshot.availableSnapshot(for: .mail).targets.map(\.id),
      [AppModelTestFixtures.appleMailTarget.id]
    )
  }

  func testStartupSaveFailurePreservesReconciledConfigAndReportsError() throws {
    let valid = AppModelTestFixtures.editableConfig
    let reconciled = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: valid.browsers,
      targets: valid.targets.map {
        $0.id == "work" ? AppModelTestFixtures.copy($0, label: "Updated") : $0
      }
    )
    let store = AppModelTestConfigStoreStub(
      config: valid,
      saveError: AppModelTestTestError.denied
    )
    let snapshot = MutableTargetSnapshot()
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [AppModelTestFixtures.discoveredChrome],
      reconciled: reconciled
    )
    let model = makeModel(store: store, catalog: catalog, targetSnapshot: snapshot)

    model.load()

    XCTAssertEqual(model.config, reconciled)
    XCTAssertEqual(snapshot.availableSnapshot(for: .web).targets.map(\.id), ["work"])
    XCTAssertTrue(store.saved.isEmpty)
    XCTAssertNotNil(model.errorMessage)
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
    model.load()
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
      mailCatalog: .passthrough,
      routing: routing
    )
    model.load()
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
      mailCatalog: .passthrough,
      routing: routing
    )
    model.load()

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
    model.load()

    try model.setTargetEnabled(id: "work", isEnabled: false)
    try model.rescan()

    XCTAssertFalse(try XCTUnwrap(model.targets.first { $0.id == "work" }).isEnabled)
  }

  func testUserRequestedRescanPrunesMissingItemsAndPickerCustomizationsWhileKeepingRulesDefaultsAndWebmail() async throws {
    let tempDir = FileManager.default.temporaryDirectory.appending(path: "pick-via-rescan-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tempDir) }
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

    let chrome = AppModelTestFixtures.chrome
    let removedBrowser = RoutedApplication(
      id: "com.microsoft.edgemac",
      family: .chromium,
      displayName: "Microsoft Edge",
      bundleIdentifier: "com.microsoft.edgemac",
      applicationURL: URL(fileURLWithPath: "/Applications/Microsoft Edge.app"),
      executableURL: nil,
      isAvailable: true
    )
    let workTarget = RouteTarget(
      id: BrowserCatalog.targetID(bundleIdentifier: chrome.id, profileIdentifier: "Profile 1", mode: .normal),
      browserID: chrome.id, label: "Work",
      profileIdentifier: "Profile 1", profileDisplayName: "Work", profileIdentity: "Profile 1",
      mode: .normal, isEnabled: true, sortOrder: 0, origin: .detected, availability: .available
    )
    let missingProfileTarget = RouteTarget(
      id: BrowserCatalog.targetID(bundleIdentifier: chrome.id, profileIdentifier: "Profile 2", mode: .normal),
      browserID: chrome.id, label: "Old Profile",
      profileIdentifier: "Profile 2", profileDisplayName: "Old Profile", profileIdentity: "Profile 2",
      mode: .normal, isEnabled: true, sortOrder: 1, origin: .detected, availability: .available
    )
    let missingManualTarget = RouteTarget(
      id: "manual-missing",
      browserID: chrome.id, label: "Manual Missing",
      profileIdentifier: "Profile 2", profileDisplayName: "Old Profile", profileIdentity: "Profile 2",
      mode: .normal, isEnabled: true, sortOrder: 2, origin: .manual, availability: .available
    )
    let edgeDefaultTarget = RouteTarget(
      id: BrowserCatalog.targetID(bundleIdentifier: removedBrowser.id, profileIdentifier: nil, mode: .normal),
      browserID: removedBrowser.id, label: "Microsoft Edge",
      profileIdentifier: nil, profileDisplayName: nil,
      mode: .normal, isEnabled: true, sortOrder: 3, origin: .detected, availability: .available
    )
    let initialConfig = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome, removedBrowser],
      targets: [workTarget, missingProfileTarget, missingManualTarget, edgeDefaultTarget]
    )

    let policyStore = RoutingPolicyStore(directory: tempDir)
    let domainRule = RoutingRule(
      id: UUID(),
      name: "Work Rule",
      conditions: [.host("example.com", includeSubdomains: false)],
      action: .open(missingProfileTarget.id)
    )
    let webmail = WebmailDestination(provider: .gmail, browserTargetID: missingProfileTarget.id)
    var pickerKeys = PickerKeys()
    try pickerKeys.assign("W", to: workTarget.id, kind: .web)
    try pickerKeys.assign("O", to: missingProfileTarget.id, kind: .web)
    var initialPolicies = RoutingPolicies(
      web: RoutingPolicy(usualAction: .open(missingProfileTarget.id), rules: [domainRule]),
      mail: RoutingPolicy()
    )
    initialPolicies.webmailDestinations = [webmail]
    initialPolicies.pickerKeys = pickerKeys
    initialPolicies.pickerStyles = [
      workTarget.id: PickerTargetStyle(name: "star.fill"),
      missingProfileTarget.id: PickerTargetStyle(name: "trash"),
    ]
    try policyStore.save(initialPolicies)
    let policySettings = RoutingPolicySettings(store: policyStore)

    var discoveredBrowsers = [
      AppModelTestFixtures.discoveredChromeWithProfiles,
      DiscoveredBrowser(application: removedBrowser, profiles: []),
    ]
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [],
      reconciler: { config in
        BrowserCatalog.reconcile(discovered: discoveredBrowsers, with: config)
      }
    )
    catalog.setScanResult(BrowserScanResult(browsers: discoveredBrowsers))
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: initialConfig),
      catalog: catalog,
      routingPolicySettings: policySettings
    )
    model.load()

    // Now Profile 2 and Edge disappear.
    discoveredBrowsers = [AppModelTestFixtures.discoveredChrome]
    catalog.setScanResult(BrowserScanResult(browsers: discoveredBrowsers))

    let summary = try await model.userRequestedRescan()

    // Chrome supports profile-private as well as normal, so removing Profile 2 drops both
    // Profile 2|normal and Profile 2|private, plus manual-missing, Edge||normal, Edge||private.
    XCTAssertEqual(summary.removedCount, 5)
    XCTAssertEqual(model.browserRescanSummary, summary)
    XCTAssertFalse(model.isRescanningBrowsers)
    XCTAssertEqual(
      Set(model.targets.map(\.id)),
      Set([
        workTarget.id,
        BrowserCatalog.targetID(bundleIdentifier: chrome.id, profileIdentifier: "Profile 1", mode: .private),
        BrowserCatalog.targetID(bundleIdentifier: chrome.id, profileIdentifier: nil, mode: .normal),
        BrowserCatalog.targetID(bundleIdentifier: chrome.id, profileIdentifier: nil, mode: .private),
      ])
    )
    XCTAssertFalse(model.targets.contains { $0.id == missingProfileTarget.id || $0.id == missingManualTarget.id || $0.id == edgeDefaultTarget.id })
    XCTAssertFalse(model.browsers.contains { $0.id == removedBrowser.id })
    // Picker customizations for removed targets are pruned, while rules/defaults/webmail remain intact.
    XCTAssertNil(policySettings.policies.pickerKeys?.assignments(for: .web)[missingProfileTarget.id])
    XCTAssertNil(policySettings.policies.pickerStyles?[missingProfileTarget.id])
    XCTAssertEqual(policySettings.policies.pickerKeys?.assignments(for: .web)[workTarget.id], "W")
    XCTAssertEqual(policySettings.policies.web.usualAction, .open(missingProfileTarget.id))
    XCTAssertEqual(policySettings.policies.web.rules.first?.action, .open(missingProfileTarget.id))
    XCTAssertEqual(policySettings.policies.webmailDestinations, [webmail])
  }

  func testUserRequestedRescanRefreshesSafariAndPreservesSafariOnRefreshFailure() async throws {
    let suiteName = "pick-via-safari-rescan-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let safariPrefs = SafariProfilePreferences(
      defaults: defaults,
      isAccessibilityTrusted: { true }
    )
    safariPrefs.setEnabled(true)
    let workItem = try XCTUnwrap(SafariProfileMenuItem(identifier: "NewWorkWindow?isDefaultProfile=false"))
    safariPrefs.save([workItem])

    let safariApp = RoutedApplication(
      id: "com.apple.Safari", family: .safari, displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"), executableURL: nil, isAvailable: true
    )
    let chrome = AppModelTestFixtures.chrome
    let missingChromeTarget = RouteTarget(
      id: BrowserCatalog.targetID(bundleIdentifier: chrome.id, profileIdentifier: "Profile 9", mode: .normal),
      browserID: chrome.id, label: "Removed Chrome Profile",
      profileIdentifier: "Profile 9", profileDisplayName: "Removed", profileIdentity: "Profile 9",
      mode: .normal, isEnabled: true, sortOrder: 5, origin: .detected, availability: .available
    )
    let initialConfig = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [safariApp, chrome],
      targets: [missingChromeTarget]
    )

    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [],
      reconciler: { config in
        let scan = BrowserScanResult(browsers: [
          DiscoveredBrowser(application: safariApp, profiles: safariPrefs.discoveredProfiles, privateModeIsAvailable: false),
          AppModelTestFixtures.discoveredChrome,
        ])
        return BrowserCatalog.reconcile(discovered: scan.browsers, with: config)
      }
    )
    catalog.setScanResult(BrowserScanResult(browsers: [
      DiscoveredBrowser(application: safariApp, profiles: safariPrefs.discoveredProfiles, privateModeIsAvailable: false),
      AppModelTestFixtures.discoveredChrome,
    ]))

    let router = AppModelTestSafariRouterStub(result: .failure(SafariProfileError.accessibilityRequired))
    let model = AppModel(
      configStore: AppModelTestConfigStoreStub(config: initialConfig),
      browserCatalog: catalog,
      mailCatalog: MissingMailCatalog(),
      preferences: AppModelTestPreferencesStub(booleans: [PreferenceKey.autoRescanAndClean: false]),
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
      routing: AppModelTestRoutingSpy(),
      safariProfilePreferences: safariPrefs,
      safariProfileRouter: router
    )
    model.load()

    // Failure on Safari refresh preserves Safari's cached profile target while pruning missing Chrome profile.
    let failSummary = try await model.userRequestedRescan()
    XCTAssertEqual(failSummary.removedCount, 1)
    XCTAssertEqual(model.safariRefreshErrorMessage, SafariProfileError.accessibilityRequired.userMessage)
    XCTAssertTrue(model.targets.contains { $0.profileIdentifier == workItem.identifier && $0.availability == .available })
    XCTAssertFalse(model.targets.contains { $0.id == missingChromeTarget.id })

    // When Safari refresh succeeds with a new profile list, old Safari profile is replaced & pruned.
    let personalItem = try XCTUnwrap(SafariProfileMenuItem(identifier: "NewPersonalWindow?isDefaultProfile=false"))
    router.result = .success([personalItem])
    let successSummary = try await model.userRequestedRescan()
    XCTAssertEqual(successSummary.removedCount, 1)
    XCTAssertNil(model.safariRefreshErrorMessage)
    XCTAssertEqual(model.safariFoundProfileCount, 1)
    XCTAssertFalse(model.targets.contains { $0.profileIdentifier == workItem.identifier })
    XCTAssertTrue(model.targets.contains { $0.profileIdentifier == personalItem.identifier && $0.availability == .available })

    // Disabling Safari profiles marks them unavailable without deleting; manual Rescan then prunes them.
    model.setSafariProfilesEnabled(false)
    XCTAssertEqual(model.targets.first { $0.profileIdentifier == personalItem.identifier }?.availability, .unavailable)
    let afterDisableRescan = try await model.userRequestedRescan()
    XCTAssertEqual(afterDisableRescan.removedCount, 1)
    XCTAssertFalse(model.targets.contains { $0.profileIdentifier == personalItem.identifier })
  }

  func testUserRequestedMailRescanPrunesUnavailableMailAppsAndSetsSummary() throws {
    let mailCatalog = AppModelTestMailCatalogStub.authoritative([
      AppModelTestFixtures.appleMailDiscovery,
      AppModelTestFixtures.outlookDiscovery,
    ])
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndTwoMailConfig),
      catalog: AppModelTestBrowserCatalogStub(reconciled: AppModelTestFixtures.webAndTwoMailConfig),
      mailCatalog: mailCatalog
    )
    model.load()

    mailCatalog.setScan(MailScanResult(applications: [AppModelTestFixtures.appleMailDiscovery]))
    let removedSummary = try model.userRequestedMailRescan()
    XCTAssertEqual(removedSummary.removedCount, 1)
    XCTAssertEqual(model.mailRescanSummary, removedSummary)
    XCTAssertEqual(model.mailApplications.map(\.id), [AppModelTestFixtures.appleMail.id])
    XCTAssertEqual(model.mailTargets.map(\.id), [AppModelTestFixtures.appleMailTarget.id])

    let cleanSummary = try model.userRequestedMailRescan()
    XCTAssertEqual(cleanSummary.removedCount, 0)
    XCTAssertEqual(model.mailRescanSummary, cleanSummary)
  }

  func testAutoRescanAndCleanDefaultsTrueAndControlsStartupAndDailyRescan() async throws {
    let missingChromeTarget = RouteTarget(
      id: BrowserCatalog.targetID(bundleIdentifier: AppModelTestFixtures.chrome.id, profileIdentifier: "Missing", mode: .normal),
      browserID: AppModelTestFixtures.chrome.id, label: "Missing",
      profileIdentifier: "Missing", profileDisplayName: "Missing", profileIdentity: "Missing",
      mode: .normal, isEnabled: true, sortOrder: 2, origin: .detected, availability: .unavailable
    )
    let configWithMissing = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [AppModelTestFixtures.chrome, AppModelTestFixtures.outlook],
      targets: [missingChromeTarget, AppModelTestFixtures.outlookTarget]
    )

    // 1. Default ON prunes on load() and honors 24h daily interval + non-launching Safari refreshIfRunning.
    var clock = Date(timeIntervalSince1970: 1_000_000)
    let browserCatalog = AppModelTestBrowserCatalogStub(
      discovered: [AppModelTestFixtures.discoveredChrome],
      reconciler: { BrowserCatalog.reconcile(discovered: [AppModelTestFixtures.discoveredChrome], with: $0) }
    )
    browserCatalog.setScanResult(BrowserScanResult(browsers: [AppModelTestFixtures.discoveredChrome]))
    let mailCatalog = AppModelTestMailCatalogStub.authoritative([])
    let isolatedSafariPrefs = SafariProfilePreferences(
      readBool: { _ in false },
      writeBool: { _, _ in },
      readStrings: { _ in nil },
      writeStrings: { _, _ in },
      isAccessibilityTrusted: { false }
    )
    let isolatedSafariRouter = AppModelTestSafariRouterStub(result: .failure(SafariProfileError.disabled))
    let model = AppModel(
      configStore: AppModelTestConfigStoreStub(config: configWithMissing),
      browserCatalog: browserCatalog,
      mailCatalog: mailCatalog,
      preferences: AppModelTestPreferencesStub(),
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
      routing: AppModelTestRoutingSpy(),
      safariProfilePreferences: isolatedSafariPrefs,
      safariProfileRouter: isolatedSafariRouter,
      now: { clock }
    )
    model.load()
    XCTAssertTrue(model.autoRescanAndClean)
    XCTAssertFalse(model.targets.contains { $0.id == missingChromeTarget.id })
    XCTAssertTrue(model.mailApplications.isEmpty)

    // Before 24h, daily auto-rescan does not run.
    clock = clock.addingTimeInterval(60 * 60 * 12)
    let tooSoon = await model.runDailyAutoRescanIfDue()
    XCTAssertFalse(tooSoon)

    // After 24h, daily auto-rescan runs.
    clock = clock.addingTimeInterval(60 * 60 * 13)
    let ranDaily = await model.runDailyAutoRescanIfDue()
    XCTAssertTrue(ranDaily)

    // Turning OFF disables daily auto-rescan.
    model.autoRescanAndClean = false
    clock = clock.addingTimeInterval(60 * 60 * 48)
    let ranWhenDisabled = await model.runDailyAutoRescanIfDue()
    XCTAssertFalse(ranWhenDisabled)

    // 2. When persisted OFF before load(), startup preserves missing targets instead of pruning.
    let disabledPrefs = AppModelTestPreferencesStub(booleans: [PreferenceKey.autoRescanAndClean: false])
    let preservedModel = makeModel(
      store: AppModelTestConfigStoreStub(config: configWithMissing),
      catalog: browserCatalog,
      mailCatalog: mailCatalog,
      preferences: disabledPrefs
    )
    preservedModel.load()
    XCTAssertFalse(preservedModel.autoRescanAndClean)
    XCTAssertTrue(preservedModel.targets.contains { $0.id == missingChromeTarget.id })
    XCTAssertEqual(preservedModel.mailApplications.map(\.id), [AppModelTestFixtures.outlook.id])
  }

  func testDailyAutoRescanUsesNonLaunchingSafariRefreshIfRunning() async throws {
    let suiteName = "pick-via-daily-safari-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let safariPrefs = SafariProfilePreferences(
      defaults: defaults,
      isAccessibilityTrusted: { true }
    )
    safariPrefs.setEnabled(true)
    let safariApp = RoutedApplication(
      id: "com.apple.Safari", family: .safari, displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"), executableURL: nil, isAvailable: true
    )
    var clock = Date(timeIntervalSince1970: 2_000_000)
    let workItem = try XCTUnwrap(SafariProfileMenuItem(identifier: "NewWorkWindow?isDefaultProfile=false"))
    let router = AppModelTestSafariRouterStub(
      result: .failure(SafariProfileError.windowNotVerified),
      ifRunningResult: .success([workItem])
    )
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [],
      reconciler: {
        BrowserCatalog.reconcile(
          discovered: [DiscoveredBrowser(application: safariApp, profiles: safariPrefs.discoveredProfiles, privateModeIsAvailable: false)],
          with: $0
        )
      }
    )
    catalog.setScanResult(BrowserScanResult(browsers: [
      DiscoveredBrowser(application: safariApp, profiles: safariPrefs.discoveredProfiles, privateModeIsAvailable: false)
    ]))
    let model = AppModel(
      configStore: AppModelTestConfigStoreStub(config: AppModelTestFixtures.safariConfig),
      browserCatalog: catalog,
      mailCatalog: MissingMailCatalog(),
      preferences: AppModelTestPreferencesStub(),
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
      routing: AppModelTestRoutingSpy(),
      safariProfilePreferences: safariPrefs,
      safariProfileRouter: router,
      now: { clock }
    )
    model.load()

    clock = clock.addingTimeInterval(AppModel.dailyAutoRescanInterval + 1)
    let ran = await model.runDailyAutoRescanIfDue()

    XCTAssertTrue(ran)
    XCTAssertEqual(router.refreshCallCount, 0)
    XCTAssertEqual(router.refreshIfRunningCallCount, 1)
    XCTAssertTrue(model.targets.contains { $0.profileIdentifier == "NewWorkWindow?isDefaultProfile=false" })
  }

  func testStartupAndDailyAutoRescanPreserveSafariTargetsWhenAccessibilityIsUnavailable() async throws {
    let suiteName = "pick-via-safari-no-ax-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let workID = "NewWorkWindow?isDefaultProfile=false"
    let safariPrefs = SafariProfilePreferences(
      defaults: defaults,
      isAccessibilityTrusted: { false }
    )
    safariPrefs.setEnabled(true)
    safariPrefs.save([try XCTUnwrap(SafariProfileMenuItem(identifier: workID))])

    let safariApp = RoutedApplication(
      id: "com.apple.Safari", family: .safari, displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"), executableURL: nil, isAvailable: true
    )
    let safariWorkTarget = RouteTarget(
      id: BrowserCatalog.targetID(bundleIdentifier: safariApp.id, profileIdentifier: workID, mode: .normal),
      browserID: safariApp.id, label: "Safari Work",
      profileIdentifier: workID, profileDisplayName: "Work", profileIdentity: workID,
      mode: .normal, isEnabled: true, sortOrder: 0, origin: .detected, availability: .available
    )
    let initialConfig = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [safariApp],
      targets: [safariWorkTarget]
    )

    var clock = Date(timeIntervalSince1970: 3_000_000)
    let router = AppModelTestSafariRouterStub(
      result: .failure(SafariProfileError.accessibilityRequired),
      ifRunningResult: .success(nil)
    )
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [],
      reconciler: {
        BrowserCatalog.reconcile(
          discovered: [DiscoveredBrowser(application: safariApp, profiles: safariPrefs.discoveredProfiles, privateModeIsAvailable: false)],
          with: $0
        )
      }
    )
    catalog.setScanResult(BrowserScanResult(browsers: [
      DiscoveredBrowser(application: safariApp, profiles: safariPrefs.discoveredProfiles, privateModeIsAvailable: false)
    ]))
    let model = AppModel(
      configStore: AppModelTestConfigStoreStub(config: initialConfig),
      browserCatalog: catalog,
      mailCatalog: MissingMailCatalog(),
      preferences: AppModelTestPreferencesStub(),
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
      routing: AppModelTestRoutingSpy(),
      safariProfilePreferences: safariPrefs,
      safariProfileRouter: router,
      now: { clock }
    )

    model.load()
    XCTAssertTrue(model.targets.contains { $0.id == safariWorkTarget.id })

    clock = clock.addingTimeInterval(AppModel.dailyAutoRescanInterval + 1)
    let ran = await model.runDailyAutoRescanIfDue()
    XCTAssertTrue(ran)
    XCTAssertTrue(model.targets.contains { $0.id == safariWorkTarget.id })
  }

  func testDailyAutoRescanAbortsWithoutPruningWhenDisabledMidAwait() async throws {
    let suiteName = "pick-via-daily-cancel-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let safariPrefs = SafariProfilePreferences(
      defaults: defaults,
      isAccessibilityTrusted: { true }
    )
    safariPrefs.setEnabled(true)
    let missingChromeTarget = RouteTarget(
      id: BrowserCatalog.targetID(bundleIdentifier: AppModelTestFixtures.chrome.id, profileIdentifier: "Profile 2", mode: .normal),
      browserID: AppModelTestFixtures.chrome.id, label: "Personal",
      profileIdentifier: "Profile 2", profileDisplayName: "Personal", profileIdentity: "Profile 2",
      mode: .normal, isEnabled: true, sortOrder: 2, origin: .detected, availability: .available
    )
    let initialConfig = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [AppModelTestFixtures.chrome],
      targets: [missingChromeTarget]
    )

    var clock = Date(timeIntervalSince1970: 4_000_000)
    var discovered = [AppModelTestFixtures.discoveredChromeWithProfiles]
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [],
      reconciler: { config in
        BrowserCatalog.reconcile(discovered: discovered, with: config)
      }
    )
    catalog.setScanResult(BrowserScanResult(browsers: discovered))

    var modelRef: AppModel?
    let router = AppModelTestSafariRouterStub(
      result: .failure(SafariProfileError.windowNotVerified),
      ifRunningHook: {
        modelRef?.autoRescanAndClean = false
        return nil
      }
    )
    let model = AppModel(
      configStore: AppModelTestConfigStoreStub(config: initialConfig),
      browserCatalog: catalog,
      mailCatalog: MissingMailCatalog(),
      preferences: AppModelTestPreferencesStub(),
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
      routing: AppModelTestRoutingSpy(),
      safariProfilePreferences: safariPrefs,
      safariProfileRouter: router,
      now: { clock }
    )
    modelRef = model
    model.load()

    // Now make the Chrome target unavailable, then trigger daily rescan whose await disables autoRescanAndClean.
    discovered = [AppModelTestFixtures.discoveredChrome]
    catalog.setScanResult(BrowserScanResult(browsers: discovered))
    clock = clock.addingTimeInterval(AppModel.dailyAutoRescanInterval + 1)

    let ran = await model.runDailyAutoRescanIfDue()
    XCTAssertFalse(ran)
    XCTAssertTrue(model.targets.contains { $0.id == missingChromeTarget.id })
  }

  func testAccessDeniedBrowserStateAndActivationRecheckRespectsAutoClean() async throws {
    let chrome = AppModelTestFixtures.chrome
    let workTarget = RouteTarget(
      id: BrowserCatalog.targetID(bundleIdentifier: chrome.id, profileIdentifier: "Profile 1", mode: .normal),
      browserID: chrome.id, label: "Work",
      profileIdentifier: "Profile 1", profileDisplayName: "Work", profileIdentity: "Profile 1",
      mode: .normal, isEnabled: true, sortOrder: 0, origin: .detected, availability: .available
    )
    let missingTarget = RouteTarget(
      id: BrowserCatalog.targetID(bundleIdentifier: chrome.id, profileIdentifier: "Profile 2", mode: .normal),
      browserID: chrome.id, label: "Old Profile",
      profileIdentifier: "Profile 2", profileDisplayName: "Old Profile", profileIdentity: "Profile 2",
      mode: .normal, isEnabled: true, sortOrder: 1, origin: .detected, availability: .available
    )
    let initialConfig = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome],
      targets: [workTarget, missingTarget]
    )

    var status: ProfileMetadataStatus = .accessDenied
    var profiles: [DiscoveredProfile] = []
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [],
      reconciler: { config in
        let scan = BrowserScanResult(browsers: [
          DiscoveredBrowser(application: chrome, profiles: profiles, metadataStatus: status)
        ])
        return BrowserCatalog.reconcile(discovered: scan.browsers, with: config)
      }
    )
    func updateScan() {
      catalog.setScanResult(BrowserScanResult(browsers: [
        DiscoveredBrowser(application: chrome, profiles: profiles, metadataStatus: status)
      ]))
    }
    updateScan()

    let model = makeModel(store: AppModelTestConfigStoreStub(config: initialConfig), catalog: catalog)
    model.load()

    XCTAssertEqual(model.accessDeniedBrowsers.map(\.id), [chrome.id])
    XCTAssertTrue(model.damagedMetadataBrowsers.isEmpty)
    XCTAssertEqual(model.metadataStatus(for: chrome.id), .accessDenied)
    XCTAssertTrue(model.hasBrowserScanIssues)
    XCTAssertTrue(model.needsProfileAccessPermission)
    XCTAssertNil(model.errorMessage)
    XCTAssertTrue(model.targets.contains { $0.id == missingTarget.id && $0.availability == .unavailable })

    // When autoRescanAndClean is OFF, activation recheck updates availability without deleting missingTarget.
    model.autoRescanAndClean = false
    status = .loaded
    profiles = [DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil)]
    updateScan()

    model.recheckBlockedPermissionsOnActivation()
    XCTAssertTrue(model.accessDeniedBrowsers.isEmpty)
    XCTAssertTrue(model.targets.contains { $0.id == missingTarget.id && $0.availability == .unavailable })

    // Re-block, re-enable autoRescanAndClean, then grant permission: missingTarget is pruned on activation.
    status = .accessDenied
    profiles = []
    updateScan()
    try model.rescan()
    model.autoRescanAndClean = true
    status = .loaded
    profiles = [DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil)]
    updateScan()

    model.recheckBlockedPermissionsOnActivation()

    XCTAssertTrue(model.accessDeniedBrowsers.isEmpty)
    XCTAssertFalse(model.hasBrowserScanIssues)
    XCTAssertFalse(model.needsProfileAccessPermission)
    XCTAssertTrue(model.targets.contains { $0.id == workTarget.id && $0.availability == .available })
    XCTAssertFalse(model.targets.contains { $0.id == missingTarget.id })
    XCTAssertEqual(model.browserRescanSummary?.removedCount, 1)

    // Subsequent activation with no blocked permissions does not scan again.
    catalog.resetScanCalls()
    model.recheckBlockedPermissionsOnActivation()
    XCTAssertEqual(catalog.scanResultCallCount, 0)
  }

  func testActivationRecheckRefreshesSafariOnlyWhenAccessibilityBecomesTrusted() async throws {
    let suiteName = "pick-via-safari-activate-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    final class TrustBox: @unchecked Sendable {
      var trusted = false
    }
    let trustBox = TrustBox()
    let safariPrefs = SafariProfilePreferences(
      defaults: defaults,
      isAccessibilityTrusted: { trustBox.trusted }
    )
    safariPrefs.setEnabled(true)
    let workItem = try XCTUnwrap(SafariProfileMenuItem(identifier: "NewWorkWindow?isDefaultProfile=false"))
    let safariApp = RoutedApplication(
      id: "com.apple.Safari", family: .safari, displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"), executableURL: nil, isAvailable: true
    )
    let router = AppModelTestSafariRouterStub(result: .success([workItem]))
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [],
      reconciler: {
        BrowserCatalog.reconcile(
          discovered: [DiscoveredBrowser(application: safariApp, profiles: safariPrefs.discoveredProfiles, privateModeIsAvailable: false)],
          with: $0
        )
      }
    )
    catalog.setScanResult(BrowserScanResult(browsers: [
      DiscoveredBrowser(application: safariApp, profiles: safariPrefs.discoveredProfiles, privateModeIsAvailable: false)
    ]))

    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.safariConfig),
      catalog: catalog,
      safariProfilePreferences: safariPrefs,
      safariProfileRouter: router
    )
    model.load()

    XCTAssertTrue(model.needsProfileAccessPermission)
    // While still untrusted, activation recheck must not invoke Safari refresh.
    model.recheckBlockedPermissionsOnActivation()
    XCTAssertEqual(router.refreshCallCount, 0)

    // Once trusted, activation recovery refreshes Safari and updates targets.
    trustBox.trusted = true
    await model.recoverBlockedPermissionsOnActivation(refreshSafari: true)
    XCTAssertEqual(router.refreshCallCount, 1)
    XCTAssertFalse(model.needsProfileAccessPermission)
    XCTAssertTrue(model.targets.contains { $0.profileIdentifier == workItem.identifier && $0.availability == .available })
  }

  func testLoadForFastLaunchPublishesConfigSynchronouslyWithoutScanningThenReconcilesAsync() async throws {
    let loadedConfig = AppModelTestFixtures.editableConfig
    let store = AppModelTestConfigStoreStub(config: loadedConfig)
    let reconciled = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: loadedConfig.browsers,
      targets: loadedConfig.targets.map {
        $0.id == "work" ? AppModelTestFixtures.copy($0, label: "Async Reconciled Work") : $0
      }
    )
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [AppModelTestFixtures.discoveredChrome],
      reconciled: reconciled
    )
    let mailCatalog = AppModelTestMailCatalogStub(
      scan: MailScanResult(applications: []),
      reconciler: { _, config in config }
    )
    let defaultSpy = AppModelTestDefaultBrowserSpy(
      status: DefaultHandlerStatus(http: .notDefault, https: .notDefault)
    )
    let prefs = AppModelTestPreferencesStub(integers: [
      PreferenceKey.onboardingVersion: Onboarding.currentVersion,
      PreferenceKey.onboardingStep: Onboarding.completedStep,
    ])
    let snapshot = MutableTargetSnapshot()
    let model = makeModel(
      store: store,
      catalog: catalog,
      mailCatalog: mailCatalog,
      preferences: prefs,
      defaultBrowser: defaultSpy,
      targetSnapshot: snapshot
    )

    model.loadForFastLaunch()

    XCTAssertEqual(model.config, loadedConfig)
    XCTAssertTrue(model.isOnboardingComplete)
    XCTAssertFalse(model.hasCompletedStartupDiscovery)
    XCTAssertEqual(catalog.scanResultCallCount, 0)
    XCTAssertEqual(mailCatalog.scanResultCallCount, 0)
    XCTAssertEqual(defaultSpy.statusCallCount, 0)
    XCTAssertEqual(snapshot.availableSnapshot(for: .web).targets.map(\.id), ["work"])

    for _ in 0..<200 where !model.hasCompletedStartupDiscovery {
      try await Task.sleep(for: .milliseconds(5))
    }
    XCTAssertTrue(model.hasCompletedStartupDiscovery)

    XCTAssertEqual(catalog.scanResultCallCount, 1)
    XCTAssertEqual(mailCatalog.scanResultCallCount, 1)
    XCTAssertEqual(defaultSpy.statusCallCount, 1)
    XCTAssertEqual(model.config, reconciled)
    XCTAssertEqual(store.saved, [reconciled])
  }

  func testLoadForFastLaunchHydratesDiskDecodedApplicationLocationsWithoutScanning() async throws {
    let chromeTarget = AppModelTestcapabilityTarget(
      browser: AppModelTestFixtures.chrome,
      profileIdentifier: nil,
      mode: .normal
    )
    let initial = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [AppModelTestFixtures.chrome, AppModelTestFixtures.appleMail],
      targets: [chromeTarget, AppModelTestFixtures.appleMailTarget]
    )
    let encoded = try JSONEncoder().encode(initial)
    let decoded = try JSONDecoder().decode(PickViaConfig.self, from: encoded)
    XCTAssertTrue(decoded.applications.allSatisfy { $0.applicationURL.path == "/" && $0.browserExecutableURL == nil })

    let catalog = AppModelTestBrowserCatalogStub(
      fastLocations: [
        AppModelTestFixtures.chrome.bundleIdentifier: (
          applicationURL: AppModelTestFixtures.chrome.applicationURL,
          executableURL: AppModelTestFixtures.chrome.browserExecutableURL
        )
      ],
      reconciler: { config in config }
    )
    let mailCatalog = AppModelTestMailCatalogStub(
      scan: MailScanResult(applications: [AppModelTestFixtures.appleMailDiscovery]),
      fastURLs: [
        AppModelTestFixtures.appleMail.bundleIdentifier: AppModelTestFixtures.appleMail.applicationURL
      ],
      reconciler: { _, config in config }
    )
    let prefs = AppModelTestPreferencesStub(integers: [
      PreferenceKey.onboardingVersion: Onboarding.currentVersion,
      PreferenceKey.onboardingStep: Onboarding.completedStep,
    ])
    let store = AppModelTestConfigStoreStub(config: decoded)
    let snapshot = MutableTargetSnapshot()
    let model = makeModel(
      store: store,
      catalog: catalog,
      mailCatalog: mailCatalog,
      preferences: prefs,
      targetSnapshot: snapshot
    )

    model.loadForFastLaunch()

    XCTAssertEqual(catalog.scanResultCallCount, 0)
    XCTAssertEqual(mailCatalog.scanResultCallCount, 0)
    XCTAssertEqual(model.config, initial)
    XCTAssertEqual(snapshot.availableSnapshot(for: .web).applications, [AppModelTestFixtures.chrome])
    XCTAssertEqual(snapshot.availableSnapshot(for: .mail).applications, [AppModelTestFixtures.appleMail])

    for _ in 0..<200 where !model.hasCompletedStartupDiscovery {
      try await Task.sleep(for: .milliseconds(5))
    }
    XCTAssertTrue(model.hasCompletedStartupDiscovery)
    XCTAssertTrue(store.saved.isEmpty)
  }

  func testLoadForFastLaunchFallsBackToSynchronousLoadForMissingOrRecoveredConfig() throws {
    let missingStore = AppModelTestConfigStoreStub(
      config: .initial,
      loadOutcome: .missing(.initial)
    )
    let missingCatalog = AppModelTestBrowserCatalogStub(discovered: [AppModelTestFixtures.discoveredChrome])
    let missingModel = makeModel(store: missingStore, catalog: missingCatalog)

    missingModel.loadForFastLaunch()

    XCTAssertTrue(missingModel.hasCompletedStartupDiscovery)
    XCTAssertEqual(missingCatalog.scanResultCallCount, 1)
    XCTAssertEqual(missingStore.loadCallCount, 1)

    let recoveredStore = AppModelTestConfigStoreStub(
      config: AppModelTestFixtures.editableConfig,
      loadOutcome: .recoveredCorruption(AppModelTestFixtures.editableConfig)
    )
    let recoveredCatalog = AppModelTestBrowserCatalogStub(discovered: [AppModelTestFixtures.discoveredChrome])
    let recoveredModel = makeModel(store: recoveredStore, catalog: recoveredCatalog)

    recoveredModel.loadForFastLaunch()

    XCTAssertTrue(recoveredModel.hasCompletedStartupDiscovery)
    XCTAssertEqual(recoveredModel.configurationRecovery, .recoveredCorruption)
    XCTAssertEqual(recoveredCatalog.scanResultCallCount, 1)
    XCTAssertEqual(recoveredStore.loadCallCount, 1)
  }

  func testAcceptPopulatesMissingFirefoxLaunchPathViaTargetedScanBeforeRouting() throws {
    let firefoxProfileDir = URL(
      fileURLWithPath: "/Users/fixture/Library/Application Support/Firefox/Profiles/abc.work",
      isDirectory: true
    )
    let opaqueID = FirefoxProfileIdentity.identifier(for: firefoxProfileDir)
    let firefoxApp = RoutedApplication(
      id: "org.mozilla.firefox",
      family: .firefox,
      displayName: "Firefox",
      bundleIdentifier: "org.mozilla.firefox",
      applicationURL: URL(fileURLWithPath: "/Applications/Firefox.app"),
      executableURL: URL(fileURLWithPath: "/Applications/Firefox.app/Contents/MacOS/firefox"),
      isAvailable: true
    )
    let persistedTarget = RouteTarget(
      id: BrowserCatalog.targetID(bundleIdentifier: "org.mozilla.firefox", profileIdentifier: opaqueID, mode: .normal),
      browserID: "org.mozilla.firefox",
      label: "Work",
      profileIdentifier: opaqueID,
      profileDisplayName: "Work",
      profileIdentity: opaqueID,
      profileLaunchPath: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let chromeTarget = AppModelTestcapabilityTarget(
      browser: AppModelTestFixtures.chrome,
      profileIdentifier: nil,
      mode: .private
    )
    let loadedConfig = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [firefoxApp, AppModelTestFixtures.chrome],
      targets: [persistedTarget, chromeTarget]
    )

    let discoveredFirefox = DiscoveredBrowser(
      application: firefoxApp,
      profiles: [
        DiscoveredProfile(
          identifier: opaqueID,
          displayName: "Work",
          directoryURL: firefoxProfileDir,
          launchIdentifier: "Work",
          isDefault: false
        )
      ],
      privateModeIsAvailable: true
    )
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [],
      targeted: ["org.mozilla.firefox": discoveredFirefox],
      reconciler: { slice in
        BrowserCatalog.reconcile(discovered: [discoveredFirefox], with: slice)
      }
    )
    let snapshot = MutableTargetSnapshot()
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: loadedConfig),
      catalog: catalog,
      mailCatalog: .passthrough,
      preferences: AppModelTestPreferencesStub(integers: [
        PreferenceKey.onboardingVersion: Onboarding.currentVersion,
        PreferenceKey.onboardingStep: Onboarding.completedStep,
      ]),
      targetSnapshot: snapshot
    )

    model.loadForFastLaunch()
    XCTAssertEqual(catalog.scanResultCallCount, 0)
    XCTAssertNil(model.targets.first { $0.id == persistedTarget.id }?.browserOptions?.profileLaunchPath)

    model.accept(url: URL(string: "https://example.invalid")!)

    XCTAssertEqual(catalog.targetedScanBundleIdentifiers, ["org.mozilla.firefox"])
    XCTAssertEqual(catalog.scanResultCallCount, 0)
    let snapshotTargets = snapshot.availableSnapshot(for: .web).targets
    let populated = snapshotTargets.first { $0.id == persistedTarget.id }
    XCTAssertEqual(populated?.browserOptions?.profileLaunchPath, Optional(firefoxProfileDir.path))
    // Chrome remains available and untouched by targeted Firefox reconciliation.
    XCTAssertTrue(snapshotTargets.contains { $0.id == chromeTarget.id && $0.availability == .available })
  }

  func testAcceptPopulatesMissingChromiumLaunchPathViaTargetedScanBeforeRouting() throws {
    let chromeProfileDir = URL(
      fileURLWithPath: "/Users/fixture/Library/Application Support/Google/Chrome/Profile 1",
      isDirectory: true
    )
    let persistedChromeTarget = RouteTarget(
      id: BrowserCatalog.targetID(
        bundleIdentifier: AppModelTestFixtures.chrome.bundleIdentifier,
        profileIdentifier: "Profile 1",
        mode: .normal
      ),
      browserID: AppModelTestFixtures.chrome.id,
      label: "Work",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      profileIdentity: "Profile 1",
      profileLaunchPath: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let safariApp = RoutedApplication(
      id: "com.apple.Safari",
      family: .safari,
      displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"),
      executableURL: nil,
      isAvailable: true
    )
    let safariTarget = AppModelTestcapabilityTarget(
      browser: safariApp,
      profileIdentifier: "Personal",
      mode: .normal
    )
    let loadedConfig = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [AppModelTestFixtures.chrome, safariApp],
      targets: [persistedChromeTarget, safariTarget]
    )
    let discoveredChrome = DiscoveredBrowser(
      application: AppModelTestFixtures.chrome,
      profiles: [
        DiscoveredProfile(
          identifier: "Profile 1",
          displayName: "Work",
          directoryURL: chromeProfileDir,
          launchIdentifier: "Profile 1",
          isDefault: true
        )
      ],
      privateModeIsAvailable: true
    )
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [],
      targeted: [AppModelTestFixtures.chrome.bundleIdentifier: discoveredChrome],
      reconciler: { slice in
        BrowserCatalog.reconcile(discovered: [discoveredChrome], with: slice)
      }
    )
    let snapshot = MutableTargetSnapshot()
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: loadedConfig),
      catalog: catalog,
      mailCatalog: .passthrough,
      preferences: AppModelTestPreferencesStub(integers: [
        PreferenceKey.onboardingVersion: Onboarding.currentVersion,
        PreferenceKey.onboardingStep: Onboarding.completedStep,
      ]),
      targetSnapshot: snapshot
    )

    model.loadForFastLaunch()
    XCTAssertEqual(catalog.scanResultCallCount, 0)
    XCTAssertNil(model.targets.first { $0.id == persistedChromeTarget.id }?.browserOptions?.profileLaunchPath)

    model.accept(url: URL(string: "https://example.invalid")!)

    XCTAssertEqual(catalog.targetedScanBundleIdentifiers, [AppModelTestFixtures.chrome.bundleIdentifier])
    XCTAssertEqual(catalog.scanResultCallCount, 0)
    let snapshotTargets = snapshot.availableSnapshot(for: .web).targets
    let populated = snapshotTargets.first { $0.id == persistedChromeTarget.id }
    XCTAssertEqual(populated?.browserOptions?.profileLaunchPath, Optional(chromeProfileDir.path))
    // Safari has a profileIdentifier too, but only Chromium/Firefox need profileLaunchPath scanning.
    XCTAssertTrue(snapshotTargets.contains { $0.id == safariTarget.id && $0.availability == .available })
  }

  func testAcceptSuppressesDetectedBrowserLevelNormalTargetDuringFastLaunchWhenMultipleProfilesExist() throws {
    let defaultProfileDir = URL(
      fileURLWithPath: "/Users/fixture/Library/Application Support/Google/Chrome/Default",
      isDirectory: true
    )
    let workProfileDir = URL(
      fileURLWithPath: "/Users/fixture/Library/Application Support/Google/Chrome/Profile 1",
      isDirectory: true
    )
    let legacyChromeNormal = AppModelTestcapabilityTarget(
      browser: AppModelTestFixtures.chrome,
      profileIdentifier: nil,
      mode: .normal
    )
    let loadedConfig = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [AppModelTestFixtures.chrome],
      targets: [legacyChromeNormal]
    )
    let discoveredChrome = DiscoveredBrowser(
      application: AppModelTestFixtures.chrome,
      profiles: [
        DiscoveredProfile(
          identifier: "Default",
          displayName: "Personal",
          directoryURL: defaultProfileDir,
          launchIdentifier: "Default",
          isDefault: true
        ),
        DiscoveredProfile(
          identifier: "Profile 1",
          displayName: "Work",
          directoryURL: workProfileDir,
          launchIdentifier: "Profile 1",
          isDefault: false
        ),
      ],
      privateModeIsAvailable: true
    )
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [],
      targeted: [AppModelTestFixtures.chrome.bundleIdentifier: discoveredChrome],
      reconciler: { slice in
        BrowserCatalog.reconcile(discovered: [discoveredChrome], with: slice)
      }
    )
    let snapshot = MutableTargetSnapshot()
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: loadedConfig),
      catalog: catalog,
      mailCatalog: .passthrough,
      preferences: AppModelTestPreferencesStub(integers: [
        PreferenceKey.onboardingVersion: Onboarding.currentVersion,
        PreferenceKey.onboardingStep: Onboarding.completedStep,
      ]),
      targetSnapshot: snapshot
    )

    model.loadForFastLaunch()
    XCTAssertEqual(catalog.scanResultCallCount, 0)
    XCTAssertTrue(model.targets.contains { $0.id == legacyChromeNormal.id })

    model.accept(url: URL(string: "https://example.invalid")!)

    XCTAssertEqual(catalog.targetedScanBundleIdentifiers, [AppModelTestFixtures.chrome.bundleIdentifier])
    XCTAssertEqual(catalog.scanResultCallCount, 0)
    let snapshotTargets = snapshot.availableSnapshot(for: .web).targets
    XCTAssertFalse(snapshotTargets.contains { $0.id == legacyChromeNormal.id })
    let defaultTargetID = BrowserCatalog.targetID(
      bundleIdentifier: AppModelTestFixtures.chrome.bundleIdentifier,
      profileIdentifier: "Default",
      mode: .normal
    )
    let workTargetID = BrowserCatalog.targetID(
      bundleIdentifier: AppModelTestFixtures.chrome.bundleIdentifier,
      profileIdentifier: "Profile 1",
      mode: .normal
    )
    let defaultTarget = snapshotTargets.first { $0.id == defaultTargetID }
    let workTarget = snapshotTargets.first { $0.id == workTargetID }
    XCTAssertEqual(defaultTarget?.browserOptions?.profileLaunchPath, Optional(defaultProfileDir.path))
    XCTAssertEqual(workTarget?.browserOptions?.profileLaunchPath, Optional(workProfileDir.path))
    XCTAssertEqual(defaultTarget?.isEnabled, true)
    XCTAssertEqual(workTarget?.isEnabled, true)
  }

  func testReloadPersistedConfigFromHelperRestoresProfileLaunchPathsEvenAfterStartupDiscovery() throws {
    let chromeProfileDir = URL(
      fileURLWithPath: "/Users/fixture/Library/Application Support/Google/Chrome/Profile 1",
      isDirectory: true
    )
    let firefoxProfileDir = URL(
      fileURLWithPath: "/Users/fixture/Library/Application Support/Firefox/Profiles/abc.work",
      isDirectory: true
    )
    let opaqueFirefoxID = FirefoxProfileIdentity.identifier(for: firefoxProfileDir)
    let firefoxApp = RoutedApplication(
      id: "org.mozilla.firefox",
      family: .firefox,
      displayName: "Firefox",
      bundleIdentifier: "org.mozilla.firefox",
      applicationURL: URL(fileURLWithPath: "/Applications/Firefox.app"),
      executableURL: URL(fileURLWithPath: "/Applications/Firefox.app/Contents/MacOS/firefox"),
      isAvailable: true
    )
    let populatedChromeTarget = RouteTarget(
      id: BrowserCatalog.targetID(
        bundleIdentifier: AppModelTestFixtures.chrome.bundleIdentifier,
        profileIdentifier: "Profile 1",
        mode: .normal
      ),
      browserID: AppModelTestFixtures.chrome.id,
      label: "Work",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      profileIdentity: "Profile 1",
      profileLaunchPath: chromeProfileDir.path,
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let populatedFirefoxTarget = RouteTarget(
      id: BrowserCatalog.targetID(
        bundleIdentifier: "org.mozilla.firefox",
        profileIdentifier: opaqueFirefoxID,
        mode: .normal
      ),
      browserID: "org.mozilla.firefox",
      label: "Work",
      profileIdentifier: opaqueFirefoxID,
      profileDisplayName: "Work",
      profileIdentity: opaqueFirefoxID,
      profileLaunchPath: firefoxProfileDir.path,
      mode: .normal,
      isEnabled: true,
      sortOrder: 1,
      origin: .detected,
      availability: .available
    )
    // Encoding and decoding mirrors JSONConfigStore on disk, which strips profileLaunchPath.
    let encodedConfig = try JSONEncoder().encode(PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [AppModelTestFixtures.chrome, firefoxApp],
      targets: [populatedChromeTarget, populatedFirefoxTarget]
    ))
    let decodedFromHelper = try JSONDecoder().decode(PickViaConfig.self, from: encodedConfig)
    XCTAssertTrue(decodedFromHelper.targets.allSatisfy { $0.browserOptions?.profileLaunchPath == nil })

    let discoveredChrome = DiscoveredBrowser(
      application: AppModelTestFixtures.chrome,
      profiles: [
        DiscoveredProfile(
          identifier: "Profile 1",
          displayName: "Work",
          directoryURL: chromeProfileDir,
          launchIdentifier: "Profile 1",
          isDefault: true
        )
      ],
      privateModeIsAvailable: true
    )
    let discoveredFirefox = DiscoveredBrowser(
      application: firefoxApp,
      profiles: [
        DiscoveredProfile(
          identifier: opaqueFirefoxID,
          displayName: "Work",
          directoryURL: firefoxProfileDir,
          launchIdentifier: "Work",
          isDefault: false
        )
      ],
      privateModeIsAvailable: true
    )
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [],
      targeted: [
        AppModelTestFixtures.chrome.bundleIdentifier: discoveredChrome,
        "org.mozilla.firefox": discoveredFirefox,
      ],
      fastLocations: [
        AppModelTestFixtures.chrome.bundleIdentifier: (
          applicationURL: AppModelTestFixtures.chrome.applicationURL,
          executableURL: AppModelTestFixtures.chrome.browserExecutableURL
        ),
        "org.mozilla.firefox": (
          applicationURL: firefoxApp.applicationURL,
          executableURL: firefoxApp.browserExecutableURL
        ),
      ],
      reconciler: { slice in
        BrowserCatalog.reconcile(discovered: [discoveredChrome, discoveredFirefox], with: slice)
      }
    )
    let store = AppModelTestConfigStoreStub(config: .initial)
    let snapshot = MutableTargetSnapshot()
    let model = makeModel(
      store: store,
      catalog: catalog,
      mailCatalog: .passthrough,
      preferences: AppModelTestPreferencesStub(integers: [
        PreferenceKey.onboardingVersion: Onboarding.currentVersion,
        PreferenceKey.onboardingStep: Onboarding.completedStep,
      ]),
      targetSnapshot: snapshot
    )

    model.load()
    XCTAssertTrue(model.hasCompletedStartupDiscovery)
    catalog.resetScanCalls()
    catalog.resetTargetedScanCalls()

    store.config = decodedFromHelper
    model.reloadPersistedConfigFromHelper()

    XCTAssertEqual(catalog.scanResultCallCount, 0)
    XCTAssertEqual(
      Set(catalog.targetedScanBundleIdentifiers),
      [AppModelTestFixtures.chrome.bundleIdentifier, "org.mozilla.firefox"]
    )
    let modelTargets = Dictionary(uniqueKeysWithValues: model.targets.map { ($0.id, $0) })
    XCTAssertEqual(
      modelTargets[populatedChromeTarget.id]?.browserOptions?.profileLaunchPath,
      chromeProfileDir.path
    )
    XCTAssertEqual(
      modelTargets[populatedFirefoxTarget.id]?.browserOptions?.profileLaunchPath,
      firefoxProfileDir.path
    )
    let snapshotTargets = Dictionary(
      uniqueKeysWithValues: snapshot.availableSnapshot(for: .web).targets.map { ($0.id, $0) }
    )
    XCTAssertEqual(
      snapshotTargets[populatedChromeTarget.id]?.browserOptions?.profileLaunchPath,
      chromeProfileDir.path
    )
    XCTAssertEqual(
      snapshotTargets[populatedFirefoxTarget.id]?.browserOptions?.profileLaunchPath,
      firefoxProfileDir.path
    )
  }

  func testAcceptMailAndShortcutMailReconcileEligibilityBeforeRoutingWhenFastLaunched() async throws {
    let loadedConfig = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [AppModelTestFixtures.appleMail, AppModelTestFixtures.outlook],
      targets: [AppModelTestFixtures.appleMailTarget, AppModelTestFixtures.outlookTarget]
    )
    // Apple Mail stays installed on disk, but only Outlook remains registered for mailto:.
    let mailCatalog = AppModelTestMailCatalogStub(
      scan: MailScanResult(applications: [AppModelTestFixtures.outlookDiscovery]),
      fastURLs: [
        AppModelTestFixtures.appleMail.bundleIdentifier: AppModelTestFixtures.appleMail.applicationURL,
        AppModelTestFixtures.outlook.bundleIdentifier: AppModelTestFixtures.outlook.applicationURL,
      ]
    )
    let snapshot = MutableTargetSnapshot()
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: loadedConfig),
      catalog: AppModelTestBrowserCatalogStub(discovered: []),
      mailCatalog: mailCatalog,
      preferences: AppModelTestPreferencesStub(integers: [
        PreferenceKey.onboardingVersion: Onboarding.currentVersion,
        PreferenceKey.onboardingStep: Onboarding.completedStep,
      ]),
      targetSnapshot: snapshot
    )

    model.loadForFastLaunch()
    XCTAssertEqual(mailCatalog.scanResultCallCount, 0)

    model.accept(url: URL(string: "https://example.invalid")!)
    XCTAssertEqual(mailCatalog.scanResultCallCount, 0)

    model.accept(url: URL(string: "mailto:person@example.invalid")!)
    XCTAssertEqual(mailCatalog.scanResultCallCount, 1)

    let targetsByID = Dictionary(uniqueKeysWithValues: model.targets.map { ($0.id, $0) })
    XCTAssertEqual(targetsByID[AppModelTestFixtures.appleMailTarget.id]?.availability, .unavailable)
    XCTAssertEqual(targetsByID[AppModelTestFixtures.outlookTarget.id]?.availability, .available)
    XCTAssertEqual(
      snapshot.availableSnapshot(for: .mail).targets.map(\.id),
      [AppModelTestFixtures.outlookTarget.id]
    )

    // Subsequent shortcut mail launches before startup discovery also re-check mail eligibility.
    mailCatalog.setScan(MailScanResult(applications: []))
    try await model.openShortcutURL(
      URL(string: "mailto:shortcut@example.invalid")!,
      in: AppModelTestFixtures.outlookTarget.id,
      kind: .mail
    )
    XCTAssertEqual(mailCatalog.scanResultCallCount, 2)
    XCTAssertTrue(snapshot.availableSnapshot(for: .mail).targets.isEmpty)
  }

  func testReloadPersistedPreferencesFromHelperRefreshesDefaultStatusWithoutWritingBackOnboardingStep() throws {
    let defaultBrowser = AppModelTestDefaultBrowserSpy(statuses: [
      DefaultHandlerStatus(http: .notDefault, https: .notDefault, mailto: .notDefault),
      DefaultHandlerStatus(http: .isDefault, https: .isDefault, mailto: .notDefault),
    ])
    let preferences = AppModelTestPreferencesStub(integers: [
      PreferenceKey.onboardingVersion: Onboarding.currentVersion,
      PreferenceKey.onboardingStep: Onboarding.defaultBrowserStep,
    ])
    let model = makeModel(
      catalog: AppModelTestBrowserCatalogStub(discovered: []),
      preferences: preferences,
      defaultBrowser: defaultBrowser
    )
    model.load()
    XCTAssertEqual(model.onboardingStep, Onboarding.defaultBrowserStep)

    let initialSetIntegers = preferences.setIntegers
    let initialSetBooleans = preferences.setBooleans
    var preferenceChanges = 0
    model.onPreferencesChanged = { preferenceChanges += 1 }
    preferences.integers[PreferenceKey.onboardingStep] = Onboarding.browserReviewStep

    model.reloadPersistedPreferencesFromHelper()

    XCTAssertTrue(model.defaultStatus.isDefaultBrowser)
    XCTAssertEqual(model.onboardingStep, Onboarding.browserReviewStep)
    XCTAssertEqual(preferences.setIntegers, initialSetIntegers)
    XCTAssertEqual(preferences.setBooleans, initialSetBooleans)
    XCTAssertEqual(preferenceChanges, 0)
  }

  func testPopulatingMissingProfileLaunchPathsPreservesExistingOrderWithoutInsertingNewProfiles() throws {
    let chromeProfileDir = URL(
      fileURLWithPath: "/Users/fixture/Library/Application Support/Google/Chrome/Profile 1",
      isDirectory: true
    )
    let chromeNewProfileDir = URL(
      fileURLWithPath: "/Users/fixture/Library/Application Support/Google/Chrome/Profile 2",
      isDirectory: true
    )
    let persistedChromeTarget = RouteTarget(
      id: BrowserCatalog.targetID(
        bundleIdentifier: AppModelTestFixtures.chrome.bundleIdentifier,
        profileIdentifier: "Profile 1",
        mode: .normal
      ),
      browserID: AppModelTestFixtures.chrome.id,
      label: "Work",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      profileIdentity: "Profile 1",
      profileLaunchPath: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let safariApp = RoutedApplication(
      id: "com.apple.Safari",
      family: .safari,
      displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"),
      executableURL: nil,
      isAvailable: true
    )
    let safariTarget = RouteTarget(
      id: BrowserCatalog.targetID(bundleIdentifier: "com.apple.Safari", profileIdentifier: nil, mode: .normal),
      browserID: safariApp.id,
      label: "Safari",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 1,
      origin: .detected,
      availability: .available
    )
    let loadedConfig = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [AppModelTestFixtures.chrome, safariApp],
      targets: [persistedChromeTarget, safariTarget]
    )
    let discoveredChrome = DiscoveredBrowser(
      application: AppModelTestFixtures.chrome,
      profiles: [
        DiscoveredProfile(
          identifier: "Profile 1",
          displayName: "Work",
          directoryURL: chromeProfileDir,
          launchIdentifier: "Profile 1",
          isDefault: true
        ),
        DiscoveredProfile(
          identifier: "Profile 2",
          displayName: "Extra",
          directoryURL: chromeNewProfileDir,
          launchIdentifier: "Profile 2",
          isDefault: false
        ),
      ],
      privateModeIsAvailable: true
    )
    let catalog = AppModelTestBrowserCatalogStub(
      discovered: [],
      targeted: [AppModelTestFixtures.chrome.bundleIdentifier: discoveredChrome],
      reconciler: { slice in
        BrowserCatalog.reconcile(discovered: [discoveredChrome], with: slice)
      }
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: loadedConfig),
      catalog: catalog,
      mailCatalog: .passthrough,
      preferences: AppModelTestPreferencesStub(integers: [
        PreferenceKey.onboardingVersion: Onboarding.currentVersion,
        PreferenceKey.onboardingStep: Onboarding.completedStep,
      ])
    )

    model.loadForFastLaunch()
    model.accept(url: URL(string: "https://example.invalid")!)

    XCTAssertEqual(model.targets.map(\.id), [persistedChromeTarget.id, safariTarget.id])
    XCTAssertEqual(model.targets.map(\.sortOrder), [0, 1])
    XCTAssertEqual(
      model.targets.first { $0.id == persistedChromeTarget.id }?.browserOptions?.profileLaunchPath,
      chromeProfileDir.path
    )
  }

  func testConcurrentHelperEditAndResidentRescanPreserveBothChangesAcrossSharedStore() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    let chromeDiscovered = AppModelTestFixtures.discoveredChrome
    let chromeBetaDiscovered = DiscoveredBrowser(
      application: AppModelTestFixtures.chromeBeta,
      profiles: []
    )
    let workTargetID = BrowserCatalog.targetID(
      bundleIdentifier: AppModelTestFixtures.chrome.bundleIdentifier,
      profileIdentifier: "Profile 1",
      mode: .normal
    )
    let initialConfig = BrowserCatalog.reconcile(
      discovered: [chromeDiscovered],
      with: .initial
    )
    try JSONConfigStore(directory: directory).save(initialConfig)

    let liveResidentCatalog = DynamicBrowserCatalogStub(discovered: [chromeDiscovered])
    let helperCatalog = DynamicBrowserCatalogStub(discovered: [chromeDiscovered])

    let liveResident = makeModel(
      store: JSONConfigStore(directory: directory),
      catalog: liveResidentCatalog,
      mailCatalog: .passthrough
    )
    let helper = makeModel(
      store: JSONConfigStore(directory: directory),
      catalog: helperCatalog,
      mailCatalog: .passthrough
    )
    liveResident.load()
    helper.load()

    // Helper renames Work target and persists while liveResident still holds the old in-memory config.
    try helper.renameTarget(id: workTargetID, label: "Renamed By Helper")
    liveResidentCatalog.discovered = [chromeDiscovered, chromeBetaDiscovered]
    try liveResident.rescan()

    let afterRescan = try JSONConfigStore(directory: directory).load()
    let betaTargetID = BrowserCatalog.targetID(
      bundleIdentifier: AppModelTestFixtures.chromeBeta.bundleIdentifier,
      profileIdentifier: nil,
      mode: .normal
    )
    XCTAssertEqual(afterRescan.targets.first { $0.id == workTargetID }?.label, "Renamed By Helper")
    XCTAssertTrue(afterRescan.targets.contains { $0.id == betaTargetID })
    XCTAssertEqual(liveResident.targets.first { $0.id == workTargetID }?.label, "Renamed By Helper")
    XCTAssertTrue(liveResident.targets.contains { $0.id == betaTargetID })

    // Reverse: helper (still holding stale pre-Beta in-memory config) renames Work again;
    // resident's newly discovered Chrome Beta target remains preserved on disk and in memory.
    try helper.renameTarget(id: workTargetID, label: "Renamed Twice By Helper")
    let afterHelperRename = try JSONConfigStore(directory: directory).load()
    XCTAssertEqual(afterHelperRename.targets.first { $0.id == workTargetID }?.label, "Renamed Twice By Helper")
    XCTAssertTrue(afterHelperRename.targets.contains { $0.id == betaTargetID })
    XCTAssertTrue(helper.targets.contains { $0.id == betaTargetID })
  }

  func testStartupDiscoveryDoesNotOverwriteLiveSafariProfileRefresh() async throws {
    let suiteName = "pick-via-safari-startup-race-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let safariPrefs = SafariProfilePreferences(
      defaults: defaults,
      isAccessibilityTrusted: { true }
    )
    safariPrefs.setEnabled(true)
    let workItem = try XCTUnwrap(SafariProfileMenuItem(identifier: "NewWorkWindow?isDefaultProfile=false"))
    let personalItem = try XCTUnwrap(SafariProfileMenuItem(identifier: "NewPersonalWindow?isDefaultProfile=false"))
    safariPrefs.save([workItem])

    let safariApp = RoutedApplication(
      id: "com.apple.Safari",
      family: .safari,
      displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"),
      executableURL: nil,
      isAvailable: true
    )
    let initialConfig = BrowserCatalog.reconcile(
      discovered: [
        DiscoveredBrowser(application: safariApp, profiles: safariPrefs.discoveredProfiles, privateModeIsAvailable: false)
      ],
      with: .initial
    )
    let blockedCatalog = FirstScanBlockedSafariCatalogStub(
      safariApp: safariApp,
      preferences: safariPrefs
    )
    let router = AppModelTestSafariRouterStub(
      result: .success([workItem, personalItem]),
      ifRunningResult: .success([workItem, personalItem])
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: initialConfig),
      catalog: blockedCatalog,
      mailCatalog: .passthrough,
      preferences: AppModelTestPreferencesStub(integers: [
        PreferenceKey.onboardingVersion: Onboarding.currentVersion,
        PreferenceKey.onboardingStep: Onboarding.completedStep,
      ]),
      safariProfilePreferences: safariPrefs,
      safariProfileRouter: router
    )

    model.loadForFastLaunch()
    let startupRefresh = Task {
      await model.refreshSafariProfilesIfRunningForStartup()
    }
    await blockedCatalog.waitForFirstScanStarted()

    // Simulate an authoritative live Safari refresh completing while startupDiscoveryTask's
    // initial detached scan was blocked with the older [workItem] snapshot.
    await model.recoverBlockedPermissionsOnActivation(refreshSafari: true)
    blockedCatalog.releaseFirstScan()

    for _ in 0..<200 where !model.hasCompletedStartupDiscovery {
      try await Task.sleep(for: .milliseconds(10))
    }
    await startupRefresh.value

    let personalTargetID = BrowserCatalog.targetID(
      bundleIdentifier: safariApp.bundleIdentifier,
      profileIdentifier: personalItem.identifier,
      mode: .normal
    )
    XCTAssertTrue(model.hasCompletedStartupDiscovery)
    XCTAssertGreaterThanOrEqual(blockedCatalog.scanCount, 3)
    XCTAssertEqual(router.refreshIfRunningCallCount, 1)
    XCTAssertTrue(model.targets.contains { $0.id == personalTargetID && $0.availability == .available })
  }

  func testReloadPersistedConfigFromHelperInvalidatesInFlightStartupDiscoveryScan() async throws {
    let suiteName = "pick-via-helper-reload-startup-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let safariPrefs = SafariProfilePreferences(
      defaults: defaults,
      isAccessibilityTrusted: { true }
    )
    safariPrefs.setEnabled(true)
    let workItem = try XCTUnwrap(SafariProfileMenuItem(identifier: "NewWorkWindow?isDefaultProfile=false"))
    let personalItem = try XCTUnwrap(SafariProfileMenuItem(identifier: "NewPersonalWindow?isDefaultProfile=false"))
    safariPrefs.save([workItem])

    let safariApp = RoutedApplication(
      id: "com.apple.Safari",
      family: .safari,
      displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"),
      executableURL: nil,
      isAvailable: true
    )
    let initialConfig = BrowserCatalog.reconcile(
      discovered: [
        DiscoveredBrowser(application: safariApp, profiles: safariPrefs.discoveredProfiles, privateModeIsAvailable: false)
      ],
      with: .initial
    )
    let store = AppModelTestConfigStoreStub(config: initialConfig)
    let blockedCatalog = FirstScanBlockedSafariCatalogStub(
      safariApp: safariApp,
      preferences: safariPrefs
    )
    let model = makeModel(
      store: store,
      catalog: blockedCatalog,
      mailCatalog: .passthrough,
      preferences: AppModelTestPreferencesStub(integers: [
        PreferenceKey.onboardingVersion: Onboarding.currentVersion,
        PreferenceKey.onboardingStep: Onboarding.completedStep,
      ]),
      safariProfilePreferences: safariPrefs
    )

    model.loadForFastLaunch()
    await blockedCatalog.waitForFirstScanStarted()

    // Helper discovers Personal and notifies resident while resident's startup scan still holds [workItem].
    safariPrefs.save([workItem, personalItem])
    store.config = BrowserCatalog.reconcile(
      discovered: [
        DiscoveredBrowser(application: safariApp, profiles: safariPrefs.discoveredProfiles, privateModeIsAvailable: false)
      ],
      with: .initial
    )
    model.reloadPersistedConfigFromHelper()
    blockedCatalog.releaseFirstScan()

    for _ in 0..<200 where !model.hasCompletedStartupDiscovery {
      try await Task.sleep(for: .milliseconds(10))
    }

    let personalTargetID = BrowserCatalog.targetID(
      bundleIdentifier: safariApp.bundleIdentifier,
      profileIdentifier: personalItem.identifier,
      mode: .normal
    )
    XCTAssertTrue(model.hasCompletedStartupDiscovery)
    XCTAssertGreaterThanOrEqual(blockedCatalog.scanCount, 2)
    XCTAssertTrue(model.targets.contains { $0.id == personalTargetID && $0.availability == .available })
  }

  func testShortcutDestinationItemsReconcileMailEligibilityDuringFastLaunch() async throws {
    let safariApp = RoutedApplication(
      id: "com.apple.Safari",
      family: .safari,
      displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"),
      executableURL: nil,
      isAvailable: true
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [safariApp, AppModelTestFixtures.appleMail],
      targets: AppModelTestFixtures.safariConfig.targets + [AppModelTestFixtures.appleMailTarget]
    )
    let blockedCatalog = FirstScanBlockedSafariCatalogStub(
      safariApp: safariApp,
      preferences: SafariProfilePreferences()
    )
    let snapshot = MutableTargetSnapshot()
    let routing = RoutingCoordinator(
      targetProvider: snapshot,
      chooser: ShortcutMailChooserStub(),
      launcher: ShortcutMailLauncherStub()
    )
    let model = AppModel(
      configStore: AppModelTestConfigStoreStub(config: config),
      browserCatalog: blockedCatalog,
      mailCatalog: AppModelTestMailCatalogStub.missing,
      preferences: AppModelTestPreferencesStub(integers: [
        PreferenceKey.onboardingVersion: Onboarding.currentVersion,
        PreferenceKey.onboardingStep: Onboarding.completedStep,
      ]),
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
      routing: routing,
      targetSnapshot: snapshot
    )

    model.loadForFastLaunch()
    XCTAssertFalse(model.hasCompletedStartupDiscovery)
    XCTAssertEqual(model.shortcutDestinationItems(for: .mail).map(\.id), [])

    blockedCatalog.releaseFirstScan()
    for _ in 0..<200 where !model.hasCompletedStartupDiscovery {
      try await Task.sleep(for: .milliseconds(10))
    }
  }

  func testReloadPersistedConfigFromHelperRefreshesResolvedAccessDeniedDiagnostics() throws {
    let chrome = AppModelTestFixtures.chrome
    let deniedScan = BrowserScanResult(browsers: [
      DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .accessDenied)
    ])
    let loadedChrome = DiscoveredBrowser(
      application: chrome,
      profiles: [DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil)],
      metadataStatus: .loaded
    )
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.editableConfig)
    let catalog = AppModelTestBrowserCatalogStub(
      scanResult: deniedScan,
      targeted: [chrome.bundleIdentifier: loadedChrome]
    )
    let model = makeModel(
      store: store,
      catalog: catalog,
      mailCatalog: .passthrough
    )

    model.load()
    XCTAssertEqual(model.accessDeniedBrowsers.map(\.id), [chrome.id])
    XCTAssertTrue(model.needsProfileAccessPermission)

    model.reloadPersistedConfigFromHelper()
    XCTAssertTrue(model.accessDeniedBrowsers.isEmpty)
    XCTAssertFalse(model.needsProfileAccessPermission)
    XCTAssertEqual(catalog.targetedScanBundleIdentifiers, [chrome.bundleIdentifier])
  }

}

private final class DynamicBrowserCatalogStub: BrowserDiscovering, @unchecked Sendable {
  private let lock = NSLock()
  private var _discovered: [DiscoveredBrowser]

  var discovered: [DiscoveredBrowser] {
    get { lock.withLock { _discovered } }
    set { lock.withLock { _discovered = newValue } }
  }

  init(discovered: [DiscoveredBrowser]) {
    self._discovered = discovered
  }

  func scanResult() -> BrowserScanResult {
    BrowserScanResult(browsers: discovered)
  }

  func reconcile(discovered: [DiscoveredBrowser], with config: PickViaConfig) -> PickViaConfig {
    BrowserCatalog.reconcile(discovered: discovered, with: config)
  }
}

private final class FirstScanBlockedSafariCatalogStub: BrowserDiscovering, @unchecked Sendable {
  private let lock = NSLock()
  private let safariApp: RoutedApplication
  private let preferences: SafariProfilePreferences
  private let releaseSemaphore = DispatchSemaphore(value: 0)
  private var _scanCount = 0
  private var firstScanStarted = false
  private var startContinuation: CheckedContinuation<Void, Never>?

  var scanCount: Int {
    lock.withLock { _scanCount }
  }

  init(safariApp: RoutedApplication, preferences: SafariProfilePreferences) {
    self.safariApp = safariApp
    self.preferences = preferences
  }

  func waitForFirstScanStarted() async {
    let alreadyStarted = lock.withLock { firstScanStarted }
    if alreadyStarted { return }
    await withCheckedContinuation { continuation in
      let shouldResumeNow = lock.withLock {
        if firstScanStarted { return true }
        startContinuation = continuation
        return false
      }
      if shouldResumeNow {
        continuation.resume()
      }
    }
  }

  func releaseFirstScan() {
    releaseSemaphore.signal()
  }

  func scanResult() -> BrowserScanResult {
    let currentCount: Int = lock.withLock {
      _scanCount += 1
      return _scanCount
    }
    let snapshot = DiscoveredBrowser(
      application: safariApp,
      profiles: preferences.discoveredProfiles,
      privateModeIsAvailable: false
    )
    if currentCount == 1 {
      let continuation = lock.withLock { () -> CheckedContinuation<Void, Never>? in
        firstScanStarted = true
        let cont = startContinuation
        startContinuation = nil
        return cont
      }
      continuation?.resume()
      _ = releaseSemaphore.wait(timeout: .now() + .seconds(5))
    }
    return BrowserScanResult(browsers: [snapshot])
  }

  func reconcile(discovered: [DiscoveredBrowser], with config: PickViaConfig) -> PickViaConfig {
    BrowserCatalog.reconcile(discovered: discovered, with: config)
  }
}

@MainActor
private final class AppModelTestSafariRouterStub: SafariProfileRouting, @unchecked Sendable {
  var result: Result<[SafariProfileMenuItem], Error>
  var ifRunningResult: Result<[SafariProfileMenuItem]?, Error>
  var ifRunningHook: (@MainActor () -> [SafariProfileMenuItem]?)?
  private(set) var refreshCallCount = 0
  private(set) var refreshIfRunningCallCount = 0

  init(
    result: Result<[SafariProfileMenuItem], Error>,
    ifRunningResult: Result<[SafariProfileMenuItem]?, Error> = .success(nil),
    ifRunningHook: (@MainActor () -> [SafariProfileMenuItem]?)? = nil
  ) {
    self.result = result
    self.ifRunningResult = ifRunningResult
    self.ifRunningHook = ifRunningHook
  }

  func refresh() async throws -> [SafariProfileMenuItem] {
    refreshCallCount += 1
    return try result.get()
  }

  func refreshIfRunning() async throws -> [SafariProfileMenuItem]? {
    refreshIfRunningCallCount += 1
    if let ifRunningHook {
      return ifRunningHook()
    }
    return try ifRunningResult.get()
  }

  func open(url: URL, applicationURL: URL, menuIdentifier: String) async throws -> Int32 { 1 }
}

@MainActor
private final class ShortcutMailChooserStub: ChooserPresenting {
  func captureChooserAnchor() -> ChooserAnchor? { nil }
  func present(
    request: RoutingRequest,
    applications: [RoutedApplication],
    targets: [RouteTarget],
    error: LaunchFailure?,
    onSelection: @escaping (RouteTarget.ID) -> Void,
    onCancel: @escaping () -> Void
  ) {}
  func dismiss() {}
  func expectRoutedApplicationActivation(at applicationURL: URL) {}
}

private struct ShortcutMailLauncherStub: RouteLaunching {
  func launch(
    url: URL,
    application: RoutedApplication,
    target: RouteTarget,
    discoveredChromiumProfile: RouteTarget?
  ) async throws {}
}
