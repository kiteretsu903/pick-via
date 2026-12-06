#if PICKVIA_E2E_AUTOMATION
  import Foundation
  import PickViaCore
  import XCTest

  @testable import PickVia

  final class E2EChromiumCopyTests: XCTestCase {
    func testPrivateCopyResolvesOnlyItsExactPhysicalInstallation() throws {
      let root = try makeRoot()
      defer { try? FileManager.default.removeItem(at: root) }
      let application = root.appending(path: "Google Chrome.app", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: application, withIntermediateDirectories: false)
      let chrome = "com.google.Chrome"
      let contents = application.appending(path: "Contents")
      try Data("signed fixture".utf8).write(to: contents)
      let copy = try XCTUnwrap(E2EChromiumCopy(
        path: application.path, control: control(for: chrome, root: root), profileIdentifier: "PickVia E2E",
        readSigningIdentity: { app, identifier, team in
          guard app == application, identifier == chrome, team == "EQHXZ8M8AV" else { return nil }
          return try? Data(contentsOf: contents)
        }))
      XCTAssertEqual(copy.applicationURL(forBundleIdentifier: chrome), application)
      XCTAssertTrue(copy.matchesBrowserInstallation(at: application, bundleIdentifier: chrome))
      try Data("changed contents".utf8).write(to: contents)
      XCTAssertFalse(copy.matchesBrowserInstallation(at: application, bundleIdentifier: chrome))
      try Data("signed fixture".utf8).write(to: contents)
      let moved = root.appending(path: "Moved.app", directoryHint: .isDirectory)
      try FileManager.default.moveItem(at: application, to: moved)
      try FileManager.default.createDirectory(at: application, withIntermediateDirectories: false)
      XCTAssertNil(copy.applicationURL(forBundleIdentifier: chrome))
      XCTAssertFalse(copy.matchesBrowserInstallation(at: application, bundleIdentifier: chrome))
      XCTAssertFalse(copy.matchesBrowserInstallation(at: moved, bundleIdentifier: chrome))
    }

    func testCopyRejectsWrongTargetUnsignedAndSymlinkedBundles() throws {
      let root = try makeRoot()
      defer { try? FileManager.default.removeItem(at: root) }
      let chrome = "com.google.Chrome"
      let application = root.appending(path: "Google Chrome.app", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: application, withIntermediateDirectories: false)
      XCTAssertNil(E2EChromiumCopy(
        path: application.path, control: control(for: chrome, root: root),
        profileIdentifier: "PickVia E2E"))
      XCTAssertNil(E2EChromiumCopy(
        path: application.path, control: control(for: chrome, root: root, mode: .normal),
        profileIdentifier: "PickVia E2E", readSigningIdentity: { _, _, _ in Data([1]) }))
      XCTAssertNil(E2EChromiumCopy(
        path: application.path, control: control(for: chrome, root: root),
        profileIdentifier: "Profile 2", readSigningIdentity: { _, _, _ in Data([1]) }))
      let real = root.appending(path: "Real.app", directoryHint: .isDirectory)
      try FileManager.default.moveItem(at: application, to: real)
      try FileManager.default.createSymbolicLink(at: application, withDestinationURL: real)
      XCTAssertNil(E2EChromiumCopy(
        path: application.path, control: control(for: chrome, root: root),
        profileIdentifier: "PickVia E2E", readSigningIdentity: { _, _, _ in Data([1]) }))
    }

    private func makeRoot() throws -> URL {
      let root = URL(fileURLWithPath: "/private/tmp/pickvia-e2e-browser-copy-\(UUID())", isDirectory: true)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700])
      return root
    }

    private func control(for bundle: String, root: URL, mode: BrowserMode = .private) -> E2EControl {
      E2EControl(
        targetID: BrowserCatalog.targetID(bundleIdentifier: bundle, profileIdentifier: "PickVia E2E", mode: mode),
        expectedBundleIdentifier: bundle, expectedMode: mode,
        sessionNonce: "fixture_session_0123456789", requestNonce: "fixture_request_0123456789",
        applicationSupportDirectory: root, statusFIFO: root.appending(path: "status.fifo"),
        provenanceFIFO: root.appending(path: "provenance.fifo"))
    }
  }
#endif
