import AppKit
import Foundation
import Observation
import XCTest

@testable import PickViaRuntime
@testable import PickViaSettingsUI
@testable import PickViaCore

@MainActor
final class PermissionGuideTests: XCTestCase {
  func testTargetedProfileReadsPreserveBrowserAddedByAnotherProcess() async throws {
    let chrome = AppModelTestFixtures.chrome
    let firefox = AppModelTestFixtures.firefox
    for status in [ProfileMetadataStatus.notRequested, .accessDenied] {
      let initial = DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: status)
      let catalog = MutableBrowserCatalogStub(discovered: [initial])
      let store = AppModelTestConfigStoreStub(config: .initial)
      let model = makeGuideModel(store: store, catalog: catalog)
      model.load()
      store.config = BrowserCatalog.reconcile(discovered: [
        initial, DiscoveredBrowser(application: firefox, profiles: [], metadataStatus: .notRequested)
      ], with: store.config)
      let saved = store.config.targets.filter { $0.applicationID == firefox.id }
      XCTAssertFalse(saved.isEmpty)
      model.reloadPersistedConfigFromHelper()
      store.resetSaved()
      catalog.discovered = [DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .loaded)]
      if status == .notRequested {
        try await model.findProfiles(for: chrome.id)
      } else {
        _ = try XCTUnwrap(model.permissionGuide.recoverFilesAndFolders([chrome.id], catalog.discovered))
      }
      XCTAssertEqual(model.metadataStatus(for: chrome.id), .loaded)
      let committed = try XCTUnwrap(store.saved.last)
      XCTAssertTrue(committed.browsers.contains { $0.id == firefox.id && $0.isAvailable(for: .web) })
      XCTAssertEqual(committed.targets.filter { $0.applicationID == firefox.id }, saved)
    }
  }

  func testReloadImportsProfileStatusForBrowsersInstalledAfterStartup() {
    let chrome = AppModelTestFixtures.chrome
    let firefox = AppModelTestFixtures.firefox
    let store = AppModelTestConfigStoreStub(config: .initial)
    let catalog = MutableBrowserCatalogStub(discovered: [])
    let prefs = AppModelTestPreferencesStub()
    let model = makeGuideModel(store: store, catalog: catalog, preferences: prefs)
    model.load()
    catalog.resetScanCounts()

    prefs.set(true, forKey: PreferenceKey.profileDiscoveryKey(for: chrome.id))
    catalog.discovered = [
      DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .accessDenied),
      DiscoveredBrowser(application: firefox, profiles: [], metadataStatus: .notRequested),
    ]
    store.config = BrowserCatalog.reconcile(discovered: catalog.discovered, with: store.config)
    model.reloadPersistedConfigFromHelper()

    XCTAssertTrue(model.needsProfileAccessPermission)
    XCTAssertEqual(model.accessDeniedBrowsers.map(\.id), [chrome.id])
    XCTAssertEqual(model.metadataStatus(for: firefox.id), .notRequested)
    XCTAssertEqual(catalog.scanResultCallCount, 0)
  }

  func testReloadRecognizesFirstDenialOnlyForNewlyRequestedBrowser() {
    let chrome = AppModelTestFixtures.chrome
    let firefox = AppModelTestFixtures.firefox
    let catalog = MutableBrowserCatalogStub(discovered: [chrome, firefox].map {
      DiscoveredBrowser(application: $0, profiles: [], metadataStatus: .notRequested)
    })
    let prefs = AppModelTestPreferencesStub()
    let model = makeGuideModel(config: .initial, catalog: catalog, preferences: prefs)
    model.load()
    catalog.resetScanCounts()
    prefs.set(true, forKey: PreferenceKey.profileDiscoveryKey(for: chrome.id))
    catalog.discovered = [DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .accessDenied)]
    model.reloadPersistedConfigFromHelper()
    XCTAssertEqual(catalog.targetedScanBundleIdentifiers, [chrome.id])
    XCTAssertTrue(model.needsProfileAccessPermission)
    XCTAssertEqual(model.metadataStatus(for: firefox.id), .notRequested)
  }

  #if !PICKVIA_E2E_AUTOMATION
  func testReusedGuideUpdatesPlaybackLabelsAfterLanguageChange() throws {
    let defaults = UserDefaults.standard
    let previous = defaults.object(forKey: L10n.preferenceKey)
    defer {
      defaults.set(previous, forKey: L10n.preferenceKey)
      L10n.invalidateCache()
    }
    defaults.set("en", forKey: L10n.preferenceKey)
    L10n.invalidateCache()
    let coordinator = PermissionGuideCoordinator(requestSafariAccessibilityPrompt: {})
    defer { coordinator.dismiss() }
    coordinator.presentSafariAccessibility(isAlreadyGranted: false)
    coordinator.continueFromExplanation(era: .systemAndAppProtectionOverride)
    let view = PermissionGuideContentView(
      coordinator: coordinator, usesLiquidGlass: false, reducesMotion: true,
      controlPermissionEra: .systemAndAppProtectionOverride)
    view.stopAnimations()
    defaults.set("fr", forKey: L10n.preferenceKey)
    L10n.invalidateCache()
    view.resetSteps()
    view.update(coordinator: coordinator, usesLiquidGlass: false, reducesMotion: true)
    try XCTUnwrap(guideButton(view, "step-2")).performClick(nil)
    XCTAssertEqual(guideButton(view, "resume-auto")?.title, L10n.tr("Resume autoplay"))
    XCTAssertEqual(guideButton(view, "replay")?.toolTip, L10n.tr("Replay"))
  }

  func testSafariFailureAppearsInSelectedLanguage() async {
    let defaults = UserDefaults.standard
    let previous = defaults.object(forKey: L10n.preferenceKey)
    defaults.set("fr", forKey: L10n.preferenceKey)
    L10n.invalidateCache()
    defer {
      defaults.set(previous, forKey: L10n.preferenceKey)
      L10n.invalidateCache()
    }
    let coordinator = PermissionGuideCoordinator(requestSafariAccessibilityPrompt: {})
    defer { coordinator.dismiss() }
    coordinator.presentSafariAccessibility(isAlreadyGranted: false)
    coordinator.continueFromExplanation()
    let message = "Safari took too long to start. Open Safari and try again."
    coordinator.hasSafariAccessibility = { true }
    coordinator.recoverSafariProfiles = { .failed(message) }
    await coordinator.checkNowAsync()
    let view = PermissionGuideContentView(
      coordinator: coordinator, usesLiquidGlass: false, reducesMotion: true,
      controlPermissionEra: .accessibility)
    XCTAssertNotEqual(L10n.tr(message), message)
    XCTAssertTrue(guideSubviews(view, NSTextField.self).contains { $0.stringValue == L10n.tr(message) })
  }
  #endif

  func testFirstProfileReadOnlyVisitsSelectedBrowserAndRetainsBrowserLevelRoutingOnDenial() async throws {
    let chrome = AppModelTestFixtures.chrome
    let firefox = AppModelTestFixtures.firefox
    let catalog = MutableBrowserCatalogStub(discovered: [chrome, firefox].map {
      DiscoveredBrowser(application: $0, profiles: [], metadataStatus: .notRequested)
    })
    let prefs = AppModelTestPreferencesStub()
    var opened: [URL] = []
    let model = makeGuideModel(config: .initial, catalog: catalog, preferences: prefs, openedURLs: { opened.append($0) })
    model.loadForFastLaunch()
    XCTAssertTrue(model.canContinueOnboardingReview)
    XCTAssertTrue(model.accessDeniedBrowsers.isEmpty)
    XCTAssertNil(prefs.bool(forKey: PreferenceKey.profileDiscoveryKey(for: chrome.id)))
    catalog.resetScanCounts()
    catalog.discovered = [DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .accessDenied)]
    try await model.findProfiles(for: chrome.id)
    XCTAssertEqual(catalog.targetedScanBundleIdentifiers, [chrome.id])
    XCTAssertEqual(catalog.scanResultCallCount, 0)
    XCTAssertEqual(prefs.bool(forKey: PreferenceKey.profileDiscoveryKey(for: chrome.id)), true)
    XCTAssertNil(prefs.bool(forKey: PreferenceKey.profileDiscoveryKey(for: firefox.id)))
    XCTAssertEqual(model.metadataStatus(for: firefox.id), .notRequested)
    XCTAssertEqual(model.accessDeniedBrowsers.map(\.id), [chrome.id])
    XCTAssertTrue(model.canContinueOnboardingReview)
    XCTAssertTrue(opened.isEmpty)
    XCTAssertNil(model.permissionGuide.session)
  }

  func testProfileDiscoveryReportsWhatChangedWithoutReplacingTheOrdinaryChoice() async throws {
    let chrome = AppModelTestFixtures.chrome
    let personal = DiscoveredProfile(identifier: "Default", displayName: "Personal", directoryURL: nil, isDefault: true)
    let work = DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil)
    for (profiles, status, summary) in [
      ([], ProfileMetadataStatus.metadataAbsent, L10n.tr("No profiles found")),
      ([], .loaded, L10n.tr("No profiles found")),
      ([personal], .loaded, L10n.tr("Using the default profile")),
      ([work], .loaded, L10n.tr("1 profile found")),
      ([personal, work], .loaded, L10n.tr("{0} profiles found", "2")),
    ] {
      let catalog = MutableBrowserCatalogStub(discovered: [
        DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .notRequested)
      ])
      let model = makeGuideModel(config: .initial, catalog: catalog)
      model.load()
      XCTAssertNil(model.profileDiscoverySummary(for: chrome.id))
      let normal = try XCTUnwrap(model.targets.first { $0.mode == .normal })
      catalog.discovered = [DiscoveredBrowser(application: chrome, profiles: profiles, metadataStatus: status)]
      try await model.findProfiles(for: chrome.id)
      XCTAssertEqual(model.profileDiscoverySummary(for: chrome.id), summary)
      XCTAssertEqual(model.targets.first?.id, normal.id)
      XCTAssertTrue(model.targets.first?.isEnabled == true)
    }
  }

  func testPreviouslyDetectedProfileKeepsDiscoveryWithoutOptingOtherBrowsersIn() {
    let chrome = AppModelTestFixtures.chrome
    let firefox = AppModelTestFixtures.firefox
    let prefs = AppModelTestPreferencesStub(integers: [PreferenceKey.onboardingVersion: Onboarding.currentVersion])
    let config = PickViaConfig(schemaVersion: PickViaConfig.currentSchemaVersion, applications: [chrome, firefox],
      targets: [
        AppModelTestcapabilityTarget(browser: chrome, profileIdentifier: "Profile 1", mode: .normal),
        AppModelTestcapabilityTarget(browser: firefox, profileIdentifier: nil, mode: .normal),
      ])
    let model = makeGuideModel(config: config, catalog: MutableBrowserCatalogStub(discovered: []), preferences: prefs)
    model.loadForFastLaunch()
    model.ensureStartupDiscoveryCompleted()
    XCTAssertEqual(prefs.bool(forKey: PreferenceKey.profileDiscoveryKey(for: chrome.id)), true)
    XCTAssertNil(prefs.bool(forKey: PreferenceKey.profileDiscoveryKey(for: firefox.id)))
  }

  func testFilesAndFoldersOnlyRequiresRequestedBrowserAndOffersOthers() async throws {
    let chrome = AppModelTestFixtures.chrome
    let edge = browserApplication(id: "com.microsoft.edgemac", name: "Microsoft Edge")
    let catalog = MutableBrowserCatalogStub(
      discovered: [
        DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .accessDenied),
        DiscoveredBrowser(application: edge, profiles: [], metadataStatus: .accessDenied),
      ]
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome, edge],
      targets: [
        profileTarget(id: "chrome-work", browser: chrome, profileID: "Profile 1"),
        profileTarget(id: "edge-work", browser: edge, profileID: "Profile 1"),
      ]
    )
    let presenter = PermissionGuidePresenterSpy()
    var openedURLs: [URL] = []
    let gate = ControlledPollGate()
    let model = makeGuideModel(
      config: config,
      catalog: catalog,
      presenter: presenter,
      openedURLs: { openedURLs.append($0) },
      gate: gate
    )
    model.load()

    model.openFilesAndFoldersSettings(for: edge.id)
    defer { model.permissionGuide.dismiss() }

    XCTAssertEqual(
      openedURLs,
      [URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!]
    )
    XCTAssertEqual(presenter.showCount, 1)
    let session = try XCTUnwrap(model.permissionGuide.session)
    XCTAssertEqual(session.kind, .filesAndFolders)
    XCTAssertEqual(session.phase, .waiting)
    XCTAssertEqual(session.items.map(\.id), [edge.id])
    let view = PermissionGuideContentView(
      coordinator: model.permissionGuide, usesLiquidGlass: false, reducesMotion: true,
      controlPermissionEra: .systemAndAppProtectionOverride)
    view.isSettingsFrontmost = true
    try XCTUnwrap(guideButton(view, "next")).performClick(nil)
    let texts = guideSubviews(view, NSTextField.self).map(\.stringValue).joined()
    XCTAssertTrue(texts.contains(L10n.tr("Turn on {0}.", edge.displayName)))
    XCTAssertTrue(texts.contains(L10n.tr("Click {0} when you’re finished.", L10n.systemLabel("Done"))))
    XCTAssertTrue(texts.contains(L10n.tr("Want to use profiles from other browsers? You can turn those on here too.")))
    await gate.waitForWaiters(count: 1)
    catalog.resetScanCounts()
    catalog.discovered = [DiscoveredBrowser(application: edge, profiles: [], metadataStatus: .loaded)]
    await gate.advanceNext()
    try await waitUntil { model.permissionGuide.session?.phase == .completed }
    XCTAssertEqual(catalog.targetedScanBundleIdentifiers, [edge.id])
    XCTAssertEqual(catalog.scanResultCallCount, 0)
    XCTAssertEqual(model.accessDeniedBrowsers.map(\.id), [chrome.id])
  }

  func testMissingFilesOrBrowserNeverConfirmAccess() async throws {
    let chrome = AppModelTestFixtures.chrome
    for status in [ProfileMetadataStatus.metadataAbsent, nil] {
      let catalog = MutableBrowserCatalogStub(discovered: [
        DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .accessDenied)
      ])
      let gate = ControlledPollGate()
      let model = makeGuideModel(config: .initial, catalog: catalog, gate: gate)
      model.load()
      model.openFilesAndFoldersSettings(for: chrome.id)
      defer { model.permissionGuide.dismiss() }
      await gate.waitForWaiters(count: 1)
      catalog.discovered = status.map { [DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: $0)] } ?? []
      await gate.advanceNext()
      try await waitUntil { model.permissionGuide.session?.phase == .completed }
      XCTAssertEqual(model.permissionGuide.session?.items.first?.status, .metadataUnreadable)
    }
  }

  func testFilesAndFoldersEmptyDeniedBrowsersOpensSettingsWithoutHUD() throws {
    let catalog = MutableBrowserCatalogStub(
      discovered: [AppModelTestFixtures.discoveredChrome]
    )
    let presenter = PermissionGuidePresenterSpy()
    var openedURLs: [URL] = []
    let model = makeGuideModel(
      config: AppModelTestFixtures.editableConfig,
      catalog: catalog,
      presenter: presenter,
      openedURLs: { openedURLs.append($0) }
    )
    model.load()

    model.openFilesAndFoldersSettings()

    XCTAssertEqual(
      openedURLs,
      [URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!]
    )
    XCTAssertEqual(presenter.showCount, 0)
    XCTAssertNil(model.permissionGuide.session)
  }

  func testFilesAndFoldersPollingAccumulatesPartialRecoveryWithoutWritingUnchangedState() async throws {
    try await runFilesAndFoldersPollingTest(autoClean: true)
    try await runFilesAndFoldersPollingTest(autoClean: false)
  }

  private func runFilesAndFoldersPollingTest(autoClean: Bool) async throws {
    let chrome = AppModelTestFixtures.chrome
    let edge = browserApplication(id: "com.microsoft.edgemac", name: "Microsoft Edge")
    let initialChromeWork = profileTarget(id: "chrome-work", browser: chrome, profileID: "Profile 1")
    let missingChromeOld = profileTarget(id: "chrome-old", browser: chrome, profileID: "Profile 9")
    let initialEdgeWork = profileTarget(id: "edge-work", browser: edge, profileID: "Profile 1")
    let missingEdgeOld = profileTarget(id: "edge-old", browser: edge, profileID: "Profile 9")

    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome, edge],
      targets: [initialChromeWork, missingChromeOld, initialEdgeWork, missingEdgeOld]
    )
    let catalog = MutableBrowserCatalogStub(
      discovered: [
        DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .accessDenied),
        DiscoveredBrowser(application: edge, profiles: [], metadataStatus: .accessDenied),
      ]
    )
    let store = AppModelTestConfigStoreStub(config: config)
    let prefs = AppModelTestPreferencesStub()
    prefs.set(autoClean, forKey: PreferenceKey.autoRescanAndClean)
    let presenter = PermissionGuidePresenterSpy()
    let gate = ControlledPollGate()
    let model = makeGuideModel(
      store: store,
      catalog: catalog,
      preferences: prefs,
      presenter: presenter,
      gate: gate
    )
    model.load()

    model.openFilesAndFoldersSettings()
    defer { model.permissionGuide.dismiss() }

    await gate.waitForWaiters(count: 1)
    store.resetSaved()
    let saveAttemptsBeforeDeniedTick = store.saveAttemptCount
    catalog.resetScanCounts()

    // Tick 1: both still denied -> only targeted probes run; full scan and config writes must not happen.
    await gate.advanceNext()
    await gate.waitForWaiters(count: 2)
    XCTAssertEqual(catalog.scanResultCallCount, 0)
    XCTAssertEqual(Set(catalog.targetedScanBundleIdentifiers), [chrome.id, edge.id])
    XCTAssertEqual(store.saveAttemptCount, saveAttemptsBeforeDeniedTick)

    // Tick 2: Chrome becomes readable with Profile 1 present and Profile 9 missing; Edge still denied.
    catalog.resetScanCounts()
    catalog.discovered = [
      DiscoveredBrowser(
        application: chrome,
        profiles: [DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil)],
        metadataStatus: .loaded
      ),
      DiscoveredBrowser(application: edge, profiles: [], metadataStatus: .accessDenied),
    ]
    await gate.advanceNext()
    await gate.waitForWaiters(count: 3)

    let midSession = try XCTUnwrap(model.permissionGuide.session)
    XCTAssertEqual(midSession.phase, .waiting)
    XCTAssertEqual(midSession.items.first(where: { $0.id == chrome.id })?.status, .granted)
    XCTAssertEqual(midSession.items.first(where: { $0.id == edge.id })?.status, .waiting)
    XCTAssertEqual(midSession.accumulatedRemovedCount, autoClean ? 1 : 0)

    let savesAfterGrant = store.saveAttemptCount
    await gate.advanceNext()
    await gate.waitForWaiters(count: 4)
    XCTAssertEqual(store.saveAttemptCount, savesAfterGrant)

    // Revoking Chrome must update the HUD even while Edge stays denied.
    catalog.discovered = [
      DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .accessDenied),
      DiscoveredBrowser(application: edge, profiles: [], metadataStatus: .accessDenied),
    ]
    await gate.advanceNext()
    await gate.waitForWaiters(count: 5)
    XCTAssertEqual(model.permissionGuide.session?.items.map(\.status), [.waiting, .waiting])
    XCTAssertEqual(model.metadataStatus(for: chrome.id), .accessDenied)

    // Both browsers are now granted.
    catalog.resetScanCounts()
    catalog.discovered = [
      DiscoveredBrowser(
        application: chrome,
        profiles: [DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil)],
        metadataStatus: .loaded
      ),
      DiscoveredBrowser(
        application: edge,
        profiles: [DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil)],
        metadataStatus: .loaded
      ),
    ]
    await gate.advanceNext()
    try await waitUntil { model.permissionGuide.session?.phase == .completed }

    XCTAssertEqual(Set(catalog.targetedScanBundleIdentifiers), [chrome.id, edge.id])
    let finalSession = try XCTUnwrap(model.permissionGuide.session)
    XCTAssertEqual(finalSession.items.map(\.status), [.granted, .granted])
    XCTAssertEqual(
      finalSession.completionSummary,
      .filesAndFolders(
        removedCount: autoClean ? 2 : 0,
        unreadableBrowserNames: []
      )
    )
    if autoClean {
      XCTAssertFalse(model.targets.contains { $0.id == missingChromeOld.id || $0.id == missingEdgeOld.id })
    } else {
      XCTAssertTrue(model.targets.contains { $0.id == missingChromeOld.id })
      XCTAssertTrue(model.targets.contains { $0.id == missingEdgeOld.id })
    }
  }

  func testFilesAndFoldersTransitionToMetadataDamagedMarksUnreadableAndStopsPolling() async throws {
    let chrome = AppModelTestFixtures.chrome
    let catalog = MutableBrowserCatalogStub(
      discovered: [
        DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .accessDenied)
      ]
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome],
      targets: [profileTarget(id: "chrome-work", browser: chrome, profileID: "Profile 1")]
    )
    let gate = ControlledPollGate()
    let model = makeGuideModel(config: config, catalog: catalog, gate: gate)
    model.load()

    model.openFilesAndFoldersSettings()
    defer { model.permissionGuide.dismiss() }
    await gate.waitForWaiters(count: 1)

    catalog.discovered = [
      DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .metadataDamaged)
    ]
    await gate.advanceNext()
    try await waitUntil { model.permissionGuide.session?.phase == .completed }

    let session = try XCTUnwrap(model.permissionGuide.session)
    XCTAssertEqual(session.items.map(\.status), [.metadataUnreadable])
    XCTAssertEqual(
      session.completionSummary,
      .filesAndFolders(
        removedCount: 0,
        unreadableBrowserNames: ["Google Chrome"]
      )
    )
    // Polling has stopped: no additional waiter is created.
    let callsAfterCompletion = await gate.sleepCallCount()
    try await Task.sleep(for: .milliseconds(30))
    let callsLater = await gate.sleepCallCount()
    XCTAssertEqual(callsLater, callsAfterCompletion)
  }

  func testFirstSafariSetupCanBeDeferredOrClosedBeforeGrantAndEnabledOnRetry() async {
    let suiteName = "pick-via-guide-safari-first-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    final class TrustBox: @unchecked Sendable { var trusted = false }
    let trust = TrustBox()
    let prefs = SafariProfilePreferences(defaults: defaults, isAccessibilityTrusted: { trust.trusted })
    let safari = browserApplication(id: "com.apple.Safari", name: "Safari", family: .safari)
    let catalog = MutableBrowserCatalogStub(discovered: [
      DiscoveredBrowser(application: safari, profiles: [], privateModeIsAvailable: false)
    ])
    let router = SafariRouterSpy(results: [.success([])])
    let model = makeGuideModel(
      config: AppModelTestFixtures.safariConfig, catalog: catalog,
      safariProfilePreferences: prefs, safariProfileRouter: router
    )
    model.load()
    let guide = model.permissionGuide
    model.openSafariPermissionSettings()
    guide.continueFromExplanation()
    await guide.checkNowAsync()
    XCTAssertEqual(guide.session?.phase, .waiting)
    guide.returnToPickVia()
    XCTAssertFalse(model.safariProfilesEnabled)
    XCTAssertFalse(prefs.isEnabled)

    model.openSafariPermissionSettings()
    guide.continueFromExplanation()
    guide.dismiss()
    XCTAssertFalse(model.safariProfilesEnabled)
    XCTAssertFalse(prefs.isEnabled)
    XCTAssertEqual(router.refreshCallCount, 0)

    model.openSafariPermissionSettings()
    guide.continueFromExplanation()
    trust.trusted = true
    await guide.checkNowAsync()
    XCTAssertEqual(guide.session?.phase, .completed)
    guide.returnToPickVia()
    XCTAssertTrue(model.safariProfilesEnabled)
    XCTAssertTrue(prefs.isEnabled)
    XCTAssertEqual(router.refreshCallCount, 1)
  }

  func testSafariAlreadyGrantedOpensSettingsWithoutHUDAndDeniedPollsOnce() async throws {
    let suiteName = "pick-via-guide-safari-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    final class TrustBox: @unchecked Sendable { var trusted = true }
    let trustBox = TrustBox()
    let safariPrefs = SafariProfilePreferences(
      defaults: defaults,
      isAccessibilityTrusted: { trustBox.trusted }
    )
    safariPrefs.setEnabled(true)
    let workItem = try XCTUnwrap(SafariProfileMenuItem(identifier: "NewWorkWindow?isDefaultProfile=false"))
    let safariApp = browserApplication(id: "com.apple.Safari", name: "Safari", family: .safari)
    let router = SafariRouterSpy(results: [.success([workItem])])
    let catalog = MutableBrowserCatalogStub(
      discovered: [DiscoveredBrowser(application: safariApp, profiles: [], privateModeIsAvailable: false)]
    )
    let presenter = PermissionGuidePresenterSpy()
    var openedURLs: [URL] = []
    var promptCount = 0
    let gate = ControlledPollGate()
    let model = makeGuideModel(
      config: AppModelTestFixtures.safariConfig,
      catalog: catalog,
      safariProfilePreferences: safariPrefs,
      safariProfileRouter: router,
      presenter: presenter,
      openedURLs: { openedURLs.append($0) },
      onSafariPrompt: { promptCount += 1 },
      gate: gate
    )
    model.load()

    // Already granted: opens Accessibility settings directly, no HUD, no AX prompt.
    model.openSafariPermissionSettings()
    XCTAssertEqual(
      openedURLs,
      [URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!]
    )
    XCTAssertEqual(promptCount, 0)
    XCTAssertEqual(presenter.showCount, 0)
    XCTAssertNil(model.permissionGuide.session)

    XCTAssertTrue(model.hasSafariAccessibilityAccess)

    // The disclosure sheet precedes the floating guide, Settings, prompt and polling.
    openedURLs.removeAll()
    trustBox.trusted = false
    model.openSafariPermissionSettings()
    defer { model.permissionGuide.dismiss() }
    XCTAssertFalse(model.hasSafariAccessibilityAccess)
    XCTAssertEqual(presenter.showCount, 0)
    XCTAssertEqual(model.permissionGuide.session?.kind, .safariAccessibility)
    XCTAssertEqual(model.permissionGuide.session?.phase, .explaining)
    XCTAssertTrue(openedURLs.isEmpty)
    XCTAssertEqual(promptCount, 0)
    let pollCallsWhileExplaining = await gate.sleepCallCount()
    XCTAssertEqual(pollCallsWhileExplaining, 0)

    // On older systems the alert owns navigation to Settings.
    model.permissionGuide.continueFromExplanation(era: .accessibility)
    XCTAssertEqual(presenter.showCount, 1)
    XCTAssertEqual(promptCount, 1)
    XCTAssertTrue(openedURLs.isEmpty)
    XCTAssertEqual(model.permissionGuide.session?.phase, .waiting)

    await gate.waitForWaiters(count: 1)
    await gate.advanceNext()
    await gate.waitForWaiters(count: 2)
    XCTAssertEqual(router.refreshCallCount, 0)

    trustBox.trusted = true
    await gate.advanceNext()
    try await waitUntil { model.permissionGuide.session?.phase == .completed }

    XCTAssertTrue(model.hasSafariAccessibilityAccess)
    XCTAssertEqual(router.refreshCallCount, 1)
    XCTAssertEqual(
      model.permissionGuide.session?.completionSummary,
      .safariAccessibility(profileNames: ["Work"])
    )
  }

  func testVisibleSafariResultsTrackRevokeAndRegrantWithoutRetryingFailure() async throws {
    let suite = "guide-results-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    final class TrustBox: @unchecked Sendable { var trusted = false }
    let trust = TrustBox()
    let prefs = SafariProfilePreferences(defaults: defaults, isAccessibilityTrusted: { trust.trusted })
    let item = try XCTUnwrap(SafariProfileMenuItem(identifier: "NewWorkWindow?isDefaultProfile=false"))
    let router = SafariRouterSpy(results: [.success([item]), .failure(SafariProfileError.menuUnavailable), .success([])])
    let gate = ControlledPollGate()
    let presenter = PermissionGuidePresenterSpy()
    var prompts = 0
    let model = makeGuideModel(
      config: AppModelTestFixtures.safariConfig, catalog: MutableBrowserCatalogStub(discovered: []),
      safariProfilePreferences: prefs, safariProfileRouter: router, presenter: presenter,
      onSafariPrompt: { prompts += 1 }, gate: gate
    )
    model.load()
    let guide = model.permissionGuide
    model.openSafariPermissionSettings()
    defer { guide.dismiss() }
    guide.continueFromExplanation()
    await gate.waitForWaiters(count: 1)
    for (index, phase) in [PermissionGuidePhase.completed, .failed(SafariProfileError.menuUnavailable.userMessage)].enumerated() {
      trust.trusted = true
      await gate.advanceNext()
      await gate.waitForWaiters(count: index * 3 + 2)
      XCTAssertEqual(guide.session?.phase, phase)
      await gate.advanceNext()
      await gate.waitForWaiters(count: index * 3 + 3)
      XCTAssertEqual(router.refreshCallCount, index + 1)
      trust.trusted = false
      await gate.advanceNext()
      await gate.waitForWaiters(count: index * 3 + 4)
      XCTAssertFalse(model.hasSafariAccessibilityAccess)
      XCTAssertNil(model.safariFoundProfileCount)
      XCTAssertNil(model.safariRefreshErrorMessage)
      XCTAssertEqual(guide.session?.phase, .waiting)
      XCTAssertNil(guide.session?.completionSummary)
      XCTAssertEqual(guide.session?.items.first?.status, .waiting)
    }
    trust.trusted = true
    model.recheckBlockedPermissionsOnActivation()
    await gate.advanceNext()
    try await waitUntil { guide.session?.phase == .completed }
    XCTAssertEqual(guide.session?.completionSummary, .safariAccessibility(profileNames: []))
    XCTAssertEqual(router.refreshCallCount, 3)
    XCTAssertEqual(prompts, 1)
    XCTAssertEqual(presenter.showCount, 1)
  }

  func testVisibleSettingsTracksRevocationAndRefreshesOnlyOnRegrant() async throws {
    let suite = "guide-visible-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    final class TrustBox: @unchecked Sendable { var trusted = true }
    let trust = TrustBox()
    let prefs = SafariProfilePreferences(defaults: defaults, isAccessibilityTrusted: { trust.trusted })
    prefs.setEnabled(true)
    let item = try XCTUnwrap(SafariProfileMenuItem(identifier: "NewWorkWindow?isDefaultProfile=false"))
    let router = SafariRouterSpy(results: [.success([item])])
    let model = makeGuideModel(
      config: AppModelTestFixtures.safariConfig, catalog: MutableBrowserCatalogStub(discovered: []),
      safariProfilePreferences: prefs, safariProfileRouter: router)
    model.load()
    trust.trusted = false
    await model.checkSafariPermissionChange()
    XCTAssertFalse(model.hasSafariAccessibilityAccess)
    XCTAssertEqual(router.refreshCallCount, 0)
    trust.trusted = true
    await model.checkSafariPermissionChange()
    await model.checkSafariPermissionChange()
    XCTAssertTrue(model.hasSafariAccessibilityAccess)
    XCTAssertEqual(model.safariFoundProfileCount, 1)
    XCTAssertEqual(router.refreshCallCount, 1)
  }

  func testSafariSheetReplacesFolderGuideAndRetryRechecksRevokedAccess() async throws {
    let presenter = PermissionGuidePresenterSpy()
    let coordinator = PermissionGuideCoordinator(presenter: presenter, requestSafariAccessibilityPrompt: {})
    defer { coordinator.dismiss() }
    coordinator.presentFilesAndFolders(browsers: [AppModelTestFixtures.chrome])
    coordinator.presentSafariAccessibility(isAlreadyGranted: false)
    XCTAssertEqual(presenter.dismissCount, 1)
    XCTAssertEqual(presenter.showCount, 1)
    coordinator.continueFromExplanation()
    coordinator.hasSafariAccessibility = { true }
    coordinator.recoverSafariProfiles = { .failed("Menu unavailable") }
    await coordinator.checkNowAsync()
    XCTAssertEqual(coordinator.session?.phase, .failed("Menu unavailable"))
    coordinator.hasSafariAccessibility = { false }
    await coordinator.checkNowAsync()
    XCTAssertEqual(coordinator.session?.phase, .waiting)
    XCTAssertEqual(coordinator.session?.items.first?.status, .waiting)
  }

  func testSafariDisclosureCancelAndSourceLinkDoNotOpenSettingsOrPrompt() async throws {
    var openedURLs: [URL] = []
    var promptCount = 0
    let presenter = PermissionGuidePresenterSpy()
    let gate = ControlledPollGate()
    let coordinator = PermissionGuideCoordinator(
      presenter: presenter,
      openURL: { openedURLs.append($0) },
      pollInterval: .milliseconds(1),
      sleep: { try await gate.sleep($0) },
      requestSafariAccessibilityPrompt: { promptCount += 1 }
    )

    coordinator.presentSafariAccessibility(isAlreadyGranted: false)
    XCTAssertEqual(coordinator.session?.phase, .explaining)
    XCTAssertTrue(openedURLs.isEmpty)
    XCTAssertEqual(promptCount, 0)

    // checkNow during .explaining is a no-op.
    await coordinator.checkNowAsync()
    XCTAssertEqual(coordinator.session?.phase, .explaining)

    // View source opens the GitHub repo URL without leaving .explaining.
    coordinator.openSourceRepository()
    XCTAssertEqual(openedURLs, [PermissionGuideCoordinator.sourceRepositoryURL])
    XCTAssertEqual(promptCount, 0)
    XCTAssertEqual(coordinator.session?.phase, .explaining)

    // Cancel dismisses without ever triggering AX prompt, System Settings, or polling.
    coordinator.dismiss()
    XCTAssertNil(coordinator.session)
    XCTAssertEqual(presenter.dismissCount, 1)
    XCTAssertEqual(promptCount, 0)
    let pollCalls = await gate.sleepCallCount()
    XCTAssertEqual(pollCalls, 0)
  }

  private func guideSubviews<T: NSView>(_ root: NSView, _ type: T.Type) -> [T] {
    root.subviews.filter { !$0.isHidden }.flatMap { view in
      if let control = view as? T { return [control] }
      return guideSubviews(view, type)
    }
  }

  private func guideButton(_ root: NSView, _ id: String) -> NSButton? {
    guideSubviews(root, NSButton.self).first { $0.accessibilityIdentifier() == "permission-guide-\(id)" }
  }

  func testSafariInstructionsAdvanceWithoutGrantingAccessOrPromptingAgain() throws {
    for era in [MacOSControlPermission.Era.systemAndAppProtectionOverride, .deviceControlAndDataAccess, .accessibility] {
      var prompts = 0
      var openedURLs: [URL] = []
      let coordinator = PermissionGuideCoordinator(
        openURL: { openedURLs.append($0) },
        requestSafariAccessibilityPrompt: { prompts += 1 }
      )
      coordinator.presentSafariAccessibility(isAlreadyGranted: false)
      coordinator.continueFromExplanation(era: era)
      defer { coordinator.dismiss() }

      let view = PermissionGuideContentView(
        coordinator: coordinator, usesLiquidGlass: false, reducesMotion: true,
        controlPermissionEra: era)
      view.isSettingsFrontmost = true
      func texts() -> [String] { guideSubviews(view, NSTextField.self).map(\.stringValue) }
      XCTAssertNil(guideButton(view, "open-settings"))
      if era == .systemAndAppProtectionOverride {
        XCTAssertTrue(texts().contains(L10n.tr("Add PickVia")))
        XCTAssertNil(guideButton(view, "resume-auto"))
        XCTAssertNil(guideButton(view, "step-6"))
        let last = try XCTUnwrap(guideButton(view, "step-5"))
        XCTAssertEqual(last.title, "5")
        XCTAssertEqual(last.toolTip, L10n.tr("Finish in System Settings"))
        last.performClick(nil)
        XCTAssertTrue(texts().contains(L10n.tr("Finish in System Settings")))
        XCTAssertEqual(guideButton(view, "playback")?.toolTip, L10n.tr("Play"))
        XCTAssertNotNil(guideButton(view, "resume-auto"))
        try XCTUnwrap(guideButton(view, "step-1")).performClick(nil)
        let existingEntry = L10n.tr("If PickVia was there before you started, click its info button instead of adding it again.")
        XCTAssertFalse(texts().contains(existingEntry))
        try XCTUnwrap(guideButton(view, "disclosure")).performClick(nil)
        XCTAssertTrue(texts().contains(existingEntry))
        try XCTUnwrap(guideButton(view, "next")).performClick(nil)
        XCTAssertTrue(texts().contains(L10n.systemLabel("Choose Apps")))
        try XCTUnwrap(guideButton(view, "next")).performClick(nil)
        XCTAssertTrue(texts().contains(L10n.tr("Add Safari")))
        try XCTUnwrap(guideButton(view, "next")).performClick(nil)
        XCTAssertTrue(texts().contains(L10n.tr("Open links automatically")))
        try XCTUnwrap(guideButton(view, "playback")).performClick(nil)
        try XCTUnwrap(guideButton(view, "replay")).performClick(nil)
        try XCTUnwrap(guideButton(view, "disclosure")).performClick(nil)
        XCTAssertTrue(texts().contains(L10n.tr("PickVia can open links in your chosen Safari profile without asking each time. We never read your browsing history.")))
        XCTAssertTrue(texts().contains { $0.contains(L10n.systemLabel("Always")) && $0.contains("Safari") })
        try XCTUnwrap(guideButton(view, "next")).performClick(nil)
        XCTAssertTrue(last.isAccessibilitySelected())
        XCTAssertTrue(texts().contains(L10n.tr("Finish in System Settings")))
        XCTAssertTrue(texts().contains { $0.contains(L10n.systemLabel("Always")) && $0.contains(L10n.systemLabel("Done")) })
        XCTAssertNil(guideButton(view, "next"))
        try XCTUnwrap(guideButton(view, "back")).performClick(nil)
        XCTAssertTrue(texts().contains(L10n.tr("Open links automatically")))
      } else {
        let pane = era == .accessibility ? "Accessibility" : "Device Control and Data Access"
        let expected = L10n.tr("Turn on PickVia in {0}", L10n.systemLabel(pane))
        XCTAssertTrue(texts().contains(expected))
        XCTAssertFalse(texts().contains(L10n.systemLabel("Choose Apps")))
        XCTAssertNil(guideButton(view, "next"))
      }

      XCTAssertEqual(coordinator.session?.phase, .waiting)
      XCTAssertEqual(prompts, 1)
      let automatic = era == .systemAndAppProtectionOverride
      XCTAssertEqual(openedURLs, automatic ? [PermissionGuideKind.safariAccessibility.systemSettingsURL] : [])
      view.isSettingsFrontmost = false
      try XCTUnwrap(guideButton(view, "open-settings")).performClick(nil)
      XCTAssertEqual(openedURLs.count, automatic ? 2 : 1)
      XCTAssertEqual(prompts, 1)

      coordinator.syncExternalSafariState(hasAccessibility: true, profileNames: ["Personal", "Work VM"])
      view.update(coordinator: coordinator, usesLiquidGlass: false, reducesMotion: true)
      XCTAssertNil(guideButton(view, "open-settings"))
      XCTAssertNil(guideButton(view, "next"))
      XCTAssertNil(guideButton(view, "playback"))
      XCTAssertNil(guideButton(view, "disclosure"))
      XCTAssertTrue(texts().contains(L10n.tr("{0} profiles found", "2")))
      XCTAssertTrue(texts().contains("Personal"))
      XCTAssertTrue(texts().contains("Work VM"))
      try XCTUnwrap(guideButton(view, "return")).performClick(nil)
      XCTAssertNil(coordinator.session)
    }
  }

  func testBrowserDataRecoveryBySystemVersion() {
    for major in [14, 15, 26] {
      XCTAssertEqual(ProfileFolderRecovery.route(for: .init(majorVersion: major, minorVersion: 6, patchVersion: 0)), .chooseFolder)
    }
    for minor in 0...2 {
      XCTAssertEqual(ProfileFolderRecovery.route(for: .init(majorVersion: 27, minorVersion: minor, patchVersion: 1)), .expand)
    }
    XCTAssertEqual(ProfileFolderRecovery.route(for: .init(majorVersion: 27, minorVersion: 3, patchVersion: 0)), .info)
    XCTAssertEqual(ProfileFolderRecovery.route(for: .init(majorVersion: 28, minorVersion: 0, patchVersion: 0)), .info)
  }

  func testTemporaryFolderReadStaysResolvedWhenAnotherBrowserIsGranted() async throws {
    let chrome = AppModelTestFixtures.chrome
    let firefox = AppModelTestFixtures.firefox
    for status in [ProfileMetadataStatus.metadataDamaged, .metadataAbsent] {
      let gate = ControlledPollGate()
      let catalog = MutableBrowserCatalogStub(discovered: [chrome, firefox].map {
        DiscoveredBrowser(application: $0, profiles: [], metadataStatus: .accessDenied)
      })
      let model = makeGuideModel(config: .initial, catalog: catalog, gate: gate)
      model.load()
      let guide = model.permissionGuide
      model.openFilesAndFoldersSettings()
      defer { guide.dismiss() }
      await gate.waitForWaiters(count: 1)
      guide.chooseFolder = { [weak model] _ in
        await model?.applySelectedFolderScan(DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: status))
      }
      await guide.chooseProfileFolder(for: chrome.id)
      XCTAssertEqual(guide.session?.items.map(\.status), [.metadataUnreadable, .waiting])
      await gate.waitForWaiters(count: 2)
      model.recheckBlockedPermissionsOnActivation()
      XCTAssertEqual(guide.session?.items.map(\.status), [.metadataUnreadable, .waiting])
      catalog.discovered = [
        DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .accessDenied),
        DiscoveredBrowser(application: firefox, profiles: [], metadataStatus: .loaded),
      ]
      await gate.advanceNext()
      try await waitUntil { guide.session?.phase == .completed }
      XCTAssertEqual(guide.session?.items.map(\.status), [.metadataUnreadable, .granted])
    }
  }

  func testUnreadableSelectionRechecksEarlierGrantBeforeCompleting() async {
    let chrome = AppModelTestFixtures.chrome
    let firefox = AppModelTestFixtures.firefox
    let denied = [chrome, firefox].map { DiscoveredBrowser(application: $0, profiles: [], metadataStatus: .accessDenied) }
    let catalog = MutableBrowserCatalogStub(discovered: denied)
    let model = makeGuideModel(config: .initial, catalog: catalog)
    model.load()
    let guide = model.permissionGuide
    model.openFilesAndFoldersSettings()
    defer { guide.dismiss() }
    catalog.discovered = [DiscoveredBrowser(application: chrome, profiles: []), denied[1]]
    model.recheckBlockedPermissionsOnActivation()
    XCTAssertEqual(guide.session?.items.map(\.status), [.granted, .waiting])
    catalog.discovered = denied
    guide.chooseFolder = { [weak model] _ in
      await model?.applySelectedFolderScan(
        DiscoveredBrowser(application: firefox, profiles: [], metadataStatus: .metadataDamaged))
    }
    await guide.chooseProfileFolder(for: firefox.id)
    XCTAssertEqual(guide.session?.items.map(\.status), [.waiting, .metadataUnreadable])
    XCTAssertEqual(guide.session?.phase, .waiting)
  }

  func testCancellingFolderSelectionKeepsPartialBatchAndResumesVerification() async throws {
    let chrome = AppModelTestFixtures.chrome
    let firefox = AppModelTestFixtures.firefox
    let gate = ControlledPollGate()
    let coordinator = PermissionGuideCoordinator(sleep: { try await gate.sleep($0) })
    coordinator.presentFilesAndFolders(browsers: [chrome, firefox])
    defer { coordinator.dismiss() }
    await gate.waitForWaiters(count: 1)
    coordinator.syncExternalFilesAndFoldersState(
      .init(statuses: [chrome.id: .loaded, firefox.id: .accessDenied], removedCount: 0))
    var selected: [String] = []
    coordinator.chooseFolder = { selected.append($0) }
    await coordinator.chooseProfileFolder(for: chrome.id)
    await coordinator.chooseProfileFolder(for: firefox.id)
    XCTAssertEqual(selected, [firefox.id])
    XCTAssertEqual(coordinator.session?.items.map(\.status), [.granted, .waiting])
    XCTAssertEqual(coordinator.session?.phase, .waiting)
    await gate.waitForWaiters(count: 2)
    coordinator.probeBrowserAccess = { ids in
      [chrome, firefox].filter { ids.contains($0.id) }.map {
        DiscoveredBrowser(application: $0, profiles: [], metadataStatus: .loaded)
      }
    }
    coordinator.recoverFilesAndFolders = { _, scanned in
      XCTAssertEqual(Set(scanned.map(\.application.id)), [chrome.id, firefox.id])
      return .init(statuses: [chrome.id: .loaded, firefox.id: .loaded], removedCount: 0)
    }
    await gate.advanceNext()
    try await waitUntil { coordinator.session?.phase == .completed }
  }

  func testPausedGuideStaysPausedThroughGrantsAndNavigationUntilPlayOrReplay() throws {
    let chrome = AppModelTestFixtures.chrome
    let edge = browserApplication(id: "com.microsoft.edgemac", name: "Microsoft Edge")
    let coordinator = PermissionGuideCoordinator()
    coordinator.presentFilesAndFolders(browsers: [chrome, edge])
    defer { coordinator.dismiss() }
    let view = PermissionGuideContentView(
      coordinator: coordinator, usesLiquidGlass: false, reducesMotion: false)
    view.isSettingsFrontmost = true
    try XCTUnwrap(guideButton(view, "next")).performClick(nil)
    let playback = try XCTUnwrap(guideButton(view, "playback"))
    playback.performClick(nil)
    XCTAssertEqual(playback.toolTip, L10n.tr("Play"))

    coordinator.syncExternalFilesAndFoldersState(
      .init(statuses: [chrome.id: .loaded, edge.id: .accessDenied], removedCount: 0))
    view.update(coordinator: coordinator, usesLiquidGlass: false, reducesMotion: false)
    XCTAssertEqual(playback.toolTip, L10n.tr("Play"))
    try XCTUnwrap(guideButton(view, "back")).performClick(nil)
    XCTAssertEqual(playback.toolTip, L10n.tr("Play"))

    playback.performClick(nil)
    try XCTUnwrap(guideButton(view, "next")).performClick(nil)
    XCTAssertEqual(playback.toolTip, L10n.tr("Pause"))
    playback.performClick(nil)
    try XCTUnwrap(guideButton(view, "replay")).performClick(nil)
    try XCTUnwrap(guideButton(view, "back")).performClick(nil)
    XCTAssertEqual(playback.toolTip, L10n.tr("Pause"))
    try XCTUnwrap(guideButton(view, "resume-auto")).performClick(nil)
    XCTAssertNil(guideButton(view, "resume-auto"))
    let help = try XCTUnwrap(guideButton(view, "disclosure"))
    help.performClick(nil)
    XCTAssertNotNil(guideButton(view, "resume-auto"))
    help.performClick(nil)
    try XCTUnwrap(guideButton(view, "resume-auto")).performClick(nil)
    XCTAssertNil(guideButton(view, "resume-auto"))
    try XCTUnwrap(guideButton(view, "step-1")).performClick(nil)
    XCTAssertNotNil(guideButton(view, "resume-auto"))
  }

  func testFolderInstructionsPreservePartialAccessAndShowUnreadableBrowsers() throws {
    let chrome = AppModelTestFixtures.chrome
    let edge = browserApplication(id: "com.microsoft.edgemac", name: "Microsoft Edge")
    for era in [MacOSControlPermission.Era.systemAndAppProtectionOverride, .deviceControlAndDataAccess, .accessibility] {
      let coordinator = PermissionGuideCoordinator()
      coordinator.presentFilesAndFolders(browsers: [chrome, edge])
      defer { coordinator.dismiss() }
      let view = PermissionGuideContentView(
        coordinator: coordinator, usesLiquidGlass: false, reducesMotion: true,
        controlPermissionEra: era)
      view.isSettingsFrontmost = true
      func texts() -> [String] { guideSubviews(view, NSTextField.self).map(\.stringValue) }
      func layout() throws -> NSScrollView {
        let height = view.requiredHeight(forWidth: PermissionGuideContentView.cardWidth)
        view.setFrameSize(NSSize(width: PermissionGuideContentView.cardWidth, height: height))
        view.layoutSubtreeIfNeeded()
        return try XCTUnwrap(guideSubviews(view, NSScrollView.self).first)
      }
      XCTAssertFalse(try layout().hasVerticalScroller)
      let modern = era == .systemAndAppProtectionOverride
      let instruction = modern
        ? L10n.tr("In {0}, click the info button next to PickVia.", L10n.systemLabel("Files & Folders"))
        : L10n.tr("In {0}, expand PickVia.", L10n.systemLabel("Files & Folders"))
      XCTAssertTrue(texts().contains(instruction))
      try XCTUnwrap(guideButton(view, "next")).performClick(nil)
      XCTAssertEqual(texts().contains { $0.contains(L10n.systemLabel("Done")) }, modern)
      XCTAssertNil(guideButton(view, "folder-" + chrome.id))
      try XCTUnwrap(guideButton(view, "disclosure")).performClick(nil)
      XCTAssertNotNil(guideButton(view, "folder-" + chrome.id))
      XCTAssertNotNil(guideButton(view, "folder-" + edge.id))
      XCTAssertNil(guideButton(view, "next"))
      XCTAssertNil(guideButton(view, "check-now"))

      coordinator.syncExternalFilesAndFoldersState(
        .init(statuses: [chrome.id: .loaded, edge.id: .accessDenied], removedCount: 0))
      view.update(
        coordinator: coordinator, usesLiquidGlass: false, reducesMotion: true, maxCardHeight: 235)
      let scroll = try layout()
      XCTAssertTrue(scroll.hasVerticalScroller)
      XCTAssertNil(guideButton(view, "folder-" + chrome.id))
      XCTAssertNotNil(guideButton(view, "folder-" + edge.id))
      XCTAssertTrue(texts().contains(L10n.tr("Allowed")))
      XCTAssertTrue(texts().contains(L10n.tr("Not allowed")))
      XCTAssertNotNil(guideButton(view, "back"))
      for field in guideSubviews(scroll, NSTextField.self) where field.stringValue == L10n.tr("Not allowed") {
        XCTAssertGreaterThanOrEqual(field.frame.width, field.intrinsicContentSize.width)
        XCTAssertLessThanOrEqual(field.frame.maxX, scroll.contentSize.width)
      }

      coordinator.syncExternalFilesAndFoldersState(
        .init(statuses: [chrome.id: .loaded, edge.id: .metadataDamaged], removedCount: 0))
      view.update(coordinator: coordinator, usesLiquidGlass: false, reducesMotion: true)
      XCTAssertTrue(texts().contains(L10n.tr("Couldn’t read profiles for {0}.", edge.displayName)))
      XCTAssertTrue(texts().contains(L10n.tr("Unreadable")))
      XCTAssertFalse(texts().contains(L10n.tr("Not allowed")))
      XCTAssertNotNil(guideButton(view, "return"))
    }
  }

  func testSafariRefreshFailureEntersFailedStateAndCheckNowRetries() async throws {
    let suiteName = "pick-via-guide-safari-fail-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    final class TrustBox: @unchecked Sendable { var trusted = false }
    let trustBox = TrustBox()
    let safariPrefs = SafariProfilePreferences(
      defaults: defaults,
      isAccessibilityTrusted: { trustBox.trusted }
    )
    safariPrefs.setEnabled(true)
    let workItem = try XCTUnwrap(SafariProfileMenuItem(identifier: "NewWorkWindow?isDefaultProfile=false"))
    let router = SafariRouterSpy(results: [
      .failure(SafariProfileError.windowNotVerified),
      .success([workItem]),
    ])
    let gate = ControlledPollGate()
    let model = makeGuideModel(
      config: AppModelTestFixtures.safariConfig,
      catalog: MutableBrowserCatalogStub(discovered: []),
      safariProfilePreferences: safariPrefs,
      safariProfileRouter: router,
      gate: gate
    )
    model.load()

    model.openSafariPermissionSettings()
    defer { model.permissionGuide.dismiss() }
    XCTAssertEqual(model.permissionGuide.session?.phase, .explaining)
    model.permissionGuide.continueFromExplanation()
    await gate.waitForWaiters(count: 1)

    trustBox.trusted = true
    await gate.advanceNext()
    try await waitUntil {
      if case .failed = model.permissionGuide.session?.phase { return true }
      return false
    }

    if case .failed(let message) = model.permissionGuide.session?.phase {
      XCTAssertEqual(message, SafariProfileError.windowNotVerified.userMessage)
    } else {
      XCTFail("Expected failed phase")
    }
    XCTAssertEqual(router.refreshCallCount, 1)

    await model.permissionGuide.checkNowAsync()
    XCTAssertEqual(router.refreshCallCount, 2)
    XCTAssertEqual(model.permissionGuide.session?.phase, .completed)
    XCTAssertEqual(
      model.permissionGuide.session?.completionSummary,
      .safariAccessibility(profileNames: ["Work"])
    )
  }

  func testPermissionsRemainStrictlyIndependentWhenBothMissing() async throws {
    let suiteName = "pick-via-guide-independent-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let chrome = AppModelTestFixtures.chrome
    let safariApp = browserApplication(id: "com.apple.Safari", name: "Safari", family: .safari)
    let safariPrefs = SafariProfilePreferences(
      defaults: defaults,
      isAccessibilityTrusted: { false }
    )
    safariPrefs.setEnabled(true)
    let catalog = MutableBrowserCatalogStub(
      discovered: [
        DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .accessDenied),
        DiscoveredBrowser(application: safariApp, profiles: [], privateModeIsAvailable: false),
      ]
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome, safariApp],
      targets: [profileTarget(id: "chrome-work", browser: chrome, profileID: "Profile 1")]
    )
    var openedURLs: [URL] = []
    let gate = ControlledPollGate()
    let model = makeGuideModel(
      config: config,
      catalog: catalog,
      safariProfilePreferences: safariPrefs,
      openedURLs: { openedURLs.append($0) },
      gate: gate
    )
    model.load()

    model.openFilesAndFoldersSettings()
    defer { model.permissionGuide.dismiss() }
    await gate.waitForWaiters(count: 1)

    catalog.discovered = [
      DiscoveredBrowser(
        application: chrome,
        profiles: [DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil)],
        metadataStatus: .loaded
      ),
      DiscoveredBrowser(application: safariApp, profiles: [], privateModeIsAvailable: false),
    ]
    await gate.advanceNext()
    try await waitUntil { model.permissionGuide.session?.phase == .completed }

    XCTAssertEqual(openedURLs.count, 1)
    XCTAssertEqual(model.permissionGuide.session?.kind, .filesAndFolders)
    XCTAssertEqual(model.permissionGuide.session?.phase, .completed)
  }

  func testDismissReturnAndExternalRescanSyncLifecycle() async throws {
    let chrome = AppModelTestFixtures.chrome
    let catalog = MutableBrowserCatalogStub(
      discovered: [DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .accessDenied)]
    )
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome],
      targets: [profileTarget(id: "chrome-work", browser: chrome, profileID: "Profile 1")]
    )
    let presenter = PermissionGuidePresenterSpy()
    var returnCount = 0
    let gate = ControlledPollGate()
    let model = makeGuideModel(
      config: config,
      catalog: catalog,
      presenter: presenter,
      onReturn: { returnCount += 1 },
      gate: gate
    )
    model.load()

    // Dismiss cancels polling cleanly and drops stale ticks.
    model.openFilesAndFoldersSettings()
    await gate.waitForWaiters(count: 1)
    model.permissionGuide.dismiss()
    XCTAssertNil(model.permissionGuide.session)
    XCTAssertEqual(presenter.dismissCount, 1)

    // External rescan syncs open HUD to completed; returnToPickVia dismisses and triggers callback.
    model.openFilesAndFoldersSettings()
    await gate.waitForWaiters(count: 2)
    catalog.discovered = [
      DiscoveredBrowser(
        application: chrome,
        profiles: [DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil)],
        metadataStatus: .loaded
      )
    ]
    _ = try await model.userRequestedRescan()
    XCTAssertEqual(model.permissionGuide.session?.phase, .completed)

    model.permissionGuide.returnToPickVia()
    XCTAssertNil(model.permissionGuide.session)
    XCTAssertEqual(returnCount, 1)
  }

  func testCompanionStaysBesideSettingsOnEitherSideOfASecondaryDisplay() {
    let screen = NSRect(x: -1728, y: 70, width: 1728, height: 960)
    let size = NSSize(width: PermissionGuideContentView.cardWidth, height: 380)
    for x in [-1700, -1200, -780] {
      let settings = NSRect(x: x, y: 100, width: 750, height: 620)
      for rtl in [true, false] {
        let panel = PermissionGuidePanelController.companionFrame(
          beside: settings, size: size, within: screen, rightToLeft: rtl)
        XCTAssertTrue(screen.contains(panel))
        XCTAssertFalse(settings.intersects(panel))
        if x == -1200 { XCTAssertEqual(panel.midX < settings.midX, rtl) }
      }
    }
  }

  func testNarrowDisplaysKeepPermissionSwitchesClear() {
    let screen = NSRect(x: 0, y: 0, width: 1280, height: 800)
    let settings = NSRect(x: 250, y: 40, width: 780, height: 720)
    for rtl in [false, true] {
      let frame = PermissionGuidePanelController.companionFrame(
        beside: settings, size: NSSize(width: PermissionGuideContentView.cardWidth, height: 380),
        within: screen, rightToLeft: rtl)
      let controls = settings.divided(atDistance: 100, from: rtl ? .minXEdge : .maxXEdge).slice
      XCTAssertTrue(screen.contains(frame))
      XCTAssertFalse(frame.intersects(controls))
    }
  }

  func testPanelControllerPlacementNonActivatingFlagsAndTopEdgePreservation() throws {
    let visibleFrame = NSRect(x: 100, y: 80, width: 1200, height: 800)
    var orderedPanels: [NSPanel] = []
    let controller = PermissionGuidePanelController(
      usesLiquidGlassProvider: { false },
      reducesMotionProvider: { true },
      frontmostApplication: { nil },
      screenVisibleFrameProvider: { visibleFrame },
      orderPanelFront: { panel in
        orderedPanels.append(panel)
        panel.orderFrontRegardless()
      }
    )
    let coordinator = PermissionGuideCoordinator(presenter: controller)
    let chrome = AppModelTestFixtures.chrome
    let edge = browserApplication(id: "com.microsoft.edgemac", name: "Microsoft Edge")

    coordinator.presentFilesAndFolders(browsers: [chrome, edge])
    defer { coordinator.dismiss() }

    XCTAssertTrue(controller.isPanelVisibleForTesting)
    XCTAssertEqual(orderedPanels.count, 1)
    let panel = try XCTUnwrap(orderedPanels.first)
    XCTAssertEqual(panel.level, .floating)
    XCTAssertFalse(panel.hidesOnDeactivate)
    XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
    XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
    XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenAuxiliary))

    let initialFrame = controller.panelFrameForTesting
    XCTAssertEqual(initialFrame.width, PermissionGuideContentView.cardWidth, accuracy: 1)
    // The numbered selector occupies its own row above the actions.
    XCTAssertLessThan(initialFrame.height, 440 + 28)
    XCTAssertEqual(initialFrame.maxX, visibleFrame.maxX - 24, accuracy: 2)
    XCTAssertLessThanOrEqual(initialFrame.maxY, visibleFrame.maxY - 100)

    // Updating from waiting (with schematic & steps) to completed shrinks height while preserving top edge.
    coordinator.syncExternalFilesAndFoldersState(
      .init(statuses: [chrome.id: .loaded, edge.id: .loaded], removedCount: 1))
    let completedFrame = controller.panelFrameForTesting
    XCTAssertEqual(completedFrame.minX, initialFrame.minX, accuracy: 1)
    XCTAssertEqual(completedFrame.maxY, initialFrame.maxY, accuracy: 1)
    XCTAssertTrue(visibleFrame.contains(completedFrame))

    coordinator.dismiss()
    XCTAssertFalse(controller.isPanelVisibleForTesting)
  }

  func testPanelControllerClipsRootBackingLayerToContinuousSurfaceShapeInBothAppearanceModes() throws {
    @MainActor final class Preference { var enabled = true }
    let preference = Preference()
    let visibleFrame = NSRect(x: 100, y: 80, width: 1200, height: 800)
    var orderedPanel: NSPanel?
    let controller = PermissionGuidePanelController(
      usesLiquidGlassProvider: { preference.enabled },
      reducesMotionProvider: { true },
      frontmostApplication: { nil },
      screenVisibleFrameProvider: { visibleFrame },
      orderPanelFront: { panel in
        orderedPanel = panel
        panel.orderFrontRegardless()
      }
    )
    let coordinator = PermissionGuideCoordinator(presenter: controller)
    let chrome = AppModelTestFixtures.chrome
    let edge = browserApplication(id: "com.microsoft.edgemac", name: "Microsoft Edge")

    coordinator.presentFilesAndFolders(browsers: [chrome, edge])
    defer { coordinator.dismiss() }

    let panel = try XCTUnwrap(orderedPanel)
    let contentView = try XCTUnwrap(panel.contentView as? PermissionGuideContentView)

    func assertClippedSurface(file: StaticString = #filePath, line: UInt = #line) throws {
      XCTAssertFalse(panel.isOpaque, file: file, line: line)
      XCTAssertEqual(panel.backgroundColor, .clear, file: file, line: line)
      XCTAssertTrue(panel.hasShadow, file: file, line: line)
      XCTAssertTrue(contentView.wantsLayer, file: file, line: line)
      let layer = try XCTUnwrap(contentView.layer, file: file, line: line)
      XCTAssertEqual(layer.cornerRadius, PermissionGuideContentView.cornerRadius, file: file, line: line)
      XCTAssertEqual(layer.cornerCurve, .continuous, file: file, line: line)
      XCTAssertTrue(layer.masksToBounds, file: file, line: line)
    }

    try assertClippedSurface()

    preference.enabled = false
    controller.refreshAppearance()
    try assertClippedSurface()

    preference.enabled = true
    controller.refreshAppearance()
    try assertClippedSurface()

    // Resizing from waiting to completed must preserve the continuous root corner mask.
    coordinator.syncExternalFilesAndFoldersState(
      .init(statuses: [chrome.id: .loaded, edge.id: .loaded], removedCount: 0))
    try assertClippedSurface()
  }

  func testPreviouslyGrantedBrowserRevertsToWaitingIfRevokedBeforeCompletion() async throws {
    let chrome = AppModelTestFixtures.chrome
    let edge = browserApplication(id: "com.microsoft.edgemac", name: "Microsoft Edge")
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [chrome, edge],
      targets: [
        profileTarget(id: "chrome-work", browser: chrome, profileID: "Profile 1"),
        profileTarget(id: "edge-work", browser: edge, profileID: "Profile 1"),
      ]
    )
    let catalog = MutableBrowserCatalogStub(
      discovered: [
        DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .accessDenied),
        DiscoveredBrowser(application: edge, profiles: [], metadataStatus: .accessDenied),
      ]
    )
    let gate = ControlledPollGate()
    let model = makeGuideModel(config: config, catalog: catalog, gate: gate)
    model.load()
    let resident = makeGuideModel(config: config, catalog: catalog)
    resident.load()
    model.onConfigSaved = { resident.reloadPersistedConfigFromHelper(deniedBrowserIDs: $0) }

    model.openFilesAndFoldersSettings()
    defer { model.permissionGuide.dismiss() }
    await gate.waitForWaiters(count: 1)

    // Chrome grants first; Edge still waiting.
    catalog.discovered = [
      DiscoveredBrowser(
        application: chrome,
        profiles: [DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil)],
        metadataStatus: .loaded
      ),
      DiscoveredBrowser(application: edge, profiles: [], metadataStatus: .accessDenied),
    ]
    await gate.advanceNext()
    await gate.waitForWaiters(count: 2)
    XCTAssertEqual(model.permissionGuide.session?.items.map(\.status), [.granted, .waiting])

    XCTAssertEqual(resident.accessDeniedBrowsers.map(\.id), [edge.id])

    // Chrome is revoked before Edge is granted -> must revert Chrome back to .waiting and stay incomplete.
    catalog.discovered = [
      DiscoveredBrowser(application: chrome, profiles: [], metadataStatus: .accessDenied),
      DiscoveredBrowser(
        application: edge,
        profiles: [DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil)],
        metadataStatus: .loaded
      ),
    ]
    await gate.advanceNext()
    await gate.waitForWaiters(count: 3)
    XCTAssertEqual(model.permissionGuide.session?.phase, .waiting)
    XCTAssertEqual(model.permissionGuide.session?.items.map(\.status), [.waiting, .granted])

    XCTAssertEqual(resident.accessDeniedBrowsers.map(\.id), [chrome.id])
    XCTAssertTrue(resident.needsProfileAccessPermission)

    // Chrome grants again -> now completes with both allowed.
    catalog.discovered = [
      DiscoveredBrowser(
        application: chrome,
        profiles: [DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil)],
        metadataStatus: .loaded
      ),
      DiscoveredBrowser(
        application: edge,
        profiles: [DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil)],
        metadataStatus: .loaded
      ),
    ]
    await gate.advanceNext()
    try await waitUntil { model.permissionGuide.session?.phase == .completed }
    XCTAssertEqual(model.permissionGuide.session?.items.map(\.status), [.granted, .granted])
    XCTAssertFalse(resident.needsProfileAccessPermission)
  }

  func testSafariRecoveryFailsWhenConfigSaveThrowsInsteadOfReportingSuccess() async throws {
    let suiteName = "pick-via-guide-safari-save-fail-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    final class TrustBox: @unchecked Sendable { var trusted = false }
    let trustBox = TrustBox()
    let safariPrefs = SafariProfilePreferences(
      defaults: defaults,
      isAccessibilityTrusted: { trustBox.trusted }
    )
    safariPrefs.setEnabled(true)
    let workItem = try XCTUnwrap(SafariProfileMenuItem(identifier: "NewWorkWindow?isDefaultProfile=false"))
    let safariApp = browserApplication(id: "com.apple.Safari", name: "Safari", family: .safari)
    let router = SafariRouterSpy(results: [.success([workItem])])
    let catalog = MutableBrowserCatalogStub(
      discovered: [DiscoveredBrowser(application: safariApp, profiles: [], privateModeIsAvailable: false)]
    )
    let store = AppModelTestConfigStoreStub(config: AppModelTestFixtures.safariConfig)
    let gate = ControlledPollGate()
    let model = makeGuideModel(
      store: store,
      catalog: catalog,
      safariProfilePreferences: safariPrefs,
      safariProfileRouter: router,
      gate: gate
    )
    model.load()

    model.openSafariPermissionSettings()
    defer { model.permissionGuide.dismiss() }
    XCTAssertEqual(model.permissionGuide.session?.phase, .explaining)
    model.permissionGuide.continueFromExplanation()
    await gate.waitForWaiters(count: 1)

    store.saveError = AppModelTestTestError.denied
    trustBox.trusted = true
    await gate.advanceNext()
    try await waitUntil {
      if case .failed = model.permissionGuide.session?.phase { return true }
      return false
    }
    if case .failed(let message) = model.permissionGuide.session?.phase {
      XCTAssertEqual(message, "Browser discovery produced a configuration that could not be committed.")
    } else {
      XCTFail("Expected failed phase when config commit failed")
    }

    store.saveError = nil
    await model.permissionGuide.checkNowAsync()
    XCTAssertEqual(model.permissionGuide.session?.phase, .completed)
  }

  func testSafariCancellationPreservesAwaitingStateWithoutErrorPollutingModel() async throws {
    let suiteName = "pick-via-guide-safari-cancel-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }

    final class TrustBox: @unchecked Sendable { var trusted = false }
    let trustBox = TrustBox()
    let safariPrefs = SafariProfilePreferences(
      defaults: defaults,
      isAccessibilityTrusted: { trustBox.trusted }
    )
    safariPrefs.setEnabled(true)
    let safariApp = browserApplication(id: "com.apple.Safari", name: "Safari", family: .safari)
    var startedRefresh = false
    let router = SafariRouterSpy(
      results: [],
      onRefresh: {
        startedRefresh = true
        try await Task.sleep(for: .seconds(10))
        return []
      }
    )
    let catalog = MutableBrowserCatalogStub(
      discovered: [DiscoveredBrowser(application: safariApp, profiles: [], privateModeIsAvailable: false)]
    )
    let gate = ControlledPollGate()
    let model = makeGuideModel(
      config: AppModelTestFixtures.safariConfig,
      catalog: catalog,
      safariProfilePreferences: safariPrefs,
      safariProfileRouter: router,
      gate: gate
    )
    model.load()

    model.openSafariPermissionSettings()
    XCTAssertEqual(model.permissionGuide.session?.phase, .explaining)
    model.permissionGuide.continueFromExplanation()
    await gate.waitForWaiters(count: 1)
    trustBox.trusted = true
    await gate.advanceNext()
    try await waitUntil { startedRefresh }

    // Dismissing mid-refresh cancels polling task; cancellation must not clobber model state or awaiting flag.
    model.permissionGuide.dismiss()
    try await waitUntil { !model.isRescanningBrowsers }
    XCTAssertNil(model.safariRefreshErrorMessage)

    // Subsequent activation check still remembers Safari was awaiting recovery.
    let recoveryItem = try XCTUnwrap(SafariProfileMenuItem(identifier: "NewRecoveredWindow?isDefaultProfile=false"))
    router.onRefresh = { [recoveryItem] }
    model.recheckBlockedPermissionsOnActivation()
    try await waitUntil { model.safariFoundProfileCount == 1 }
    XCTAssertNil(model.safariRefreshErrorMessage)
  }

  func testFourBrowserBatchFitsAboveFooterWithoutScrolling() throws {
    let browsers = ["Google Chrome", "Microsoft Edge", "Brave Browser", "Firefox"].enumerated().map {
      browserApplication(id: "com.example.browser.\($0.offset)", name: $0.element)
    }
    let coordinator = PermissionGuideCoordinator()
    coordinator.presentFilesAndFolders(browsers: browsers)
    defer { coordinator.dismiss() }
    let view = PermissionGuideContentView(
      coordinator: coordinator, usesLiquidGlass: false, reducesMotion: true,
      maxCardHeight: 700, controlPermissionEra: .systemAndAppProtectionOverride)
    view.isSettingsFrontmost = true
    try XCTUnwrap(guideButton(view, "next")).performClick(nil)
    let width = PermissionGuideContentView.cardWidth
    view.setFrameSize(NSSize(width: width, height: view.requiredHeight(forWidth: width)))
    view.layoutSubtreeIfNeeded()

    let scroll = try XCTUnwrap(guideSubviews(view, NSScrollView.self).first)
    XCTAssertFalse(scroll.hasVerticalScroller)
    try XCTUnwrap(guideButton(view, "disclosure")).performClick(nil)
    view.setFrameSize(NSSize(width: width, height: view.requiredHeight(forWidth: width)))
    view.layoutSubtreeIfNeeded()
    XCTAssertFalse(scroll.hasVerticalScroller)
    let last = try XCTUnwrap(guideButton(view, "folder-" + browsers[3].id))
    XCTAssertTrue(scroll.visibleRect.contains(last.convert(last.bounds, to: scroll)))
    let back = try XCTUnwrap(guideButton(view, "back"))
    XCTAssertLessThan(scroll.frame.maxY, back.frame.minY)

    let fullHeight = view.frame.height
    var statuses = Dictionary(uniqueKeysWithValues: browsers.map { ($0.id, ProfileMetadataStatus.accessDenied) })
    for status in [ProfileMetadataStatus.loaded, .accessDenied] {
      statuses[browsers[2].id] = status
      coordinator.syncExternalFilesAndFoldersState(
        .init(statuses: statuses, removedCount: 0))
      view.update(coordinator: coordinator, usesLiquidGlass: false, reducesMotion: true, maxCardHeight: 700)
      let height = view.requiredHeight(forWidth: width)
      if status == .loaded {
        XCTAssertLessThan(height, fullHeight)
      } else {
        XCTAssertEqual(height, fullHeight)
      }
    }
  }

  func testPanelControllerBoundsOversizedChecklistWithinShortVisibleFrame() {
    let shortFrame = NSRect(x: 50, y: 40, width: 1024, height: 420)
    let controller = PermissionGuidePanelController(
      usesLiquidGlassProvider: { false },
      reducesMotionProvider: { true },
      frontmostApplication: { nil },
      screenVisibleFrameProvider: { shortFrame },
      orderPanelFront: { $0.orderFrontRegardless() }
    )
    let coordinator = PermissionGuideCoordinator(presenter: controller)
    let manyBrowsers = (1...16).map { index in
      browserApplication(id: "com.example.browser.\(index)", name: "Browser \(index)")
    }

    coordinator.presentFilesAndFolders(browsers: manyBrowsers)
    defer { coordinator.dismiss() }

    XCTAssertTrue(controller.isPanelVisibleForTesting)
    let panelFrame = controller.panelFrameForTesting
    XCTAssertLessThanOrEqual(panelFrame.height, shortFrame.height - 40)
    XCTAssertTrue(shortFrame.contains(panelFrame))
  }

  func testPermissionGuideReturnHandlerRetainsActivityAndNavigatesWhenComplete() throws {
    let navigation = SettingsNavigation()
    navigation.destination = .general
    var settingsOpenedCount = 0
    let catalog = MutableBrowserCatalogStub(discovered: [AppModelTestFixtures.discoveredChrome])
    let prefs = AppModelTestPreferencesStub()
    prefs.set(Onboarding.completedStep, forKey: PreferenceKey.onboardingStep)
    prefs.set(Onboarding.currentVersion, forKey: PreferenceKey.onboardingVersion)

    let model: AppModel = {
      let activity = ChooserPresentationActivity()
      let handler = AppComposition.makePermissionGuideReturnHandler(
        activity: activity,
        navigation: navigation,
        openSettings: { settingsOpenedCount += 1 },
        focusWelcome: { XCTFail("Completed onboarding must open Settings -> Browsers, not Welcome") }
      )
      let instance = makeGuideModel(
        config: AppModelTestFixtures.editableConfig,
        catalog: catalog,
        preferences: prefs,
        onReturn: handler
      )
      activity.model = instance
      return instance
    }()
    model.load()
    XCTAssertTrue(model.isOnboardingComplete)

    model.permissionGuide.returnToPickVia()

    XCTAssertEqual(navigation.destination, .browsers)
    XCTAssertEqual(settingsOpenedCount, 1)
  }

  func testSettingsHelperTerminationWatcherPreservesHelperDuringActivePermissionGuide() async throws {
    var windowsVisible = false
    var terminateCount = 0
    let guide = PermissionGuideCoordinator(
      onReturnToPickVia: {
        windowsVisible = true
      }
    )
    let watcher = SettingsHelperTerminationWatcher(
      permissionGuide: guide,
      hasVisibleWindows: { windowsVisible },
      terminate: { terminateCount += 1 }
    )
    watcher.start()

    // Closing Settings/Welcome while a permission guide session is active keeps the helper alive.
    guide.presentFilesAndFolders(browsers: [AppModelTestFixtures.chrome])
    windowsVisible = false
    watcher.evaluateTermination()
    XCTAssertEqual(terminateCount, 0)

    // Returning to PickVia synchronously clears session and re-opens a window before async termination check.
    guide.returnToPickVia()
    await Task.yield()
    try await Task.sleep(for: .milliseconds(25))
    XCTAssertTrue(windowsVisible)
    XCTAssertEqual(terminateCount, 0)

    // Closing the window and then dismissing the permission guide terminates the helper.
    guide.presentFilesAndFolders(browsers: [AppModelTestFixtures.chrome])
    windowsVisible = false
    watcher.evaluateTermination()
    XCTAssertEqual(terminateCount, 0)

    guide.dismiss()
    try await waitUntil { terminateCount == 1 }
    XCTAssertEqual(terminateCount, 1)
  }

  func testSettingsHelperTerminationWatcherPreservesHelperWhileRescanning() async throws {
    let catalog = MutableBrowserCatalogStub(discovered: [AppModelTestFixtures.discoveredChrome])
    let model = makeGuideModel(catalog: catalog)
    let guide = model.permissionGuide
    let rescanState = WatcherRescanStateSpy()
    var terminateCount = 0

    let watcher = SettingsHelperTerminationWatcher(
      permissionGuide: guide,
      isEnabled: true,
      hasVisibleWindows: { rescanState.windowsVisible },
      isRescanning: { rescanState.isRescanning },
      terminate: { terminateCount += 1 }
    )
    watcher.start()

    rescanState.isRescanning = true
    rescanState.windowsVisible = false
    watcher.evaluateTermination()
    try await Task.sleep(for: .milliseconds(25))
    XCTAssertEqual(terminateCount, 0)

    rescanState.isRescanning = false
    try await waitUntil { terminateCount == 1 }
    XCTAssertEqual(terminateCount, 1)
  }

  func testSettingsHelperTerminationWatcherPreservesHelperWhileUpdatingFileDefault() async throws {
    var gate: CheckedContinuation<Void, Never>?
    let fileDefaults = SuspendedFileDefaultServiceSpy {
      await withCheckedContinuation { continuation in
        gate = continuation
      }
    }
    let policySettings = RoutingPolicySettings(fileDefaultHandler: fileDefaults)
    let guide = PermissionGuideCoordinator()
    let windowState = WatcherRescanStateSpy()
    var terminateCount = 0

    let watcher = SettingsHelperTerminationWatcher(
      permissionGuide: guide,
      isEnabled: true,
      hasVisibleWindows: { windowState.windowsVisible },
      isRescanning: { policySettings.isUpdatingFileDefault },
      terminate: { terminateCount += 1 }
    )
    watcher.start()

    let addTask = Task {
      try await policySettings.addFileHandlers(for: [.fileExtension("pdf")], setPickViaAsDefault: true)
    }
    while gate == nil { await Task.yield() }
    XCTAssertTrue(policySettings.isUpdatingFileDefault)

    windowState.windowsVisible = false
    watcher.evaluateTermination()
    try await Task.sleep(for: .milliseconds(25))
    XCTAssertEqual(terminateCount, 0)

    gate?.resume()
    gate = nil
    _ = try await addTask.value
    try await waitUntil { terminateCount == 1 }
    XCTAssertEqual(terminateCount, 1)
  }

  func testSettingsWindowReactivatorFiresOnlyOnTrueToFalseTransitionWhenWindowIsVisible() async throws {
    let modalState = WatcherRescanStateSpy()
    var reactivateCount = 0

    let reactivator = SettingsWindowReactivator(
      isEnabled: true,
      isModalActive: { modalState.isRescanning },
      hasVisibleWindow: { modalState.windowsVisible },
      reactivate: { reactivateCount += 1 }
    )
    reactivator.start()

    // Initial state and false -> true transition do not reactivate.
    try await Task.sleep(for: .milliseconds(25))
    XCTAssertEqual(reactivateCount, 0)

    modalState.isRescanning = true
    try await Task.sleep(for: .milliseconds(25))
    XCTAssertEqual(reactivateCount, 0)

    // true -> false with a visible window reactivates exactly once.
    modalState.windowsVisible = true
    modalState.isRescanning = false
    try await waitUntil { reactivateCount == 1 }
    XCTAssertEqual(reactivateCount, 1)

    // true -> false with no visible window does NOT reactivate or resurrect a window.
    modalState.isRescanning = true
    try await Task.sleep(for: .milliseconds(25))
    modalState.windowsVisible = false
    modalState.isRescanning = false
    try await Task.sleep(for: .milliseconds(35))
    XCTAssertEqual(reactivateCount, 1)
  }

  func testSettingsWindowReactivatorTracksRoutingPolicySettingsFileDefaultUpdates() async throws {
    var gate: CheckedContinuation<Void, Never>?
    let fileDefaults = SuspendedFileDefaultServiceSpy {
      await withCheckedContinuation { continuation in
        gate = continuation
      }
    }
    let policySettings = RoutingPolicySettings(fileDefaultHandler: fileDefaults)
    let windowState = WatcherRescanStateSpy()
    windowState.windowsVisible = true
    var reactivateCount = 0

    let reactivator = SettingsWindowReactivator(
      isEnabled: true,
      isModalActive: { policySettings.isUpdatingFileDefault },
      hasVisibleWindow: { windowState.windowsVisible },
      reactivate: { reactivateCount += 1 }
    )
    reactivator.start()

    let addTask = Task {
      try await policySettings.addFileHandlers(for: [.fileExtension("pdf")], setPickViaAsDefault: true)
    }
    while gate == nil { await Task.yield() }
    XCTAssertTrue(policySettings.isUpdatingFileDefault)
    try await Task.sleep(for: .milliseconds(25))
    XCTAssertEqual(reactivateCount, 0)

    gate?.resume()
    gate = nil
    _ = try await addTask.value
    try await waitUntil { reactivateCount == 1 }
    XCTAssertEqual(reactivateCount, 1)
  }

  private func makeGuideModel(
    config: PickViaConfig = AppModelTestFixtures.editableConfig,
    store: AppModelTestConfigStoreStub? = nil,
    catalog: MutableBrowserCatalogStub,
    preferences: AppModelTestPreferencesStub = AppModelTestPreferencesStub(),
    safariProfilePreferences: SafariProfilePreferences = SafariProfilePreferences(),
    safariProfileRouter: any SafariProfileRouting = SafariRouterSpy(results: [.success([])]),
    presenter: any PermissionGuidePresenting = NoopPermissionGuidePresenter(),
    openedURLs: @escaping @MainActor (URL) -> Void = { _ in },
    onSafariPrompt: @escaping @MainActor () -> Void = {},
    onReturn: @escaping @MainActor () -> Void = {},
    gate: ControlledPollGate? = nil
  ) -> AppModel {
    let configStore = store ?? AppModelTestConfigStoreStub(config: config)
    let snapshot = MutableTargetSnapshot()
    let settings = RoutingPolicySettings()
    let model = AppModel(
      configStore: configStore,
      browserCatalog: catalog,
      mailCatalog: MissingMailCatalog(),
      preferences: preferences,
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
      routing: AppModelTestRoutingSpy(),
      targetSnapshot: snapshot,
      routingPolicySettings: settings,
      safariProfilePreferences: safariProfilePreferences,
      safariProfileRouter: safariProfileRouter,
      permissionGuidePresenter: presenter,
      openSystemSettingsURL: openedURLs,
      onReturnFromPermissionGuide: onReturn,
      permissionGuidePollInterval: .milliseconds(1),
      permissionGuideSleep: { duration in
        if let gate {
          try await gate.sleep(duration)
        } else {
          try await Task.sleep(for: .seconds(86400))
        }
      }
    )
    model.permissionGuide.requestSafariAccessibilityPrompt = onSafariPrompt
    return model
  }

  private func browserApplication(
    id: String,
    name: String,
    family: BrowserFamily = .chromium
  ) -> RoutedApplication {
    RoutedApplication(
      id: id,
      family: family,
      displayName: name,
      bundleIdentifier: id,
      applicationURL: URL(fileURLWithPath: "/Applications/\(name).app"),
      executableURL: nil,
      isAvailable: true
    )
  }

  private func profileTarget(
    id: String,
    browser: RoutedApplication,
    profileID: String
  ) -> RouteTarget {
    RouteTarget(
      id: id,
      browserID: browser.id,
      label: profileID,
      profileIdentifier: profileID,
      profileDisplayName: profileID,
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
  }

  private func waitUntil(
    timeout: Duration = .seconds(2),
    condition: @escaping @MainActor () -> Bool
  ) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
      if ContinuousClock.now >= deadline {
        XCTFail("Timed out waiting for condition")
        return
      }
      await Task.yield()
      try await Task.sleep(for: .milliseconds(5))
    }
  }
}

@MainActor
private final class PermissionGuidePresenterSpy: PermissionGuidePresenting {
  private(set) var showCount = 0
  private(set) var updateCount = 0
  private(set) var dismissCount = 0

  func show(coordinator: PermissionGuideCoordinator) { showCount += 1 }
  func update(coordinator: PermissionGuideCoordinator) { updateCount += 1 }
  func dismiss() { dismissCount += 1 }
}

private final class MutableBrowserCatalogStub: BrowserDiscovering, @unchecked Sendable {
  private let lock = NSLock()
  private var _discovered: [DiscoveredBrowser]
  private var _scanResultCallCount = 0
  private var _targetedScanBundleIdentifiers: [String] = []

  var discovered: [DiscoveredBrowser] {
    get { lock.withLock { _discovered } }
    set { lock.withLock { _discovered = newValue } }
  }

  var scanResultCallCount: Int {
    lock.withLock { _scanResultCallCount }
  }

  var targetedScanBundleIdentifiers: [String] {
    lock.withLock { _targetedScanBundleIdentifiers }
  }

  init(discovered: [DiscoveredBrowser]) {
    _discovered = discovered
  }

  func resetScanCounts() {
    lock.withLock {
      _scanResultCallCount = 0
      _targetedScanBundleIdentifiers.removeAll()
    }
  }

  func scanResult() -> BrowserScanResult {
    lock.withLock {
      _scanResultCallCount += 1
      return BrowserScanResult(browsers: _discovered)
    }
  }

  func scanResult(for bundleIdentifier: String) -> DiscoveredBrowser? {
    lock.withLock {
      _targetedScanBundleIdentifiers.append(bundleIdentifier)
      return _discovered.first { $0.application.bundleIdentifier == bundleIdentifier }
    }
  }

  func reconcile(discovered: [DiscoveredBrowser], with config: PickViaConfig) -> PickViaConfig {
    BrowserCatalog.reconcile(discovered: discovered, with: config)
  }
}

@MainActor
private final class SafariRouterSpy: SafariProfileRouting, @unchecked Sendable {
  private var results: [Result<[SafariProfileMenuItem], Error>]
  var onRefresh: (@MainActor () async throws -> [SafariProfileMenuItem])?
  private(set) var refreshCallCount = 0

  init(
    results: [Result<[SafariProfileMenuItem], Error>],
    onRefresh: (@MainActor () async throws -> [SafariProfileMenuItem])? = nil
  ) {
    self.results = results
    self.onRefresh = onRefresh
  }

  func refresh() async throws -> [SafariProfileMenuItem] {
    refreshCallCount += 1
    if let onRefresh {
      return try await onRefresh()
    }
    let index = min(refreshCallCount - 1, results.count - 1)
    return try results[index].get()
  }

  func refreshIfRunning() async throws -> [SafariProfileMenuItem]? { nil }
  func open(url: URL, applicationURL: URL, menuIdentifier: String) async throws -> Int32 { 1 }
}

private actor ControlledPollGate {
  private var waiters: [(id: UUID, continuation: CheckedContinuation<Void, Error>)] = []
  private var calls = 0

  func sleep(_ duration: Duration) async throws {
    let waiterID = UUID()
    calls += 1
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        waiters.append((waiterID, continuation))
      }
    } onCancel: {
      Task { await self.cancelWaiter(id: waiterID) }
    }
  }

  func sleepCallCount() -> Int { calls }

  func waitForWaiters(count: Int) async {
    while calls < count || waiters.isEmpty {
      await Task.yield()
      try? await Task.sleep(for: .milliseconds(2))
    }
  }

  func advanceNext() {
    guard !waiters.isEmpty else { return }
    let entry = waiters.removeFirst()
    entry.continuation.resume()
  }

  private func cancelWaiter(id: UUID) {
    guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
    let entry = waiters.remove(at: index)
    entry.continuation.resume(throwing: CancellationError())
  }
}

@Observable
@MainActor
private final class WatcherRescanStateSpy {
  var isRescanning = false
  @ObservationIgnored var windowsVisible = true
}

@MainActor
private final class SuspendedFileDefaultServiceSpy: FileDefaultHandlerServicing {
  private let suspend: @MainActor () async -> Void

  init(suspend: @escaping @MainActor () async -> Void) {
    self.suspend = suspend
  }

  func status(for match: FileMatch) -> FileDefaultStatus { .unknown }

  func setPickViaAsDefault(for match: FileMatch) async throws {
    await suspend()
  }

  func setDefaultApplication(at applicationURL: URL, for match: FileMatch) async throws {
    await suspend()
  }
}
