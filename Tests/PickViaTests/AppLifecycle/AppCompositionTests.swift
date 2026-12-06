import Foundation
import PickViaCore
import XCTest

@testable import PickVia

#if PICKVIA_E2E_AUTOMATION
  import Darwin
#endif

@MainActor
final class AppCompositionTests: XCTestCase {
  func testReleaseNotesRecognizeEarlierOnboardingMarkersBeforeMigration() {
    let firstLaunch = CompositionPreferencesStub()
    XCTAssertFalse(ReleaseUpdates.hasPriorSetup(firstLaunch))

    let v1Completed = CompositionPreferencesStub()
    v1Completed.set(4, forKey: PreferenceKey.onboardingStep)
    XCTAssertTrue(ReleaseUpdates.hasPriorSetup(v1Completed))

    let v2Started = CompositionPreferencesStub()
    v2Started.set(2, forKey: PreferenceKey.onboardingVersion)
    XCTAssertTrue(ReleaseUpdates.hasPriorSetup(v2Started))
  }

  #if PICKVIA_E2E_AUTOMATION
    func testMalformedE2EEnvironmentInvokesFailureWithoutReturningControl() {
      var failureCallCount = 0

      let control = E2EApplicationEnvironment.validatedControl(
        environment: [:],
        onFailure: { failureCallCount += 1 }
      )

      XCTAssertNil(control)
      XCTAssertEqual(failureCallCount, 1)
    }

    func testE2EControlFailureUsesFixedURLFreeDiagnosticAndEXConfig() {
      var diagnostics: [String] = []
      var exitStatuses: [Int32] = []

      E2EControlFailure.terminateProcess(
        writeDiagnostic: { diagnostics.append($0) },
        terminate: { exitStatuses.append($0) }
      )

      XCTAssertEqual(diagnostics, ["PickVia E2E configuration is invalid.\n"])
      XCTAssertEqual(exitStatuses, [Int32(EX_CONFIG)])
      XCTAssertFalse(diagnostics[0].contains("://"))
      XCTAssertFalse(diagnostics[0].contains("PICKVIA_E2E_"))
      XCTAssertFalse(diagnostics[0].contains("/private/tmp"))
    }

    func testValidE2EEnvironmentDoesNotInvokeFailure() throws {
      let root = URL(
        fileURLWithPath: "/private/tmp/pickvia-e2e-composition-\(UUID().uuidString)",
        isDirectory: true
      )
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
      defer { try? FileManager.default.removeItem(at: root) }
      var failureCallCount = 0

      let control = E2EApplicationEnvironment.validatedControl(
        environment: CompositionE2EFixtures.environment(supportDirectory: root),
        onFailure: { failureCallCount += 1 }
      )

      XCTAssertEqual(control?.applicationSupportDirectory, root)
      XCTAssertEqual(failureCallCount, 0)
    }

    func testE2ECompositionWrapsOrdinaryChooser() {
      let composition = AppComposition.makeChooser(
        ordinary: CompositionChooserSpy(),
        e2eControl: CompositionE2EFixtures.control,
        statusWriter: CompositionE2EStatusWriterSpy(),
        environment: [:]
      )

      XCTAssertTrue(composition is E2EChooserPresenter)
    }

    func testManualE2ECompositionUsesInteractiveChooserOnlyWithExplicitOptIn() {
      let ordinary = CompositionChooserSpy()
      for value in ["0", "true", "1"] {
        let composition = AppComposition.makeChooser(
          ordinary: ordinary,
          e2eControl: CompositionE2EFixtures.control,
          statusWriter: CompositionE2EStatusWriterSpy(),
          environment: ["PICKVIA_E2E_MANUAL_UI": value]
        )
        if value == "1" {
          XCTAssertTrue((composition as AnyObject) === ordinary)
        } else {
          XCTAssertTrue(composition is E2EChooserPresenter)
        }
      }
    }

    func testE2ECatalogUsesIsolatedHomeWhenProfileGrantIsMissing() throws {
      let root = URL(
        fileURLWithPath: "/private/tmp/pickvia-e2e-catalog-\(UUID().uuidString)",
        isDirectory: true
      )
      let realHome = root.appending(path: "real-home", directoryHint: .isDirectory)
      let isolatedHome = root.appending(path: "isolated-home", directoryHint: .isDirectory)
      let realMarker = realHome.appending(
        path: "Library/Application Support/Google/Chrome/Local State"
      )
      let isolatedMarker = isolatedHome.appending(
        path: "Library/Application Support/Google/Chrome/Local State"
      )
      let sentinel = Data(
        #"{"profile":{"info_cache":{"Default":{"name":"Default"},"Profile 99":{"name":"REAL-HOME-SENTINEL"}}}}"#
          .utf8
      )
      let fileSystem = CompositionRecordingFileSystem(files: [realMarker: sentinel])
      let chrome = try XCTUnwrap(
        BrowserDescriptor.supported.first { $0.bundleIdentifier == "com.google.Chrome" }
      )
      let control = CompositionE2EFixtures.control(supportDirectory: isolatedHome)
      let catalog = E2EApplicationEnvironment.browserCatalog(
        control: control,
        descriptors: [chrome],
        applicationLocator: CompositionApplicationLocator(applications: [
          chrome.bundleIdentifier: URL(fileURLWithPath: "/Applications/Google Chrome.app")
        ]),
        fileSystem: fileSystem,
        profileRootAccess: MissingProfileAccessManager()
      )

      let scan = catalog.scanResult()
      let config = catalog.reconcile(discovered: scan.browsers, with: .initial)

      XCTAssertEqual(fileSystem.readURLs, [isolatedMarker])
      XCTAssertFalse(fileSystem.readURLs.contains(realMarker))
      XCTAssertEqual(scan.browsers.first?.profiles, [])
      XCTAssertFalse(config.targets.isEmpty)
      XCTAssertTrue(
        config.targets.allSatisfy {
          $0.profileIdentifier == nil
            && $0.profileDisplayName == nil
            && $0.profileIdentity == nil
            && $0.profileLaunchPath == nil
            && !$0.label.contains("REAL-HOME-SENTINEL")
        }
      )
    }

    func testE2EPreferencesAreEphemeralAndNotSharedAcrossInstances() {
      let first = AppComposition.makePreferences()
      let second = AppComposition.makePreferences()

      XCTAssertTrue(first is E2EEphemeralPreferences)
      XCTAssertTrue(second is E2EEphemeralPreferences)
      first.set(true, forKey: "ephemeral-bool")
      first.set(42, forKey: "ephemeral-integer")

      XCTAssertEqual(first.bool(forKey: "ephemeral-bool"), true)
      XCTAssertEqual(first.integer(forKey: "ephemeral-integer"), 42)
      XCTAssertNil(second.bool(forKey: "ephemeral-bool"))
      XCTAssertNil(second.integer(forKey: "ephemeral-integer"))
    }
  #endif

  #if !PICKVIA_E2E_AUTOMATION
    func testNormalCompositionStillUsesUserDefaultsPreferences() {
      XCTAssertTrue(AppComposition.makePreferences() is UserDefaultsPreferences)
    }
  #endif

  func testRoutingUsesAuthoritativeStartupSnapshotWithoutReloadingDisk() throws {
    let chooser = CompositionChooserSpy()
    let stale = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: CompositionFixtures.config.browsers,
      targets: [CompositionFixtures.copyTarget(isEnabled: false)]
    )
    let store = CompositionConfigStore(config: stale)
    let model = AppComposition.makeModel(
      configStore: store,
      browserCatalog: CompositionCatalogStub(
        scanResult: BrowserScanResult(browsers: [], profileAccessIssues: [], isAuthoritative: true),
        reconciled: CompositionFixtures.config
      ),
      mailCatalog: CompositionMailCatalogStub(),
      preferences: CompositionPreferencesStub(),
      defaultBrowser: CompositionDefaultBrowserStub(),
      loginItem: CompositionLoginItemStub(),
      chooser: chooser,
      launcher: CompositionLauncherSpy()
    )

    try model.load()
    model.accept(url: URL(string: "https://example.com/current")!)

    XCTAssertEqual(store.loadCallCount, 1)
    XCTAssertEqual(chooser.presentedTargetIDs.last, [CompositionFixtures.target.id])
  }

  func testSettingsCloseWithoutEditsRePresentsRetainedLiveRequest() throws {
    let chooser = CompositionChooserSpy()
    let model = AppComposition.makeModel(
      configStore: CompositionConfigStore(config: CompositionFixtures.config),
      browserCatalog: CompositionCatalogStub(),
      mailCatalog: CompositionMailCatalogStub(),
      preferences: CompositionPreferencesStub(),
      defaultBrowser: CompositionDefaultBrowserStub(),
      loginItem: CompositionLoginItemStub(),
      chooser: chooser,
      launcher: CompositionLauncherSpy()
    )
    try model.load()
    let url = try XCTUnwrap(URL(string: "https://example.com/retained"))

    model.accept(url: url)
    model.settingsDidClose()

    XCTAssertEqual(chooser.presentedRequests.map(\.url), [url, url])
  }

  func testQueuedURLWaitsWhileSettingsOpenAndAppearsAfterRetainedRequestCompletes() throws {
    let chooser = CompositionChooserSpy()
    let model = AppComposition.makeModel(
      configStore: CompositionConfigStore(config: CompositionFixtures.config),
      browserCatalog: CompositionCatalogStub(),
      mailCatalog: CompositionMailCatalogStub(),
      preferences: CompositionPreferencesStub(),
      defaultBrowser: CompositionDefaultBrowserStub(),
      loginItem: CompositionLoginItemStub(),
      chooser: chooser,
      launcher: CompositionLauncherSpy()
    )
    try model.load()
    let first = try XCTUnwrap(URL(string: "https://example.com/first"))
    let queued = try XCTUnwrap(URL(string: "https://example.com/queued"))

    model.accept(url: first)
    model.accept(url: queued)
    XCTAssertEqual(chooser.presentedRequests.map(\.url), [first])

    model.settingsDidClose()
    XCTAssertEqual(chooser.presentedRequests.map(\.url), [first, first])

    chooser.cancel()
    XCTAssertEqual(chooser.presentedRequests.map(\.url), [first, first, queued])
  }

  func testPreviewDoesNotReplaceActiveLiveRoutingPresentation() throws {
    let chooser = CompositionChooserSpy()
    let model = AppComposition.makeModel(
      configStore: CompositionConfigStore(config: CompositionFixtures.config),
      browserCatalog: CompositionCatalogStub(),
      mailCatalog: CompositionMailCatalogStub(),
      preferences: CompositionPreferencesStub(),
      defaultBrowser: CompositionDefaultBrowserStub(),
      loginItem: CompositionLoginItemStub(),
      chooser: chooser,
      launcher: CompositionLauncherSpy()
    )
    try model.load()
    let liveURL = try XCTUnwrap(URL(string: "https://example.com/live"))
    let subsequentURL = try XCTUnwrap(URL(string: "https://example.com/subsequent"))

    model.accept(url: liveURL)
    model.previewChooser(kind: .web)

    XCTAssertEqual(chooser.presentedRequests.map(\.url), [liveURL])

    chooser.cancel()
    model.accept(url: subsequentURL)

    XCTAssertEqual(chooser.dismissCallCount, 1)
    XCTAssertEqual(chooser.presentedRequests.map(\.url), [liveURL, subsequentURL])
  }

  func testPreviewSelectionDismissesWithoutLaunchingBrowser() async throws {
    let chooser = CompositionChooserSpy()
    let launcher = CompositionLauncherSpy()
    let model = AppComposition.makeModel(
      configStore: CompositionConfigStore(config: CompositionFixtures.config),
      browserCatalog: CompositionCatalogStub(),
      mailCatalog: CompositionMailCatalogStub(),
      preferences: CompositionPreferencesStub(),
      defaultBrowser: CompositionDefaultBrowserStub(),
      loginItem: CompositionLoginItemStub(),
      chooser: chooser,
      launcher: launcher
    )
    try model.load()

    model.previewChooser(kind: .web)
    chooser.select(targetID: CompositionFixtures.target.id)
    await Task.yield()

    XCTAssertEqual(
      chooser.presentedRequests.map(\.url),
      [
        URL(string: "https://pickvia.invalid/chooser-preview")!
      ])
    XCTAssertEqual(chooser.presentedRequests.map(\.isPreview), [true])
    XCTAssertEqual(chooser.dismissCallCount, 1)
    let launchCount = await launcher.launchCount
    XCTAssertEqual(launchCount, 0)
  }

  func testLiveRoutingPresentationReplacesIdlePreview() throws {
    let chooser = CompositionChooserSpy()
    let model = AppComposition.makeModel(
      configStore: CompositionConfigStore(config: CompositionFixtures.config),
      browserCatalog: CompositionCatalogStub(),
      mailCatalog: CompositionMailCatalogStub(),
      preferences: CompositionPreferencesStub(),
      defaultBrowser: CompositionDefaultBrowserStub(),
      loginItem: CompositionLoginItemStub(),
      chooser: chooser,
      launcher: CompositionLauncherSpy()
    )
    try model.load()
    let liveURL = try XCTUnwrap(URL(string: "https://example.com/live-priority"))

    model.previewChooser(kind: .web)
    model.accept(url: liveURL)

    XCTAssertEqual(
      chooser.presentedRequests.map(\.url),
      [
        URL(string: "https://pickvia.invalid/chooser-preview")!,
        liveURL,
      ])
    chooser.cancel()
    XCTAssertEqual(chooser.dismissCallCount, 1)
  }

  func testAppModelURLPreferenceIsResolvedByChooserForEachPreview() throws {
    let preferences = CompositionPreferencesStub()
    let chooser = ChooserPanelController(
      showsURLProvider: { preferences.bool(forKey: PreferenceKey.showsURLInChooser) ?? true }
    )
    let model = AppComposition.makeModel(
      configStore: CompositionConfigStore(config: CompositionFixtures.config),
      browserCatalog: CompositionCatalogStub(),
      mailCatalog: CompositionMailCatalogStub(),
      preferences: preferences,
      defaultBrowser: CompositionDefaultBrowserStub(),
      loginItem: CompositionLoginItemStub(),
      chooser: chooser,
      launcher: CompositionLauncherSpy()
    )
    try model.load()

    model.previewChooser(kind: .web)
    XCTAssertTrue(chooser.showsURLForCurrentPresentation)
    chooser.dismiss()

    model.showsURLInChooser = false
    model.previewChooser(kind: .web)
    XCTAssertFalse(chooser.showsURLForCurrentPresentation)
    chooser.dismiss()
  }

  func testAppModelDensityPreferenceIsResolvedByChooserForEachPreview() throws {
    let preferences = CompositionPreferencesStub()
    let chooser = ChooserPanelController(
      densityProvider: {
        ChooserDensity.fromPersistedValue(
          preferences.integer(forKey: PreferenceKey.chooserDensity)
        )
      }
    )
    let model = AppComposition.makeModel(
      configStore: CompositionConfigStore(config: CompositionFixtures.config),
      browserCatalog: CompositionCatalogStub(),
      mailCatalog: CompositionMailCatalogStub(),
      preferences: preferences,
      defaultBrowser: CompositionDefaultBrowserStub(),
      loginItem: CompositionLoginItemStub(),
      chooser: chooser,
      launcher: CompositionLauncherSpy()
    )
    try model.load()

    model.previewChooser(kind: .web)
    XCTAssertEqual(chooser.densityForCurrentPresentation, .compact)
    chooser.dismiss()

    model.chooserDensity = .spacious
    model.previewChooser(kind: .web)
    XCTAssertEqual(chooser.densityForCurrentPresentation, .spacious)
    chooser.dismiss()
  }

  func testGeneralDefaultsDriveTheLiveChooserAndPersistEdits() throws {
    let preferences = CompositionPreferencesStub()
    preferences.set(false, forKey: PreferenceKey.showsURLInChooser)
    preferences.set(2, forKey: PreferenceKey.chooserDensity)
    preferences.set(true, forKey: PreferenceKey.reducesPickerMotion)
    let chooser = ChooserPanelController(showsURLProvider: { preferences.bool(forKey: PreferenceKey.showsURLInChooser) ?? true },
      densityProvider: { .fromPersistedValue(preferences.integer(forKey: PreferenceKey.chooserDensity)) })
    let model = AppComposition.makeModel(configStore: CompositionConfigStore(config: CompositionFixtures.config),
      browserCatalog: CompositionCatalogStub(), mailCatalog: CompositionMailCatalogStub(), preferences: preferences,
      defaultBrowser: CompositionDefaultBrowserStub(), loginItem: CompositionLoginItemStub(), chooser: chooser,
      launcher: CompositionLauncherSpy())
    try model.load()

    XCTAssertEqual(model.chooserDensity, .spacious)
    XCTAssertTrue(model.reducesPickerMotion)
    XCTAssertFalse(model.showsURLInChooser)
    model.previewChooser(kind: .web)
    XCTAssertFalse(chooser.showsURLForCurrentPresentation)
    XCTAssertEqual(chooser.densityForCurrentPresentation, .spacious)
    chooser.dismiss()

    model.showsURLInChooser = true
    model.chooserDensity = .balanced
    model.reducesPickerMotion = false
    XCTAssertEqual(preferences.bool(forKey: PreferenceKey.showsURLInChooser), true)
    XCTAssertEqual(preferences.integer(forKey: PreferenceKey.chooserDensity), ChooserDensity.balanced.rawValue)
    XCTAssertEqual(preferences.bool(forKey: PreferenceKey.reducesPickerMotion), false)
  }

  func testCompositionInjectsProfileAccessManagerIntoAppModel() throws {
    let profileAccess = CompositionProfileAccessManagerSpy(
      persistence: ["com.google.Chrome": .persistent]
    )
    let model = AppComposition.makeModel(
      configStore: CompositionConfigStore(config: .initial),
      browserCatalog: CompositionCatalogStub(
        scanResult: CompositionFixtures.loadedChromeScan
      ),
      mailCatalog: CompositionMailCatalogStub(),
      preferences: CompositionPreferencesStub(),
      defaultBrowser: CompositionDefaultBrowserStub(),
      loginItem: CompositionLoginItemStub(),
      chooser: CompositionChooserSpy(),
      launcher: CompositionLauncherSpy(),
      profileAccess: profileAccess
    )

    try model.load()
    model.openProfileAccessManager()

    XCTAssertEqual(model.profileAccessRows.first?.hasStoredGrant, true)
    XCTAssertEqual(
      model.profileAccessRows.first?.state,
      .granted(profileCount: 1, persistence: .persistent)
    )
  }

  func testWebRequestReceivesOnlyWebTargets() throws {
    let chooser = CompositionChooserSpy()
    let model = makeWebAndMailModel(chooser: chooser)
    try model.load()

    model.accept(url: try XCTUnwrap(URL(string: "https://example.com/web")))

    XCTAssertEqual(chooser.presentedRequests.map(\.kind), [.web])
    XCTAssertEqual(chooser.presentedTargetIDs, [[CompositionFixtures.target.id]])
  }

  func testMailRequestReceivesOnlyMailTargets() throws {
    let chooser = CompositionChooserSpy()
    let model = makeWebAndMailModel(chooser: chooser)
    try model.load()

    model.accept(url: try XCTUnwrap(URL(string: "mailto:person@example.com")))

    XCTAssertEqual(chooser.presentedRequests.map(\.kind), [.mail])
    XCTAssertEqual(chooser.presentedTargetIDs, [[CompositionFixtures.mailTarget.id]])
  }

  func testMixedWebAndMailRequestsRemainOrdered() throws {
    let chooser = CompositionChooserSpy()
    let model = makeWebAndMailModel(chooser: chooser)
    try model.load()
    let first = try XCTUnwrap(URL(string: "https://example.com/first"))
    let second = try XCTUnwrap(URL(string: "mailto:second@example.com"))
    let third = try XCTUnwrap(URL(string: "https://example.com/third"))

    model.accept(url: first)
    model.accept(url: second)
    model.accept(url: third)
    chooser.cancel()
    chooser.cancel()

    XCTAssertEqual(chooser.presentedRequests.map(\.url), [first, second, third])
    XCTAssertEqual(
      chooser.presentedTargetIDs,
      [
        [CompositionFixtures.target.id],
        [CompositionFixtures.mailTarget.id],
        [CompositionFixtures.target.id],
      ]
    )
  }

  func testLinkPreviewRetainsItsDecisionAndRejectsAMismatchedInput() async throws {
    let chooser = CompositionChooserSpy()
    let launcher = CompositionLauncherSpy()
    let model = makeWebAndMailModel(chooser: chooser, launcher: launcher)
    try model.load()
    let url = try XCTUnwrap(URL(string: "https://preview.fixture.invalid/page?q=a%2Bb#exact"))
    let policy = RoutingPolicy(usualAction: .open(CompositionFixtures.target.id))
    let context = RoutingContext()

    let result = await model.previewRoutingPolicy(policy, url: url, kind: .web, context: context)
    let decision = try result.get()
    XCTAssertEqual(decision.request.url, url)
    XCTAssertEqual(decision.outcome, .open(CompositionFixtures.target.id))

    let mismatched = await model.previewRoutingPolicy(policy, url: url, kind: .mail, context: context)
    XCTAssertEqual(mismatched, .failure(.invalidInput))
    XCTAssertTrue(chooser.presentedRequests.isEmpty)
    let launchCount = await launcher.launchCount
    XCTAssertEqual(launchCount, 0)
  }

  func testWebAndMailDraftPreviewsDoNotSaveOrDispatch() async throws {
    let chooser = CompositionChooserSpy()
    let launcher = CompositionLauncherSpy()
    let settings = RoutingPolicySettings()
    let model = makeWebAndMailModel(chooser: chooser, launcher: launcher, settings: settings)
    try model.load()
    let saved = settings.policies
    let samples: [(RouteKind, String, RouteTarget.ID)] = [
      (.web, "https://preview.fixture.invalid/draft?q=a%2Bb#exact", CompositionFixtures.target.id),
      (.mail, "mailto:person@preview.fixture.invalid?subject=Draft%2Bpreview", CompositionFixtures.mailTarget.id),
    ]
    for (kind, text, target) in samples {
      let url = try XCTUnwrap(URL(string: text))
      let rule = RoutingRule(name: "Draft", conditions: [.host("preview.fixture.invalid", includeSubdomains: false)],
        action: .open(target))
      let decision = try await model.previewRoutingPolicy(RoutingPolicy(rules: [rule]), url: url,
        kind: kind, context: RoutingContext()).get()
      XCTAssertEqual(decision.request.url, url)
      XCTAssertTrue(decision.request.isPreview)
      XCTAssertEqual(decision.matchedRuleID, rule.id)
      XCTAssertEqual(decision.outcome, .open(target))
    }
    XCTAssertEqual(settings.policies, saved)
    XCTAssertTrue(chooser.presentedRequests.isEmpty)
    let launchCount = await launcher.launchCount
    XCTAssertEqual(launchCount, 0)
  }

  func testProfileAccessDefersDeliveryAndKeepsTheArrivalSource() async throws {
    let chooser = CompositionChooserSpy()
    let launcher = CompositionLauncherSpy()
    let settings = RoutingPolicySettings()
    try settings.save(RoutingPolicy(rules: [
      .init(name: "Work", conditions: [.sourceApp("dev.fixture.Source")], action: .open(CompositionFixtures.target.id))
    ]), for: .web)
    let model = makeWebAndMailModel(chooser: chooser, launcher: launcher, settings: settings)
    try model.load()
    model.openProfileAccessManager()
    model.profileAccessDidPresent()
    XCTAssertTrue(model.isProfileAccessSurfaceActive)

    let url = try XCTUnwrap(URL(string: "https://source.fixture.invalid/during-profile-access"))
    model.accept(url: url, context: RoutingContext(sourceBundleIdentifier: "dev.fixture.Source"))
    let launchesDuringProfileAccess = await launcher.launchCount
    XCTAssertEqual(launchesDuringProfileAccess, 0)
    XCTAssertTrue(chooser.presentedRequests.isEmpty)

    model.profileAccessDidDismiss()
    for _ in 0..<80 where await launcher.launchCount == 0 { try await Task.sleep(for: .milliseconds(5)) }
    let launchesAfterDismissal = await launcher.launchCount
    XCTAssertEqual(launchesAfterDismissal, 1)
    XCTAssertTrue(chooser.presentedRequests.isEmpty)
  }

  func testShortcutsResolvesAStaleSavedIDWithoutAddingItToDestinationChoices() throws {
    let actions = PickViaShortcutActions(destinations: { kind in
      kind == .browser ? [PickViaShortcutDestination(id: "work", name: "Work Browser")] : []
    }, open: { _, _, _ in })
    let resolved = try actions.resolveSavedDestinations(["removed", "work"])
    XCTAssertEqual(resolved.map(\.id), ["removed", "work"])
    XCTAssertEqual(resolved.map(\.name), ["Unavailable PickVia destination", "Work Browser"])
    XCTAssertEqual(try actions.allDestinations().map(\.id), ["work"])
  }

  func testContextualChooserSettingsOpenMatchingDestination() {
    let navigation = SettingsNavigation()
    var openedDestinations: [SettingsDestination] = []
    let handler = AppComposition.makeChooserSettingsHandler(
      navigation: navigation,
      openSettings: { openedDestinations.append(navigation.destination) }
    )
    let controller = ChooserPanelController(openSettings: handler)

    controller.showSettings(for: .web)
    controller.showSettings(for: .mail)
    controller.showSettings(for: .file)

    XCTAssertEqual(openedDestinations, [.browsers, .mail, .files])
  }

  func testMailPreviewSelectionDismissesWithoutLaunching() async throws {
    let chooser = CompositionChooserSpy()
    let launcher = CompositionLauncherSpy()
    let model = makeWebAndMailModel(chooser: chooser, launcher: launcher)
    try model.load()

    model.previewChooser(kind: .mail)
    chooser.select(targetID: CompositionFixtures.mailTarget.id)
    await Task.yield()

    XCTAssertEqual(chooser.presentedRequests.map(\.kind), [.mail])
    XCTAssertEqual(
      chooser.presentedRequests.map(\.url),
      [URL(string: "mailto:pickvia-preview@invalid")!]
    )
    XCTAssertEqual(chooser.dismissCallCount, 1)
    let launchCount = await launcher.launchCount
    XCTAssertEqual(launchCount, 0)
  }

  private func makeWebAndMailModel(
    chooser: CompositionChooserSpy,
    launcher: CompositionLauncherSpy = CompositionLauncherSpy(),
    settings: RoutingPolicySettings = RoutingPolicySettings()
  ) -> AppModel {
    AppComposition.makeModel(
      configStore: CompositionConfigStore(config: CompositionFixtures.webAndMailConfig),
      browserCatalog: CompositionCatalogStub(),
      mailCatalog: CompositionMailCatalogStub(),
      preferences: CompositionPreferencesStub(),
      defaultBrowser: CompositionDefaultBrowserStub(),
      loginItem: CompositionLoginItemStub(),
      chooser: chooser,
      launcher: launcher,
      routingPolicySettings: settings
    )
  }
}

#if PICKVIA_E2E_AUTOMATION
  private enum CompositionE2EFixtures {
    static let supportDirectory = URL(
      fileURLWithPath: "/private/tmp/pickvia-e2e-composition",
      isDirectory: true
    )
    static let control = E2EControl(
      targetID: "com.microsoft.edgemac||normal",
      expectedBundleIdentifier: "com.microsoft.edgemac",
      expectedMode: .normal,
      sessionNonce: "session_0123456789",
      requestNonce: "request_0123456789",
      applicationSupportDirectory: supportDirectory,
      statusFIFO: supportDirectory.appending(path: "status.fifo"),
      provenanceFIFO: supportDirectory.appending(path: "provenance.fifo")
    )

    static func control(supportDirectory: URL) -> E2EControl {
      E2EControl(
        targetID: control.targetID,
        expectedBundleIdentifier: control.expectedBundleIdentifier,
        expectedMode: control.expectedMode,
        sessionNonce: control.sessionNonce,
        requestNonce: control.requestNonce,
        applicationSupportDirectory: supportDirectory,
        statusFIFO: supportDirectory.appending(path: "status.fifo"),
        provenanceFIFO: supportDirectory.appending(path: "provenance.fifo")
      )
    }

    static func environment(supportDirectory: URL) -> [String: String] {
      [
        E2EEnvironmentKey.targetID: control.targetID,
        E2EEnvironmentKey.bundleIdentifier: control.expectedBundleIdentifier,
        E2EEnvironmentKey.mode: control.expectedMode.rawValue,
        E2EEnvironmentKey.sessionNonce: control.sessionNonce,
        E2EEnvironmentKey.requestNonce: control.requestNonce,
        E2EEnvironmentKey.supportDirectory: supportDirectory.path,
        E2EEnvironmentKey.statusFIFO: supportDirectory.appending(path: "status.fifo").path,
        E2EEnvironmentKey.provenanceFIFO: supportDirectory.appending(path: "provenance.fifo").path,
      ]
    }
  }

  private final class CompositionRecordingFileSystem: FileSystem, @unchecked Sendable {
    private let files: [URL: Data]
    private(set) var readURLs: [URL] = []

    init(files: [URL: Data]) {
      self.files = files
    }

    func createDirectory(at url: URL) throws {}
    func fileExists(at url: URL) -> Bool { files[url] != nil }
    func read(from url: URL) throws -> Data {
      readURLs.append(url)
      guard let data = files[url] else { throw CocoaError(.fileNoSuchFile) }
      return data
    }
    func writeAtomically(_ data: Data, to url: URL) throws {}
    func moveItem(at source: URL, to destination: URL) throws {}
    func replaceItem(at destination: URL, with source: URL) throws {}
  }

  private final class CompositionApplicationLocator: ApplicationLocating, @unchecked Sendable {
    private let applications: [String: URL]

    init(applications: [String: URL]) {
      self.applications = applications
    }

    func applicationURL(forBundleIdentifier bundleIdentifier: String) -> URL? {
      applications[bundleIdentifier]
    }
  }

  private struct CompositionE2EStatusWriterSpy: E2EStatusWriting {
    func write(
      _ outcome: E2ESelectionOutcome,
      sessionNonce: String,
      to fifo: URL
    ) -> Bool {
      true
    }
  }
#endif

private final class CompositionConfigStore: ConfigStoring, @unchecked Sendable {
  let config: PickViaConfig
  private(set) var loadCallCount = 0

  init(config: PickViaConfig) {
    self.config = config
  }

  func load() throws -> PickViaConfig {
    loadCallCount += 1
    return config
  }
  @discardableResult
  func save(_ config: PickViaConfig) throws -> PickViaConfig { config }
}

private struct CompositionCatalogStub: BrowserDiscovering {
  let configuredScanResult: BrowserScanResult
  let reconciled: PickViaConfig?

  init(
    scanResult: BrowserScanResult = BrowserScanResult(
      browsers: [], profileAccessIssues: [], isAuthoritative: false),
    reconciled: PickViaConfig? = nil
  ) {
    self.configuredScanResult = scanResult
    self.reconciled = reconciled
  }

  func scanResult() -> BrowserScanResult { configuredScanResult }
  func reconcile(discovered: [DiscoveredBrowser], with config: PickViaConfig) -> PickViaConfig {
    reconciled ?? config
  }
}

private struct CompositionMailCatalogStub: MailDiscovering {
  func scanResult() -> MailScanResult {
    MailScanResult(applications: [], isAuthoritative: false)
  }

  func reconcile(_ scan: MailScanResult, with config: PickViaConfig) -> PickViaConfig {
    config
  }
}

@MainActor
private final class CompositionPreferencesStub: PreferencesStoring {
  private var booleans: [String: Bool] = [:]
  private var integers: [String: Int] = [:]

  func bool(forKey key: String) -> Bool? { booleans[key] }
  func integer(forKey key: String) -> Int? { integers[key] }
  func set(_ value: Bool, forKey key: String) { booleans[key] = value }
  func set(_ value: Int, forKey key: String) { integers[key] = value }
}

@MainActor
private final class CompositionDefaultBrowserStub: DefaultHandlerServicing {
  func status() -> DefaultHandlerStatus { .unknown }
  func requestDefault(for schemes: [String]) async throws {}
}

@MainActor
private final class CompositionLoginItemStub: LoginItemServicing {
  var isEnabled: Bool { false }
  func setEnabled(_ enabled: Bool) throws {}
}

@MainActor
private final class CompositionChooserSpy: ChooserPresenting {
  private(set) var presentedRequests: [RoutingRequest] = []
  private(set) var dismissCallCount = 0
  private(set) var presentedTargetIDs: [[RouteTarget.ID]] = []
  private var onSelection: ((RouteTarget.ID) -> Void)?
  private var onCancel: (() -> Void)?

  func captureChooserAnchor() -> ChooserAnchor? { nil }
  func expectRoutedApplicationActivation(at applicationURL: URL) {}

  func present(
    request: RoutingRequest,
    applications: [RoutedApplication],
    targets: [RouteTarget],
    error: LaunchFailure?,
    onSelection: @escaping (RouteTarget.ID) -> Void,
    onCancel: @escaping () -> Void
  ) {
    presentedRequests.append(request)
    presentedTargetIDs.append(targets.map(\.id))
    self.onSelection = onSelection
    self.onCancel = onCancel
  }

  func dismiss() {
    dismissCallCount += 1
    onSelection = nil
    onCancel = nil
  }

  func select(targetID: RouteTarget.ID) {
    onSelection?(targetID)
  }

  func cancel() {
    onCancel?()
  }
}

private actor CompositionLauncherSpy: RouteLaunching {
  private(set) var launchCount = 0

  func launch(
    url: URL,
    application: RoutedApplication,
    target: RouteTarget,
    discoveredChromiumProfile: RouteTarget?
  ) async throws -> BrowserLaunchObservation? {
    launchCount += 1
    return nil
  }
}

private final class CompositionProfileAccessManagerSpy: ProfileAccessManaging, @unchecked Sendable {
  private let persistences: [String: ProfileGrantPersistence]

  init(persistence: [String: ProfileGrantPersistence]) {
    persistences = persistence
  }

  func beginAccess(for bundleIdentifier: String) -> ProfileRootAccess {
    .missing
  }

  func installGrant(
    root: URL,
    for bundleIdentifier: String
  ) throws -> ProfileGrantPersistence {
    .persistent
  }

  func persistence(for bundleIdentifier: String) -> ProfileGrantPersistence? {
    persistences[bundleIdentifier]
  }

  func removeGrant(for bundleIdentifier: String) throws {}
}

private enum CompositionFixtures {
  static let browser = RoutedApplication(
    id: "com.google.Chrome",
    family: .chromium,
    displayName: "Google Chrome",
    bundleIdentifier: "com.google.Chrome",
    applicationURL: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
    executableURL: URL(
      fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"),
    isAvailable: true
  )
  static let target = RouteTarget(
    id: "work",
    browserID: browser.id,
    label: "Work",
    profileIdentifier: "Profile 1",
    profileDisplayName: "Work",
    mode: .normal,
    isEnabled: true,
    sortOrder: 0,
    origin: .detected,
    availability: .available
  )
  static let mailApplication = RoutedApplication(
    id: "com.apple.mail",
    displayName: "Mail",
    bundleIdentifier: "com.apple.mail",
    capabilities: [.mail(isAvailable: true)],
    applicationURL: URL(fileURLWithPath: "/System/Applications/Mail.app")
  )
  static let mailTarget = RouteTarget(
    id: RouteTarget.mailID(bundleIdentifier: mailApplication.bundleIdentifier),
    applicationID: mailApplication.id,
    label: mailApplication.displayName,
    isEnabled: true,
    sortOrder: 0,
    origin: .detected,
    availability: .available,
    capability: .mail
  )
  static let config = PickViaConfig(
    schemaVersion: PickViaConfig.currentSchemaVersion,
    applications: [browser],
    targets: [target]
  )
  static let webAndMailConfig = PickViaConfig(
    schemaVersion: PickViaConfig.currentSchemaVersion,
    applications: [browser, mailApplication],
    targets: [target, mailTarget]
  )
  static let loadedChromeScan = BrowserScanResult(
    browsers: [
      DiscoveredBrowser(
        application: browser,
        profiles: [
          DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil)
        ],
        metadataStatus: .loaded
      )
    ],
    profileAccessIssues: []
  )

  static func copyTarget(isEnabled: Bool) -> RouteTarget {
    RouteTarget(
      id: target.id,
      browserID: target.applicationID,
      label: target.label,
      profileIdentifier: target.profileIdentifier,
      profileDisplayName: target.profileDisplayName,
      mode: target.mode,
      isEnabled: isEnabled,
      sortOrder: target.sortOrder,
      origin: target.origin,
      availability: target.availability
    )
  }
}
