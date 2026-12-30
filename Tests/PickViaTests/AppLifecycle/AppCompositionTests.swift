import Foundation
import PickViaCore
import XCTest

@testable import PickVia
@testable import PickViaRuntime

#if PICKVIA_E2E_AUTOMATION
  import Darwin
#endif

@MainActor
final class AppCompositionTests: XCTestCase {
  func testReleaseNotesRecognizeEarlierOnboardingMarkersBeforeMigration() {
    let firstLaunch = AppModelTestPreferencesStub()
    XCTAssertFalse(ReleaseUpdates.hasPriorSetup(firstLaunch))

    let v1Completed = AppModelTestPreferencesStub()
    v1Completed.set(4, forKey: PreferenceKey.onboardingStep)
    XCTAssertTrue(ReleaseUpdates.hasPriorSetup(v1Completed))

    let v2Started = AppModelTestPreferencesStub()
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
    }

    func testManualE2ECompositionUsesInteractiveChooserOnlyWithExplicitOptIn() {
      let ordinary = CompositionChooserSpy()
      for value: String? in [nil, "true", "1"] {
        let composition = AppComposition.makeChooser(
          ordinary: ordinary,
          e2eControl: CompositionE2EFixtures.control,
          statusWriter: CompositionE2EStatusWriterSpy(),
          environment: value.map { ["PICKVIA_E2E_MANUAL_UI": $0] } ?? [:]
        )
        if value == "1" {
          XCTAssertTrue((composition as AnyObject) === ordinary)
        } else {
          XCTAssertTrue(composition is E2EChooserPresenter)
        }
      }
    }

    func testE2ECatalogUsesIsolatedHomeWhenProfileGrantIsMissing() throws {
      let isolatedHome = CompositionE2EFixtures.supportDirectory
      let isolatedMarker = isolatedHome.appending(
        path: "Library/Application Support/Google/Chrome/Local State"
      )
      let fileSystem = CompositionRecordingFileSystem()
      let chrome = try XCTUnwrap(
        BrowserDescriptor.supported.first { $0.bundleIdentifier == "com.google.Chrome" }
      )
      let control = CompositionE2EFixtures.control
      let catalog = E2EApplicationEnvironment.browserCatalog(
        control: control,
        descriptors: [chrome],
        applicationLocator: CompositionApplicationLocator(applications: [
          chrome.bundleIdentifier: URL(fileURLWithPath: "/Applications/Google Chrome.app")
        ]),
        fileSystem: fileSystem
      )

      let scan = catalog.scanResult()
      XCTAssertEqual(fileSystem.readURLs, [isolatedMarker])
      XCTAssertEqual(scan.browsers.first?.profiles, [])
    }

    func testE2EPreferencesAreEphemeralAndNotSharedAcrossInstances() throws {
      let first = try XCTUnwrap(AppComposition.makePreferences() as? E2EEphemeralPreferences)
      let second = AppComposition.makePreferences()
      first.set(true, forKey: "ephemeral-bool")
      first.set(42, forKey: "ephemeral-integer")

      XCTAssertEqual(first.bool(forKey: "ephemeral-bool"), true)
      XCTAssertEqual(first.integer(forKey: "ephemeral-integer"), 42)
      XCTAssertNil(second.bool(forKey: "ephemeral-bool"))
      XCTAssertNil(second.integer(forKey: "ephemeral-integer"))
    }
  #endif

  func testRoutingUsesAuthoritativeStartupSnapshotWithoutReloadingDisk() throws {
    let chooser = CompositionChooserSpy()
    let stale = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [AppModelTestFixtures.browser],
      targets: [AppModelTestFixtures.target(isEnabled: false)]
    )
    let store = AppModelTestConfigStoreStub(config: stale)
    let model = AppComposition.makeModel(
      configStore: store,
      browserCatalog: AppModelTestBrowserCatalogStub(reconciled: AppModelTestFixtures.config),
      mailCatalog: AppModelTestMailCatalogStub.passthrough,
      preferences: AppModelTestPreferencesStub(),
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
      chooser: chooser,
      launcher: CompositionLauncherSpy()
    )

    model.load()
    model.accept(url: URL(string: "https://example.com/current")!)

    XCTAssertEqual(store.loadCallCount, 1)
    XCTAssertEqual(chooser.presentedTargetIDs.last, [AppModelTestFixtures.target().id])
  }

  func testQueuedURLWaitsWhileSettingsOpenAndAppearsAfterRetainedRequestCompletes() throws {
    let chooser = CompositionChooserSpy()
    let model = makeWebAndMailModel(chooser: chooser)
    model.load()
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
    let model = makeWebAndMailModel(chooser: chooser)
    model.load()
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

  func testLiveRoutingPresentationReplacesIdlePreview() throws {
    let chooser = CompositionChooserSpy()
    let model = makeWebAndMailModel(chooser: chooser)
    model.load()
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

  func testGeneralDefaultsDriveTheLiveChooserAndPersistEdits() async throws {
    let preferences = AppModelTestPreferencesStub()
    preferences.set(false, forKey: PreferenceKey.showsURLInChooser)
    preferences.set(2, forKey: PreferenceKey.chooserDensity)
    preferences.set(true, forKey: PreferenceKey.reducesPickerMotion)
    preferences.set(false, forKey: PreferenceKey.usesLiquidGlass)
    let chooser = ChooserPanelController(showsURLProvider: { preferences.bool(forKey: PreferenceKey.showsURLInChooser) ?? true },
      densityProvider: { .fromPersistedValue(preferences.integer(forKey: PreferenceKey.chooserDensity)) },
      usesLiquidGlassProvider: { preferences.bool(forKey: PreferenceKey.usesLiquidGlass) ?? true })
    let model = AppComposition.makeModel(configStore: AppModelTestConfigStoreStub(config: AppModelTestFixtures.config),
      browserCatalog: AppModelTestBrowserCatalogStub(), mailCatalog: AppModelTestMailCatalogStub.passthrough, preferences: preferences,
      defaultBrowser: AppModelTestDefaultBrowserSpy(), loginItem: AppModelTestLoginItemStub(), chooser: chooser,
      launcher: CompositionLauncherSpy())
    model.load()

    let activity = ChooserPresentationActivity()
    activity.model = model
    activity.chooser = chooser
    activity.observeAppearanceChanges()

    XCTAssertEqual(model.chooserDensity, .spacious)
    XCTAssertTrue(model.reducesPickerMotion)
    XCTAssertFalse(model.usesLiquidGlass)
    XCTAssertFalse(model.showsURLInChooser)
    model.previewChooser(kind: .web)
    XCTAssertFalse(chooser.showsURLForCurrentPresentation)
    XCTAssertEqual(chooser.densityForCurrentPresentation, .spacious)
    XCTAssertFalse(chooser.usesLiquidGlassForCurrentPresentation)
    let panel = chooser.panelIdentifierForTesting

    model.showsURLInChooser = true
    model.chooserDensity = .balanced
    model.reducesPickerMotion = false
    model.usesLiquidGlass = true
    XCTAssertEqual(preferences.bool(forKey: PreferenceKey.showsURLInChooser), true)
    XCTAssertEqual(preferences.integer(forKey: PreferenceKey.chooserDensity), ChooserDensity.balanced.rawValue)
    XCTAssertEqual(preferences.bool(forKey: PreferenceKey.reducesPickerMotion), false)
    XCTAssertEqual(preferences.bool(forKey: PreferenceKey.usesLiquidGlass), true)
    await withCheckedContinuation { continuation in
      DispatchQueue.main.async { continuation.resume() }
    }
    XCTAssertTrue(chooser.usesLiquidGlassForCurrentPresentation)
    XCTAssertEqual(chooser.panelIdentifierForTesting, panel)
    XCTAssertTrue(chooser.hasActivePresentation)
    model.usesLiquidGlass = false
    await withCheckedContinuation { continuation in
      DispatchQueue.main.async { continuation.resume() }
    }
    XCTAssertFalse(chooser.usesLiquidGlassForCurrentPresentation)
    chooser.dismiss()
    model.previewChooser(kind: .web)
    XCTAssertTrue(chooser.showsURLForCurrentPresentation)
    XCTAssertEqual(chooser.densityForCurrentPresentation, .balanced)
    chooser.dismiss()
  }

  func testMixedWebAndMailRequestsRemainOrdered() throws {
    let chooser = CompositionChooserSpy()
    let model = makeWebAndMailModel(chooser: chooser)
    model.load()
    let first = try XCTUnwrap(URL(string: "https://example.com/first"))
    let second = try XCTUnwrap(URL(string: "mailto:second@example.com"))
    let third = try XCTUnwrap(URL(string: "https://example.com/third"))

    model.accept(url: first)
    model.accept(url: second)
    model.accept(url: third)
    chooser.cancel()
    chooser.cancel()

    XCTAssertEqual(chooser.presentedRequests.map(\.url), [first, second, third])
    XCTAssertEqual(chooser.presentedRequests.map(\.kind), [.web, .mail, .web])
    XCTAssertEqual(
      chooser.presentedTargetIDs,
      [
        ["work"],
        [AppModelTestFixtures.appleMailTarget.id],
        ["work"],
      ]
    )
  }

  func testLinkPreviewRetainsItsDecisionAndRejectsAMismatchedInput() async throws {
    let chooser = CompositionChooserSpy()
    let launcher = CompositionLauncherSpy()
    let model = makeWebAndMailModel(chooser: chooser, launcher: launcher)
    model.load()
    let url = try XCTUnwrap(URL(string: "https://preview.fixture.invalid/page?q=a%2Bb#exact"))
    let policy = RoutingPolicy(usualAction: .open("work"))
    let context = RoutingContext()

    let result = await model.previewRoutingPolicy(policy, url: url, kind: .web, context: context)
    let decision = try result.get()
    XCTAssertEqual(decision.request.url, url)
    XCTAssertEqual(decision.outcome, .open("work"))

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
    model.load()
    let saved = settings.policies
    let samples: [(RouteKind, String, RouteTarget.ID)] = [
      (.web, "https://preview.fixture.invalid/draft?q=a%2Bb#exact", "work"),
      (.mail, "mailto:person@preview.fixture.invalid?subject=Draft%2Bpreview", AppModelTestFixtures.appleMailTarget.id),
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

  func testPreviewSelectionDismissesWithoutLaunching() async throws {
    let samples: [(RouteKind, RouteTarget.ID)] = [
      (.web, "work"), (.mail, AppModelTestFixtures.appleMailTarget.id),
    ]
    for (kind, targetID) in samples {
      let chooser = CompositionChooserSpy()
      let launcher = CompositionLauncherSpy()
      let model = makeWebAndMailModel(chooser: chooser, launcher: launcher)
      model.load()
      model.previewChooser(kind: kind)
      let request = try XCTUnwrap(chooser.presentedRequests.first)
      XCTAssertEqual(request.kind, kind)
      XCTAssertTrue(request.isPreview)
      chooser.select(targetID: targetID)
      XCTAssertEqual(chooser.dismissCallCount, 1)
      let launchCount = await launcher.launchCount
      XCTAssertEqual(launchCount, 0)
    }
  }

  private func makeWebAndMailModel(
    chooser: CompositionChooserSpy,
    launcher: CompositionLauncherSpy = CompositionLauncherSpy(),
    settings: RoutingPolicySettings = RoutingPolicySettings()
  ) -> AppModel {
    AppComposition.makeModel(
      configStore: AppModelTestConfigStoreStub(config: AppModelTestFixtures.webAndMailConfig),
      browserCatalog: AppModelTestBrowserCatalogStub(),
      mailCatalog: AppModelTestMailCatalogStub.passthrough,
      preferences: AppModelTestPreferencesStub(),
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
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
  }

  private final class CompositionRecordingFileSystem: FileSystem, @unchecked Sendable {
    private(set) var readURLs: [URL] = []

    func createDirectory(at url: URL) throws {}
    func fileExists(at url: URL) -> Bool { false }
    func read(from url: URL) throws -> Data {
      readURLs.append(url)
      throw CocoaError(.fileNoSuchFile)
    }
    func writeAtomically(_ data: Data, to url: URL) throws {}
    func moveItem(at source: URL, to destination: URL) throws {}
    func replaceItem(at destination: URL, with source: URL) throws {}
  }

  private struct CompositionApplicationLocator: ApplicationLocating {
    let applications: [String: URL]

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
  ) async throws {
    launchCount += 1
  }
}
