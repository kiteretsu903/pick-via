import AppKit
import PickViaCore
import SwiftUI
import XCTest

@testable import PickVia

@MainActor
final class SettingsRootViewTests: XCTestCase {
  func testSwitchingAllDestinationsPreservesUnifiedToolbarWithoutManualToolbarReplacement() throws {
    guard NSScreen.main != nil else {
      throw XCTSkip("Requires a native window system to mount SettingsRootView")
    }

    let model = try makeModel()
    let navigation = SettingsNavigation(destination: .general)
    let rootView = SettingsRootView()
      .environment(model)
      .environment(navigation)
    let host = NSHostingView(rootView: rootView)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 780, height: 540),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }

    pumpRunLoop()

    let sequence: [SettingsDestination] = [.general, .browsers, .mail, .files, .about, .general]
    for destination in sequence {
      navigation.destination = destination
      pumpRunLoop()

      XCTAssertTrue(navigation.settingsWindow === window)
      XCTAssertEqual(window.toolbarStyle, .unified)
      XCTAssertEqual(window.titleVisibility, .visible)
      XCTAssertNotEqual(window.toolbar?.identifier, "PickViaSettingsToolbar")
    }
  }

  private func pumpRunLoop() {
    let deadline = Date().addingTimeInterval(0.08)
    while Date() < deadline {
      RunLoop.main.run(mode: .default, before: deadline)
    }
  }

  private func makeModel() throws -> AppModel {
    let browser = RoutedApplication(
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
      applications: [browser],
      targets: [
        RouteTarget(
          id: BrowserCatalog.targetID(bundleIdentifier: browser.bundleIdentifier, profileIdentifier: nil, mode: .normal),
          browserID: browser.id,
          label: "Safari",
          profileIdentifier: nil,
          profileDisplayName: nil,
          profileIdentity: nil,
          mode: .normal,
          isEnabled: true,
          sortOrder: 0,
          origin: .detected,
          availability: .available
        )
      ]
    )
    let model = AppModel(
      configStore: SettingsTestConfigStore(config: config),
      browserCatalog: SettingsTestBrowserCatalog(config: config),
      mailCatalog: SettingsTestMailCatalog(config: config),
      preferences: SettingsTestPreferences(),
      defaultBrowser: SettingsTestDefaultHandler(),
      loginItem: SettingsTestLoginItem(),
      routing: SettingsTestRouting()
    )
    try model.load()
    return model
  }
}

private struct SettingsTestConfigStore: ConfigStoring {
  let config: PickViaConfig
  func load() throws -> PickViaConfig { config }
  func loadOutcome() -> ConfigLoadOutcome { .loaded(config) }
  @discardableResult func save(_ config: PickViaConfig) throws -> PickViaConfig { config }
}

private struct SettingsTestBrowserCatalog: BrowserDiscovering {
  let config: PickViaConfig
  func scanResult() -> BrowserScanResult { BrowserScanResult(browsers: []) }
  func reconcile(discovered: [DiscoveredBrowser], with config: PickViaConfig) -> PickViaConfig { config }
}

private struct SettingsTestMailCatalog: MailDiscovering {
  let config: PickViaConfig
  func scanResult() -> MailScanResult { MailScanResult(applications: []) }
  func reconcile(_ scan: MailScanResult, with config: PickViaConfig) -> PickViaConfig { config }
  func runtimeSanitizedFallback(_ config: PickViaConfig) -> PickViaConfig { config }
}

@MainActor
private final class SettingsTestPreferences: PreferencesStoring {
  func bool(forKey key: String) -> Bool? { nil }
  func integer(forKey key: String) -> Int? { nil }
  func set(_ value: Bool, forKey key: String) {}
  func set(_ value: Int, forKey key: String) {}
}

@MainActor
private final class SettingsTestDefaultHandler: DefaultHandlerServicing {
  func status() -> DefaultHandlerStatus { .unknown }
  func requestDefault(for schemes: [String]) async throws {}
}

@MainActor
private final class SettingsTestLoginItem: LoginItemServicing {
  var isEnabled: Bool { false }
  func setEnabled(_ enabled: Bool) throws {}
}

@MainActor
private final class SettingsTestRouting: AppRouting {
  func accept(_ invocation: RouteInvocation, context: RoutingContext) {}
  func prepareDeferredRequest(_ invocation: RouteInvocation, context: RoutingContext) -> @MainActor () -> Void { {} }
  func shortcutDestinations(for kind: RouteKind) -> RoutingTargetSnapshot { .init(applications: [], targets: []) }
  func openShortcutURL(_ url: URL, in targetID: RouteTarget.ID, kind: RouteKind) async throws {}
  func preview(_ url: URL) {}
  func refreshCurrent() {}
  func setContextualChooserSettingsOpen(_ isOpen: Bool) {}
  func excludeNewChooserRule(_ ruleID: RoutingRule.ID, for requestID: UUID) {}
}
