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

  @Test func launcherRefusesEveryExactCapabilityNotAdvertisedByDescriptor() throws {
    let browserPrivateOnly = BrowserLauncherTestcapabilityDescriptor(
      BrowserRouteCapabilityPolicy(
        normal: .unsupported,
        browserPrivate: true,
        profile: false,
        profilePrivate: false
      ))
    let browserPrivatePlan = try BrowserLauncherTestlauncher(descriptor: browserPrivateOnly).makePlan(
      url: url,
      application: BrowserLauncherTestapplication(
        family: .chromium,
        bundleIdentifier: browserPrivateOnly.bundleIdentifier
      ),
      target: BrowserLauncherTesttarget(
        browserID: browserPrivateOnly.bundleIdentifier,
        profile: nil,
        mode: .private
      )
    )
    #expect(
      browserPrivatePlan.action
        == .executable(
          application: applicationURL.appending(path: "Contents/MacOS/Capability Browser"),
          arguments: ["--private", url.absoluteString]
        ))

    let profileOnly = BrowserLauncherTestcapabilityDescriptor(
      BrowserRouteCapabilityPolicy(
        normal: .unsupported,
        browserPrivate: false,
        profile: true,
        profilePrivate: false
      ))
    let profilePrivateOnly = BrowserLauncherTestcapabilityDescriptor(
      BrowserRouteCapabilityPolicy(
        normal: .unsupported,
        browserPrivate: false,
        profile: false,
        profilePrivate: true
      ))
    try BrowserLauncherTestwithChromiumProfileRoot { root, profile in
      let profilePlan = try BrowserLauncherTestlauncher(descriptor: profileOnly).makePlan(
        url: url,
        application: BrowserLauncherTestapplication(
          family: .chromium,
          bundleIdentifier: profileOnly.bundleIdentifier
        ),
        target: BrowserLauncherTesttarget(
          browserID: profileOnly.bundleIdentifier,
          profile: profile.lastPathComponent,
          profileLaunchPath: profile.path
        )
      )
      guard case .executable(let profilePath, let profileArgs) = profilePlan.action else {
        Issue.record("Expected a profile executable plan")
        return
      }
      #expect(profilePath == applicationURL.appending(path: "Contents/MacOS/Capability Browser"))
      #expect(profileArgs == ["--user-data-dir=\(root.path)", "--profile=\(profile.lastPathComponent)", url.absoluteString])

      let profilePrivatePlan = try BrowserLauncherTestlauncher(descriptor: profilePrivateOnly).makePlan(
        url: url,
        application: BrowserLauncherTestapplication(
          family: .chromium,
          bundleIdentifier: profilePrivateOnly.bundleIdentifier
        ),
        target: BrowserLauncherTesttarget(
          browserID: profilePrivateOnly.bundleIdentifier,
          profile: profile.lastPathComponent,
          profileLaunchPath: profile.path,
          mode: .private
        )
      )
      guard case .executable(let privatePath, let privateArgs) = profilePrivatePlan.action else {
        Issue.record("Expected a private profile executable plan")
        return
      }
      #expect(privatePath == applicationURL.appending(path: "Contents/MacOS/Capability Browser"))
      #expect(privateArgs == ["--user-data-dir=\(root.path)", "--profile=\(profile.lastPathComponent)", "--private", url.absoluteString])
    }

    let noCapabilities = BrowserLauncherTestcapabilityDescriptor(
      BrowserRouteCapabilityPolicy(
        normal: .unsupported,
        browserPrivate: false,
        profile: false,
        profilePrivate: false
      ))
    let application = BrowserLauncherTestapplication(
      family: .chromium,
      bundleIdentifier: noCapabilities.bundleIdentifier
    )
    let unadvertisedTargets = [
      BrowserLauncherTesttarget(browserID: noCapabilities.bundleIdentifier, profile: nil, mode: .private),
      BrowserLauncherTesttarget(browserID: noCapabilities.bundleIdentifier, profile: "Profile 1", mode: .normal),
      BrowserLauncherTesttarget(
        id: BrowserCatalog.targetID(
          bundleIdentifier: noCapabilities.bundleIdentifier,
          profileIdentifier: nil,
          mode: .normal
        ),
        browserID: noCapabilities.bundleIdentifier,
        profile: "Profile 1",
        mode: .private
      ),
    ]
    for unadvertisedTarget in unadvertisedTargets {
      #expect(throws: LaunchFailure.self) {
        try BrowserLauncherTestlauncher(descriptor: noCapabilities).makePlan(
          url: url,
          application: application,
          target: unadvertisedTarget
        )
      }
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

  @Test(arguments: newChannelLaunchExpectations)
  func newChannelPlansUseExactTrustedApplicationAndArguments(
    _ expectation: ChannelLaunchExpectation
  ) throws {
    let trustedApplication = URL(
      fileURLWithPath: "/Applications/\(expectation.applicationName).app",
      isDirectory: true
    )
    let executable = trustedApplication.appending(path: expectation.executableRelativePath)
    let validator = BrowserLauncherTestStubExecutableValidator(isExecutable: true)
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
        expectation.bundleIdentifier: trustedApplication
      ]),
      processRunner: BrowserLauncherTestRecordingProcessRunner(),
      workspace: BrowserLauncherTestRecordingWorkspace(),
      executableValidator: validator,
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )
    let channelApplication = RoutedApplication(
      id: expectation.bundleIdentifier,
      family: expectation.family,
      displayName: expectation.applicationName,
      bundleIdentifier: expectation.bundleIdentifier,
      applicationURL: trustedApplication,
      executableURL: URL(fileURLWithPath: "/tmp/substituted-executable"),
      isAvailable: true
    )

    try BrowserLauncherTestwithChromiumProfileRoot { root, profile in
      func channelTarget(profiled: Bool, mode: BrowserMode) -> RouteTarget {
        let profileIdentifier = profiled ? profile.lastPathComponent : nil
        return BrowserLauncherTesttarget(
          id: BrowserCatalog.targetID(
            bundleIdentifier: expectation.bundleIdentifier,
            profileIdentifier: profileIdentifier,
            mode: mode
          ),
          browserID: expectation.bundleIdentifier,
          profile: profileIdentifier,
          profileLaunchPath: profiled ? profile.path : nil,
          mode: mode
        )
      }

      let normalPlan = try launcher.makePlan(
        url: url,
        application: channelApplication,
        target: channelTarget(profiled: false, mode: .normal)
      )
      let profilePlan = try launcher.makePlan(
        url: url,
        application: channelApplication,
        target: channelTarget(profiled: true, mode: .normal)
      )
      let privatePlan = try launcher.makePlan(
        url: url,
        application: channelApplication,
        target: channelTarget(profiled: false, mode: .private)
      )

      if expectation.family == .chromium {
        #expect(normalPlan.action == .workspace(application: trustedApplication, url: url))
      } else {
        #expect(
          normalPlan.action
            == .executable(application: executable, arguments: expectation.normalArguments))
      }
      guard case .executable(let profileExecutable, let profileArguments) = profilePlan.action else {
        Issue.record("Expected a profile executable plan")
        return
      }
      #expect(profileExecutable == executable)
      let expectedProfileArguments =
        expectation.family == .chromium
        ? ["--user-data-dir=\(root.path)", "--profile-directory=\(profile.lastPathComponent)", "https://example.com"]
        : ["-profile", profile.path, "-new-tab", "https://example.com"]
      #expect(profileArguments == expectedProfileArguments)
      #expect(
        privatePlan.action
          == .executable(application: executable, arguments: expectation.privateArguments))
      let expectedValidatedExecutables =
        expectation.family == .chromium
        ? [executable, executable]
        : [executable, executable, executable]
      #expect(validator.requestedURLs == expectedValidatedExecutables)
    }
  }

  @Test func crossEditionTargetMismatchNeverLaunchesAnotherChannel() async {
    let process = BrowserLauncherTestRecordingProcessRunner()
    let workspace = BrowserLauncherTestRecordingWorkspace()
    let validator = BrowserLauncherTestStubExecutableValidator(isExecutable: true)
    let canaryApplicationURL = URL(
      fileURLWithPath: "/Applications/Google Chrome Canary.app", isDirectory: true)
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
        "com.google.Chrome.canary": canaryApplicationURL
      ]),
      processRunner: process,
      workspace: workspace,
      executableValidator: validator,
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )
    let canaryApplication = BrowserLauncherTestapplication(
      family: .chromium,
      bundleIdentifier: "com.google.Chrome.canary"
    )
    let devTarget = BrowserLauncherTesttarget(
      id: "com.google.Chrome.dev|PickVia E2E|normal",
      browserID: "com.google.Chrome.dev",
      profile: "PickVia E2E"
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
    #expect(validator.requestedURLs.isEmpty)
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

  @Test func edgePrivatePlanUsesInPrivateArgument() throws {
    let edgeApplication = BrowserLauncherTestapplication(
      family: .chromium,
      bundleIdentifier: "com.microsoft.edgemac"
    )
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
        "com.microsoft.edgemac": applicationURL
      ]),
      processRunner: BrowserLauncherTestRecordingProcessRunner(),
      workspace: BrowserLauncherTestRecordingWorkspace(),
      executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )

    let plan = try launcher.makePlan(
      url: url,
      application: edgeApplication,
      target: BrowserLauncherTesttarget(
        family: .chromium,
        browserID: "com.microsoft.edgemac",
        profile: nil,
        mode: .private
      )
    )

    guard case .executable(let executable, let arguments) = plan.action else {
      Issue.record("Expected executable launch plan")
      return
    }
    #expect(executable == applicationURL.appending(path: "Contents/MacOS/Microsoft Edge"))
    #expect(arguments == ["--inprivate", url.absoluteString])
  }

  @Test(arguments: failClosedLaunchExpectations)
  func newFamiliesRejectPrivateTargets(_ expectation: FailClosedLaunchExpectation) throws {
    let descriptor = try #require(
      BrowserDescriptor.descriptor(forBundleIdentifier: expectation.bundleIdentifier)
    )

    #expect(throws: LaunchFailure.self) {
      try BrowserLauncherTestlauncher(descriptor: descriptor).makePlan(
        url: url,
        application: BrowserLauncherTestapplication(
          family: expectation.family,
          bundleIdentifier: expectation.bundleIdentifier,
          executable: nil
        ),
        target: BrowserLauncherTesttarget(
          family: expectation.family,
          browserID: expectation.bundleIdentifier,
          profile: nil,
          mode: .private
        )
      )
    }
  }

  @Test func mismatchedBrowserIDIsRejected() {
    let launcher = BrowserLauncherTesttestLauncher()

    #expect(throws: LaunchFailure.self) {
      try launcher.makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium),
        target: BrowserLauncherTesttarget(family: .firefox, profile: "work")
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
        target: BrowserLauncherTesttarget(family: .chromium, profile: "Profile 1")
      )
    }
  }

  @Test func unsupportedBundleIdentifierIsRejected() {
    let launcher = BrowserLauncherTesttestLauncher()

    #expect(throws: LaunchFailure.self) {
      try launcher.makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium, bundleIdentifier: "com.example.browser"),
        target: BrowserLauncherTesttarget(browserID: "com.example.browser", profile: "Profile 1")
      )
    }
  }

  @Test func missingPersistedExecutableDoesNotBlockTrustedLaunchResolution() async throws {
    let process = BrowserLauncherTestRecordingProcessRunner()
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
        "com.google.Chrome": applicationURL
      ]),
      processRunner: process,
      workspace: BrowserLauncherTestRecordingWorkspace(),
      executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )

    try await BrowserLauncherTestwithChromiumProfileRootAsync { _, profile in
      try await launcher.launch(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium, executable: nil),
        target: BrowserLauncherTesttarget(
          family: .chromium, profile: profile.lastPathComponent, profileLaunchPath: profile.path)
      )
    }
    #expect(process.invocations.count == 1)
  }

  @Test(arguments: [
    URL(fileURLWithPath: "/missing/Google Chrome"),
    URL(fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Not Executable"),
  ])
  func invalidExecutableFailsBeforeProcessLaunch(invalidExecutable: URL) async {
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
        application: BrowserLauncherTestapplication(family: .chromium, executable: invalidExecutable),
        target: BrowserLauncherTesttarget(family: .chromium, profile: "Profile 1")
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
      trustedApplicationResolver: WorkspaceApplicationLocator(),
      processRunner: process,
      workspace: workspace,
      executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )
    let app = BrowserLauncherTestapplication(family: .chromium, isAvailable: kind != .application)
    let unavailableTarget = BrowserLauncherTesttarget(
      family: .chromium,
      profile: "Profile 1",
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
    let bundleSymlink = root.appending(path: "Google Chrome.app", directoryHint: .isDirectory)
    try fileManager.createDirectory(at: executableDirectory, withIntermediateDirectories: true)
    try Data().write(to: outsideExecutable)
    try fileManager.createSymbolicLink(
      at: executableDirectory.appending(path: "Google Chrome"),
      withDestinationURL: outsideExecutable
    )
    try fileManager.createSymbolicLink(at: bundleSymlink, withDestinationURL: realBundle)

    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
        "com.google.Chrome": bundleSymlink
      ]),
      processRunner: BrowserLauncherTestRecordingProcessRunner(),
      workspace: BrowserLauncherTestRecordingWorkspace(),
      executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )

    #expect(throws: LaunchFailure.self) {
      try launcher.makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium),
        target: BrowserLauncherTesttarget(family: .chromium, profile: "Profile 1")
      )
    }
  }

  @Test func launchDispatchesProfileExecutableWithExpectedArguments() async throws {
    let process = BrowserLauncherTestRecordingProcessRunner(processIdentifier: 4_101)
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
        "com.google.Chrome": applicationURL
      ]),
      processRunner: process,
      workspace: BrowserLauncherTestRecordingWorkspace(),
      executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )

    try await BrowserLauncherTestwithChromiumProfileRootAsync { root, profile in
      try await launcher.launch(
        url: url,
        application: BrowserLauncherTestapplication(family: .chromium),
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

  @Test(arguments: LaunchAdapterKind.allCases)
  func executeRejectsNonpositiveAdapterProcessIdentifier(kind: LaunchAdapterKind) async {
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [:]),
      processRunner: BrowserLauncherTestRecordingProcessRunner(processIdentifier: 0),
      workspace: BrowserLauncherTestRecordingWorkspace(processIdentifier: 0),
      executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter(processIdentifier: 0),
      descriptors: []
    )
    let plan: LaunchPlan =
      switch kind {
      case .process:
        .executable(application: executableURL, arguments: [])
      case .workspace:
        .workspace(application: applicationURL, url: url)
      case .duckDuckGo:
        .duckDuckGo(application: applicationURL, url: url, mode: .private)
      }

    do {
      _ = try await launcher.execute(plan)
      Issue.record("Expected execution failure")
    } catch let failure as LaunchFailure {
      #expect(failure.message == "Could not open the selected browser target.")
    } catch {
      Issue.record("Expected LaunchFailure, got \(type(of: error))")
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
