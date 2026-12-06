import AppKit
import Foundation
import Testing
import os

@testable import PickViaCore

extension BrowserLauncherTests {
  @Test func privateChromiumLaunchChecksCurrentPolicyBeforeHandingOffTheURL() async throws {
    let app = try makeTestApplicationBundle(bundleIdentifier: "com.google.Chrome").resolvingSymlinksInPath()
    defer { try? FileManager.default.removeItem(at: app) }
    let executable = app.appending(path: "Contents/MacOS/Google Chrome")
    try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data().write(to: executable)
    let browser = BrowserLauncherTestapplication(family: .chromium, installationURL: app, executable: executable)
    let ordinaryTarget = BrowserLauncherTesttarget(family: .chromium, profile: nil)
    let privateTarget = BrowserLauncherTesttarget(family: .chromium, profile: nil, mode: .private)
    let process = BrowserLauncherTestRecordingProcessRunner()
    let workspace = BrowserLauncherTestRecordingWorkspace()
    let policy = OSAllocatedUnfairLock(initialState: true)
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [browser.id: browser.applicationURL]),
      processRunner: process, workspace: workspace,
      executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true), duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter(),
      allowsChromiumPrivateBrowsing: { _ in policy.withLock { $0 } })
    let link = try launcher.makePlan(url: url, application: browser, target: privateTarget)
    policy.withLock { $0 = false }
    await #expect(throws: ChromiumProfileReceiverError.managedPrivateBrowsing) { try await launcher.execute(link) }
    #expect(process.invocations.isEmpty)
    #expect(workspace.invocations.isEmpty)

    try await launcher.launch(url: url, application: browser, target: ordinaryTarget)
    #expect(workspace.invocations == [.init(application: browser.applicationURL, url: url)])
    policy.withLock { $0 = true }
    try await launcher.execute(link)
    #expect(process.invocations.map(\.arguments) == [["--incognito", url.absoluteString]])
  }

  @Test func managedPrivatePolicyUsesTheBrowserKeyAndHonorsOnlyKnownValues() {
    func allows(_ browser: String, _ forced: [String: Any]) -> Bool {
      ChromiumProfileReceiver.allowsPrivateBrowsing(bundleIdentifier: browser, synchronized: true) { forced[$0] }
    }
    let chrome = "com.google.Chrome"
    let brave = "com.brave.Browser"
    let edge = "com.microsoft.edgemac.Beta"
    let incognito = "IncognitoModeAvailability"
    let inPrivate = "InPrivateModeAvailability"
    #expect(allows(chrome, [:]))
    #expect(!allows(chrome, [incognito: 1]))
    #expect(!allows(brave, [incognito: 1]))
    #expect(!allows(edge, [inPrivate: 1]))
    #expect(allows(edge, [incognito: 1, inPrivate: 2]))
    #expect(allows(chrome, [incognito: 0, "IncognitoEnabled": false]))
    #expect(!allows(chrome, ["IncognitoEnabled": false]))
    #expect(allows(chrome, ["IncognitoEnabled": true]))
    #expect(!ChromiumProfileReceiver.allowsPrivateBrowsing(bundleIdentifier: chrome, synchronized: false) { _ in 0 })
    for invalid: Any in ["1", true, 0.5, -1, 3, NSNull()] {
      #expect(!allows(chrome, [incognito: invalid]))
    }
  }

  @Test func chromiumProfileWithoutVerifiedRootIsRejected() {
    let launcher = BrowserLauncherTesttestLauncher()

    #expect(throws: LaunchFailure.self) {
      try launcher.makePlan(
        url: url, application: BrowserLauncherTestapplication(family: .chromium),
        target: BrowserLauncherTesttarget(family: .chromium, profile: "Profile 1"))
    }
  }

  @Test func chromiumCustomRootPlanPinsUserDataDirectoryBeforeProfileSelector() throws {
    try BrowserLauncherTestwithChromiumProfileRoot { root, profile in
      let plan = try BrowserLauncherTesttestLauncher().makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium),
        target: BrowserLauncherTesttarget(
          family: .chromium,
          profile: profile.lastPathComponent,
          profileLaunchPath: profile.path
        )
      )

      guard case .profileExecutable(_, let arguments, _) = plan.action else {
        Issue.record("Expected executable launch plan")
        return
      }
      #expect(
        arguments == [
          "--user-data-dir=\(root.path)",
          "--profile-directory=PickVia E2E",
          url.absoluteString,
        ])
    }
  }

  @Test func chromiumCustomRootRejectsMissingLocalState() throws {
    try BrowserLauncherTestwithChromiumProfileRoot(includeLocalState: false) { _, profile in
      #expect(throws: LaunchFailure.self) {
        try BrowserLauncherTestphysicalProfileLauncher(processRunner: BrowserLauncherTestRecordingProcessRunner()).makePlan(
          url: url,
          application: BrowserLauncherTestapplication(family: .chromium),
          target: BrowserLauncherTesttarget(
            family: .chromium,
            profile: profile.lastPathComponent,
            profileLaunchPath: profile.path
          )
        )
      }
    }
  }

  @Test func chromiumCustomRootRejectsIdentifierLeafMismatch() throws {
    try BrowserLauncherTestwithChromiumProfileRoot { _, profile in
      #expect(throws: LaunchFailure.self) {
        try BrowserLauncherTestphysicalProfileLauncher(processRunner: BrowserLauncherTestRecordingProcessRunner()).makePlan(
          url: url,
          application: BrowserLauncherTestapplication(family: .chromium),
          target: BrowserLauncherTesttarget(
            family: .chromium,
            profile: "Other Profile",
            profileLaunchPath: profile.path
          )
        )
      }
    }
  }

  @Test func chromiumCustomRootRejectsProfileSymlink() throws {
    let fileManager = FileManager.default
    let container = fileManager.temporaryDirectory.appending(
      path: "PickViaChromiumSymlinkTests-\(UUID().uuidString)",
      directoryHint: .isDirectory
    )
    defer { try? fileManager.removeItem(at: container) }
    let root = container.appending(path: "root", directoryHint: .isDirectory)
    let realProfile = container.appending(path: "real-profile", directoryHint: .isDirectory)
    let profile = root.appending(path: "PickVia E2E", directoryHint: .isDirectory)
    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    try fileManager.createDirectory(at: realProfile, withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: root.appending(path: "Local State"))
    try fileManager.createSymbolicLink(at: profile, withDestinationURL: realProfile)

    #expect(throws: LaunchFailure.self) {
      try BrowserLauncherTestphysicalProfileLauncher(processRunner: BrowserLauncherTestRecordingProcessRunner()).makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium),
        target: BrowserLauncherTesttarget(
          family: .chromium,
          profile: "PickVia E2E",
          profileLaunchPath: profile.path
        )
      )
    }
  }

  @Test func chromiumCustomRootRejectsRootSymlink() throws {
    let fileManager = FileManager.default
    let container = fileManager.temporaryDirectory.appending(
      path: "PickViaChromiumRootSymlinkTests-\(UUID().uuidString)",
      directoryHint: .isDirectory
    )
    defer { try? fileManager.removeItem(at: container) }
    let physicalRoot = container.appending(path: "physical", directoryHint: .isDirectory)
    let root = container.appending(path: "root", directoryHint: .isDirectory)
    let physicalProfile = physicalRoot.appending(
      path: "PickVia E2E", directoryHint: .isDirectory)
    try fileManager.createDirectory(at: physicalProfile, withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: physicalRoot.appending(path: "Local State"))
    try fileManager.createSymbolicLink(at: root, withDestinationURL: physicalRoot)

    #expect(throws: LaunchFailure.self) {
      try BrowserLauncherTestphysicalProfileLauncher(processRunner: BrowserLauncherTestRecordingProcessRunner()).makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium),
        target: BrowserLauncherTesttarget(
          family: .chromium,
          profile: "PickVia E2E",
          profileLaunchPath: root.appending(path: "PickVia E2E").path
        )
      )
    }
  }

  @Test func chromiumCustomRootRejectsLocalStateSymlink() throws {
    try BrowserLauncherTestwithChromiumProfileRoot(includeLocalState: false) { root, profile in
      let external = root.deletingLastPathComponent().appending(
        path: "PickViaLocalState-\(UUID().uuidString)")
      defer { try? FileManager.default.removeItem(at: external) }
      try Data("{}".utf8).write(to: external)
      try FileManager.default.createSymbolicLink(
        at: root.appending(path: "Local State"),
        withDestinationURL: external
      )

      #expect(throws: LaunchFailure.self) {
        try BrowserLauncherTestphysicalProfileLauncher(processRunner: BrowserLauncherTestRecordingProcessRunner()).makePlan(
          url: url,
          application: BrowserLauncherTestapplication(family: .chromium),
          target: BrowserLauncherTesttarget(
            family: .chromium,
            profile: profile.lastPathComponent,
            profileLaunchPath: profile.path
          )
        )
      }
    }
  }

  @Test func chromiumCustomRootRejectsManualInjectedLaunchPath() throws {
    try BrowserLauncherTestwithChromiumProfileRoot { _, profile in
      #expect(throws: LaunchFailure.self) {
        try BrowserLauncherTesttestLauncher().makePlan(
          url: url,
          application: BrowserLauncherTestapplication(family: .chromium),
          target: BrowserLauncherTesttarget(
            family: .chromium,
            profile: profile.lastPathComponent,
            profileLaunchPath: profile.path,
            origin: .manual
          )
        )
      }
    }
  }

  @Test(arguments: [".", "..", "nested/profile", #"nested\profile"#, "/absolute"])
  func chromiumCustomRootRejectsUnsafeProfileIdentifier(_ identifier: String) throws {
    try BrowserLauncherTestwithChromiumProfileRoot { _, profile in
      #expect(throws: LaunchFailure.self) {
        try BrowserLauncherTesttestLauncher().makePlan(
          url: url,
          application: BrowserLauncherTestapplication(family: .chromium),
          target: BrowserLauncherTesttarget(
            family: .chromium,
            profile: identifier,
            profileLaunchPath: profile.path
          )
        )
      }
    }
  }

  @Test func chromiumCustomRootRejectsSymlinkedAncestor() throws {
    let fileManager = FileManager.default
    let container = URL(
      fileURLWithPath: "/private/tmp/PickViaChromiumAncestorTests-\(UUID().uuidString)",
      isDirectory: true
    )
    defer { try? fileManager.removeItem(at: container) }
    let physical = container.appending(path: "physical", directoryHint: .isDirectory)
    let linked = container.appending(path: "linked", directoryHint: .isDirectory)
    let profile = physical.appending(path: "PickVia E2E", directoryHint: .isDirectory)
    try fileManager.createDirectory(at: profile, withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: physical.appending(path: "Local State"))
    try fileManager.createSymbolicLink(at: linked, withDestinationURL: physical)

    #expect(throws: LaunchFailure.self) {
      try BrowserLauncherTestphysicalProfileLauncher(processRunner: BrowserLauncherTestRecordingProcessRunner()).makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium),
        target: BrowserLauncherTesttarget(
          family: .chromium,
          profile: "PickVia E2E",
          profileLaunchPath: linked.appending(path: "PickVia E2E").path
        )
      )
    }
  }

  @Test func chromiumProfileMetadataReplacementKeepsTheSelectedProfileRoute() async throws {
    try await BrowserLauncherTestwithChromiumProfileRootAsync { _, profile in
      let process = BrowserLauncherTestRecordingProcessRunner()
      let launcher = BrowserLauncherTestphysicalProfileLauncher(processRunner: process)
      let plan = try launcher.makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium),
        target: BrowserLauncherTesttarget(
          family: .chromium,
          profile: profile.lastPathComponent,
          profileLaunchPath: profile.path
        )
      )
      let marker = profile.deletingLastPathComponent().appending(path: "Local State")
      try FileManager.default.removeItem(at: marker)
      try Data(#"{"profile":{"info_cache":{"Profile 1":{"name":"Updated Work"}}}}"#.utf8).write(to: marker)

      try await launcher.execute(plan)
      #expect(process.invocations.count == 1)
      #expect(process.invocations.first?.arguments.last == url.absoluteString)
      #expect(process.invocations.first?.arguments.contains("--profile-directory=\(profile.lastPathComponent)") == true)
    }
  }

  @Test func chromiumProfileRootReplacementBeforeExecuteNeverSpawns() async throws {
    try await BrowserLauncherTestwithChromiumProfileRootAsync { root, profile in
      let process = BrowserLauncherTestRecordingProcessRunner()
      let launcher = BrowserLauncherTestphysicalProfileLauncher(processRunner: process)
      let plan = try launcher.makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium),
        target: BrowserLauncherTesttarget(
          family: .chromium,
          profile: profile.lastPathComponent,
          profileLaunchPath: profile.path
        )
      )
      let movedRoot = root.deletingLastPathComponent().appending(
        path: "moved-\(UUID().uuidString)", directoryHint: .isDirectory)
      defer { try? FileManager.default.removeItem(at: movedRoot) }
      try FileManager.default.moveItem(at: root, to: movedRoot)
      try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
      try Data("{}".utf8).write(to: root.appending(path: "Local State"))

      await #expect(throws: LaunchFailure.self) {
        try await launcher.execute(plan)
      }
      #expect(process.invocations.isEmpty)
    }
  }

  @Test func chromiumProfileDirectoryReplacementBeforeExecuteNeverSpawns() async throws {
    try await BrowserLauncherTestwithChromiumProfileRootAsync { _, profile in
      let process = BrowserLauncherTestRecordingProcessRunner()
      let launcher = BrowserLauncherTestphysicalProfileLauncher(processRunner: process)
      let plan = try launcher.makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium),
        target: BrowserLauncherTesttarget(
          family: .chromium,
          profile: profile.lastPathComponent,
          profileLaunchPath: profile.path
        )
      )
      let movedProfile = profile.deletingLastPathComponent().appending(
        path: "moved-\(UUID().uuidString)", directoryHint: .isDirectory)
      try FileManager.default.moveItem(at: profile, to: movedProfile)
      try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: false)

      await #expect(throws: LaunchFailure.self) {
        try await launcher.execute(plan)
      }
      #expect(process.invocations.isEmpty)
    }
  }

  @Test func chromiumProfileIdentityPreservedExecutesOnce() async throws {
    try await BrowserLauncherTestwithChromiumProfileRootAsync { root, profile in
      let process = BrowserLauncherTestRecordingProcessRunner(processIdentifier: 7_001)
      let launcher = BrowserLauncherTestphysicalProfileLauncher(processRunner: process)
      let plan = try launcher.makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium),
        target: BrowserLauncherTesttarget(
          family: .chromium,
          profile: profile.lastPathComponent,
          profileLaunchPath: profile.path
        )
      )

      let observation = try await launcher.execute(plan)

      #expect(observation.processIdentifier == 7_001)
      #expect(process.invocations.count == 1)
      #expect(
        process.invocations.first?.arguments.first
          == "--user-data-dir=\(root.path)")
    }
  }

  @Test(arguments: [ProfileEvidenceField.displayName, .identity, .launchPath])
  func chromiumRejectsProfileEvidenceWithoutIdentifier(field: ProfileEvidenceField) {
    #expect(throws: LaunchFailure.self) {
      try BrowserLauncherTesttestLauncher().makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium),
        target: BrowserLauncherTestprofileEvidenceTarget(browserID: "com.google.Chrome", field: field)
      )
    }
  }

  @Test(arguments: EmptyIdentifierCompanion.allCases)
  func chromiumRejectsEmptyIdentifierWithProfileEvidence(companion: EmptyIdentifierCompanion) {
    #expect(throws: LaunchFailure.self) {
      try BrowserLauncherTesttestLauncher().makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium),
        target: BrowserLauncherTestemptyIdentifierTarget(companion: companion)
      )
    }
  }

  @Test func chromiumBrowserLevelNormalUsesTrustedWorkspaceWithoutExecutableValidation() throws {
    let validator = BrowserLauncherTestStubExecutableValidator(isExecutable: false)
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
        "com.google.Chrome": applicationURL
      ]),
      processRunner: BrowserLauncherTestRecordingProcessRunner(),
      workspace: BrowserLauncherTestRecordingWorkspace(),
      executableValidator: validator,
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter(),
      profileLaunchValidator: BrowserLauncherTestStubProfileLaunchValidator()
    )

    let plan = try launcher.makePlan(
      url: url,
      application: BrowserLauncherTestapplication(family: .chromium),
      target: BrowserLauncherTesttarget(family: .chromium, profile: nil)
    )

    #expect(plan.action == .workspace(application: applicationURL, url: url))
    #expect(validator.requestedURLs.isEmpty)
  }

  @Test func chromeBetaUsesTrustedBetaExecutableAndChromiumArguments() throws {
    let betaApplication = RoutedApplication(
      id: "com.google.Chrome.beta",
      family: .chromium,
      displayName: "Google Chrome Beta",
      bundleIdentifier: "com.google.Chrome.beta",
      applicationURL: URL(fileURLWithPath: "/Applications/Google Chrome Beta.app", isDirectory: true),
      executableURL: URL(fileURLWithPath: "/tmp/beta-payload"),
      isAvailable: true
    )
    let trustedBetaApplication = URL(
      fileURLWithPath: "/Applications/Google Chrome Beta.app", isDirectory: true)
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
        "com.google.Chrome.beta": trustedBetaApplication
      ]),
      processRunner: BrowserLauncherTestRecordingProcessRunner(),
      workspace: BrowserLauncherTestRecordingWorkspace(),
      executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )
    let betaTarget = BrowserLauncherTesttarget(
      id: BrowserCatalog.targetID(
        bundleIdentifier: "com.google.Chrome.beta",
        profileIdentifier: nil,
        mode: .private
      ),
      browserID: "com.google.Chrome.beta",
      profile: nil,
      mode: .private
    )

    let plan = try launcher.makePlan(url: url, application: betaApplication, target: betaTarget)

    guard case .executable(let executable, let arguments) = plan.action else {
      Issue.record("Expected executable launch plan")
      return
    }
    #expect(
      executable
        == URL(
          fileURLWithPath: "/Applications/Google Chrome Beta.app/Contents/MacOS/Google Chrome Beta")
    )
    #expect(arguments == ["--incognito", "https://example.com"])
  }

  @Test func chromiumReceiverChecksOnlyTheSelectedDataDirectoryOwner() throws {
    try BrowserLauncherTestwithChromiumProfileRoot { root, _ in
      let lock = root.appending(path: "SingletonLock")
      let socket = root.appending(path: "SingletonSocket")
      let manager = FileManager.default
      #expect(ChromiumProfileReceiver.current(application: applicationURL, userDataDirectory: root) == .cold)
      try Data().write(to: socket)
      #expect(ChromiumProfileReceiver.current(application: applicationURL, userDataDirectory: root) == nil)
      try manager.createSymbolicLink(atPath: lock.path, withDestinationPath: "fixture-host-\(getpid())")
      #expect(ChromiumProfileReceiver.current(application: applicationURL, userDataDirectory: root) == nil)
      try manager.removeItem(at: lock)
      try manager.createSymbolicLink(atPath: lock.path, withDestinationPath: "fixture-host-\(Int32.max)")
      #expect(ChromiumProfileReceiver.current(application: applicationURL, userDataDirectory: root) == nil)
      try manager.removeItem(at: socket)
      try manager.createSymbolicLink(atPath: socket.path, withDestinationPath: root.appending(path: "missing").path)
      #expect(ChromiumProfileReceiver.current(application: applicationURL, userDataDirectory: root) == .cold)
      try manager.removeItem(at: socket)
      try manager.createSymbolicLink(atPath: socket.path, withDestinationPath: "missing")
      #expect(ChromiumProfileReceiver.current(application: applicationURL, userDataDirectory: root) == nil)
      try manager.removeItem(at: lock)
      try Data().write(to: lock)
      #expect(ChromiumProfileReceiver.current(application: applicationURL, userDataDirectory: root) == nil)
    }
  }

  @Test func chromiumReceiverDistinguishesExplicitAndDefaultDataDirectories() throws {
    try BrowserLauncherTestwithChromiumProfileRoot { root, _ in
      try BrowserLauncherTestwithChromiumProfileRoot { differentRoot, _ in
        #expect(ChromiumProfileReceiver.policyDomain("com.microsoft.edgemac.Dev") == "com.microsoft.Edge")
        #expect(ChromiumProfileReceiver.policyDomain("com.google.Chrome.canary") == "com.google.Chrome")
        #expect(ChromiumProfileReceiver.matchesManagedDataDirectory(root.path, selectedRoot: root))
        #expect(!ChromiumProfileReceiver.matchesManagedDataDirectory(differentRoot.path, selectedRoot: root))
        #expect(!ChromiumProfileReceiver.matchesManagedDataDirectory("/${users}/fixture", selectedRoot: root))
        let unresolved = root.path + "/missing-component/.."
        #expect(!ChromiumProfileReceiver.matchesManagedDataDirectory(unresolved, selectedRoot: root))
        #expect(ChromiumProfileReceiver.argumentsMatchDataDirectory(
          ["browser", "--user-data-dir=\(root.path)"], defaultRoot: differentRoot, selectedRoot: root))
        #expect(!ChromiumProfileReceiver.argumentsMatchDataDirectory(
          ["browser", "--user-data-dir=\(unresolved)"], defaultRoot: root, selectedRoot: root))
        #expect(!ChromiumProfileReceiver.argumentsMatchDataDirectory(
          ["browser", "--user-data-dir=\(differentRoot.path)"], defaultRoot: root, selectedRoot: root))
        #expect(!ChromiumProfileReceiver.argumentsMatchDataDirectory(
          ["browser", "-user-data-dir=\(differentRoot.path)"], defaultRoot: root, selectedRoot: root))
        #expect(!ChromiumProfileReceiver.argumentsMatchDataDirectory(
          ["browser", "  --user-data-dir=\(differentRoot.path)\t"], defaultRoot: root, selectedRoot: root))
        #expect(ChromiumProfileReceiver.argumentsMatchDataDirectory(
          ["browser", "  --\t", "--user-data-dir=\(differentRoot.path)"], defaultRoot: root, selectedRoot: root))
        #expect(!ChromiumProfileReceiver.argumentsMatchDataDirectory(
          ["browser", "--user-data-dir", root.path], defaultRoot: root, selectedRoot: root))
        #expect(!ChromiumProfileReceiver.argumentsMatchDataDirectory(
          ["browser", "--user-data-dir=\(root.path)", "--user-data-dir=\(differentRoot.path)"],
          defaultRoot: root, selectedRoot: root))
        #expect(ChromiumProfileReceiver.argumentsMatchDataDirectory(
          ["browser"], defaultRoot: root, selectedRoot: root))
        #expect(!ChromiumProfileReceiver.argumentsMatchDataDirectory(
          ["browser"], defaultRoot: differentRoot, selectedRoot: root))
      }
    }
  }

  @Test func chromiumReceiverAllowsADeadLocalSocketWithoutTouchingItsMarkers() throws {
    try BrowserLauncherTestwithChromiumProfileRoot { root, _ in
      let manager = FileManager.default
      let peer = root.appending(path: "temporary", directoryHint: .isDirectory)
      try manager.createDirectory(at: peer, withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700])
      let endpoint = peer.appending(path: "SingletonSocket").path
      let lock = root.appending(path: "SingletonLock").path
      let socketLink = root.appending(path: "SingletonSocket").path
      let profileCookie = root.appending(path: "SingletonCookie").path
      let peerCookie = peer.appending(path: "SingletonCookie").path
      let cookie = "18446744073709551615"
      var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      try #require(gethostname(&hostname, hostname.count) == 0)
      let end = try #require(hostname.firstIndex(of: 0))
      let host = String(decoding: hostname[..<end].map(UInt8.init(bitPattern:)), as: UTF8.self)
      let localOwner = "\(host)-\(Int32.max)"
      try #require(endpoint.utf8.count + 2 <= SOCK_MAXADDRLEN)
      let bytes = [UInt8(endpoint.utf8.count + 2), UInt8(AF_UNIX)] + Array(endpoint.utf8)
      var listener = socket(AF_UNIX, SOCK_STREAM, 0)
      try #require(listener >= 0)
      defer { if listener >= 0 { close(listener) } }
      try #require(bytes.withUnsafeBytes {
        bind(listener, $0.baseAddress?.assumingMemoryBound(to: sockaddr.self), socklen_t($0.count))
      } == 0)
      try manager.createSymbolicLink(atPath: lock, withDestinationPath: localOwner)
      try manager.createSymbolicLink(atPath: socketLink, withDestinationPath: endpoint)
      try manager.createSymbolicLink(atPath: profileCookie, withDestinationPath: cookie)
      try manager.createSymbolicLink(atPath: peerCookie, withDestinationPath: cookie)

      #expect(ChromiumProfileReceiver.current(application: applicationURL, userDataDirectory: root) == nil)
      try #require(listen(listener, 1) == 0)
      var backlogFilled = false
      for _ in 0..<16 {
        let client = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(client >= 0)
        defer { close(client) }
        let result = bytes.withUnsafeBytes {
          connect(client, $0.baseAddress?.assumingMemoryBound(to: sockaddr.self), socklen_t($0.count))
        }
        if result != 0 {
          try #require(errno == ECONNREFUSED)
          backlogFilled = true
          break
        }
      }
      try #require(backlogFilled)
      #expect(ChromiumProfileReceiver.current(application: applicationURL, userDataDirectory: root) == nil)

      try #require(close(listener) == 0)
      listener = -1
      #expect(ChromiumProfileReceiver.current(application: applicationURL, userDataDirectory: root) == .cold)
      #expect(try manager.destinationOfSymbolicLink(atPath: lock) == localOwner)
      #expect(try manager.destinationOfSymbolicLink(atPath: socketLink) == endpoint)
      #expect(try manager.destinationOfSymbolicLink(atPath: profileCookie) == cookie)
      #expect(try manager.destinationOfSymbolicLink(atPath: peerCookie) == cookie)

      try manager.setAttributes([.posixPermissions: 0o777], ofItemAtPath: peer.path)
      #expect(ChromiumProfileReceiver.current(application: applicationURL, userDataDirectory: root) == nil)
      try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: peer.path)

      try manager.removeItem(atPath: peerCookie)
      try manager.createSymbolicLink(atPath: peerCookie, withDestinationPath: "20")
      #expect(ChromiumProfileReceiver.current(application: applicationURL, userDataDirectory: root) == nil)
      try manager.removeItem(atPath: profileCookie)
      try manager.createSymbolicLink(atPath: profileCookie, withDestinationPath: "20")
      #expect(ChromiumProfileReceiver.current(application: applicationURL, userDataDirectory: root) == .cold)
      try manager.removeItem(atPath: profileCookie)
      try manager.removeItem(atPath: peerCookie)
      try manager.createSymbolicLink(atPath: profileCookie, withDestinationPath: "020")
      try manager.createSymbolicLink(atPath: peerCookie, withDestinationPath: "020")
      #expect(ChromiumProfileReceiver.current(application: applicationURL, userDataDirectory: root) == nil)
      try manager.removeItem(atPath: profileCookie)
      try manager.removeItem(atPath: peerCookie)
      try manager.createSymbolicLink(atPath: profileCookie, withDestinationPath: cookie)
      try manager.createSymbolicLink(atPath: peerCookie, withDestinationPath: cookie)

      try manager.removeItem(atPath: lock)
      #expect(ChromiumProfileReceiver.current(application: applicationURL, userDataDirectory: root) == nil)
      try manager.createSymbolicLink(atPath: lock, withDestinationPath: "unrelated.elsewhere.invalid-\(Int32.max)")
      #expect(ChromiumProfileReceiver.current(application: applicationURL, userDataDirectory: root) == nil)
    }
  }

  @Test(arguments: [false, true])
  func chromiumRefusesFolderNamesThatTheBrowserWouldTrim(trailingSpaceInRoot: Bool) throws {
    try BrowserLauncherTestwithChromiumProfileRoot { container, _ in
      let root = container.appending(path: trailingSpaceInRoot ? "Data " : "Data")
      let profile = root.appending(path: trailingSpaceInRoot ? "Work" : "Work ")
      let files = FileManager.default
      try files.createDirectory(at: profile, withIntermediateDirectories: true)
      try Data("{}".utf8).write(to: root.appending(path: "Local State"))
      let binding = try #require(BrowserProfileDirectoryIdentity.identifier(forProfilePath: profile.path))
      let target = BrowserLauncherTesttarget(profile: profile.lastPathComponent, profileLaunchPath: profile.path,
        profileDirectoryBinding: binding)
      #expect(throws: BrowserProfileError.unsupportedChromiumPath) {
        try BrowserLauncherTestphysicalProfileLauncher(processRunner: BrowserLauncherTestRecordingProcessRunner()).makePlan(
          url: url, application: BrowserLauncherTestapplication(family: .chromium), target: target)
      }
    }
  }

  @Test func chromiumSocketIdentitySupportsDarwinsLongUnixPaths() throws {
    try BrowserLauncherTestwithChromiumProfileRoot { root, _ in
      let path = root.appending(path: String(repeating: "s", count: 252 - root.path.utf8.count)).path
      let bytes = [UInt8(path.utf8.count + 2), UInt8(AF_UNIX)] + Array(path.utf8)
      #expect(path.utf8.count == 253)
      let listener = socket(AF_UNIX, SOCK_STREAM, 0)
      try #require(listener >= 0)
      defer { close(listener) }
      try #require(bytes.withUnsafeBytes {
        bind(listener, $0.baseAddress?.assumingMemoryBound(to: sockaddr.self), socklen_t($0.count))
      } == 0)
      try #require(listen(listener, 1) == 0)
      #expect(ChromiumProfileReceiver.socketPeer(at: path) == getpid())
    }
  }

  @Test func manualChromiumNewWindowRequiresCurrentDetectedProfileWithTheSameRoot() throws {
    try BrowserLauncherTestwithChromiumProfileRoot { root, profile in
      try BrowserLauncherTestwithChromiumProfileRoot { _, differentProfile in
        let launcher = BrowserLauncherTestphysicalProfileLauncher(processRunner: BrowserLauncherTestRecordingProcessRunner())
        let browser = BrowserLauncherTestapplication(family: .chromium)
        let identifier = profile.lastPathComponent
        let manual = BrowserLauncherTesttarget(
          family: .chromium, profile: identifier, profileIdentity: identifier,
          profileLaunchPath: profile.path, origin: .manual, opensInNewWindow: true,
          profileDirectoryBinding: BrowserProfileDirectoryIdentity.identifier(forProfilePath: profile.path))
        let otherRoot = BrowserLauncherTesttarget(
          family: .chromium, profile: identifier, profileIdentity: identifier,
          profileLaunchPath: differentProfile.path)
        #expect(throws: LaunchFailure.self) {
          try launcher.makePlan(
            url: url, application: browser, target: manual, discoveredChromiumProfile: otherRoot)
        }
        let detected = BrowserLauncherTesttarget(
          family: .chromium, profile: identifier, profileIdentity: identifier,
          profileLaunchPath: profile.path)
        let plan = try launcher.makePlan(
          url: url, application: browser, target: manual, discoveredChromiumProfile: detected)
        guard case .profileExecutable(_, let arguments, _) = plan.action else {
          Issue.record("Expected a validated profile plan")
          return
        }
        #expect(arguments == ["--user-data-dir=\(root.path)", "--profile-directory=\(identifier)",
          "--new-window", url.absoluteString])
      }
    }
  }

  @Test func changingChromiumDiscoveryRootDoesNotRebindConfiguredProfileTargets() throws {
    try BrowserLauncherTestwithChromiumProfileRoot { _, firstProfile in
      try BrowserLauncherTestwithChromiumProfileRoot { _, secondProfile in
        let browser = BrowserLauncherTestapplication(family: .chromium)
        let identifier = firstProfile.lastPathComponent
        let canonicalID = BrowserCatalog.targetID(
          bundleIdentifier: browser.bundleIdentifier, profileIdentifier: identifier, mode: .normal)
        let binding = try #require(BrowserProfileDirectoryIdentity.identifier(forProfilePath: firstProfile.path))
        let original = PickViaConfig(
          schemaVersion: PickViaConfig.currentSchemaVersion, applications: [browser],
          targets: [
            BrowserLauncherTesttarget(id: canonicalID, family: .chromium, profile: identifier,
              profileIdentity: identifier, profileLaunchPath: firstProfile.path,
              profileDirectoryBinding: binding),
            BrowserLauncherTesttarget(id: "manual-work", family: .chromium, profile: identifier,
              profileIdentity: identifier, profileLaunchPath: firstProfile.path, origin: .manual,
              profileDirectoryBinding: binding),
            BrowserLauncherTesttarget(id: "unbound-manual", family: .chromium, profile: identifier,
              profileIdentity: identifier, profileLaunchPath: firstProfile.path, origin: .manual,
              hasProfileDirectoryBinding: false),
          ])
        let reloaded = try JSONDecoder().decode(PickViaConfig.self, from: JSONEncoder().encode(original))
        let discovered = DiscoveredBrowser(
          application: browser,
          profiles: [DiscoveredProfile(
            identifier: identifier, displayName: "Other account", directoryURL: secondProfile)])
        let reconciled = BrowserCatalog.reconcile(discovered: [discovered], with: reloaded)
        let launcher = BrowserLauncherTestphysicalProfileLauncher(processRunner: BrowserLauncherTestRecordingProcessRunner())
        let detected = try #require(reconciled.targets.first { $0.id == canonicalID })
        for id in [canonicalID, "manual-work", "unbound-manual"] {
          let updated = try #require(reconciled.targets.first { $0.id == id })
          #expect(updated.profileLaunchPath == secondProfile.path)
          #expect(updated.profileDirectoryBinding == (id == "unbound-manual" ? nil : binding))
          #expect(throws: BrowserProfileError.self) {
            try launcher.makePlan(url: url, application: browser, target: updated,
              discoveredChromiumProfile: detected)
          }
        }
      }
    }
  }

  @Test func chromiumBuiltInRejectsUnadvertisedProfilePrivateTarget() {
    let browser = BrowserLauncherTestapplication(family: .chromium, bundleIdentifier: "com.google.Chrome.beta")
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [browser.id: browser.applicationURL]),
      processRunner: BrowserLauncherTestRecordingProcessRunner(), workspace: BrowserLauncherTestRecordingWorkspace(),
      executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter())
    #expect(throws: LaunchFailure.self) {
      try BrowserLauncherTestwithChromiumProfileRoot { _, profile in
        _ = try launcher.makePlan(
          url: url, application: browser,
          target: BrowserLauncherTesttarget(browserID: browser.id, profile: profile.lastPathComponent,
            profileLaunchPath: profile.path, mode: .private))
      }
    }
  }
}
