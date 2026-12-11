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
