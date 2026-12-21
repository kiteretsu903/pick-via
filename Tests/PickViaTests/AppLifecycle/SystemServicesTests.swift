import Foundation
import XCTest

@testable import PickViaRuntime

@MainActor
final class DefaultBrowserServiceTests: XCTestCase {
  func testSameBundleIdentifierIsDefaultWhenRegisteredPathDiffers() {
    let runningApplication = URL(fileURLWithPath: "/current/PickVia.app")
    let registeredHandler = URL(fileURLWithPath: "/alternate/PickVia.app")

    let status = MacOSDefaultHandlerService.status(
      handlerURL: registeredHandler,
      applicationURL: runningApplication,
      bundleIdentifierForURL: { _ in "dev.bozhenpeng.PickVia" }
    )

    XCTAssertEqual(status, .isDefault)
  }

  func testExactPathIsDefaultWhenBundleMetadataIsUnavailable() {
    let application = URL(fileURLWithPath: "/Applications/PickVia.app")

    let status = MacOSDefaultHandlerService.status(
      handlerURL: application,
      applicationURL: application,
      bundleIdentifierForURL: { _ in nil }
    )

    XCTAssertEqual(status, .isDefault)
  }

  func testDifferentBundleIdentifierIsNotDefault() {
    let status = MacOSDefaultHandlerService.status(
      handlerURL: URL(fileURLWithPath: "/Applications/Safari.app"),
      applicationURL: URL(fileURLWithPath: "/Applications/PickVia.app"),
      bundleIdentifierForURL: { url in
        url.lastPathComponent == "Safari.app" ? "com.apple.Safari" : "dev.bozhenpeng.PickVia"
      }
    )

    XCTAssertEqual(status, .notDefault)
  }

  func testMissingHandlerIsUnknown() {
    let status = MacOSDefaultHandlerService.status(
      handlerURL: nil,
      applicationURL: URL(fileURLWithPath: "/Applications/PickVia.app"),
      bundleIdentifierForURL: { _ in "dev.bozhenpeng.PickVia" }
    )

    XCTAssertEqual(status, .unknown)
  }

}
