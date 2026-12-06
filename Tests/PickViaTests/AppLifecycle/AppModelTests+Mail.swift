import Foundation
import XCTest

@testable import PickVia
@testable import PickViaCore

@MainActor
extension AppModelTests {
  func testDefaultHandlerStatusIncludesMailAndRetainsBrowserSummary() {
    let status = DefaultHandlerStatus(
      http: .isDefault,
      https: .isDefault,
      mailto: .notDefault
    )

    XCTAssertEqual(status.http, .isDefault)
    XCTAssertEqual(status.https, .isDefault)
    XCTAssertEqual(status.mailto, .notDefault)
    XCTAssertTrue(status.isDefaultBrowser)
    XCTAssertEqual(
      DefaultHandlerStatus.unknown,
      DefaultHandlerStatus(http: .unknown, https: .unknown, mailto: .unknown)
    )
  }

  func testLoadReconcilesMailWithoutChangingBrowserTargets() throws {
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.browserConfig),
      mailCatalog: .authoritative([AppModelTestFixtures.appleMailDiscovery])
    )

    try model.load()

    XCTAssertEqual(
      model.targets.filter { $0.routeKind == .web }.map(\.id),
      AppModelTestFixtures.browserConfig.targets.map(\.id)
    )
    XCTAssertEqual(model.mailTargets.map(\.id), ["mailto|com.apple.mail"])
    XCTAssertEqual(model.mailApplications.map(\.id), ["com.apple.mail"])
  }

  func testLoadReconcilesBrowserWithoutChangingMailTargets() throws {
    let browserReconciled = BrowserCatalog.reconcile(
      discovered: [AppModelTestFixtures.discoveredChrome],
      with: AppModelTestFixtures.mailConfig
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.mailConfig),
      catalog: AppModelTestBrowserCatalogStub(
        discovered: [AppModelTestFixtures.discoveredChrome],
        reconciled: browserReconciled
      ),
      mailCatalog: .nonAuthoritative
    )

    try model.load()

    XCTAssertFalse(model.browsers.isEmpty)
    XCTAssertEqual(model.mailTargets, AppModelTestFixtures.mailConfig.targets)
    XCTAssertEqual(
      model.mailApplications.map(\.id),
      AppModelTestFixtures.mailConfig.applications.map(\.id)
    )
  }

  func testNonAuthoritativeBrowserScanStillCommitsAuthoritativeMailSlice() throws {
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.browserConfig),
      catalog: AppModelTestBrowserCatalogStub(
        scanResult: BrowserScanResult(
          browsers: [],
          profileAccessIssues: [],
          isAuthoritative: false
        )
      ),
      mailCatalog: .authoritative([AppModelTestFixtures.appleMailDiscovery])
    )

    try model.load()

    XCTAssertEqual(
      model.targets.filter { $0.routeKind == .web },
      AppModelTestFixtures.browserConfig.targets
    )
    XCTAssertEqual(model.mailTargets.map(\.id), ["mailto|com.apple.mail"])
    XCTAssertEqual(
      model.errorMessage,
      "Browser discovery could not be completed. Existing targets were preserved."
    )
    XCTAssertNil(model.mailErrorMessage)
  }

  func testNonAuthoritativeMailScanStillCommitsAuthoritativeBrowserSlice() throws {
    let browserReconciled = BrowserCatalog.reconcile(
      discovered: [AppModelTestFixtures.discoveredChromeWithProfiles],
      with: AppModelTestFixtures.mailConfig
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.mailConfig),
      catalog: AppModelTestBrowserCatalogStub(
        discovered: [AppModelTestFixtures.discoveredChromeWithProfiles],
        reconciled: browserReconciled
      ),
      mailCatalog: .nonAuthoritative
    )

    try model.load()

    XCTAssertEqual(
      model.targets.filter { $0.routeKind == .web },
      browserReconciled.targets.filter { $0.routeKind == .web }
    )
    XCTAssertEqual(model.mailTargets, AppModelTestFixtures.mailConfig.targets)
    XCTAssertEqual(
      model.mailErrorMessage,
      "Mail application discovery could not be completed. Existing choices were preserved."
    )
  }

  func testBrowserStartupChangePersistsAuthoritativeMailWhileRuntimeUsesMailFallback() throws {
    let persisted = AppModelTestFixtures.webAndMailConfig
    let unavailableMail = AppModelTestFixtures.copy(
      AppModelTestFixtures.appleMail,
      mailIsAvailable: false
    )
    let runtimeFallback = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: AppModelTestFixtures.editableConfig.applications + [unavailableMail],
      targets: persisted.targets
    )
    let browserReconciled = BrowserCatalog.reconcile(
      discovered: [AppModelTestFixtures.discoveredChromeWithProfiles],
      with: persisted
    )
    let store = AppModelTestConfigStoreStub(config: persisted)
    let snapshot = MutableTargetSnapshot()
    let model = makeModel(
      store: store,
      catalog: AppModelTestBrowserCatalogStub(
        discovered: [AppModelTestFixtures.discoveredChromeWithProfiles],
        reconciled: browserReconciled
      ),
      mailCatalog: AppModelTestMailCatalogStub(
        scan: MailScanResult(applications: [], isAuthoritative: false),
        runtimeFallback: runtimeFallback
      ),
      targetSnapshot: snapshot
    )

    try model.load()

    let saved = try XCTUnwrap(store.saved.last)
    XCTAssertEqual(saved.mailApplications, persisted.mailApplications)
    XCTAssertEqual(
      saved.targets.filter { $0.routeKind == .mail },
      persisted.targets.filter { $0.routeKind == .mail }
    )
    XCTAssertEqual(
      saved.targets.filter { $0.routeKind == .web },
      browserReconciled.targets.filter { $0.routeKind == .web }
    )
    XCTAssertFalse(try XCTUnwrap(model.mailApplications.first).isAvailable(for: .mail))
    XCTAssertTrue(snapshot.availableSnapshot(for: .mail).targets.isEmpty)
  }

  func testBrowserTargetEditAfterMailFallbackPersistsAuthoritativeMailState() throws {
    let persisted = AppModelTestFixtures.webAndMailConfig
    let runtimeFallback = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: AppModelTestFixtures.editableConfig.applications + [
        AppModelTestFixtures.copy(AppModelTestFixtures.appleMail, mailIsAvailable: false)
      ],
      targets: persisted.targets
    )
    let store = AppModelTestConfigStoreStub(config: persisted)
    let snapshot = MutableTargetSnapshot()
    let model = makeModel(
      store: store,
      catalog: AppModelTestBrowserCatalogStub(
        scanResult: BrowserScanResult(
          browsers: [],
          profileAccessIssues: [],
          isAuthoritative: false
        )
      ),
      mailCatalog: AppModelTestMailCatalogStub(
        scan: MailScanResult(applications: [], isAuthoritative: false),
        runtimeFallback: runtimeFallback
      ),
      targetSnapshot: snapshot
    )
    try model.load()
    store.resetSaved()

    try model.renameTarget(id: "work", label: "Edited Work")

    let saved = try XCTUnwrap(store.saved.last)
    XCTAssertEqual(saved.mailApplications, persisted.mailApplications)
    XCTAssertEqual(
      saved.targets.filter { $0.routeKind == .mail },
      persisted.targets.filter { $0.routeKind == .mail }
    )
    XCTAssertEqual(
      saved.targets.first { $0.id == "work" }?.label,
      "Edited Work"
    )
    XCTAssertFalse(try XCTUnwrap(model.mailApplications.first).isAvailable(for: .mail))
    XCTAssertTrue(snapshot.availableSnapshot(for: .mail).targets.isEmpty)
  }

  func testAuthoritativeBrowserRescanAfterMailFallbackPersistsAuthoritativeMailState() throws {
    let persisted = AppModelTestFixtures.webAndMailConfig
    let runtimeFallback = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: AppModelTestFixtures.editableConfig.applications + [
        AppModelTestFixtures.copy(AppModelTestFixtures.appleMail, mailIsAvailable: false)
      ],
      targets: persisted.targets
    )
    let browserScan = BrowserScanResult(
      browsers: [AppModelTestFixtures.discoveredChromeWithProfiles],
      profileAccessIssues: [],
      isAuthoritative: true
    )
    let browserCatalog = AppModelTestBrowserCatalogStub(
      scanResult: BrowserScanResult(
        browsers: [],
        profileAccessIssues: [],
        isAuthoritative: false
      ),
      reconciler: { config in
        BrowserCatalog.reconcile(
          discovered: browserScan.browsers,
          with: config
        )
      }
    )
    let store = AppModelTestConfigStoreStub(config: persisted)
    let snapshot = MutableTargetSnapshot()
    let model = makeModel(
      store: store,
      catalog: browserCatalog,
      mailCatalog: AppModelTestMailCatalogStub(
        scan: MailScanResult(applications: [], isAuthoritative: false),
        runtimeFallback: runtimeFallback
      ),
      targetSnapshot: snapshot
    )
    try model.load()
    store.resetSaved()
    browserCatalog.setScanResult(browserScan)

    try model.rescan()

    let saved = try XCTUnwrap(store.saved.last)
    XCTAssertEqual(saved.mailApplications, persisted.mailApplications)
    XCTAssertEqual(
      saved.targets.filter { $0.routeKind == .mail },
      persisted.targets.filter { $0.routeKind == .mail }
    )
    XCTAssertFalse(try XCTUnwrap(model.mailApplications.first).isAvailable(for: .mail))
    XCTAssertTrue(snapshot.availableSnapshot(for: .mail).targets.isEmpty)
  }

  func testLoadAppliesMailRuntimeFallbackBeforeEitherDiscoveryPass() throws {
    let unavailableMail = AppModelTestFixtures.copy(
      AppModelTestFixtures.appleMail,
      mailIsAvailable: false
    )
    let fallback = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [AppModelTestFixtures.chrome, unavailableMail],
      targets: AppModelTestFixtures.webAndMailConfig.targets
    )
    let mailCatalog = AppModelTestMailCatalogStub(
      scan: MailScanResult(applications: [], isAuthoritative: false),
      runtimeFallback: fallback
    )
    let browserCatalog = AppModelTestBrowserCatalogStub(
      scanResult: BrowserScanResult(
        browsers: [],
        profileAccessIssues: [],
        isAuthoritative: false
      )
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig),
      catalog: browserCatalog,
      mailCatalog: mailCatalog
    )

    try model.load()

    XCTAssertEqual(mailCatalog.runtimeFallbackInputs, [AppModelTestFixtures.webAndMailConfig])
    XCTAssertEqual(browserCatalog.reconcileInputs, [])
    XCTAssertEqual(model.config, fallback)
    XCTAssertFalse(try XCTUnwrap(model.mailApplications.first).isAvailable(for: .mail))
  }

  func testRescanMailApplicationsDoesNotRescanOrChangeBrowserState() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig)
    let browserCatalog = AppModelTestBrowserCatalogStub(
      scanResult: BrowserScanResult(
        browsers: [],
        profileAccessIssues: [],
        isAuthoritative: false
      )
    )
    let mailCatalog = AppModelTestMailCatalogStub.authoritative([AppModelTestFixtures.appleMailDiscovery])
    let model = makeModel(
      store: store,
      catalog: browserCatalog,
      mailCatalog: mailCatalog
    )
    try model.load()
    browserCatalog.resetScanCalls()
    mailCatalog.setScan(
      MailScanResult(
        applications: [AppModelTestFixtures.outlookDiscovery],
        isAuthoritative: true
      )
    )

    try model.rescanMailApplications()

    XCTAssertEqual(browserCatalog.scanResultCallCount, 0)
    XCTAssertEqual(mailCatalog.scanResultCallCount, 2)
    XCTAssertEqual(
      model.targets.filter { $0.routeKind == .web },
      AppModelTestFixtures.webAndMailConfig.targets.filter { $0.routeKind == .web }
    )
    XCTAssertEqual(
      Set(model.mailTargets.map(\.id)),
      Set(["mailto|com.apple.mail", "mailto|com.microsoft.Outlook"])
    )
  }

  func testMailRescanPreservesBrowserMetadataForDualCapabilityApplication() throws {
    let originalApplication = RoutedApplication(
      id: AppModelTestFixtures.chrome.id,
      displayName: AppModelTestFixtures.chrome.displayName,
      bundleIdentifier: AppModelTestFixtures.chrome.bundleIdentifier,
      capabilities: [
        .browser(family: .chromium, isAvailable: true),
        .mail(isAvailable: true),
      ],
      applicationURL: AppModelTestFixtures.chrome.applicationURL,
      browserExecutableURL: AppModelTestFixtures.chrome.browserExecutableURL
    )
    let mailTarget = RouteTarget(
      id: RouteTarget.mailID(bundleIdentifier: originalApplication.bundleIdentifier),
      applicationID: originalApplication.id,
      label: "Chrome Mail",
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available,
      capability: .mail
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [originalApplication],
      targets: AppModelTestFixtures.editableConfig.targets + [mailTarget]
    )
    let mailCatalog = AppModelTestMailCatalogStub.nonAuthoritative
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: config),
      catalog: AppModelTestBrowserCatalogStub(
        scanResult: BrowserScanResult(
          browsers: [],
          profileAccessIssues: [],
          isAuthoritative: false
        )
      ),
      mailCatalog: mailCatalog
    )
    try model.load()
    let browserBefore = try XCTUnwrap(model.browsers.first)
    let webTargetsBefore = model.targets.filter { $0.routeKind == .web }
    mailCatalog.setScan(
      MailScanResult(
        applications: [
          DiscoveredMailApplication(
            bundleIdentifier: originalApplication.bundleIdentifier,
            displayName: "Mail Discovery Alias",
            applicationURL: URL(fileURLWithPath: "/Applications/Mail Discovery Alias.app")
          )
        ],
        isAuthoritative: true
      )
    )

    try model.rescanMailApplications()

    XCTAssertEqual(try XCTUnwrap(model.browsers.first), browserBefore)
    XCTAssertEqual(
      model.targets.filter { $0.routeKind == .web },
      webTargetsBefore
    )
  }

  func testMailRescanFailurePreservesConfigurationAndShowsMailError() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig)
    let model = makeModel(store: store, mailCatalog: .nonAuthoritative)
    try model.load()
    let before = model.config

    try model.rescanMailApplications()

    XCTAssertEqual(model.config, before)
    XCTAssertEqual(
      model.mailErrorMessage,
      "Mail application discovery could not be completed. Existing choices were preserved."
    )
  }

  func testChooserMailSettingsRescanDefersRefreshUntilSettingsClose() throws {
    let routing = AppModelTestRoutingSpy()
    let mailCatalog = AppModelTestMailCatalogStub.authoritative([AppModelTestFixtures.appleMailDiscovery])
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig),
      catalog: AppModelTestBrowserCatalogStub(
        scanResult: BrowserScanResult(
          browsers: [],
          profileAccessIssues: [],
          isAuthoritative: false
        )
      ),
      mailCatalog: mailCatalog,
      routing: routing
    )
    try model.load()
    mailCatalog.setScan(
      MailScanResult(
        applications: [AppModelTestFixtures.appleMailDiscovery, AppModelTestFixtures.outlookDiscovery],
        isAuthoritative: true
      )
    )
    let navigation = SettingsNavigation()
    let settingsHandler = AppComposition.makeChooserSettingsHandler(
      navigation: navigation,
      openSettings: {},
      chooserSettingsDidOpen: { model.chooserSettingsDidOpen(for: $0) }
    )
    let chooser = ChooserPanelController(openSettings: settingsHandler)

    chooser.showSettings(for: .mail)
    try model.rescanMailApplications()

    XCTAssertEqual(navigation.destination, .mail)
    XCTAssertEqual(routing.refreshCallCount, 0)

    model.settingsDidClose()

    XCTAssertEqual(routing.refreshCallCount, 1)
  }

  func testWebChooserSettingsDefersMailRescanRefreshUntilSettingsClose() throws {
    let routing = AppModelTestRoutingSpy()
    let mailCatalog = AppModelTestMailCatalogStub.authoritative([AppModelTestFixtures.appleMailDiscovery])
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig),
      catalog: AppModelTestBrowserCatalogStub(
        scanResult: BrowserScanResult(
          browsers: [],
          profileAccessIssues: [],
          isAuthoritative: false
        )
      ),
      mailCatalog: mailCatalog,
      routing: routing
    )
    try model.load()
    mailCatalog.setScan(
      MailScanResult(
        applications: [AppModelTestFixtures.appleMailDiscovery, AppModelTestFixtures.outlookDiscovery],
        isAuthoritative: true
      )
    )
    let navigation = SettingsNavigation()
    let settingsHandler = AppComposition.makeChooserSettingsHandler(
      navigation: navigation,
      openSettings: {},
      chooserSettingsDidOpen: { model.chooserSettingsDidOpen(for: $0) }
    )
    let chooser = ChooserPanelController(openSettings: settingsHandler)

    chooser.showSettings(for: .web)
    try model.rescanMailApplications()

    XCTAssertEqual(navigation.destination, .browsers)
    XCTAssertEqual(routing.refreshCallCount, 0)

    model.settingsDidClose()

    XCTAssertEqual(routing.refreshCallCount, 1)
  }

  func testMailChooserSettingsDefersBrowserRescanRefreshUntilSettingsClose() throws {
    let routing = AppModelTestRoutingSpy()
    let browserCatalog = AppModelTestBrowserCatalogStub(
      discovered: [AppModelTestFixtures.discoveredChrome],
      reconciled: AppModelTestFixtures.webAndMailConfig
    )
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig),
      catalog: browserCatalog,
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

    chooser.showSettings(for: .mail)
    try model.rescan()

    XCTAssertEqual(navigation.destination, .mail)
    XCTAssertEqual(routing.refreshCallCount, 0)

    model.settingsDidClose()

    XCTAssertEqual(routing.refreshCallCount, 1)
  }

  func testMailRescanOutsideContextualSettingsRefreshesImmediately() throws {
    let routing = AppModelTestRoutingSpy()
    let mailCatalog = AppModelTestMailCatalogStub.authoritative([AppModelTestFixtures.appleMailDiscovery])
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig),
      mailCatalog: mailCatalog,
      routing: routing
    )
    try model.load()
    mailCatalog.setScan(
      MailScanResult(
        applications: [AppModelTestFixtures.appleMailDiscovery, AppModelTestFixtures.outlookDiscovery],
        isAuthoritative: true
      )
    )

    try model.rescanMailApplications()

    XCTAssertEqual(routing.refreshCallCount, 1)
  }

  func testConfirmedBrowserDefaultAdvancesNewUserToMailReview() async throws {
    let incomplete = DefaultHandlerStatus(
      http: .notDefault,
      https: .notDefault,
      mailto: .notDefault
    )
    let confirmed = DefaultHandlerStatus(
      http: .isDefault,
      https: .isDefault,
      mailto: .notDefault
    )
    let defaults = AppModelTestDefaultBrowserSpy(
      statuses: [incomplete, confirmed]
    )
    let preferences = AppModelTestPreferencesStub(integers: [
      "onboardingVersion": 2,
      "onboardingStep": 3,
    ])
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      preferences: preferences,
      defaultBrowser: defaults
    )
    try model.load()

    await model.requestDefaultBrowser()

    XCTAssertEqual(defaults.requestedSchemes, ["http", "https"])
    XCTAssertEqual(model.onboardingStep, 4)
    XCTAssertFalse(model.isOnboardingComplete)
  }

  func testBrowserRegistrationDespiteReportedErrorDefaultAdvancesNewUserToMailReview() async throws {
    let incomplete = DefaultHandlerStatus(
      http: .notDefault,
      https: .notDefault,
      mailto: .notDefault
    )
    let confirmed = DefaultHandlerStatus(
      http: .isDefault,
      https: .isDefault,
      mailto: .notDefault
    )
    let defaults = AppModelTestDefaultBrowserSpy(
      statuses: [incomplete, confirmed], requestError: AppModelTestTestError.declined
    )
    let preferences = AppModelTestPreferencesStub(integers: [
      "onboardingVersion": 2,
      "onboardingStep": 3,
    ])
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      preferences: preferences,
      defaultBrowser: defaults
    )
    try model.load()

    await model.requestDefaultBrowser()

    XCTAssertEqual(defaults.requestedSchemes, ["http", "https"])
    XCTAssertEqual(model.onboardingStep, 4)
    XCTAssertFalse(model.isOnboardingComplete)
  }

  func testContinueMailReviewRequiresEnabledAvailableMailTarget() throws {
    let preferences = AppModelTestPreferencesStub(integers: [
      "onboardingVersion": 2,
      "onboardingStep": 4,
    ])
    let model = makeModel(
      store: AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig),
      catalog: AppModelTestBrowserCatalogStub(reconciled: AppModelTestFixtures.webAndMailConfig),
      mailCatalog: .authoritative([AppModelTestFixtures.appleMailDiscovery]),
      preferences: preferences,
      defaultBrowser: AppModelTestDefaultBrowserSpy(
        status: .init(http: .isDefault, https: .isDefault)
      )
    )
    try model.load()

    model.continueMailReview()

    XCTAssertEqual(model.onboardingStep, 5)
  }

  func testContinueMailReviewDoesNothingWithoutEnabledAvailableMailTarget() throws {
    let disabledTarget = RouteTarget(
      id: AppModelTestFixtures.appleMailTarget.id,
      applicationID: AppModelTestFixtures.appleMailTarget.applicationID,
      label: AppModelTestFixtures.appleMailTarget.label,
      isEnabled: false,
      sortOrder: AppModelTestFixtures.appleMailTarget.sortOrder,
      origin: AppModelTestFixtures.appleMailTarget.origin,
      availability: .available,
      capability: .mail
    )
    let unavailableTarget = RouteTarget(
      id: AppModelTestFixtures.appleMailTarget.id,
      applicationID: AppModelTestFixtures.appleMailTarget.applicationID,
      label: AppModelTestFixtures.appleMailTarget.label,
      isEnabled: true,
      sortOrder: AppModelTestFixtures.appleMailTarget.sortOrder,
      origin: AppModelTestFixtures.appleMailTarget.origin,
      availability: .unavailable,
      capability: .mail
    )
    let invalidConfigs = [
      AppModelTestFixtures.config,
      PickViaConfig(
        schemaVersion: PickViaConfig.currentSchemaVersion,
        applications: AppModelTestFixtures.webAndMailConfig.applications,
        targets: AppModelTestFixtures.config.targets + [disabledTarget]
      ),
      PickViaConfig(
        schemaVersion: PickViaConfig.currentSchemaVersion,
        applications: AppModelTestFixtures.webAndMailConfig.applications,
        targets: AppModelTestFixtures.config.targets + [unavailableTarget]
      ),
    ]

    for config in invalidConfigs {
      let model = makeModel(
        store: AppModelTestConfigStoreStub(config: config),
        catalog: AppModelTestBrowserCatalogStub(reconciled: config),
        mailCatalog: AppModelTestMailCatalogStub(
          scan: .init(applications: [], isAuthoritative: false),
          runtimeFallback: config
        ),
        preferences: AppModelTestPreferencesStub(integers: [
          "onboardingVersion": 2,
          "onboardingStep": 4,
        ]),
        defaultBrowser: AppModelTestDefaultBrowserSpy(
          status: .init(http: .isDefault, https: .isDefault)
        )
      )
      try model.load()

      model.continueMailReview()

      XCTAssertEqual(model.onboardingStep, 4)
    }
  }

  func testSkipMailSetupFromReviewCompletesWithoutDefaultRequest() throws {
    let defaults = AppModelTestDefaultBrowserSpy(
      status: .init(http: .isDefault, https: .isDefault, mailto: .notDefault)
    )
    let model = makeModel(
      preferences: AppModelTestPreferencesStub(integers: [
        "onboardingVersion": 2,
        "onboardingStep": 4,
      ]),
      defaultBrowser: defaults
    )
    try model.load()

    model.skipMailSetup()

    XCTAssertEqual(model.onboardingStep, 6)
    XCTAssertTrue(model.isOnboardingComplete)
    XCTAssertTrue(defaults.requestedSchemes.isEmpty)
  }

  func testSkipMailSetupFromDefaultStepClearsMailErrorAndCompletes() async throws {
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
    XCTAssertNotNil(model.mailErrorMessage)

    model.skipMailSetup()

    XCTAssertEqual(model.onboardingStep, 6)
    XCTAssertTrue(model.isOnboardingComplete)
    XCTAssertNil(model.mailErrorMessage)
    XCTAssertEqual(defaults.requestedSchemes, ["mailto"])
  }

  func testSkipMailSetupOutsideMailStepsDoesNothing() throws {
    let defaults = AppModelTestDefaultBrowserSpy(
      status: .init(http: .isDefault, https: .isDefault, mailto: .notDefault)
    )
    let model = makeModel(
      preferences: AppModelTestPreferencesStub(integers: [
        "onboardingVersion": 2,
        "onboardingStep": 3,
      ]),
      defaultBrowser: defaults
    )
    try model.load()

    model.skipMailSetup()

    XCTAssertEqual(model.onboardingStep, 3)
    XCTAssertTrue(defaults.requestedSchemes.isEmpty)
  }

  func testCompletedVersionTwoUserRemainsCompleteAfterMailDefaultChanges() throws {
    let initial = DefaultHandlerStatus(
      http: .isDefault,
      https: .isDefault,
      mailto: .isDefault
    )
    let changed = DefaultHandlerStatus(
      http: .isDefault,
      https: .isDefault,
      mailto: .notDefault
    )
    let model = makeModel(
      preferences: AppModelTestPreferencesStub(integers: [
        "onboardingVersion": 2,
        "onboardingStep": 6,
      ]),
      defaultBrowser: AppModelTestDefaultBrowserSpy(statuses: [initial, changed])
    )
    try model.load()

    model.refreshDefaultStatus()

    XCTAssertEqual(model.defaultStatus.mailto, .notDefault)
    XCTAssertEqual(model.onboardingStep, 6)
    XCTAssertTrue(model.isOnboardingComplete)
  }

  func testMailTargetCanBeRenamedAndEnabledWithoutLosingCapability() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig)
    let snapshot = MutableTargetSnapshot()
    let model = makeModel(
      store: store,
      mailCatalog: .nonAuthoritative,
      targetSnapshot: snapshot
    )
    try model.load()

    try model.setMailTargetEnabled(id: AppModelTestFixtures.appleMailTarget.id, isEnabled: false)
    XCTAssertTrue(snapshot.availableSnapshot(for: .mail).targets.isEmpty)
    try model.setMailTargetEnabled(id: AppModelTestFixtures.appleMailTarget.id, isEnabled: true)
    try model.renameTarget(id: AppModelTestFixtures.appleMailTarget.id, label: "Personal Mail")

    let edited = try XCTUnwrap(
      model.mailTargets.first { $0.id == AppModelTestFixtures.appleMailTarget.id }
    )
    XCTAssertTrue(edited.isEnabled)
    XCTAssertEqual(edited.label, "Personal Mail")
    XCTAssertEqual(edited.capability, .mail)
    XCTAssertEqual(
      snapshot.availableSnapshot(for: .mail).targets.first {
        $0.id == AppModelTestFixtures.appleMailTarget.id
      },
      edited
    )
    XCTAssertNil(model.mailErrorMessage)
    XCTAssertEqual(store.saved.last, model.config)
  }

  func testMailEditingRejectsWebTargetsAndBrowserEditingRejectsMailTargets() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig)
    let model = makeModel(store: store, mailCatalog: .nonAuthoritative)
    try model.load()
    let before = model.config

    XCTAssertThrowsError(
      try model.setMailTargetEnabled(id: AppModelTestFixtures.browserConfig.targets[0].id, isEnabled: false)
    )
    XCTAssertThrowsError(
      try model.setTargetMode(id: AppModelTestFixtures.appleMailTarget.id, mode: .private)
    )
    XCTAssertThrowsError(
      try model.setTargetProfile(
        id: AppModelTestFixtures.appleMailTarget.id,
        profileIdentifier: nil
      )
    )

    XCTAssertEqual(model.config, before)
  }

  func testMoveMailTargetsReordersOnlyMailAndPreservesWebSortOrders() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndTwoMailConfig)
    let model = makeModel(store: store, mailCatalog: .nonAuthoritative)
    try model.load()
    let webSortOrders = Dictionary(
      uniqueKeysWithValues: model.targets
        .filter { $0.routeKind == .web }
        .map { ($0.id, $0.sortOrder) }
    )

    try model.moveMailTargets(fromOffsets: IndexSet(integer: 0), toOffset: 2)

    XCTAssertEqual(
      model.mailTargets.map(\.id),
      [AppModelTestFixtures.outlookTarget.id, AppModelTestFixtures.appleMailTarget.id]
    )
    XCTAssertEqual(model.mailTargets.map(\.sortOrder), [0, 1])
    XCTAssertEqual(
      Dictionary(
        uniqueKeysWithValues: model.targets
          .filter { $0.routeKind == .web }
          .map { ($0.id, $0.sortOrder) }
      ),
      webSortOrders
    )
    XCTAssertEqual(store.saved.last, model.config)
  }

  func testMailEditSaveFailureLeavesModelAndPublishedSnapshotUnchanged() throws {
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig)
    let snapshot = MutableTargetSnapshot()
    let model = makeModel(
      store: store,
      mailCatalog: .nonAuthoritative,
      targetSnapshot: snapshot
    )
    try model.load()
    let before = model.config
    let publishedBefore = snapshot.availableSnapshot(for: .web)
    store.saveError = AppModelTestTestError.denied

    XCTAssertThrowsError(
      try model.setMailTargetEnabled(id: AppModelTestFixtures.appleMailTarget.id, isEnabled: false)
    )

    XCTAssertEqual(model.config, before)
    XCTAssertEqual(snapshot.availableSnapshot(for: .web), publishedBefore)
  }

}
