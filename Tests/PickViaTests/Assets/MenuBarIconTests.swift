import AppKit
import XCTest

@testable import PickViaRuntime

final class MenuBarIconTests: XCTestCase {
  func testCheckedInMenuIconLoadsAsCompactTemplate() throws {
    let image = try XCTUnwrap(PickViaMenuBarIcon.load(from: menuAssetURL))

    XCTAssertTrue(image.isTemplate)
    XCTAssertEqual(image.size, NSSize(width: 18, height: 18))
  }

  func testCompactMenuIconLoadsAsTemplate() throws {
    let image = try XCTUnwrap(PickViaMenuBarIcon.statusImage(for: .compact))
    XCTAssertTrue(image.isTemplate)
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
