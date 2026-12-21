import AppKit
import XCTest

@testable import PickViaRuntime

final class MenuBarIconTests: XCTestCase {
  func testCheckedInMenuIconLoadsAsCompactTemplate() throws {
    let image = try XCTUnwrap(PickViaMenuBarIcon.load(from: menuAssetURL))

    XCTAssertTrue(image.isTemplate)
    XCTAssertEqual(image.size, NSSize(width: 18, height: 18))
  }

  func testMissingMenuIconUsesStableSystemFallbackName() {
    XCTAssertNil(PickViaMenuBarIcon.load(from: nil))
    XCTAssertEqual(PickViaMenuBarIcon.fallbackSystemName, "arrow.triangle.branch")
  }

  func testStatusBarControllerUsesCustomMenuBarIconWithoutSwiftUI() throws {
    let source = try String(
      contentsOf: repositoryRoot.appending(path: "Sources/PickViaRuntime/App/StatusBarController.swift"))

    XCTAssertTrue(source.contains("NSStatusBar.system.statusItem"))
    XCTAssertTrue(source.contains("PickViaMenuBarIcon.statusImage"))
    XCTAssertFalse(source.contains("SwiftUI"))
    XCTAssertFalse(source.contains("MenuBarExtra"))

    let symbolImage = PickViaMenuBarIcon.statusImage(for: .compact)
    XCTAssertNotNil(symbolImage)
    XCTAssertTrue(symbolImage?.isTemplate == true)
  }

  private var menuAssetURL: URL {
    repositoryRoot.appending(path: "Support/Icons/PickViaMenuBarTemplate.png")
  }

  private var repositoryRoot: URL {
    URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
  }
}
