#if PICKVIA_E2E_AUTOMATION
  import Foundation
  @testable import PickViaCore
  import XCTest

  @testable import PickViaRuntime

  final class E2EProfileGrantTests: XCTestCase {
    private var supportRoot: URL!

    override func setUpWithError() throws {
      supportRoot = URL(
        fileURLWithPath: "/private/tmp/pickvia-e2e-profile-grant-\(UUID().uuidString)",
        isDirectory: true
      )
      try FileManager.default.createDirectory(at: supportRoot, withIntermediateDirectories: false)
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o700],
        ofItemAtPath: supportRoot.path
      )
    }

    override func tearDownWithError() throws {
      if let supportRoot, supportRoot.path.hasPrefix("/private/tmp/pickvia-e2e-profile-grant-") {
        try? FileManager.default.removeItem(at: supportRoot)
      }
      supportRoot = nil
    }

    func testInstallsPhysicalChromiumAndFirefoxRootsAndMakesThemImmediatelyVisible() throws {
      let fixtureMakers: [() throws -> ProfileGrantFixture] = [
        { try self.makeChromiumFixture() },
        { try self.makeFirefoxFixture() },
      ]
      for makeFixture in fixtureMakers {
        let fixture = try makeFixture()

        let validatedGrant = try E2EProfileGrantInstaller.installIfPresent(
          control: fixture.control,
          descriptors: [fixture.descriptor]
        )

        XCTAssertEqual(validatedGrant?.descriptor, fixture.descriptor)
        XCTAssertEqual(validatedGrant?.root, fixture.root)
        let expectedProfileIdentifier =
          switch fixture.descriptor.profileStrategy {
          case .chromium: "Default"
          case .firefox: "synthetic0.default"
          case .none, .safariAccessibility: "unsupported"
          }
        XCTAssertEqual(
          validatedGrant?.profileIdentifier,
          expectedProfileIdentifier
        )
      }
    }

    func testMissingManifestIsAnExplicitNoOp() throws {
      let validatedGrant = try E2EProfileGrantInstaller.installIfPresent(
        control: control(bundleIdentifier: "com.microsoft.edgemac"),
        descriptors: [try descriptor(bundleIdentifier: "com.microsoft.edgemac")]
      )

      XCTAssertNil(validatedGrant)
    }

    func testRejectsWrongBundleAndStrategy() throws {
      for mutation in [
        E2EProfileGrantManifest(
          schemaVersion: 1,
          bundleIdentifier: "com.google.Chrome",
          strategy: "chromium",
          relativeRoot: "profiles/chromium"
        ),
        E2EProfileGrantManifest(
          schemaVersion: 1,
          bundleIdentifier: "com.microsoft.edgemac",
          strategy: "firefox",
          relativeRoot: "profiles/chromium"
        ),
      ] {
        let fixture = try makeChromiumFixture(manifest: mutation)
        XCTAssertThrowsError(
          try E2EProfileGrantInstaller.installIfPresent(
            control: fixture.control,
            descriptors: [fixture.descriptor]
          )
        )
      }
    }

    func testValidatedTaskOwnedChromiumGrantSelectsActualCatalogTarget() throws {
      let fixture = try makeGrantedChromiumSelectionFixture()

      XCTAssertEqual(fixture.target.profileIdentifier, "Profile 1")
      XCTAssertEqual(fixture.target.profileIdentity, "Profile 1")
      XCTAssertEqual(fixture.target.profileLaunchPath, fixture.profile.path)
      XCTAssertEqual(
        E2ETargetDecision.evaluate(
          control: fixture.control,
          requestKind: .web,
          applications: [fixture.application],
          targets: [fixture.target],
          descriptors: [fixture.descriptor],
          profileGrant: fixture.grant
        ),
        .select(fixture.target.id)
      )

      let launchPlan = try BrowserLauncher(
        trustedApplicationResolver: ProfileGrantApplicationLocator(
          bundleIdentifier: fixture.descriptor.bundleIdentifier,
          applicationURL: fixture.application.applicationURL
        ),
        processRunner: SystemProcessRunner(),
        workspace: SystemWorkspace(),
        executableValidator: ProfileGrantExecutableValidator(),
        duckDuckGoRouter: UnusedProfileGrantDuckDuckGoRouter()
      ).makePlan(
        url: URL(string: "https://example.invalid/e2e-grant")!,
        application: fixture.application,
        target: fixture.target
      )
      guard case .executable(_, let arguments) = launchPlan.action else {
        return XCTFail("Expected the granted profile to produce a pinned executable plan")
      }
      XCTAssertEqual(
        arguments.prefix(2),
        ["--user-data-dir=\(fixture.root.path)", "--profile-directory=Profile 1"]
      )
    }

    private func makeChromiumFixture(
      profileIdentifier: String = "Default",
      rootName: String = "chromium",
      manifest suppliedManifest: E2EProfileGrantManifest? = nil
    ) throws -> ProfileGrantFixture {
      let descriptor = try descriptor(bundleIdentifier: "com.microsoft.edgemac")
      let control = control(bundleIdentifier: descriptor.bundleIdentifier)
      let relativeRoot = "profiles/\(rootName)"
      let root = supportRoot.appending(path: relativeRoot, directoryHint: .isDirectory)
      if FileManager.default.fileExists(atPath: root.path) {
        try FileManager.default.removeItem(at: root)
      }
      try makeRestrictedDirectory(root)
      try makeRestrictedDirectory(root.appending(path: profileIdentifier, directoryHint: .isDirectory))
      try writeRestricted(
        Data(chromiumLocalState(profileIdentifiers: [profileIdentifier]).utf8),
        to: root.appending(path: "Local State")
      )
      let manifest =
        suppliedManifest
        ?? E2EProfileGrantManifest(
          schemaVersion: 1,
          bundleIdentifier: descriptor.bundleIdentifier,
          strategy: "chromium",
          relativeRoot: relativeRoot
        )
      try writeManifest(manifest, control: control)
      return ProfileGrantFixture(
        control: control,
        descriptor: descriptor,
        root: root
      )
    }

    private func makeGrantedChromiumSelectionFixture(
      rootName: String = "chromium-selection"
    ) throws -> GrantedProfileSelectionFixture {
      let fixture = try makeChromiumFixture(
        profileIdentifier: "Profile 1",
        rootName: rootName
      )
      let grant = try XCTUnwrap(
        E2EProfileGrantInstaller.installIfPresent(
          control: fixture.control,
          descriptors: [fixture.descriptor]
        )
      )
      let applicationURL = URL(
        fileURLWithPath: "/Applications/Synthetic Browser.app",
        isDirectory: true
      )
      let catalog = BrowserCatalog(
        descriptors: [fixture.descriptor],
        applicationLocator: ProfileGrantApplicationLocator(
          bundleIdentifier: fixture.descriptor.bundleIdentifier,
          applicationURL: applicationURL
        ),
        profileRootOverrides: [fixture.descriptor.bundleIdentifier: fixture.root],
        preservesGrantedChromiumProfileRootPath: true,
        homeDirectory: supportRoot
      )
      let scan = catalog.scanResult()
      let browser = try XCTUnwrap(scan.browsers.first)
      let config = catalog.reconcile(discovered: scan.browsers, with: .initial)
      let directory = fixture.root.appending(path: "Profile 1", directoryHint: .isDirectory)
      let target = try XCTUnwrap(
        config.targets.first {
          $0.profileLaunchPath == directory.path && $0.mode == .normal
        }
      )
      return GrantedProfileSelectionFixture(
        control: E2EControl(
          targetID: target.id,
          expectedBundleIdentifier: fixture.control.expectedBundleIdentifier,
          expectedMode: fixture.control.expectedMode,
          sessionNonce: fixture.control.sessionNonce,
          requestNonce: fixture.control.requestNonce,
          applicationSupportDirectory: fixture.control.applicationSupportDirectory,
          statusFIFO: fixture.control.statusFIFO,
          provenanceFIFO: fixture.control.provenanceFIFO
        ),
        descriptor: fixture.descriptor,
        application: browser.application,
        target: target,
        grant: grant,
        root: fixture.root,
        profile: directory
      )
    }

    private func makeFirefoxFixture(
      bundleIdentifier: String = "org.mozilla.firefox"
    ) throws -> ProfileGrantFixture {
      let descriptor = try descriptor(bundleIdentifier: bundleIdentifier)
      let control = control(bundleIdentifier: descriptor.bundleIdentifier)
      let relativeRoot = "profiles/firefox"
      let root = supportRoot.appending(path: relativeRoot, directoryHint: .isDirectory)
      if FileManager.default.fileExists(atPath: root.path) {
        try FileManager.default.removeItem(at: root)
      }
      try makeRestrictedDirectory(root)
      try makeRestrictedDirectory(root.appending(path: "synthetic0.default", directoryHint: .isDirectory))
      try writeRestricted(
        Data("[Profile0]\nName=PickVia E2E\nIsRelative=1\nPath=synthetic0.default\nDefault=1\n".utf8),
        to: root.appending(path: "profiles.ini")
      )
      let manifest = E2EProfileGrantManifest(
        schemaVersion: 1,
        bundleIdentifier: descriptor.bundleIdentifier,
        strategy: "firefox",
        relativeRoot: relativeRoot
      )
      try writeManifest(manifest, control: control)
      return ProfileGrantFixture(
        control: control,
        descriptor: descriptor,
        root: root
      )
    }

    private func control(
      bundleIdentifier: String, profile: String? = nil, mode: BrowserMode = .normal
    ) -> E2EControl {
      E2EControl(
        targetID: BrowserCatalog.targetID(bundleIdentifier: bundleIdentifier, profileIdentifier: profile, mode: mode),
        expectedBundleIdentifier: bundleIdentifier,
        expectedMode: mode,
        sessionNonce: "session_0123456789",
        requestNonce: "request_0123456789",
        applicationSupportDirectory: supportRoot,
        statusFIFO: supportRoot.appending(path: "status.fifo"),
        provenanceFIFO: supportRoot.appending(path: "provenance.fifo")
      )
    }

    private func descriptor(bundleIdentifier: String) throws -> BrowserDescriptor {
      try XCTUnwrap(
        BrowserDescriptor.supported.first { $0.bundleIdentifier == bundleIdentifier }
      )
    }

    private func writeManifest(
      _ manifest: E2EProfileGrantManifest,
      control: E2EControl
    ) throws {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys]
      let data = try encoder.encode(manifest)
      if FileManager.default.fileExists(atPath: control.profileGrantManifest.path) {
        try FileManager.default.removeItem(at: control.profileGrantManifest)
      }
      try writeRestricted(data, to: control.profileGrantManifest)
    }

    private func makeRestrictedDirectory(_ url: URL) throws {
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    private func writeRestricted(_ data: Data, to url: URL) throws {
      XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: data))
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func chromiumLocalState(
      profileIdentifiers: [String],
      displayName: String = "PickVia E2E"
    ) -> String {
      let cache = Dictionary(
        uniqueKeysWithValues: profileIdentifiers.map { identifier in
          (identifier, ["name": displayName])
        })
      let data = try! JSONSerialization.data(
        withJSONObject: ["profile": ["info_cache": cache]],
        options: [.sortedKeys]
      )
      return String(decoding: data, as: UTF8.self)
    }
  }

  private struct ProfileGrantFixture {
    let control: E2EControl
    let descriptor: BrowserDescriptor
    let root: URL
  }

  private struct GrantedProfileSelectionFixture {
    let control: E2EControl
    let descriptor: BrowserDescriptor
    let application: RoutedApplication
    let target: RouteTarget
    let grant: E2EValidatedProfileGrant
    let root: URL
    let profile: URL
  }

  private struct ProfileGrantApplicationLocator: ApplicationLocating {
    let bundleIdentifier: String
    let applicationURL: URL

    func applicationURL(forBundleIdentifier bundleIdentifier: String) -> URL? {
      bundleIdentifier == self.bundleIdentifier ? applicationURL : nil
    }

    func matchesBrowserInstallation(at application: URL, bundleIdentifier: String) -> Bool {
      bundleIdentifier == self.bundleIdentifier
        && application.standardizedFileURL.resolvingSymlinksInPath().path
          == applicationURL.standardizedFileURL.resolvingSymlinksInPath().path
    }
  }

  private struct ProfileGrantExecutableValidator: ExecutableValidating {
    func isExecutableFile(at url: URL) -> Bool { true }
  }

  private struct UnusedProfileGrantDuckDuckGoRouter: DuckDuckGoRouting {
    func open(url: URL, applicationURL: URL, mode: BrowserMode) async throws -> Int32 {
      throw LaunchFailure(message: "Unexpected DuckDuckGo routing in a Profile-grant test.")
    }
  }
#endif
