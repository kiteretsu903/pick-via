import AppKit
import CoreServices
import Foundation
import PickViaCore
import SwiftUI
import UniformTypeIdentifiers
import XCTest

@testable import PickVia

@MainActor
final class AppDelegateTests: XCTestCase {
  func testInteractiveLaunchRecognizesOnlyAnOrdinaryInitialOpen() {
    let open = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass),
      eventID: AEEventID(kAEOpenApplication), targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
      transactionID: AETransactionID(kAnyTransactionID))
    XCTAssertTrue(AppDelegate.isInteractiveLaunch(open, defaultLaunch: true))
    XCTAssertFalse(AppDelegate.isInteractiveLaunch(open, defaultLaunch: false))
    XCTAssertFalse(AppDelegate.isInteractiveLaunch(nil, defaultLaunch: true))
    for reason in [keyAELaunchedAsLogInItem, keyAELaunchedAsServiceItem] {
      open.setParam(NSAppleEventDescriptor(enumCode: FourCharCode(reason)), forKeyword: AEKeyword(keyAEPropData))
      XCTAssertFalse(AppDelegate.isInteractiveLaunch(open, defaultLaunch: true))
    }
  }
  func testWebContinuationDispatchesExactLinkWithHandoffOrigin() {
    let routing = AppDelegateRoutingSpy()
    let delegate = AppDelegate(model: makeModel(routing: routing), openSettings: {})
    let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
    let url = URL(string: "https://handoff.fixture.invalid/page?q=a%2Bb&tag=x&tag=y#exact")!
    activity.webpageURL = url
    XCTAssertTrue(delegate.application(.shared, continue: activity) { views in XCTAssertTrue(views.isEmpty) })
    XCTAssertEqual(routing.acceptedURLs.map(\.absoluteString), [url.absoluteString])
    XCTAssertEqual(routing.acceptedIntents, [.applyRules])
    XCTAssertEqual(routing.acceptedContexts, [RoutingContext()])

    activity.webpageURL = URL(string: "https://handoff.fixture.invalid:99999/path")
    XCTAssertFalse(delegate.application(.shared, continue: activity) { _ in XCTFail("Unexpected restoration") })
    activity.webpageURL = nil
    XCTAssertFalse(delegate.application(.shared, continue: activity) { _ in XCTFail("Unexpected restoration") })
    let unrelated = NSUserActivity(activityType: "dev.bozhenpeng.PickVia.fixture.unrelated")
    unrelated.webpageURL = url
    XCTAssertFalse(delegate.application(.shared, continue: unrelated) { _ in XCTFail("Unexpected restoration") })
    XCTAssertEqual(routing.acceptedURLs, [url])
  }

  #if PICKVIA_E2E_AUTOMATION
    func testE2ELaunchProvenanceContextUsesOnlyImmutableValidatedControlFields() {
      let control = E2EControl(
        targetID: "com.microsoft.edgemac||normal",
        expectedBundleIdentifier: "com.microsoft.edgemac",
        expectedMode: .normal,
        sessionNonce: "session_0123456789",
        requestNonce: "request_0123456789",
        applicationSupportDirectory: URL(
          fileURLWithPath: "/private/tmp/pickvia-e2e-app-delegate",
          isDirectory: true
        ),
        statusFIFO: URL(
          fileURLWithPath: "/private/tmp/pickvia-e2e-app-delegate/status.fifo"
        ),
        provenanceFIFO: URL(
          fileURLWithPath: "/private/tmp/pickvia-e2e-app-delegate/provenance.fifo"
        )
      )

      XCTAssertEqual(
        E2EApplicationEnvironment.launchProvenanceContext(control: control),
        BrowserLaunchProvenanceContext(
          sessionNonce: "session_0123456789",
          requestNonce: "request_0123456789",
          targetID: "com.microsoft.edgemac||normal",
          expectedBundleIdentifier: "com.microsoft.edgemac",
          mode: .normal
        )
      )
    }

  #endif

  func testBecomingActiveRefreshesDefaultHandlerStatus() throws {
    let defaults = AppDelegateDefaultBrowserStub()
    let model = makeModel(defaultBrowser: defaults)
    try model.load()
    let delegate = AppDelegate(
      model: model,
      openSettings: {}
    )

    delegate.applicationDidBecomeActive(
      Notification(name: NSApplication.didBecomeActiveNotification))

    XCTAssertEqual(defaults.statusCallCount, 2)
  }

  func testWillBecomeActivePreparesVisibleWindowsForCurrentSpace() {
    let windowSpaceCoordinator = AppWindowSpaceCoordinatorSpy()
    let delegate = AppDelegate(
      model: makeModel(),
      windowSpaceCoordinator: windowSpaceCoordinator,
      openSettings: {}
    )

    delegate.applicationWillBecomeActive(
      Notification(name: NSApplication.willBecomeActiveNotification)
    )

    XCTAssertEqual(windowSpaceCoordinator.prepareVisibleWindowsForActivationCallCount, 1)
  }

  #if !PICKVIA_E2E_AUTOMATION
  func testRecoveredConfigurationOpensBrowserSettingsAfterLaunch() throws {
    let model = AppModel(
      configStore: AppDelegateConfigStoreStub(
        outcome: .recoveredCorruption(.initial)
      ),
      browserCatalog: AppDelegateCatalogStub(),
      preferences: AppDelegatePreferencesStub(),
      defaultBrowser: AppDelegateDefaultBrowserStub(),
      loginItem: AppDelegateLoginItemStub(),
      routing: AppDelegateRoutingSpy()
    )
    try model.load()
    let navigation = SettingsNavigation()
    let scheduler = AppDelegateLaunchSchedulerSpy()
    var destinationWhenOpened: SettingsDestination?
    let prewarmer = AppDelegateChooserPrewarmerSpy()
    let delegate = AppDelegate(
      model: model,
      navigation: navigation,
      chooserPrewarmer: prewarmer,
      launchScheduler: scheduler,
      openSettings: { destinationWhenOpened = navigation.destination }
    )

    delegate.applicationDidFinishLaunching(
      Notification(name: NSApplication.didFinishLaunchingNotification)
    )

    XCTAssertNil(destinationWhenOpened)
    scheduler.runNext()
    XCTAssertEqual(destinationWhenOpened, .browsers)
    XCTAssertEqual(scheduler.scheduleCallCount, 1)
    XCTAssertEqual(prewarmer.prepareCallCount, 1)
  }

  #endif

  func testClosingRecoveredSettingsClearsRecoveryState() throws {
    let model = AppModel(
      configStore: AppDelegateConfigStoreStub(
        outcome: .recoveredCorruption(.initial)
      ),
      browserCatalog: AppDelegateCatalogStub(),
      preferences: AppDelegatePreferencesStub(onboardingStep: 3),
      defaultBrowser: AppDelegateDefaultBrowserStub(),
      loginItem: AppDelegateLoginItemStub(),
      routing: AppDelegateRoutingSpy()
    )
    try model.load()

    model.settingsDidClose()

    XCTAssertEqual(model.configurationRecovery, .none)
  }

  func testLaunchPrewarmsChooser() throws {
    let scheduler = AppDelegateLaunchSchedulerSpy()
    let prewarmer = AppDelegateChooserPrewarmerSpy()
    let model = makeModel(
      preferences: AppDelegatePreferencesStub(onboardingStep: 3)
    )
    try model.load()
    let delegate = AppDelegate(
      model: model,
      chooserPrewarmer: prewarmer,
      launchScheduler: scheduler,
      openSettings: {}
    )

    delegate.applicationDidFinishLaunching(
      Notification(name: NSApplication.didFinishLaunchingNotification)
    )

    XCTAssertEqual(scheduler.scheduleCallCount, 1)
    XCTAssertEqual(prewarmer.prepareCallCount, 0)

    scheduler.runNext()

    XCTAssertEqual(prewarmer.prepareCallCount, 1)
    XCTAssertEqual(prewarmer.lastApplications, model.browsers)
    XCTAssertEqual(prewarmer.lastTargets, model.targets)
  }

  func testOpenURLsPassesNativeFilesMissingFilesAndLinksInOrder() throws {
    let routing = AppDelegateRoutingSpy()
    let model = makeModel(routing: routing)
    let delegate = AppDelegate(model: model, openSettings: {})
    let http = try XCTUnwrap(URL(string: "http://example.com/one"))
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "native file.txt")
    try Data("Synthetic native file".utf8).write(to: file)
    let missing = directory.appending(path: "Missing.txt")
    let https = try XCTUnwrap(URL(string: "https://example.com/two"))
    let mailto = try XCTUnwrap(URL(string: "mailto:person@example.com"))

    delegate.application(NSApplication.shared, open: [http, file, missing, https, mailto])

    XCTAssertEqual(routing.acceptedURLs, [http, file, missing, https, mailto])
  }

  func testInfoPlistRegistersExactlySupportedSchemes() throws {
    let schemes = try infoPlistURLSchemes()
    XCTAssertEqual(schemes.sorted(), ["http", "https", "mailto", "pickvia"].sorted())
  }

  func testInfoPlistDeclaresNonWildcardDocumentTypesForOpenWith() throws {
    let documentTypes = try XCTUnwrap(infoPlist()["CFBundleDocumentTypes"] as? [[String: Any]])
    XCTAssertFalse(documentTypes.isEmpty)

    let forbiddenNonWildcardUTIs: Set<String> = [
      "public.item", "public.content", "public.folder",
      "com.apple.package", "public.executable", "public.composite-content",
    ]
    var nonWildcardUTIs: [UTType] = []
    var sawIsolatedPublicData = false

    for entry in documentTypes {
      XCTAssertEqual(entry["CFBundleTypeRole"] as? String, "Viewer")
      XCTAssertEqual(entry["LSHandlerRank"] as? String, "Alternate")
      let contentTypes = try XCTUnwrap(entry["LSItemContentTypes"] as? [String])
      XCTAssertFalse(contentTypes.isEmpty)
      if contentTypes.contains("public.data") {
        XCTAssertEqual(contentTypes, ["public.data"])
        sawIsolatedPublicData = true
      } else {
        for identifier in contentTypes {
          XCTAssertFalse(forbiddenNonWildcardUTIs.contains(identifier), "Unexpected broad/package UTI: \(identifier)")
          nonWildcardUTIs.append(try XCTUnwrap(UTType(identifier), "Unknown UTI: \(identifier)"))
        }
      }
    }

    XCTAssertTrue(sawIsolatedPublicData)
    var expectedTypes: [UTType] = [
      .pdf, .plainText, .rtf, .json, .html, .png, .jpeg, .mp3, .mpeg4Movie, .zip, .epub,
    ]
    for ext in ["md", "docx", "doc", "xlsx", "pptx", "odt", "pages", "eml"] {
      expectedTypes.append(try XCTUnwrap(UTType(filenameExtension: ext), "Missing UTType for .\(ext)"))
    }
    for type in expectedTypes {
      XCTAssertTrue(
        nonWildcardUTIs.contains(where: { type.conforms(to: $0) }),
        "\(type.identifier) is not covered by any non-wildcard CFBundleDocumentTypes entry"
      )
    }
  }

  func testOpenURLInvocationReachesRoutingWithExactDestinationAndIntent() throws {
    let routing = AppDelegateRoutingSpy()
    let delegate = AppDelegate(model: makeModel(routing: routing), openSettings: {})
    let invocation = try XCTUnwrap(URL(string:
      "pickvia://choose?url=mailto%3Afixture%40example.invalid%3Fbody%3DLine%2520with%2520spaces"))
    delegate.application(NSApplication.shared, open: [invocation])
    XCTAssertEqual(routing.acceptedURLs.map(\.absoluteString), [
      "mailto:fixture@example.invalid?body=Line%20with%20spaces"
    ])
    XCTAssertEqual(routing.acceptedIntents, [.choose])
  }

  func testReopenOpensSettingsAndReportsHandled() {
    var openSettingsCallCount = 0
    let navigation = SettingsNavigation(destination: .browsers)
    var destinationWhenOpened: SettingsDestination?
    let delegate = AppDelegate(
      model: makeModel(),
      navigation: navigation,
      openSettings: {
        openSettingsCallCount += 1
        destinationWhenOpened = navigation.destination
      }
    )

    let handled = delegate.applicationShouldHandleReopen(
      NSApplication.shared,
      hasVisibleWindows: false
    )

    XCTAssertTrue(handled)
    XCTAssertEqual(openSettingsCallCount, 1)
    XCTAssertEqual(destinationWhenOpened, .general)
  }

  func testSettingsNavigationActionUsesInstalledSceneOpenerForBrowsers() {
    let navigation = SettingsNavigation()
    let opener = SettingsSceneOpener()
    var openCount = 0
    opener.install { openCount += 1 }
    let delegate = AppDelegate(
      model: makeModel(),
      navigation: navigation,
      settingsSceneOpener: opener,
      openSettings: { opener.open() }
    )

    let handled = delegate.settingsNavigationAction.open(.browsers)

    XCTAssertTrue(handled)
    XCTAssertEqual(navigation.destination, .browsers)
    XCTAssertEqual(openCount, 1)
  }

  func testStatusAboutMenuShowsTheBundleVersionAndOpensAbout() throws {
    guard #available(macOS 14.4, *) else { throw XCTSkip("Native SwiftUI menu hosting requires macOS 14.4.") }
    _ = NSApplication.shared
    let navigation = SettingsNavigation()
    let model = makeModel()
    var opened = 0
    let settings = SettingsNavigationAction(model: model, navigation: navigation) { opened += 1 }
    let about = AboutAction(model: model, navigation: navigation) { settings.open(.about) }
    let baseTitle = L10n.tr("About PickVia")
    let cases: [(String?, String)] = [("1.5", "\(baseTitle) (1.5)"), ("1.5.1", "\(baseTitle) (1.5.1)"),
      (nil, baseTitle), ("invalid", baseTitle)]
    for (version, expected) in cases {
      let updates = ReleaseUpdates(installedVersion: version)
      let menu = NSHostingMenu(rootView: StatusAboutMenuItem(version: updates.installedVersionLabel, aboutAction: about))
      XCTAssertEqual(menu.items.map(\.title), [expected])
      let index = try XCTUnwrap(menu.items.firstIndex { $0.title == expected })
      menu.update()
      XCTAssertTrue(menu.items[index].isEnabled)
      menu.performActionForItem(at: index)
      XCTAssertEqual(navigation.destination, .about)
      navigation.destination = .general
    }
    XCTAssertEqual(opened, 4)

    navigation.isRoutingPickerPresented = true
    let guardedMenu = NSHostingMenu(rootView: StatusAboutMenuItem(version: "1.5.1", aboutAction: about))
    guardedMenu.update()
    let guardedItem = try XCTUnwrap(guardedMenu.items.first)
    XCTAssertEqual(guardedItem.title, "\(baseTitle) (1.5.1)")
    XCTAssertFalse(guardedItem.isEnabled)
    guardedMenu.performActionForItem(at: 0)
    XCTAssertEqual(navigation.destination, .general)
    XCTAssertEqual(opened, 4)
  }

  func testReleaseCommandsLeaveTheActiveChooserInControl() throws {
    let navigation = SettingsNavigation(destination: .browsers)
    let model = makeModel()
    var presentations = 0
    let delegate = AppDelegate(model: model, navigation: navigation, openSettings: { presentations += 1 },
      showAbout: { presentations += 1 })

    navigation.isRoutingPickerPresented = true
    XCTAssertFalse(delegate.aboutAction.show())
    XCTAssertFalse(delegate.settingsNavigationAction.open(.about))
    XCTAssertEqual(navigation.destination, .browsers)
    XCTAssertEqual(presentations, 0)
    XCTAssertTrue(delegate.settingsNavigationAction.open(.browsers))

    navigation.isRoutingPickerPresented = false
    XCTAssertTrue(delegate.settingsNavigationAction.open(.about))
    XCTAssertEqual(presentations, 2)
  }

  private func makeModel(
    routing: AppDelegateRoutingSpy = AppDelegateRoutingSpy(),
    defaultBrowser: AppDelegateDefaultBrowserStub = AppDelegateDefaultBrowserStub(),
    catalog: AppDelegateCatalogStub = AppDelegateCatalogStub(),
    preferences: AppDelegatePreferencesStub = AppDelegatePreferencesStub()
  ) -> AppModel {
    AppModel(
      configStore: AppDelegateConfigStoreStub(),
      browserCatalog: catalog,
      preferences: preferences,
      defaultBrowser: defaultBrowser,
      loginItem: AppDelegateLoginItemStub(),
      routing: routing
    )
  }

  private func infoPlistURLSchemes() throws -> [String] {
    let urlTypes = try XCTUnwrap(infoPlist()["CFBundleURLTypes"] as? [[String: Any]])
    return urlTypes.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
  }

  private func infoPlist() throws -> [String: Any] {
    let data = try Data(contentsOf: repositoryRoot.appending(path: "Support/Info.plist"))
    return try XCTUnwrap(
      try PropertyListSerialization.propertyList(
        from: data,
        options: [],
        format: nil
      ) as? [String: Any]
    )
  }

  private var repositoryRoot: URL {
    URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
  }
}

private struct AppDelegateConfigStoreStub: ConfigStoring {
  let outcome: ConfigLoadOutcome

  init(outcome: ConfigLoadOutcome = .loaded(.initial)) {
    self.outcome = outcome
  }

  func load() throws -> PickViaConfig { .initial }
  func loadOutcome() -> ConfigLoadOutcome { outcome }
  @discardableResult
  func save(_ config: PickViaConfig) throws -> PickViaConfig { config }
}

private struct AppDelegateCatalogStub: BrowserDiscovering {
  let configuredScanResult: BrowserScanResult

  init(
    scanResult: BrowserScanResult = BrowserScanResult(browsers: [])
  ) {
    configuredScanResult = scanResult
  }

  func scanResult() -> BrowserScanResult { configuredScanResult }
  func reconcile(discovered: [DiscoveredBrowser], with config: PickViaConfig) -> PickViaConfig {
    config
  }
}

@MainActor
private final class AppDelegatePreferencesStub: PreferencesStoring {
  private let onboardingStep: Int?

  init(onboardingStep: Int? = nil) {
    self.onboardingStep = onboardingStep
  }

  func bool(forKey key: String) -> Bool? { nil }
  func integer(forKey key: String) -> Int? {
    key == "onboardingStep" ? onboardingStep : nil
  }
  func set(_ value: Bool, forKey key: String) {}
  func set(_ value: Int, forKey key: String) {}
}

@MainActor
private final class AppDelegateDefaultBrowserStub: DefaultHandlerServicing {
  private(set) var statusCallCount = 0
  func status() -> DefaultHandlerStatus {
    statusCallCount += 1
    return .unknown
  }
  func requestDefault(for schemes: [String]) async throws {}
}

@MainActor
private final class AppDelegateLoginItemStub: LoginItemServicing {
  var isEnabled: Bool { false }
  func setEnabled(_ enabled: Bool) throws {}
}

@MainActor
private final class AppDelegateRoutingSpy: AppRouting {
  private(set) var acceptedURLs: [URL] = []
  private(set) var acceptedIntents: [RoutingIntent] = []
  private(set) var acceptedContexts: [RoutingContext] = []
  func accept(_ invocation: RouteInvocation, context: RoutingContext) {
    acceptedURLs.append(invocation.route.url)
    acceptedIntents.append(invocation.intent)
    acceptedContexts.append(context)
  }
  func prepareDeferredRequest(_ invocation: RouteInvocation, context: RoutingContext) -> @MainActor () -> Void {
    { self.accept(invocation, context: context) }
  }
  func shortcutDestinations(for kind: RouteKind) -> RoutingTargetSnapshot { .init(applications: [], targets: []) }
  func openShortcutURL(_ url: URL, in targetID: RouteTarget.ID, kind: RouteKind) async throws {}
  func preview(_ url: URL) {}
  func refreshCurrent() {}
  func setContextualChooserSettingsOpen(_ isOpen: Bool) {}
  func excludeNewChooserRule(_ ruleID: RoutingRule.ID, for requestID: UUID) {}
}

@MainActor
private final class AppDelegateChooserPrewarmerSpy: ChooserPrewarming {
  private(set) var prepareCallCount = 0
  private(set) var lastApplications: [RoutedApplication]?
  private(set) var lastTargets: [RouteTarget]?
  private let onPrepare: @MainActor () -> Void

  init(onPrepare: @escaping @MainActor () -> Void = {}) {
    self.onPrepare = onPrepare
  }

  func prepare(applications: [RoutedApplication], targets: [RouteTarget]) {
    prepareCallCount += 1
    lastApplications = applications
    lastTargets = targets
    onPrepare()
  }
}

@MainActor
private final class AppDelegateLaunchSchedulerSpy: AppLaunchScheduling {
  private(set) var scheduleCallCount = 0
  private var scheduledAction: (@MainActor @Sendable () -> Void)?

  func schedule(_ action: @escaping @MainActor @Sendable () -> Void) {
    scheduleCallCount += 1
    scheduledAction = action
  }

  func runNext() {
    let action = scheduledAction
    scheduledAction = nil
    action?()
  }
}

@MainActor
private final class AppWindowSpaceCoordinatorSpy: AppWindowSpaceCoordinating {
  private(set) var prepareVisibleWindowsForActivationCallCount = 0

  func prepareVisibleWindowsForActivation() {
    prepareVisibleWindowsForActivationCallCount += 1
  }
}
