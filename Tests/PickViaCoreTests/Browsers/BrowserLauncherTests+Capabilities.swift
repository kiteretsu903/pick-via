import AppKit
import Foundation
import Testing
import os

@testable import PickViaCore

extension BrowserLauncherTests {
  @Test func browserDiscoveryKeepsThePhysicalPathWhenAnAliasIsRetargeted() async throws {
    let files = FileManager.default
    let selected = try makeTestApplicationBundle(bundleIdentifier: "com.apple.Safari")
    defer { try? files.removeItem(at: selected) }
    let replacement = try makeTestApplicationBundle(bundleIdentifier: "com.apple.Safari")
    defer { try? files.removeItem(at: replacement) }
    let alias = selected.deletingLastPathComponent().appending(path: "PickVia-\(UUID().uuidString).app")
    defer { try? files.removeItem(at: alias) }
    try files.createSymbolicLink(at: alias, withDestinationURL: selected)

    let locator = BrowserLauncherTestInstalledBundleFixtureLocator(id: "com.apple.Safari", path: alias)
    let catalog = BrowserCatalog(applicationLocator: locator)
    let discovered = try #require(catalog.scanResult(for: "com.apple.Safari")?.application)
    #expect(discovered.applicationURL.path == selected.path)

    let workspace = BrowserLauncherTestRecordingWorkspace()
    let launcher = BrowserLauncher(
      trustedApplicationResolver: locator,
      processRunner: SystemProcessRunner(),
      workspace: workspace,
      executableValidator: FoundationExecutableValidator(),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )
    let destination = BrowserLauncherTesttarget(family: .safari, profile: nil)
    let plan = try launcher.makePlan(url: url, application: discovered, target: destination)
    try files.removeItem(at: alias)
    try files.createSymbolicLink(at: alias, withDestinationURL: replacement)

    await #expect(throws: BrowserLauncher.selectedInstallationChanged) {
      try await launcher.launch(url: url, application: discovered, target: destination)
    }
    #expect(workspace.invocations.isEmpty)
    try await launcher.execute(plan)
    #expect(workspace.invocations == [.init(application: selected, url: url)])
  }

  #if PICKVIA_E2E_AUTOMATION
    @Test func launchObservationRejectsNonpositiveProcessIdentifiers() {
      #expect(BrowserLaunchObservation(processIdentifier: 0, mechanism: .process) == nil)
      #expect(BrowserLaunchObservation(processIdentifier: -1, mechanism: .workspace) == nil)
    }
  #endif

  @Test func mailTargetIsRejectedWithoutReadingBrowserOptions() {
    let application = RoutedApplication(
      id: "com.google.Chrome",
      displayName: "Google Chrome",
      bundleIdentifier: "com.google.Chrome",
      capabilities: [
        .browser(family: .chromium, isAvailable: true),
        .mail(isAvailable: true),
      ],
      applicationURL: applicationURL
    )
    let mailTarget = RouteTarget(
      id: RouteTarget.mailID(bundleIdentifier: application.bundleIdentifier),
      applicationID: application.id,
      label: "Google Chrome Mail",
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available,
      capability: .mail
    )

    #expect(throws: LaunchFailure.self) {
      try BrowserLauncherTesttestLauncher().makePlan(
        url: url,
        application: application,
        target: mailTarget
      )
    }
  }

  @Test func staleApplicationPathIsRejectedAtLaunchBoundary() async {
    let trustedApplication = URL(
      fileURLWithPath: "/Applications/Trusted Google Chrome.app", isDirectory: true)
    let substituted = RoutedApplication(
      id: "com.google.Chrome",
      family: .chromium,
      displayName: "Google Chrome",
      bundleIdentifier: "com.google.Chrome",
      applicationURL: URL(fileURLWithPath: "/tmp/Evil.app", isDirectory: true),
      executableURL: URL(fileURLWithPath: "/tmp/payload"),
      isAvailable: true
    )
    let process = BrowserLauncherTestRecordingProcessRunner()
    let workspace = BrowserLauncherTestRecordingWorkspace()
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
        "com.google.Chrome": trustedApplication
      ]),
      processRunner: process,
      workspace: workspace,
      executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )

    for mode in [BrowserMode.normal, .private] {
      await #expect(throws: BrowserLauncher.selectedInstallationChanged) {
        try await launcher.launch(
          url: url, application: substituted, target: BrowserLauncherTesttarget(family: .chromium, profile: nil, mode: mode))
      }
    }
    #expect(workspace.invocations.isEmpty)
    #expect(process.invocations.isEmpty)
  }

  @Test(arguments: profileEditionExpectations)
  func channelPlansUseExactTrustedApplicationAndArguments(
    _ expectation: ProfileEditionExpectation
  ) async throws {
    let trustedApplication = URL(
      fileURLWithPath: "/Applications/\(expectation.applicationName).app",
      isDirectory: true
    )
    let executable = trustedApplication.appending(path: expectation.executableRelativePath)
    let id = expectation.bundleIdentifier
    let process = BrowserLauncherTestRecordingProcessRunner()
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [id: trustedApplication]),
      processRunner: process,
      workspace: BrowserLauncherTestRecordingWorkspace(),
      executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )
    let browser = BrowserLauncherTestapplication(
      family: expectation.family, bundleIdentifier: id, installationURL: trustedApplication,
      executable: URL(fileURLWithPath: "/tmp/substituted-executable"))
    let normal = try launcher.makePlan(url: url, application: browser,
      target: BrowserLauncherTesttarget(browserID: id, profile: nil))
    if expectation.family == .chromium {
      #expect(normal.action == .workspace(application: trustedApplication, url: url))
    } else {
      try await launcher.execute(normal)
      #expect(process.launchedApplications == [trustedApplication])
      #expect(process.invocations == [.init(application: executable, arguments: ["-new-tab", url.absoluteString])])
    }
    let privatePlan = try launcher.makePlan(url: url, application: browser,
      target: BrowserLauncherTesttarget(browserID: id, profile: nil, mode: .private))
    #expect(privatePlan.action == .executable(application: executable,
      arguments: [expectation.privateArgument, url.absoluteString]))

    try BrowserLauncherTestwithChromiumProfileRoot { root, profile in
      let profilePlan = try launcher.makePlan(url: url, application: browser,
        target: BrowserLauncherTesttarget(browserID: id, profile: profile.lastPathComponent,
          profileLaunchPath: profile.path))
      let arguments = expectation.family == .chromium
        ? ["--user-data-dir=\(root.path)", "--profile-directory=\(profile.lastPathComponent)", url.absoluteString]
        : ["-profile", profile.path, "-new-tab", url.absoluteString]
      #expect(profilePlan.action == .executable(application: executable, arguments: arguments))

      let privateProfile = BrowserLauncherTesttarget(browserID: id, profile: profile.lastPathComponent,
        profileLaunchPath: profile.path, mode: .private)
      if ["com.google.Chrome", "com.brave.Browser", "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition"].contains(id) {
        let privateArguments = expectation.family == .chromium
          ? ["--user-data-dir=\(root.path)", "--profile-directory=\(profile.lastPathComponent)", "--incognito", url.absoluteString]
          : ["-profile", profile.path, "-private-window", url.absoluteString]
        let plan = try launcher.makePlan(url: url, application: browser, target: privateProfile)
        #expect(plan.action == .executable(application: executable, arguments: privateArguments))
      } else {
        #expect(throws: LaunchFailure.self) {
          try launcher.makePlan(url: url, application: browser, target: privateProfile)
        }
      }
    }
  }

  @Test func crossEditionTargetMismatchNeverLaunchesAnotherChannel() async {
    let process = BrowserLauncherTestRecordingProcessRunner()
    let workspace = BrowserLauncherTestRecordingWorkspace()
    let canaryApplicationURL = URL(
      fileURLWithPath: "/Applications/Google Chrome Canary.app", isDirectory: true)
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
        "com.google.Chrome.canary": canaryApplicationURL
      ]),
      processRunner: process,
      workspace: workspace,
      executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )
    let canaryApplication = BrowserLauncherTestapplication(
      family: .chromium,
      bundleIdentifier: "com.google.Chrome.canary", installationURL: canaryApplicationURL
    )
    let devTarget = BrowserLauncherTesttarget(
      browserID: "com.google.Chrome.dev", profile: nil
    )

    await #expect(throws: LaunchFailure.self) {
      try await launcher.launch(
        url: url,
        application: canaryApplication,
        target: devTarget
      )
    }
    #expect(process.invocations.isEmpty)
    #expect(workspace.invocations.isEmpty)
  }

  @Test func launchFailsWhenSupportedBundleCannotBeResolvedCurrently() {
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [:]),
      processRunner: BrowserLauncherTestRecordingProcessRunner(),
      workspace: BrowserLauncherTestRecordingWorkspace(),
      executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )

    #expect(throws: LaunchFailure.self) {
      try launcher.makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium),
        target: BrowserLauncherTesttarget(family: .chromium, profile: nil)
      )
    }
  }

  @Test func declaredFamilyMustMatchTrustedBundleFamily() {
    let launcher = BrowserLauncherTesttestLauncher()
    let disguisedChrome = BrowserLauncherTestapplication(family: .firefox, bundleIdentifier: "com.google.Chrome")

    #expect(throws: LaunchFailure.self) {
      try launcher.makePlan(
        url: url,
        application: disguisedChrome,
        target: BrowserLauncherTesttarget(family: .chromium, profile: nil)
      )
    }
  }

  @Test func unsupportedBundleIdentifierIsRejected() {
    let launcher = BrowserLauncherTesttestLauncher()

    #expect(throws: LaunchFailure.self) {
      try launcher.makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium, bundleIdentifier: "com.example.browser"),
        target: BrowserLauncherTesttarget(browserID: "com.example.browser", profile: nil)
      )
    }
  }

  @Test func invalidExecutableFailsBeforeProcessLaunch() async {
    let process = BrowserLauncherTestRecordingProcessRunner()
    let validator = BrowserLauncherTestStubExecutableValidator(isExecutable: false)
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
        "com.google.Chrome": applicationURL
      ]),
      processRunner: process,
      workspace: BrowserLauncherTestRecordingWorkspace(),
      executableValidator: validator,
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )

    await #expect(throws: LaunchFailure.self) {
      try await launcher.launch(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium),
        target: BrowserLauncherTesttarget(family: .chromium, profile: nil, mode: .private)
      )
    }
    #expect(
      validator.requestedURLs
        == [applicationURL.appending(path: "Contents/MacOS/Google Chrome")])
    #expect(process.invocations.isEmpty)
  }

  @Test(arguments: [AvailabilityKind.application, .target])
  func unavailableInputsFailBeforeAnySideEffect(kind: AvailabilityKind) async {
    let process = BrowserLauncherTestRecordingProcessRunner()
    let workspace = BrowserLauncherTestRecordingWorkspace()
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: ["com.google.Chrome": applicationURL]),
      processRunner: process,
      workspace: workspace,
      executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )
    let app = BrowserLauncherTestapplication(family: .chromium, isAvailable: kind != .application)
    let unavailableTarget = BrowserLauncherTesttarget(
      family: .chromium,
      profile: nil,
      availability: kind == .target ? .unavailable : .available
    )

    await #expect(throws: LaunchFailure.self) {
      try await launcher.launch(url: url, application: app, target: unavailableTarget)
    }
    #expect(process.invocations.isEmpty)
    #expect(workspace.invocations.isEmpty)
  }

  @Test func shellMetacharactersRemainOneURLArgument() throws {
    let dangerousURL = URL(
      string: "https://example.com/a?x=%24%28touch%20%2Ftmp%2Fpwned%29%3B%26y=1")!
    let launcher = BrowserLauncherTesttestLauncher()

    try BrowserLauncherTestwithChromiumProfileRoot { _, profile in
      let plan = try launcher.makePlan(
        url: dangerousURL,
        application: BrowserLauncherTestapplication(family: .chromium),
        target: BrowserLauncherTesttarget(
          family: .chromium, profile: profile.lastPathComponent, profileLaunchPath: profile.path)
      )

      guard case .executable(_, let arguments) = plan.action else {
        Issue.record("Expected a validated profile launch plan")
        return
      }
      #expect(arguments.count == 3)
      #expect(arguments.last == dangerousURL.absoluteString)
    }
  }

  @Test func symlinkedExecutableEscapingResolvedBundleIsRejected() throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appending(
      path: "PickViaLauncherTests-\(UUID().uuidString)",
      directoryHint: .isDirectory
    )
    defer { try? fileManager.removeItem(at: root) }

    let realBundle = root.appending(path: "Real Chrome.app", directoryHint: .isDirectory)
    let executableDirectory = realBundle.appending(
      path: "Contents/MacOS", directoryHint: .isDirectory)
    let outsideExecutable = root.appending(path: "outside-executable")
    try fileManager.createDirectory(at: executableDirectory, withIntermediateDirectories: true)
    try Data().write(to: outsideExecutable)
    try fileManager.createSymbolicLink(
      at: executableDirectory.appending(path: "Google Chrome"),
      withDestinationURL: outsideExecutable
    )

    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
        "com.google.Chrome": realBundle
      ]),
      processRunner: BrowserLauncherTestRecordingProcessRunner(),
      workspace: BrowserLauncherTestRecordingWorkspace(),
      executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )

    #expect(throws: LaunchFailure.self) {
      try launcher.makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium, installationURL: realBundle),
        target: BrowserLauncherTesttarget(family: .chromium, profile: nil, mode: .private)
      )
    }
  }

  @Test func launchResolvesMissingPersistedExecutableAndDispatchesExactProfile() async throws {
    let process = BrowserLauncherTestRecordingProcessRunner()
    let launcher = BrowserLauncherTestphysicalProfileLauncher(processRunner: process)
    try await BrowserLauncherTestwithChromiumProfileRootAsync { root, profile in
      try await launcher.launch(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium, executable: nil),
        target: BrowserLauncherTesttarget(
          family: .chromium, profile: profile.lastPathComponent, profileLaunchPath: profile.path)
      )

      #expect(
        process.invocations
          == [
            .init(
              application: applicationURL.appending(path: "Contents/MacOS/Google Chrome"),
              arguments: [
                "--user-data-dir=\(root.path)",
                "--profile-directory=\(profile.lastPathComponent)",
                url.absoluteString,
              ])
          ]
      )
    }
  }

  @Test(arguments: [ExecutionKind.process, .workspace])
  func executionErrorsBecomeSanitizedLaunchFailures(kind: ExecutionKind) async {
    let underlying = NSError(
      domain: "BrowserLauncherTests",
      code: 1,
      userInfo: [NSLocalizedDescriptionKey: "failed for https://secret.example/private"]
    )
    let process = BrowserLauncherTestRecordingProcessRunner(error: underlying)
    let workspace = BrowserLauncherTestRecordingWorkspace(error: underlying)
    let launcher = BrowserLauncher(
      trustedApplicationResolver: WorkspaceApplicationLocator(),
      processRunner: process,
      workspace: workspace,
      executableValidator: FoundationExecutableValidator(),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )
    let plan: LaunchPlan =
      switch kind {
      case .process:
        .executable(application: executableURL, arguments: [url.absoluteString])
      case .workspace:
        .workspace(application: applicationURL, url: url)
      }

    do {
      try await launcher.execute(plan)
      Issue.record("Expected execution failure")
    } catch let failure as LaunchFailure {
      #expect(failure.message == "Could not open the selected browser target.")
      #expect(!failure.message.contains("secret.example"))
      #expect(!failure.message.contains(url.absoluteString))
    } catch {
      Issue.record("Expected LaunchFailure, got \(type(of: error))")
    }
  }

}
