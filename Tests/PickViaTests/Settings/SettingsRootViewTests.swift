import AppKit
import SwiftUI
import XCTest

@testable import PickViaRuntime
@testable import PickViaSettingsUI

@MainActor
final class SettingsRootViewTests: XCTestCase {
  func testSwitchingDestinationsPreservesUnifiedToolbarAndFocus() throws {
    guard NSScreen.main != nil else {
      throw XCTSkip("Requires a native window system to mount SettingsRootView")
    }

    let model = AppModel(
      configStore: AppModelTestConfigStoreStub(config: AppModelTestFixtures.safariConfig),
      browserCatalog: AppModelTestBrowserCatalogStub(),
      mailCatalog: AppModelTestMailCatalogStub.missing,
      preferences: AppModelTestPreferencesStub(),
      defaultBrowser: AppModelTestDefaultBrowserSpy(),
      loginItem: AppModelTestLoginItemStub(),
      routing: AppModelTestRoutingSpy()
    )
    model.load()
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
      XCTAssertFalse(window.firstResponder is NSButton)
    }
  }

  private func pumpRunLoop() {
    let deadline = Date().addingTimeInterval(0.08)
    while Date() < deadline {
      RunLoop.main.run(mode: .default, before: deadline)
    }
  }
}
