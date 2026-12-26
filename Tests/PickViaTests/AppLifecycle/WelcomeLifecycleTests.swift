import AppKit
import PickViaCore
import SwiftUI
import XCTest

@testable import PickViaRuntime
@testable import PickViaSettingsUI

@MainActor
final class WelcomeLifecycleTests: XCTestCase {
  func testHostedWelcomeWindowNeverCollapsesToTitlebarOnly() {
    _ = NSApplication.shared
    let initialConfig = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: [AppModelTestFixtures.browser],
      targets: [AppModelTestFixtures.target()]
    )
    let model = AppModel(
      configStore: AppModelTestConfigStoreStub(config: initialConfig),
      browserCatalog: AppModelTestBrowserCatalogStub(reconciled: initialConfig),
      mailCatalog: AppModelTestMailCatalogStub(scan: MailScanResult(applications: [])),
      preferences: AppModelTestPreferencesStub(),
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
      routing: AppModelTestRoutingSpy(),
      targetSnapshot: MutableTargetSnapshot()
    )
    model.loadForFastLaunch()
    model.ensureStartupDiscoveryCompleted()
    let navigation = SettingsNavigation()
    let rootView = WelcomeView()
      .pickViaLocalization()
      .environment(model)
      .environment(navigation)
    let hosting = NSHostingController(rootView: rootView)
    hosting.sizingOptions = [.preferredContentSize]
    let window = NSWindow(contentViewController: hosting)
    window.styleMask = [.titled, .closable, .miniaturizable]
    window.layoutIfNeeded()
    defer { window.close() }

    for expectedStep in [1, 2, 3] {
      XCTAssertEqual(model.onboardingStep, expectedStep)
      RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
      window.layoutIfNeeded()
      let contentSize = window.contentLayoutRect.size
      XCTAssertGreaterThanOrEqual(contentSize.width, 480, "Step \(expectedStep) window width collapsed: \(contentSize)")
      XCTAssertGreaterThanOrEqual(contentSize.height, 220, "Step \(expectedStep) window height collapsed: \(contentSize)")
      XCTAssertGreaterThanOrEqual(hosting.view.frame.size.height, 220, "Step \(expectedStep) hosted view height collapsed")
      if expectedStep < 3 {
        model.advanceOnboarding()
      }
    }
  }

  func testWelcomeBrowserSectionsGroupTargetsByBrowserInOrder() {
    let safari = RoutedApplication(
      id: "com.apple.Safari",
      displayName: "Safari",
      bundleIdentifier: "com.apple.Safari",
      capabilities: [.browser(family: .safari, isAvailable: true)],
      applicationURL: URL(fileURLWithPath: "/Applications/Safari.app")
    )
    let chrome = RoutedApplication(
      id: "com.google.Chrome",
      displayName: "Google Chrome",
      bundleIdentifier: "com.google.Chrome",
      capabilities: [.browser(family: .chromium, isAvailable: true)],
      applicationURL: URL(fileURLWithPath: "/Applications/Google Chrome.app")
    )
    let targets = [
      RouteTarget(
        id: "chrome-work",
        browserID: chrome.id,
        label: "Work",
        profileIdentifier: "Profile 2",
        profileDisplayName: "Work",
        mode: .normal,
        isEnabled: true,
        sortOrder: 2,
        origin: .detected,
        availability: .available
      ),
      RouteTarget(
        id: "safari-default",
        browserID: safari.id,
        label: "Safari",
        profileIdentifier: nil,
        profileDisplayName: nil,
        mode: .normal,
        isEnabled: true,
        sortOrder: 0,
        origin: .detected,
        availability: .available
      ),
      RouteTarget(
        id: "chrome-personal",
        browserID: chrome.id,
        label: "Personal",
        profileIdentifier: "Profile 1",
        profileDisplayName: "Personal",
        mode: .normal,
        isEnabled: true,
        sortOrder: 1,
        origin: .detected,
        availability: .available
      ),
      RouteTarget(
        id: "mail-default",
        applicationID: "com.apple.mail",
        label: "Mail",
        isEnabled: true,
        sortOrder: 0,
        origin: .detected,
        availability: .available,
        capability: .mail
      ),
    ]

    let sections = welcomeBrowserSections(browsers: [safari, chrome], targets: targets)
    XCTAssertEqual(sections.map(\.id), [safari.id, chrome.id])
    XCTAssertEqual(sections[0].targets.map(\.id), ["safari-default"])
    XCTAssertEqual(sections[1].targets.map(\.id), ["chrome-personal", "chrome-work"])
  }

  func testBrowserOptionsShortenOnlyUnambiguousBuiltInModes() throws {
    let chrome = AppModelTestFixtures.chrome
    func option(_ label: String, mode: BrowserMode, profile: String? = nil) -> RouteTarget {
      RouteTarget(
        id: label, browserID: chrome.id, label: label, profileIdentifier: profile,
        profileDisplayName: profile, mode: mode, isEnabled: true, sortOrder: 0,
        origin: .detected, availability: .available)
    }
    let normal = option("Google Chrome", mode: .normal)
    let incognito = option("Google Chrome Private", mode: .private)
    let section = try XCTUnwrap(welcomeBrowserSections(browsers: [chrome], targets: [normal, incognito]).first)
    XCTAssertEqual(section.optionLabel(for: normal, labels: [:]), L10n.tr("Normal"))
    XCTAssertEqual(section.optionLabel(for: incognito, labels: [:]), L10n.tr("Private"))

    let profile = option(L10n.tr("Normal"), mode: .normal, profile: "Profile 1")
    let expanded = try XCTUnwrap(welcomeBrowserSections(browsers: [chrome], targets: [normal, profile]).first)
    XCTAssertEqual(expanded.optionLabel(for: normal, labels: [:]), "Google Chrome")
    XCTAssertEqual(expanded.optionLabel(for: profile, labels: [:]), L10n.tr("Normal"))
  }

  func testThreeOrientationStepsMapInOrder() {
    XCTAssertEqual(welcomeStep(for: 1), .defaultBrowser)
    XCTAssertEqual(welcomeStep(for: 1)?.stepIndex, 1)
    XCTAssertEqual(welcomeStep(for: 2), .browserSelection)
    XCTAssertEqual(welcomeStep(for: 2)?.stepIndex, 2)
    XCTAssertEqual(welcomeStep(for: 3), .ready)
    XCTAssertEqual(welcomeStep(for: 3)?.stepIndex, 3)
  }

  func testCompletedAndOutOfRangeStepsMapToNoWelcomeContent() {
    XCTAssertNil(welcomeStep(for: 0))
    XCTAssertNil(welcomeStep(for: 4))
    XCTAssertNil(welcomeStep(for: 6))
  }

  func testIncompleteOnboardingKeepsWelcomeVisible() {
    var dismissCallCount = 0
    let lifecycle = WelcomeLifecycle(dismiss: { dismissCallCount += 1 })

    lifecycle.synchronize(isOnboardingComplete: false)

    XCTAssertTrue(lifecycle.shouldShowContent(isOnboardingComplete: false))
    XCTAssertEqual(dismissCallCount, 0)
  }

  func testCompletedOnboardingHidesAndDismissesWelcome() {
    var dismissCallCount = 0
    let lifecycle = WelcomeLifecycle(dismiss: { dismissCallCount += 1 })

    lifecycle.synchronize(isOnboardingComplete: true)

    XCTAssertFalse(lifecycle.shouldShowContent(isOnboardingComplete: true))
    XCTAssertEqual(dismissCallCount, 1)
  }

  func testLateWelcomeCloseRechecksWhetherSetupIsComplete() async {
    _ = NSApplication.shared
    let window = RecordingWindow()
    let view = CompletedWelcomeWindow.ClosingView()
    @MainActor final class SetupState { var isComplete = true }
    let setup = SetupState()
    view.shouldClose = { setup.isComplete }
    window.identifier = .init("welcome")
    window.contentView = view

    setup.isComplete = false
    await nextMainQueueTurn()
    XCTAssertEqual(window.closeCount, 0)

    setup.isComplete = true
    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
    await nextMainQueueTurn()
    XCTAssertEqual(window.closeCount, 1)
  }

  private func nextMainQueueTurn() async {
    await withCheckedContinuation { continuation in
      DispatchQueue.main.async { continuation.resume() }
    }
  }

  private final class RecordingWindow: NSWindow {
    private(set) var closeCount = 0
    override var isVisible: Bool { true }
    override func close() { closeCount += 1 }
  }
}
