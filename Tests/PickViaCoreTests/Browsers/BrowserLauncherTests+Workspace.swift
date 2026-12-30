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

  @Test(arguments: workspaceOnlyBrowsers)
  func workspaceOnlyBrowserRejectsPrivateModeAndAnyProfileEvidence(_ browser: WorkspaceBrowser) throws {
    let id = browser.bundleIdentifier
    let application = BrowserLauncherTestapplication(family: browser.family, bundleIdentifier: id, executable: nil)
    let launcher = BrowserLauncherTesttestLauncher()
    let plan = try launcher.makePlan(url: url, application: application,
      target: BrowserLauncherTesttarget(browserID: id, profile: nil))
    #expect(plan.action == .workspace(application: applicationURL, url: url))

    #expect(throws: LaunchFailure.self) {
      try launcher.makePlan(url: url, application: application,
        target: BrowserLauncherTesttarget(browserID: id, profile: nil, mode: .private))
    }
    for field in ProfileEvidenceField.allCases {
      #expect(throws: LaunchFailure.self) {
        try launcher.makePlan(url: url, application: application,
          target: BrowserLauncherTestprofileEvidenceTarget(browserID: id, field: field))
      }
    }
  }
}
