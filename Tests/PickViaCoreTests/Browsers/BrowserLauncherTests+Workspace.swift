import AppKit
import Foundation
import Testing
import os

@testable import PickViaCore

extension BrowserLauncherTests {
  @Test func successfulWorkspaceDispatchWithAnUncertainReceiverDoesNotInviteAutomaticRetry() async throws {
    let id = "com.example.TestReceiver"
    let applicationURL = try makeTestApplicationBundle(bundleIdentifier: id)
    defer { try? FileManager.default.removeItem(at: applicationURL) }
    let outcomes: [WorkspaceApplicationSnapshot?] = [nil, .init(processIdentifier: 42,
      bundleIdentifier: id, bundleURL: URL(filePath: "/Applications/Other.app"))]
    for outcome in outcomes {
      let opener = BrowserLauncherTestRecordingWorkspaceApplicationOpener(application: outcome)
      let workspace = SystemWorkspace(opener: opener)
      let browser = BrowserLauncher(
        trustedApplicationResolver: WorkspaceApplicationLocator(),
        processRunner: SystemProcessRunner(),
        workspace: workspace,
        executableValidator: FoundationExecutableValidator(),
        duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
      )
      await #expect(throws: BrowserLauncher.unverifiedDelivery) {
        try await browser.execute(.workspace(application: applicationURL, url: url))
      }
      #expect(opener.receivedURLs == [[url]])
      let mailURL = try #require(URL(string: "mailto:fixture@example.invalid?subject=Once"))
      let mail = MailLauncher(trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [id: applicationURL]),
        workspace: workspace)
      let app = RoutedApplication(id: id, displayName: "Mail", bundleIdentifier: id,
        capabilities: [.mail(isAvailable: true)], applicationURL: applicationURL)
      let destination = RouteTarget(id: RouteTarget.mailID(bundleIdentifier: id), applicationID: id,
        label: "Mail", isEnabled: true, sortOrder: 0, origin: .detected,
        availability: .available, capability: .mail)
      await #expect(throws: BrowserLauncher.unverifiedDelivery) {
        try await mail.launch(url: mailURL, application: app, target: destination)
      }
      #expect(opener.receivedURLs == [[url], [mailURL]])
    }
  }

  @Test func systemProcessRunnerReturnsItsExactChildProcessIdentifier() throws {
    let processIdentifier = try SystemProcessRunner().run(
      executable: URL(fileURLWithPath: "/usr/bin/true"),
      arguments: []
    )

    #expect(processIdentifier > 0)
  }

  @Test func workspaceCompletionReturnsItsExactApplicationProcessIdentifier() throws {
    let application = WorkspaceApplicationSnapshot(
      processIdentifier: 4_321,
      bundleIdentifier: "com.example.Browser",
      bundleURL: applicationURL
    )

    let processIdentifier = try SystemWorkspace.processIdentifier(
      requestedApplicationPath: applicationURL.path,
      requestedBundleIdentifier: "com.example.Browser",
      returnedApplications: [application]
    )

    #expect(processIdentifier == 4_321)
  }

  @Test func systemWorkspaceDisablesRunningApplicationSubstitution() async throws {
    let application = try makeTestApplicationBundle(
      bundleIdentifier: "com.example.ExactBrowser"
    )
    defer { try? FileManager.default.removeItem(at: application) }
    let opener = BrowserLauncherTestRecordingWorkspaceApplicationOpener(
      application: WorkspaceApplicationSnapshot(
        processIdentifier: 4_321,
        bundleIdentifier: "com.example.ExactBrowser",
        bundleURL: application
      )
    )
    let workspace = SystemWorkspace(opener: opener)

    _ = try await workspace.open(url, withApplicationAt: application)

    #expect(opener.allowsRunningApplicationSubstitution == [false])
    #expect(opener.activates == [true])
  }

  @Test func systemWorkspaceValidatesThePlannedBrowserIDBeforeSubmittingTheURL() async throws {
    let application = try makeTestApplicationBundle(bundleIdentifier: "com.example.DifferentApp")
    defer { try? FileManager.default.removeItem(at: application) }
    let opener = BrowserLauncherTestRecordingWorkspaceApplicationOpener(application: nil)
    let workspace = SystemWorkspace(opener: opener)
    await #expect(throws: BrowserLauncher.selectedInstallationChanged) {
      try await workspace.openBrowserURL(
        url, at: application, bundleIdentifier: "com.example.SelectedBrowser")
    }
    #expect(opener.allowsRunningApplicationSubstitution.isEmpty)
  }

  @Test func workspaceCompletionFailsClosedWithoutOneExactPositiveApplication() {
    let matching = WorkspaceApplicationSnapshot(
      processIdentifier: 4_321,
      bundleIdentifier: "com.example.Browser",
      bundleURL: applicationURL
    )
    let mismatchedBundle = WorkspaceApplicationSnapshot(
      processIdentifier: 4_322,
      bundleIdentifier: "com.example.Other",
      bundleURL: applicationURL
    )
    let mismatchedPath = WorkspaceApplicationSnapshot(
      processIdentifier: 4_323,
      bundleIdentifier: "com.example.Browser",
      bundleURL: URL(fileURLWithPath: "/Applications/Other.app")
    )
    let zeroPID = WorkspaceApplicationSnapshot(
      processIdentifier: 0,
      bundleIdentifier: "com.example.Browser",
      bundleURL: applicationURL
    )
    let invalidResults: [[WorkspaceApplicationSnapshot]?] = [
      nil,
      [],
      [matching, matching],
      [mismatchedBundle],
      [mismatchedPath],
      [zeroPID],
    ]

    for returnedApplications in invalidResults {
      #expect(throws: (any Error).self) {
        try SystemWorkspace.processIdentifier(
          requestedApplicationPath: applicationURL.path,
          requestedBundleIdentifier: "com.example.Browser",
          returnedApplications: returnedApplications
        )
      }
    }
  }

  @Test func workspaceCompletionDoesNotFollowASymlinkAtTheSubmittedPath() throws {
    let id = "com.example.ExactBrowser"
    let files = FileManager.default
    let selected = try makeTestApplicationBundle(bundleIdentifier: id)
    defer { try? files.removeItem(at: selected) }
    let other = try makeTestApplicationBundle(bundleIdentifier: id)
    defer { try? files.removeItem(at: other) }
    let submittedPath = selected.standardizedFileURL.resolvingSymlinksInPath().path
    try files.removeItem(at: selected)
    try files.createSymbolicLink(at: selected, withDestinationURL: other)
    #expect(throws: BrowserLaunchObservationError.workspaceCompletionDidNotReturnExactApplication) {
      try SystemWorkspace.processIdentifier(requestedApplicationPath: submittedPath,
        requestedBundleIdentifier: id, returnedApplications: [
          WorkspaceApplicationSnapshot(processIdentifier: 4_321, bundleIdentifier: id, bundleURL: other),
        ])
    }
  }

  @Test func normalCapabilityPolicySelectsUnsupportedWorkspaceAndExecutableExactly() throws {
    let workspaceDescriptor = BrowserLauncherTestcapabilityDescriptor(
      BrowserRouteCapabilityPolicy(
        normal: .workspace,
        browserPrivate: false,
        profile: false,
        profilePrivate: false
      ))
    let workspaceValidator = BrowserLauncherTestStubExecutableValidator(isExecutable: false)
    let workspacePlan = try BrowserLauncherTestlauncher(
      descriptor: workspaceDescriptor,
      executableValidator: workspaceValidator
    ).makePlan(
      url: url,
      application: BrowserLauncherTestapplication(
        family: .chromium,
        bundleIdentifier: workspaceDescriptor.bundleIdentifier
      ),
      target: BrowserLauncherTesttarget(
        browserID: workspaceDescriptor.bundleIdentifier,
        profile: nil
      )
    )
    #expect(workspacePlan.action == .workspace(application: applicationURL, url: url))
    #expect(workspaceValidator.requestedURLs.isEmpty)

    let executableDescriptor = BrowserLauncherTestcapabilityDescriptor(
      BrowserRouteCapabilityPolicy(
        normal: .executable,
        browserPrivate: false,
        profile: false,
        profilePrivate: false
      ))
    let executableValidator = BrowserLauncherTestStubExecutableValidator(isExecutable: true)
    let executablePlan = try BrowserLauncherTestlauncher(
      descriptor: executableDescriptor,
      executableValidator: executableValidator
    ).makePlan(
      url: url,
      application: BrowserLauncherTestapplication(
        family: .chromium,
        bundleIdentifier: executableDescriptor.bundleIdentifier
      ),
      target: BrowserLauncherTesttarget(
        browserID: executableDescriptor.bundleIdentifier,
        profile: nil
      )
    )
    let executable = applicationURL.appending(path: "Contents/MacOS/Capability Browser")
    #expect(executablePlan.action == .executable(application: executable, arguments: [url.absoluteString]))
    #expect(executableValidator.requestedURLs == [executable])

    let unsupportedDescriptor = BrowserLauncherTestcapabilityDescriptor(
      BrowserRouteCapabilityPolicy(
        normal: .unsupported,
        browserPrivate: true,
        profile: true,
        profilePrivate: true
      ))
    let unsupportedValidator = BrowserLauncherTestStubExecutableValidator(isExecutable: true)
    #expect(throws: LaunchFailure.self) {
      try BrowserLauncherTestlauncher(
        descriptor: unsupportedDescriptor,
        executableValidator: unsupportedValidator
      ).makePlan(
        url: url,
        application: BrowserLauncherTestapplication(
          family: .chromium,
          bundleIdentifier: unsupportedDescriptor.bundleIdentifier
        ),
        target: BrowserLauncherTesttarget(
          id: "forged-private-identity",
          browserID: unsupportedDescriptor.bundleIdentifier,
          profile: nil,
          mode: .normal
        )
      )
    }
    #expect(unsupportedValidator.requestedURLs.isEmpty)
  }

  @Test(arguments: ProfileEvidenceField.allCases)
  func workspaceRejectsProfileEvidenceForIncompatibleProfileStrategy(
    field: ProfileEvidenceField
  ) {
    let descriptor = BrowserDescriptor(
      bundleIdentifier: "com.apple.Safari",
      family: .safari,
      displayName: "Safari",
      profileStrategy: .chromium(root: "unused"),
      launchStrategy: .workspace,
      privateStrategy: .unsupported,
      routeCapabilityPolicy: BrowserRouteCapabilityPolicy(
        normal: .workspace,
        browserPrivate: false,
        profile: false,
        profilePrivate: false
      )
    )

    #expect(throws: LaunchFailure.self) {
      try BrowserLauncherTestlauncher(descriptor: descriptor).makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .safari, executable: nil),
        target: BrowserLauncherTestprofileEvidenceTarget(browserID: descriptor.bundleIdentifier, field: field)
      )
    }
  }

  @Test func safariTechnologyPreviewUsesOnlyItsTrustedWorkspaceApplication() throws {
    let trustedApplication = URL(
      fileURLWithPath: "/Applications/Safari Technology Preview.app", isDirectory: true)
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
        "com.apple.SafariTechnologyPreview": trustedApplication
      ]),
      processRunner: BrowserLauncherTestRecordingProcessRunner(),
      workspace: BrowserLauncherTestRecordingWorkspace(),
      executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )
    let preview = BrowserLauncherTestapplication(
      family: .safari,
      bundleIdentifier: "com.apple.SafariTechnologyPreview",
      installationURL: trustedApplication,
      executable: nil
    )
    let previewTarget = BrowserLauncherTesttarget(
      id: "com.apple.SafariTechnologyPreview||normal",
      browserID: "com.apple.SafariTechnologyPreview",
      profile: nil
    )

    let plan = try launcher.makePlan(url: url, application: preview, target: previewTarget)

    #expect(plan.action == .workspace(application: trustedApplication, url: url))
  }

  @Test func edgeBrowserLevelNormalUsesExactTrustedWorkspaceApplication() throws {
    let trustedEdgeApplication = URL(
      fileURLWithPath: "/Applications/Microsoft Edge.app",
      isDirectory: true
    )
    let validator = BrowserLauncherTestStubExecutableValidator(isExecutable: false)
    let launcher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
        "com.microsoft.edgemac": trustedEdgeApplication
      ]),
      processRunner: BrowserLauncherTestRecordingProcessRunner(),
      workspace: BrowserLauncherTestRecordingWorkspace(),
      executableValidator: validator,
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )

    let plan = try launcher.makePlan(
      url: url,
      application: BrowserLauncherTestapplication(
        family: .chromium,
        bundleIdentifier: "com.microsoft.edgemac",
        installationURL: trustedEdgeApplication,
        executable: URL(fileURLWithPath: "/tmp/substituted-edge")
      ),
      target: BrowserLauncherTesttarget(
        family: .chromium,
        browserID: "com.microsoft.edgemac",
        profile: nil,
        mode: .normal
      )
    )

    #expect(plan.action == .workspace(application: trustedEdgeApplication, url: url))
    #expect(validator.requestedURLs.isEmpty)
  }

  @Test func safariNormalPlanUsesWorkspaceOpening() throws {
    let launcher = BrowserLauncherTesttestLauncher()
    let safari = BrowserLauncherTestapplication(family: .safari, executable: nil)

    let plan = try launcher.makePlan(
      url: url,
      application: safari,
      target: BrowserLauncherTesttarget(family: .safari, profile: nil)
    )

    #expect(plan.action == .workspace(application: safari.applicationURL, url: url))
  }

  @Test(arguments: failClosedLaunchExpectations)
  func newFamiliesUseWorkspaceForNormalBrowserLevelTargets(
    _ expectation: FailClosedLaunchExpectation
  ) throws {
    let descriptor = try #require(
      BrowserDescriptor.descriptor(forBundleIdentifier: expectation.bundleIdentifier)
    )
    let browser = BrowserLauncherTestapplication(
      family: expectation.family,
      bundleIdentifier: expectation.bundleIdentifier,
      executable: nil
    )

    let plan = try BrowserLauncherTestlauncher(descriptor: descriptor).makePlan(
      url: url,
      application: browser,
      target: BrowserLauncherTesttarget(
        family: expectation.family,
        browserID: expectation.bundleIdentifier,
        profile: nil
      )
    )

    #expect(plan.action == .workspace(application: applicationURL, url: url))
  }

  @Test func executeDispatchesExecutablePlanToInjectedProcessRunner() async throws {
    let process = BrowserLauncherTestRecordingProcessRunner(processIdentifier: 4_001)
    let launcher = BrowserLauncher(
      trustedApplicationResolver: WorkspaceApplicationLocator(),
      processRunner: process,
      workspace: BrowserLauncherTestRecordingWorkspace(),
      executableValidator: FoundationExecutableValidator(),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )
    let plan = LaunchPlan.executable(
      application: executableURL, arguments: ["-P", "work", url.absoluteString])

    let observation = try await launcher.execute(plan)

    #expect(
      process.invocations == [
        .init(application: executableURL, arguments: ["-P", "work", url.absoluteString])
      ])
    #expect(
      observation
        == BrowserLaunchObservation(processIdentifier: 4_001, mechanism: .process)
    )
  }

  @Test func executeDispatchesWorkspacePlanToInjectedWorkspace() async throws {
    let workspace = BrowserLauncherTestRecordingWorkspace(processIdentifier: 5_001)
    let launcher = BrowserLauncher(
      trustedApplicationResolver: WorkspaceApplicationLocator(),
      processRunner: BrowserLauncherTestRecordingProcessRunner(),
      workspace: workspace,
      executableValidator: FoundationExecutableValidator(),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )
    let appURL = applicationURL

    let observation = try await launcher.execute(.workspace(application: appURL, url: url))

    #expect(workspace.invocations == [.init(application: appURL, url: url)])
    #expect(
      observation
        == BrowserLaunchObservation(processIdentifier: 5_001, mechanism: .workspace)
    )
  }

}
