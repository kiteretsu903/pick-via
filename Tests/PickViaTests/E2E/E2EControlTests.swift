#if PICKVIA_E2E_AUTOMATION
  import Darwin
  import Foundation
  import PickViaCore
  import XCTest

  @testable import PickViaRuntime

  final class E2EControlTests: XCTestCase {
    private var supportRoot: URL!
    private var cleanupURLs: [URL] = []

    override func setUpWithError() throws {
      supportRoot = URL(
        fileURLWithPath: "/private/tmp/pickvia-e2e-control-\(UUID().uuidString)",
        isDirectory: true
      )
      try FileManager.default.createDirectory(
        at: supportRoot,
        withIntermediateDirectories: false
      )
      cleanupURLs = [supportRoot]
    }

    override func tearDownWithError() throws {
      for url in cleanupURLs.reversed() {
        let path = url.path
        let prefix = "/private/tmp/pickvia-e2e-"
        let suffix = path.dropFirst(prefix.count)
        guard
          path.hasPrefix(prefix),
          !suffix.isEmpty,
          !suffix.contains("/")
        else { continue }
        try FileManager.default.removeItem(at: url)
      }
      cleanupURLs = []
      supportRoot = nil
    }

    func testExactAvailableWebTargetIsSelected() {
      let decision = E2ETargetDecision.evaluate(
        control: Fixtures.control,
        requestKind: .web,
        applications: [Fixtures.edge],
        targets: [Fixtures.edgeNormal]
      )

      XCTAssertEqual(decision, .select(Fixtures.edgeNormal.id))
    }

    func testEveryUnsafeTargetShapeIsRejectedWithoutFallback() {
      let cases:
        [(
          RouteKind,
          [RoutedApplication],
          [RouteTarget],
          E2ESelectionOutcome
        )] = [
          (.mail, [Fixtures.edge], [Fixtures.edgeNormal], .nonWebRequest),
          (.web, [], [Fixtures.edgeNormal], .targetBrowserMismatch),
          (.web, [Fixtures.edge], [], .targetMissing),
          (
            .web,
            [Fixtures.edge],
            [Fixtures.edgeNormal, Fixtures.edgeNormal],
            .targetAmbiguous
          ),
          (.web, [Fixtures.edge], [Fixtures.disabledEdge], .targetDisabled),
          (.web, [Fixtures.edge], [Fixtures.unavailableEdge], .targetUnavailable),
          (.web, [Fixtures.chrome], [Fixtures.edgeNormal], .targetBrowserMismatch),
          (.web, [Fixtures.edge], [Fixtures.edgePrivateShape], .targetModeMismatch),
          (.web, [Fixtures.edge], [Fixtures.edgeMailShape], .targetModeMismatch),
        ]

      for (kind, applications, targets, outcome) in cases {
        XCTAssertEqual(
          E2ETargetDecision.evaluate(
            control: Fixtures.control,
            requestKind: kind,
            applications: applications,
            targets: targets
          ),
          .reject(outcome)
        )
      }
    }

    func testExactFirefoxProfileTargetWithoutGrantIsRejected() throws {
      let firefoxPath = try makeRealFirefoxProfileDirectory(label: "valid")
      let firefoxFixture = Fixtures.firefoxProfileFixture(profilePath: firefoxPath)

      XCTAssertEqual(
        E2ETargetDecision.evaluate(
          control: firefoxFixture.control,
          requestKind: .web,
          applications: [firefoxFixture.application],
          targets: [firefoxFixture.target]
        ),
        .reject(.targetShapeMismatch)
      )
    }

    func testChromiumProfileTargetWithoutLaunchPathIsRejected() {
      let fixture = Fixtures.edgeProfileFixture

      assertShapeMismatch(
        E2ETargetDecision.evaluate(
          control: fixture.control,
          requestKind: .web,
          applications: [fixture.application],
          targets: [fixture.target]
        )
      )
    }

    func testBrowserWithoutPrivateCapabilityRejectsPrivateTarget() {
      let target = Fixtures.target(
        id: BrowserCatalog.targetID(
          bundleIdentifier: Fixtures.operaBundleIdentifier,
          profileIdentifier: nil,
          mode: .private
        ),
        browserID: Fixtures.operaBundleIdentifier,
        mode: .private
      )
      let control = Fixtures.control(
        targetID: target.id,
        bundleIdentifier: Fixtures.operaBundleIdentifier,
        mode: .private
      )

      assertShapeMismatch(
        E2ETargetDecision.evaluate(
          control: control,
          requestKind: .web,
          applications: [Fixtures.opera],
          targets: [target]
        )
      )
    }

    func testLoaderAcceptsOnlyTheExactValidControlShape() {
      let control = E2EControl.load(environment: environment)

      XCTAssertEqual(control, expectedLoadedControl)
      XCTAssertEqual(
        control?.profileGrantManifest,
        supportRoot.appending(path: "profile-grant.json")
      )
    }

    func testLoaderRejectsInvalidEnvironmentAndPaths() {
      var missing = environment
      missing.removeValue(forKey: E2EEnvironmentKey.targetID)
      XCTAssertNil(E2EControl.load(environment: missing))

      var invalidMode = environment
      invalidMode[E2EEnvironmentKey.mode] = "incognito"
      XCTAssertNil(E2EControl.load(environment: invalidMode))

      var invalidNonce = environment
      invalidNonce[E2EEnvironmentKey.sessionNonce] = "short"
      XCTAssertNil(E2EControl.load(environment: invalidNonce))

      var outsideFIFO = environment
      outsideFIFO[E2EEnvironmentKey.statusFIFO] = "/private/tmp/status.fifo"
      XCTAssertNil(E2EControl.load(environment: outsideFIFO))

      var escapedProvenance = environment
      escapedProvenance[E2EEnvironmentKey.provenanceFIFO] = supportRoot.path + "/../provenance.fifo"
      XCTAssertNil(E2EControl.load(environment: escapedProvenance))
    }

    private func assertShapeMismatch(
      _ decision: E2ETargetDecision,
      file: StaticString = #filePath,
      line: UInt = #line
    ) {
      guard case .reject(let outcome) = decision else {
        return XCTFail(
          "Expected a closed target-shape rejection, got \(decision)", file: file, line: line)
      }
      XCTAssertEqual(outcome.rawValue, "target-shape-mismatch", file: file, line: line)
    }

    private var environment: [String: String] {
      [
        E2EEnvironmentKey.targetID: Fixtures.control.targetID,
        E2EEnvironmentKey.bundleIdentifier: Fixtures.control.expectedBundleIdentifier,
        E2EEnvironmentKey.mode: Fixtures.control.expectedMode.rawValue,
        E2EEnvironmentKey.sessionNonce: Fixtures.control.sessionNonce,
        E2EEnvironmentKey.requestNonce: Fixtures.control.requestNonce,
        E2EEnvironmentKey.supportDirectory: supportRoot.path,
        E2EEnvironmentKey.statusFIFO: supportRoot.appending(path: "status.fifo").path,
        E2EEnvironmentKey.provenanceFIFO: supportRoot.appending(path: "provenance.fifo").path,
      ]
    }

    private var expectedLoadedControl: E2EControl {
      E2EControl(
        targetID: Fixtures.control.targetID,
        expectedBundleIdentifier: Fixtures.control.expectedBundleIdentifier,
        expectedMode: Fixtures.control.expectedMode,
        sessionNonce: Fixtures.control.sessionNonce,
        requestNonce: Fixtures.control.requestNonce,
        applicationSupportDirectory: supportRoot,
        statusFIFO: supportRoot.appending(path: "status.fifo"),
        provenanceFIFO: supportRoot.appending(path: "provenance.fifo")
      )
    }

    private func makeRealFirefoxProfileDirectory(label: String) throws -> URL {
      let profile =
        supportRoot
        .appending(path: "firefox-profile-\(label)", directoryHint: .isDirectory)
        .standardizedFileURL
      try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: false)
      return profile
    }
  }

  private enum Fixtures {
    static let edgeBundleIdentifier = "com.microsoft.edgemac"
    static let firefoxBundleIdentifier = "org.mozilla.firefox"
    static let operaBundleIdentifier = "com.operasoftware.Opera"
    static let supportPath = "/private/tmp/pickvia-e2e-session_0123456789"

    static let control = E2EControl(
      targetID: "com.microsoft.edgemac||normal",
      expectedBundleIdentifier: edgeBundleIdentifier,
      expectedMode: .normal,
      sessionNonce: "session_0123456789",
      requestNonce: "request_0123456789",
      applicationSupportDirectory: URL(fileURLWithPath: supportPath, isDirectory: true),
      statusFIFO: URL(fileURLWithPath: supportPath + "/status.fifo"),
      provenanceFIFO: URL(fileURLWithPath: supportPath + "/provenance.fifo")
    )

    static func control(
      targetID: RouteTarget.ID,
      bundleIdentifier: String = edgeBundleIdentifier,
      mode: BrowserMode = .normal
    ) -> E2EControl {
      E2EControl(
        targetID: targetID,
        expectedBundleIdentifier: bundleIdentifier,
        expectedMode: mode,
        sessionNonce: control.sessionNonce,
        requestNonce: control.requestNonce,
        applicationSupportDirectory: control.applicationSupportDirectory,
        statusFIFO: control.statusFIFO,
        provenanceFIFO: control.provenanceFIFO
      )
    }

    static let edge = application(
      id: edgeBundleIdentifier,
      bundleIdentifier: edgeBundleIdentifier,
      family: .chromium,
      isAvailable: true
    )
    static let chrome = application(
      id: "com.google.Chrome",
      bundleIdentifier: "com.google.Chrome",
      family: .chromium,
      isAvailable: true
    )
    static let firefox = application(
      id: firefoxBundleIdentifier,
      bundleIdentifier: firefoxBundleIdentifier,
      family: .firefox,
      isAvailable: true
    )
    static let opera = application(
      id: operaBundleIdentifier,
      bundleIdentifier: operaBundleIdentifier,
      family: .opera,
      isAvailable: true
    )

    static let edgeNormal = target()
    static let disabledEdge = target(isEnabled: false)
    static let unavailableEdge = target(availability: .unavailable)
    static let edgePrivateShape = target(mode: .private)
    static let edgeMailShape = RouteTarget(
      id: control.targetID,
      applicationID: edge.id,
      label: "Synthetic target",
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available,
      capability: .mail
    )
    static let edgeProfileFixture = profileFixture(
      application: edge,
      identity: "Profile 1",
      launchIdentifier: "Profile 1"
    )

    static func firefoxProfileFixture(
      profilePath: URL
    ) -> (control: E2EControl, application: RoutedApplication, target: RouteTarget) {
      let normalizedPath = profilePath.standardizedFileURL
      return profileFixture(
        application: firefox,
        identity: FirefoxProfileIdentity.identifier(for: normalizedPath),
        launchIdentifier: "Synthetic profile",
        profileLaunchPath: normalizedPath.path
      )
    }

    static func application(
      id: String,
      bundleIdentifier: String,
      family: BrowserFamily,
      isAvailable: Bool
    ) -> RoutedApplication {
      RoutedApplication(
        id: id,
        family: family,
        displayName: "Synthetic browser",
        bundleIdentifier: bundleIdentifier,
        applicationURL: URL(fileURLWithPath: "/Applications/Synthetic Browser.app"),
        executableURL: nil,
        isAvailable: isAvailable
      )
    }

    static func target(
      id: RouteTarget.ID? = nil,
      browserID: RoutedApplication.ID = edgeBundleIdentifier,
      mode: BrowserMode = .normal,
      isEnabled: Bool = true,
      availability: TargetAvailability = .available,
      origin: TargetOrigin = .detected,
      profileIdentifier: String? = nil,
      profileDisplayName: String? = nil,
      profileIdentity: String? = nil,
      profileLaunchPath: String? = nil
    ) -> RouteTarget {
      RouteTarget(
        id: id ?? control.targetID,
        browserID: browserID,
        label: "Synthetic target",
        profileIdentifier: profileIdentifier,
        profileDisplayName: profileDisplayName,
        profileIdentity: profileIdentity,
        profileLaunchPath: profileLaunchPath,
        mode: mode,
        isEnabled: isEnabled,
        sortOrder: 0,
        origin: origin,
        availability: availability
      )
    }

    private static func profileFixture(
      application: RoutedApplication,
      identity: String,
      launchIdentifier: String,
      profileLaunchPath: String? = nil
    ) -> (control: E2EControl, application: RoutedApplication, target: RouteTarget) {
      let targetID = BrowserCatalog.targetID(
        bundleIdentifier: application.bundleIdentifier,
        profileIdentifier: identity,
        mode: .normal
      )
      return (
        control: control(targetID: targetID, bundleIdentifier: application.bundleIdentifier),
        application: application,
        target: target(
          id: targetID,
          browserID: application.id,
          profileIdentifier: launchIdentifier,
          profileDisplayName: "Synthetic profile",
          profileIdentity: identity,
          profileLaunchPath: profileLaunchPath
        )
      )
    }
  }
#endif
