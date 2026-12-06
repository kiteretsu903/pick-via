import XCTest

@testable import PickVia

@MainActor
final class SettingsSceneOpenerTests: XCTestCase {
  func testPendingOpenIsReplayedWhenSwiftUIActionIsInstalled() {
    let opener = SettingsSceneOpener()
    var openCount = 0

    opener.open()
    opener.install { openCount += 1 }

    XCTAssertEqual(openCount, 1)
  }

  func testMultiplePendingRequestsCoalesceIntoOneWindowOpen() {
    let opener = SettingsSceneOpener()
    var openCount = 0

    opener.open()
    opener.open()
    opener.install { openCount += 1 }

    XCTAssertEqual(openCount, 1)
  }

  func testInstalledSwiftUIActionHandlesSubsequentRequests() {
    let opener = SettingsSceneOpener()
    var openCount = 0
    opener.install { openCount += 1 }

    opener.open()
    opener.open()

    XCTAssertEqual(openCount, 2)
  }

  func testHiddenMenuRecoveryWaitsForFreshInstallationAndKeepsPreferenceOff() async throws {
    let menu = MenuBarPresence(revealDuration: .milliseconds(25))
    let opener = SettingsSceneOpener()
    var opened: [String] = []
    let previous = UUID()
    opener.install(id: previous) { opened.append("stale") }
    menu.setShown(false)
    opener.uninstall(id: previous)

    menu.prepareForSettings(using: opener)
    menu.prepareForSettings(using: opener)
    XCTAssertTrue(menu.isInserted)
    XCTAssertFalse(menu.showsMenuBarItem)
    XCTAssertEqual(opened, [])
    try await Task.sleep(for: .milliseconds(35))
    XCTAssertTrue(menu.isInserted, "The recovery interval starts after Settings opens.")
    opener.install(id: UUID()) { opened.append("current") }
    opener.uninstall(id: previous)
    XCTAssertEqual(opened, ["current"])
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertFalse(menu.isInserted)
    XCTAssertFalse(menu.showsMenuBarItem)
  }

  func testKeepingMenuVisibleCancelsTemporaryRemoval() async throws {
    let menu = MenuBarPresence(revealDuration: .milliseconds(10))
    let opener = SettingsSceneOpener()
    menu.isInserted = false
    menu.prepareForSettings(using: opener)
    opener.install {}
    menu.setShown(true)
    menu.setAppearance(.compact)
    try await Task.sleep(for: .milliseconds(25))
    XCTAssertTrue(menu.isInserted)
    XCTAssertTrue(menu.showsMenuBarItem)
    XCTAssertEqual(menu.appearance, .compact)
  }

  func testHiddenMenuCanOpenSettingsFromARetainedScene() {
    let menu = MenuBarPresence()
    let opener = SettingsSceneOpener()
    var openCount = 0
    opener.install { openCount += 1 }
    menu.setShown(false)
    menu.prepareForSettings(using: opener)
    XCTAssertEqual(openCount, 1)
    XCTAssertTrue(menu.isTemporarilyRevealed)
    XCTAssertFalse(menu.showsMenuBarItem)
  }

  func testDeferredRecoveryUsesTheCurrentInstallationAfterProfileAccess() {
    let menu = MenuBarPresence()
    let opener = SettingsSceneOpener()
    var deferred: (@MainActor () -> Void)?
    opener.presentWhenAvailable = { deferred = $0 }
    var applied: [String] = []
    let first = UUID()
    menu.setShown(false)
    menu.prepareForSettings(using: opener)
    opener.install(id: first) { applied.append("stale") }
    XCTAssertTrue(menu.isTemporarilyRevealed)
    XCTAssertEqual(applied, [])
    opener.uninstall(id: first)
    opener.install(id: UUID()) { applied.append("current") }
    deferred?()
    XCTAssertEqual(applied, ["current"])
  }
}
