import Foundation
import PickViaCore
import XCTest

@testable import PickVia

@MainActor
final class ProfileAccessWizardTests: XCTestCase {
  func testSkipEndsPresentationCancelsOutstandingSelectionAndIgnoresLateGrant() async throws {
    let selector = SuspendingProfileAccessFolderSelectorSpy()
    let coordinator = ProfileAccessWizardSelectionCoordinator(folderSelector: selector)
    let chrome = try XCTUnwrap(
      BrowserDescriptor.descriptor(forBundleIdentifier: "com.google.Chrome")
    )
    var grantedRoots: [URL] = []
    var skipCallCount = 0
    coordinator.beginPresentation()
    XCTAssertTrue(
      coordinator.selectRoot(for: chrome) { root in
        grantedRoots.append(root)
      }
    )
    await selector.waitUntilSelectionBegins()

    coordinator.performSkip {
      skipCallCount += 1
    }
    XCTAssertEqual(selector.cancelCallCount, 1)
    XCTAssertEqual(skipCallCount, 1)

    selector.resolveSelection(with: URL(fileURLWithPath: "/chosen/Chrome"))
    await waitUntilSelectionCompletes(coordinator)
    XCTAssertTrue(grantedRoots.isEmpty)
  }

  func testFinishCancelsOutstandingSelectionAndIgnoresLateGrant() async throws {
    let selector = SuspendingProfileAccessFolderSelectorSpy()
    let coordinator = ProfileAccessWizardSelectionCoordinator(folderSelector: selector)
    let chrome = try XCTUnwrap(
      BrowserDescriptor.descriptor(forBundleIdentifier: "com.google.Chrome")
    )
    var grantedRoots: [URL] = []
    var finishCallCount = 0
    coordinator.beginPresentation()
    XCTAssertTrue(
      coordinator.selectRoot(for: chrome) { root in
        grantedRoots.append(root)
      }
    )
    await selector.waitUntilSelectionBegins()

    coordinator.performFinish {
      finishCallCount += 1
    }
    XCTAssertEqual(selector.cancelCallCount, 1)
    XCTAssertEqual(finishCallCount, 1)

    selector.resolveSelection(with: URL(fileURLWithPath: "/chosen/Chrome"))
    await waitUntilSelectionCompletes(coordinator)
    XCTAssertTrue(grantedRoots.isEmpty)
  }

  func testWizardCoordinatorRejectsConcurrentSelectionAcrossRows() async throws {
    let selector = SuspendingProfileAccessFolderSelectorSpy()
    let coordinator = ProfileAccessWizardSelectionCoordinator(folderSelector: selector)
    let chrome = try XCTUnwrap(
      BrowserDescriptor.descriptor(forBundleIdentifier: "com.google.Chrome")
    )
    let edge = try XCTUnwrap(
      BrowserDescriptor.descriptor(forBundleIdentifier: "com.microsoft.edgemac")
    )
    coordinator.beginPresentation()

    XCTAssertTrue(coordinator.selectRoot(for: chrome) { _ in })
    await selector.waitUntilSelectionBegins()
    XCTAssertFalse(coordinator.selectRoot(for: edge) { _ in })
    XCTAssertEqual(selector.selectCallCount, 1)

    selector.resolveSelection(with: nil)
    await waitUntilSelectionCompletes(coordinator)
  }

  func testPresentationEndingBeforeSelectionTaskStartsNeverInvokesSelector() async throws {
    let selector = SuspendingProfileAccessFolderSelectorSpy()
    let coordinator = ProfileAccessWizardSelectionCoordinator(folderSelector: selector)
    let chrome = try XCTUnwrap(
      BrowserDescriptor.descriptor(forBundleIdentifier: "com.google.Chrome")
    )
    coordinator.beginPresentation()

    XCTAssertTrue(coordinator.selectRoot(for: chrome) { _ in })
    coordinator.performSkip {}

    for _ in 0..<10 {
      await Task.yield()
    }
    XCTAssertEqual(selector.selectCallCount, 0)
    if selector.selectCallCount > 0 {
      selector.resolveSelection(with: nil)
    }
  }

  func testApprovedStatusText() {
    XCTAssertEqual(profileAccessStatusText(for: .accessNeeded), "Access needed")
    XCTAssertEqual(
      profileAccessStatusText(for: .granted(profileCount: 3, persistence: .persistent)),
      "Granted — profiles found: 3"
    )
    XCTAssertEqual(
      profileAccessStatusText(for: .granted(profileCount: 1, persistence: .persistent)),
      "Granted — profiles found: 1"
    )
    XCTAssertEqual(
      profileAccessStatusText(for: .invalidFolder(requiredMarker: "Local State")),
      "Invalid folder"
    )
    XCTAssertEqual(profileAccessStatusText(for: .accessRevoked), "Access revoked")
    XCTAssertEqual(profileAccessStatusText(for: .metadataDamaged), "Metadata damaged")
  }

  func testAccessActionLabelsMatchApprovedCopy() {
    XCTAssertEqual(
      profileAccessPrimaryAction(for: .accessNeeded, hasStoredGrant: false),
      "Grant Access"
    )
    XCTAssertEqual(
      profileAccessPrimaryAction(
        for: .invalidFolder(requiredMarker: "Local State"),
        hasStoredGrant: false
      ),
      "Grant Access"
    )
    XCTAssertEqual(
      profileAccessPrimaryAction(
        for: .invalidFolder(requiredMarker: "Local State"),
        hasStoredGrant: true
      ),
      "Replace Access"
    )
    XCTAssertEqual(
      profileAccessPrimaryAction(for: .accessRevoked, hasStoredGrant: true),
      "Replace Access"
    )
    XCTAssertNil(
      profileAccessPrimaryAction(
        for: .granted(profileCount: 2, persistence: .persistent),
        hasStoredGrant: true
      )
    )
    XCTAssertNil(
      profileAccessPrimaryAction(for: .metadataDamaged, hasStoredGrant: true)
    )
  }

  func testGuidanceUsesOnlyApprovedMarkerAndSessionRecoveryCopy() {
    XCTAssertEqual(
      profileAccessGuidanceText(
        for: .invalidFolder(requiredMarker: "Local State"),
        requiredMarker: "Local State"
      ),
      "Select the browser data folder containing Local State."
    )
    XCTAssertEqual(
      profileAccessGuidanceText(
        for: .invalidFolder(requiredMarker: "/Users/private/profiles.ini"),
        requiredMarker: "profiles.ini"
      ),
      "Select the browser data folder containing profiles.ini."
    )
    XCTAssertEqual(
      profileAccessGuidanceText(
        for: .granted(profileCount: 1, persistence: .currentSessionOnly),
        requiredMarker: "Local State"
      ),
      "Access is available until PickVia quits. To avoid granting it again, allow PickVia in Full Disk Access."
    )
  }

  func testWizardCommitErrorUsesModelSanitizedCopyWithoutRawErrorOrPath() throws {
    let model = makeOnboardingModel(step: 3)
    try model.load()
    model.reportProfileAccessCommitFailure()

    let rendered = try XCTUnwrap(profileAccessWizardErrorText(model.errorMessage))

    XCTAssertEqual(
      rendered,
      "Browser discovery produced a configuration that could not be committed."
    )
    XCTAssertFalse(rendered.contains("/Users/"))
    XCTAssertNil(profileAccessWizardErrorText(nil))
  }

  func testWizardSourceContainsApprovedControlsAndNoRejectedCopy() throws {
    let sources = try String(
      contentsOf: repositoryRoot.appending(
        path: "Sources/PickVia/Views/ProfileAccessWizardView.swift"),
      encoding: .utf8
    )

    for label in [
      "Grant Access", "Replace Access", "Remove Access", "Finish & Rescan", "Skip for Now",
    ] {
      XCTAssertTrue(sources.contains(label), "Missing approved label: \(label)")
    }
    XCTAssertFalse(sources.contains("Choose Folder"))
  }

  func testAppExplicitlyReplacesAutomaticSettingsCommandWithGuardedCommand() throws {
    let app = try source("Sources/PickVia/App/PickViaApp.swift")

    XCTAssertEqual(
      app.components(separatedBy: "CommandGroup(replacing: .appSettings)").count - 1,
      1
    )
    XCTAssertEqual(app.components(separatedBy: "Button(L10n.tr(\"Settings…\"))").count - 1, 1)
    XCTAssertTrue(app.contains("delegate.settingsNavigationAction.open(.general)"))
    XCTAssertTrue(app.contains(".disabled(!delegate.settingsNavigationAction.isEnabled)"))
    XCTAssertTrue(app.contains(".keyboardShortcut(\",\", modifiers: .command)"))
  }

  func testAppExplicitlyReplacesAutomaticAboutCommandWithSharedGuardedAction() throws {
    let app = try source("Sources/PickVia/App/PickViaApp.swift")
    let statusMenu = try source("Sources/PickVia/Views/StatusMenuView.swift")

    XCTAssertEqual(
      app.components(separatedBy: "CommandGroup(replacing: .appInfo)").count - 1,
      1
    )
    XCTAssertEqual(app.components(separatedBy: "Button(L10n.tr(\"About PickVia\"))").count - 1, 1)
    XCTAssertTrue(app.contains("delegate.aboutAction.show()"))
    XCTAssertTrue(app.contains(".disabled(!delegate.aboutAction.isEnabled)"))
    XCTAssertFalse(app.contains("orderFrontStandardAboutPanel"))

    XCTAssertEqual(
      statusMenu.components(separatedBy: "StatusAboutMenuItem(version:").count - 1, 1)
    XCTAssertTrue(statusMenu.contains("AboutAction("))
    XCTAssertTrue(statusMenu.contains("aboutAction.show()"))
    XCTAssertTrue(statusMenu.contains(".disabled(!aboutAction.isEnabled)"))
  }

  func testReviewContinueAdvancesWithoutOpeningProfileAccess() throws {
    let model = makeOnboardingModel(step: 2, profileAccessRequired: true)
    try model.load()

    model.advanceOnboarding()

    XCTAssertEqual(model.onboardingStep, 3)
    XCTAssertEqual(model.profileAccessPresentation, .idle)
    XCTAssertTrue(model.canRequestDefaultBrowser)
  }

  func testProfileAccessAfterReviewRequiresAnExplicitManagerRequest() throws {
    let driver = QueuedProfileAccessPanelDriver()
    let presenter = ProfileAccessPanelController(driver: driver)
    let model = makeOnboardingModel(step: 2, profileAccessRequired: true)
    try model.load()
    model.advanceOnboarding()
    XCTAssertEqual(model.profileAccessPresentation, .idle)

    model.openProfileAccessManager()
    presenter.request(model: model)

    XCTAssertEqual(model.profileAccessPresentation, .manualPending)
    XCTAssertTrue(model.canRequestDefaultBrowser)
    XCTAssertEqual(driver.presentCallCount, 0)
  }

  private func source(_ path: String) throws -> String {
    try String(contentsOf: repositoryRoot.appending(path: path), encoding: .utf8)
  }

  private func makeOnboardingModel(
    step: Int,
    profileAccessRequired: Bool = false
  ) -> AppModel {
    AppModel(
      configStore: ProfileAccessWizardConfigStoreStub(),
      browserCatalog: ProfileAccessWizardCatalogStub(
        profileAccessRequired: profileAccessRequired
      ),
      preferences: ProfileAccessWizardPreferencesStub(step: step),
      defaultBrowser: ProfileAccessWizardDefaultHandlerStub(),
      loginItem: ProfileAccessWizardLoginItemStub(),
      routing: ProfileAccessWizardRoutingStub()
    )
  }

  private func row(
    state: BrowserProfileAccessRowState,
    hasStoredGrant: Bool
  ) -> BrowserProfileAccessRow {
    BrowserProfileAccessRow(
      bundleIdentifier: "com.google.Chrome",
      displayName: "Google Chrome",
      family: .chromium,
      expectedRootSuffix: "Library/Application Support/Google/Chrome",
      requiredMarker: "Local State",
      state: state,
      hasStoredGrant: hasStoredGrant
    )
  }

  private func waitUntilSelectionCompletes(
    _ coordinator: ProfileAccessWizardSelectionCoordinator
  ) async {
    for _ in 0..<100 where coordinator.isSelectionInFlight {
      await Task.yield()
    }
    XCTAssertFalse(coordinator.isSelectionInFlight)
  }

  private var repositoryRoot: URL {
    URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
  }
}

@MainActor
private final class SuspendingProfileAccessFolderSelectorSpy: ProfileAccessFolderSelecting {
  private(set) var selectCallCount = 0
  private(set) var cancelCallCount = 0
  private var continuation: CheckedContinuation<URL?, Never>?

  func selectRoot(for descriptor: BrowserDescriptor) async -> URL? {
    selectCallCount += 1
    return await withCheckedContinuation { continuation in
      self.continuation = continuation
    }
  }

  func cancelSelection() {
    cancelCallCount += 1
  }

  func waitUntilSelectionBegins() async {
    while selectCallCount == 0 {
      await Task.yield()
    }
  }

  func resolveSelection(with result: URL?) {
    let pendingContinuation = continuation
    continuation = nil
    pendingContinuation?.resume(returning: result)
  }
}

@MainActor
private final class QueuedProfileAccessPanelDriver: ProfileAccessPanelDriving {
  var environmentDidChangeHandler: (@MainActor () -> Void)?
  var canPresent = false
  private(set) var presentCallCount = 0

  func hideCompetingPickViaWindows() {}
  func present(model: AppModel, onClose: @escaping @MainActor () -> Void) -> Bool {
    presentCallCount += 1
    return true
  }
  func dismissAndRestoreWindows() {}
}

private struct ProfileAccessWizardConfigStoreStub: ConfigStoring {
  func load() throws -> PickViaConfig { .initial }
  @discardableResult
  func save(_ config: PickViaConfig) throws -> PickViaConfig { config }
}

private struct ProfileAccessWizardCatalogStub: BrowserDiscovering {
  let profileAccessRequired: Bool

  init(profileAccessRequired: Bool = false) {
    self.profileAccessRequired = profileAccessRequired
  }

  func scanResult() -> BrowserScanResult {
    if profileAccessRequired {
      return BrowserScanResult(
        browsers: [ProfileAccessWizardFixtures.blockedChrome],
        profileAccessIssues: [
          .accessRequired(
            bundleIdentifier: ProfileAccessWizardFixtures.application.bundleIdentifier)
        ]
      )
    }
    return BrowserScanResult(
      browsers: [ProfileAccessWizardFixtures.chrome],
      profileAccessIssues: []
    )
  }
  func reconcile(discovered: [DiscoveredBrowser], with config: PickViaConfig) -> PickViaConfig {
    PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: discovered.map(\.application),
      targets: [ProfileAccessWizardFixtures.target]
    )
  }
}

@MainActor
private final class ProfileAccessWizardPreferencesStub: PreferencesStoring {
  let step: Int
  init(step: Int) { self.step = step }
  func bool(forKey key: String) -> Bool? { nil }
  func integer(forKey key: String) -> Int? { key == "onboardingStep" ? step : nil }
  func set(_ value: Bool, forKey key: String) {}
  func set(_ value: Int, forKey key: String) {}
}

@MainActor
private final class ProfileAccessWizardDefaultHandlerStub: DefaultHandlerServicing {
  func status() -> DefaultHandlerStatus { .unknown }
  func requestDefault(for schemes: [String]) async throws {}
}

@MainActor
private final class ProfileAccessWizardLoginItemStub: LoginItemServicing {
  var isEnabled: Bool { false }
  func setEnabled(_ enabled: Bool) throws {}
}

@MainActor
private final class ProfileAccessWizardRoutingStub: AppRouting {
  func accept(_ invocation: RouteInvocation, context: RoutingContext) {}
  func prepareDeferredRequest(_ invocation: RouteInvocation, context: RoutingContext) -> @MainActor () -> Void { {} }
  func shortcutDestinations(for kind: RouteKind) -> RoutingTargetSnapshot { .init(applications: [], targets: []) }
  func openShortcutURL(_ url: URL, in targetID: RouteTarget.ID, kind: RouteKind) async throws {}
  func preview(_ url: URL) {}
  func refreshCurrent() {}
  func setContextualChooserSettingsOpen(_ isOpen: Bool) {}
  func excludeNewChooserRule(_ ruleID: RoutingRule.ID, for requestID: UUID) {}
}

private enum ProfileAccessWizardFixtures {
  static let application = RoutedApplication(
    id: "com.google.Chrome",
    family: .chromium,
    displayName: "Google Chrome",
    bundleIdentifier: "com.google.Chrome",
    applicationURL: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
    executableURL: nil,
    isAvailable: true
  )
  static let target = RouteTarget(
    id: "chrome-default",
    browserID: application.id,
    label: "Google Chrome",
    profileIdentifier: nil,
    profileDisplayName: nil,
    mode: .normal,
    isEnabled: true,
    sortOrder: 0,
    origin: .detected,
    availability: .available
  )
  static let chrome = DiscoveredBrowser(
    application: application,
    profiles: [],
    metadataStatus: .loaded
  )
  static let blockedChrome = DiscoveredBrowser(
    application: application,
    profiles: [],
    metadataStatus: .accessRequired
  )
}
