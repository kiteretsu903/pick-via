import Foundation
import PickViaCore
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

  func testResolveMainApplicationBundleURLTargetsMainAppFromHelperPath() {
    XCTAssertEqual(
      MacOSDefaultHandlerService.resolveMainApplicationBundleURL(
        from: URL(fileURLWithPath: "/Applications/PickVia.app")
      ).standardizedFileURL.path,
      "/Applications/PickVia.app"
    )
    XCTAssertEqual(
      MacOSDefaultHandlerService.resolveMainApplicationBundleURL(
        from: URL(fileURLWithPath: "/Applications/PickVia.app/Contents/MacOS/PickViaSettings")
      ).standardizedFileURL.path,
      "/Applications/PickVia.app"
    )
    XCTAssertEqual(
      MacOSDefaultHandlerService.resolveMainApplicationBundleURL(
        from: URL(fileURLWithPath: "/Applications/PickVia.app/Contents/Library/Helpers/PickViaSettings.app")
      ).standardizedFileURL.path,
      "/Applications/PickVia.app"
    )
    XCTAssertEqual(
      MacOSDefaultHandlerService.resolveMainApplicationBundleURL(
        from: URL(fileURLWithPath: "/Users/me/Apps.app/PickVia.app")
      ).standardizedFileURL.path,
      "/Users/me/Apps.app/PickVia.app"
    )
  }

  func testMacOSFileDefaultHandlerServiceTargetsMainAppBundleAndDetectsOtherApp() async throws {
    let helperURL = URL(fileURLWithPath: "/Applications/PickVia.app/Contents/MacOS/PickViaSettings")
    let previewURL = URL(fileURLWithPath: "/System/Applications/Preview.app")
    var appliedCalls: [(URL, String)] = []
    var currentHandlerURL: URL? = previewURL

    let service = MacOSFileDefaultHandlerService(
      applicationURL: helperURL,
      bundleIdentifierForURL: { url in
        if url.path.contains("PickVia.app") { return "dev.bozhenpeng.PickVia" }
        if url.path.contains("Preview.app") { return "com.apple.Preview" }
        return nil
      },
      displayNameForURL: { url in
        url.path.contains("Preview.app") ? "Preview" : "PickVia"
      },
      urlForContentType: { _ in currentHandlerURL },
      applicationExists: { _ in true },
      applyDefaultApplication: { url, contentType in
        appliedCalls.append((url, contentType.identifier))
        currentHandlerURL = url
      }
    )

    XCTAssertEqual(service.applicationURL.standardizedFileURL.path, "/Applications/PickVia.app")

    let before = service.status(for: .fileExtension("pdf"))
    XCTAssertEqual(
      before,
      .otherApp(
        FileDefaultApplication(
          bundleIdentifier: "com.apple.Preview",
          applicationPath: previewURL.resolvingSymlinksInPath().standardizedFileURL.path,
          displayName: "Preview"
        )
      )
    )

    try await service.setPickViaAsDefault(for: .fileExtension("pdf"))
    XCTAssertEqual(appliedCalls.count, 1)
    XCTAssertEqual(appliedCalls[0].0.standardizedFileURL.path, "/Applications/PickVia.app")
    XCTAssertEqual(service.status(for: .fileExtension("pdf")), .isPickVia)

    try await service.setDefaultApplication(at: previewURL, for: .fileExtension("pdf"))
    XCTAssertEqual(appliedCalls.count, 2)
    XCTAssertEqual(appliedCalls[1].0.standardizedFileURL.path, previewURL.resolvingSymlinksInPath().standardizedFileURL.path)

    for executableMatch in [FileMatch.fileExtension("js"), FileMatch.fileExtension("app")] {
      do {
        try await service.setPickViaAsDefault(for: executableMatch)
        XCTFail("Expected unsupportedContentType for \(executableMatch.title)")
      } catch let error as FileDefaultHandlerError {
        XCTAssertEqual(error, .unsupportedContentType)
      }
      do {
        try await service.setDefaultApplication(at: previewURL, for: executableMatch)
        XCTFail("Expected unsupportedContentType for \(executableMatch.title)")
      } catch let error as FileDefaultHandlerError {
        XCTAssertEqual(error, .unsupportedContentType)
      }
    }
    XCTAssertEqual(appliedCalls.count, 2)
  }
}
