import AppKit
import XCTest

@testable import PickViaCore
@testable import PickViaRuntime
@testable import PickViaSettingsUI

@MainActor
final class PermissionGuideScrollTests: XCTestCase {
  func testPartialGrantAboveViewportKeepsVisibleBrowserInPlace() throws {
    let browsers = (0..<10).map { index in
      let id = "test.browser.\(index)"
      return RoutedApplication(
        id: id, family: .chromium, displayName: "Browser \(index)", bundleIdentifier: id,
        applicationURL: URL(fileURLWithPath: "/Applications/Browser \(index).app"),
        executableURL: nil, isAvailable: true)
    }
    let coordinator = PermissionGuideCoordinator()
    coordinator.presentFilesAndFolders(browsers: browsers)
    defer { coordinator.dismiss() }
    let view = PermissionGuideContentView(
      coordinator: coordinator, usesLiquidGlass: false, reducesMotion: true, maxCardHeight: 360)
    let disclosure = try XCTUnwrap(descendants(view).compactMap { $0 as? NSButton }.first {
      $0.accessibilityIdentifier() == "permission-guide-disclosure"
    })
    disclosure.performClick(nil)
    view.setFrameSize(NSSize(width: view.frame.width, height: view.requiredHeight(forWidth: view.frame.width)))
    view.layoutSubtreeIfNeeded()

    func descendants(_ root: NSView) -> [NSView] {
      root.subviews.flatMap { [$0] + descendants($0) }
    }
    let scroll = try XCTUnwrap(descendants(view).compactMap { $0 as? NSScrollView }.first)
    let document = try XCTUnwrap(scroll.documentView)
    func target() throws -> NSTextField {
      try XCTUnwrap(descendants(document).compactMap { $0 as? NSTextField }.first {
        $0.stringValue == browsers[5].displayName
      })
    }
    let original = try target()
    document.scroll(NSPoint(x: 0, y: original.convert(original.bounds, to: document).minY - 5))
    let before = original.convert(original.bounds, to: view)
    XCTAssertTrue(scroll.frame.contains(before))

    var statuses = Dictionary(uniqueKeysWithValues: browsers.map { ($0.id, ProfileMetadataStatus.accessDenied) })
    statuses[browsers[0].id] = .loaded
    coordinator.syncExternalFilesAndFoldersState(
      .init(statuses: statuses, removedCount: 0))
    view.update(coordinator: coordinator, usesLiquidGlass: false, reducesMotion: true, maxCardHeight: 360)
    view.layoutSubtreeIfNeeded()
    let updated = try target()
    XCTAssertEqual(updated.convert(updated.bounds, to: view).minY, before.minY, accuracy: 1)
    view.isSettingsFrontmost = true
    view.layoutSubtreeIfNeeded()
    XCTAssertEqual(updated.convert(updated.bounds, to: view).minY, before.minY, accuracy: 1)
  }
}
