import Foundation
import Testing

@testable import PickViaCore

struct MailLauncherTests {
  @Test func browserTargetIsRejectedByMailLauncher() throws {
    let url = try #require(URL(string: "mailto:person@example.com"))

    #expect(throws: LaunchFailure.self) {
      try makeLauncher().makePlan(
        url: url,
        application: Fixtures.mailApplication,
        target: Fixtures.browserTarget
      )
    }
  }

  @Test func nonMailURLIsRejectedByMailLauncher() throws {
    let url = try #require(URL(string: "https://example.com/private"))

    #expect(throws: LaunchFailure.self) {
      try makeLauncher().makePlan(
        url: url,
        application: Fixtures.mailApplication,
        target: Fixtures.mailTarget
      )
    }
  }

  @Test func targetForAnotherApplicationIsRejected() throws {
    let url = try #require(URL(string: "mailto:person@example.com"))
    let mismatchedTarget = RouteTarget(
      id: Fixtures.mailTarget.id,
      applicationID: "com.example.OtherMail",
      label: Fixtures.mailTarget.label,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available,
      capability: .mail
    )

    #expect(throws: LaunchFailure.self) {
      try makeLauncher().makePlan(
        url: url,
        application: Fixtures.mailApplication,
        target: mismatchedTarget
      )
    }
  }

  @Test func unavailableMailApplicationIsRejected() throws {
    let url = try #require(URL(string: "mailto:person@example.com"))
    let unavailableApplication = RoutedApplication(
      id: Fixtures.mailApplication.id,
      displayName: Fixtures.mailApplication.displayName,
      bundleIdentifier: Fixtures.mailApplication.bundleIdentifier,
      capabilities: [.mail(isAvailable: false)],
      applicationURL: Fixtures.mailApplication.applicationURL
    )

    #expect(throws: LaunchFailure.self) {
      try makeLauncher().makePlan(
        url: url,
        application: unavailableApplication,
        target: Fixtures.mailTarget
      )
    }
  }

  @Test func unavailableMailTargetIsRejected() throws {
    let url = try #require(URL(string: "mailto:person@example.com"))
    let unavailableTarget = RouteTarget(
      id: Fixtures.mailTarget.id,
      applicationID: Fixtures.mailTarget.applicationID,
      label: Fixtures.mailTarget.label,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .unavailable,
      capability: .mail
    )

    #expect(throws: LaunchFailure.self) {
      try makeLauncher().makePlan(
        url: url,
        application: Fixtures.mailApplication,
        target: unavailableTarget
      )
    }
  }

  @Test func pickViaBundleIdentifierIsRejected() throws {
    let url = try #require(URL(string: "mailto:person@example.com"))
    let selfApplication = RoutedApplication(
      id: Fixtures.pickViaBundleIdentifier,
      displayName: "PickVia",
      bundleIdentifier: Fixtures.pickViaBundleIdentifier,
      capabilities: [.mail(isAvailable: true)],
      applicationURL: URL(fileURLWithPath: "/Applications/PickVia.app", isDirectory: true)
    )
    let selfTarget = RouteTarget(
      id: RouteTarget.mailID(bundleIdentifier: Fixtures.pickViaBundleIdentifier),
      applicationID: selfApplication.id,
      label: "PickVia",
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available,
      capability: .mail
    )

    #expect(throws: LaunchFailure.self) {
      try MailLauncher(
        trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
          selfApplication.bundleIdentifier: selfApplication.applicationURL
        ]),
        workspace: BrowserLauncherTestRecordingWorkspace(),
        pickViaBundleIdentifier: Fixtures.pickViaBundleIdentifier
      ).makePlan(
        url: url,
        application: selfApplication,
        target: selfTarget
      )
    }
  }

  @Test func resolverFailureRejectsPlanBeforeWorkspaceOpening() async throws {
    let url = try #require(URL(string: "mailto:person@example.com"))
    let workspace = BrowserLauncherTestRecordingWorkspace()
    let launcher = MailLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [:]),
      workspace: workspace,
      pickViaBundleIdentifier: Fixtures.pickViaBundleIdentifier
    )

    await #expect(throws: LaunchFailure.self) {
      try await launcher.launch(url: url, application: Fixtures.mailApplication, target: Fixtures.mailTarget)
    }
    #expect(workspace.invocations.isEmpty)
  }

  @Test func workspaceFailureBecomesSanitizedMailLaunchFailure() async throws {
    let url = try #require(URL(string: "mailto:person@example.com?body=secret"))
    let workspace = BrowserLauncherTestRecordingWorkspace(
      error: NSError(
        domain: "MailLauncherTests",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "failed for \(url.absoluteString)"]
      )
    )
    let launcher = makeLauncher(workspace: workspace)

    do {
      try await launcher.launch(url: url, application: Fixtures.mailApplication, target: Fixtures.mailTarget)
      Issue.record("Expected execution failure")
    } catch let failure as LaunchFailure {
      #expect(!failure.message.contains("person@example.com"))
      #expect(!failure.message.contains("secret"))
    }
  }

  @Test func mailRouteSendsOriginalURLToTrustedApplicationIgnoringPersistedPath() async throws {
    let url = try #require(URL(string: "mailto:person@example.com?subject=Private&body=secret%2Bvalue"))
    let mailWorkspace = BrowserLauncherTestRecordingWorkspace()
    let mailLauncher = makeLauncher(workspace: mailWorkspace)
    let browserProcess = BrowserLauncherTestRecordingProcessRunner()
    let browserLauncher = BrowserLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [:]),
      processRunner: browserProcess,
      workspace: mailWorkspace,
      executableValidator: FoundationExecutableValidator(),
      duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
    )
    let launcher = RouteLauncher(
      browserLauncher: browserLauncher,
      mailLauncher: mailLauncher
    )

    try await launcher.launch(
      url: url,
      application: Fixtures.mailApplication,
      target: Fixtures.mailTarget,
      discoveredChromiumProfile: nil
    )

    #expect(
      mailWorkspace.invocations == [
        .init(application: Fixtures.trustedApplicationURL, url: url)
      ])
    #expect(browserProcess.invocations.isEmpty)
  }

  private func makeLauncher(
    workspace: BrowserLauncherTestRecordingWorkspace = BrowserLauncherTestRecordingWorkspace()
  ) -> MailLauncher {
    MailLauncher(
      trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
        Fixtures.mailApplication.bundleIdentifier: Fixtures.trustedApplicationURL
      ]),
      workspace: workspace,
      pickViaBundleIdentifier: Fixtures.pickViaBundleIdentifier
    )
  }
}

private enum Fixtures {
  static let pickViaBundleIdentifier = "com.example.PickVia"
  static let trustedApplicationURL = URL(
    fileURLWithPath: "/Applications/Trusted Mail.app",
    isDirectory: true
  )

  static let mailApplication = RoutedApplication(
    id: "com.example.Mail",
    displayName: "Mail",
    bundleIdentifier: "com.example.Mail",
    capabilities: [.mail(isAvailable: true)],
    applicationURL: URL(fileURLWithPath: "/tmp/Persisted Mail.app", isDirectory: true)
  )

  static let mailTarget = RouteTarget(
    id: RouteTarget.mailID(bundleIdentifier: mailApplication.bundleIdentifier),
    applicationID: mailApplication.id,
    label: "Mail",
    isEnabled: true,
    sortOrder: 0,
    origin: .detected,
    availability: .available,
    capability: .mail
  )

  static let browserTarget = RouteTarget(
    id: "browser-target",
    browserID: mailApplication.id,
    label: "Browser",
    profileIdentifier: nil,
    profileDisplayName: nil,
    mode: .normal,
    isEnabled: true,
    sortOrder: 0,
    origin: .detected,
    availability: .available
  )
}
