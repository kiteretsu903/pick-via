import AppKit
import Foundation
import Testing
import os

@testable import PickViaCore

extension BrowserLauncherTests {
  @Test func updatingLocalStateDoesNotInvalidateTheSelectedProfileDirectories() throws {
    try BrowserLauncherTestwithChromiumProfileRoot { root, profile in
      let marker = root.appending(path: "Local State")
      let validator = FoundationBrowserProfileLaunchPathValidator()
      let validation = try #require(validator.chromiumValidation(root: root, profile: profile, marker: marker))
      try Data(#"{"profile":{"info_cache":{"Profile 1":{"name":"Work updated"}}}}"#.utf8).write(to: marker, options: .atomic)
      #expect(validator.isCurrent(validation))
      let priorBinding = validation.profileBinding(at: profile.path)
      try FileManager.default.moveItem(at: profile, to: root.appending(path: "Previous profile", directoryHint: .isDirectory))
      try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: false)
      #expect(!validator.isCurrent(validation))
      #expect(validator.chromiumValidation(root: root, profile: profile, marker: marker)?.profileBinding(at: profile.path) != priorBinding)
    }
  }

  @Test func emptyProfileValidationProofNeverSpawns() async {
    let process = BrowserLauncherTestRecordingProcessRunner()
    let launcher = BrowserLauncherTestphysicalProfileLauncher(processRunner: process)

    await #expect(throws: LaunchFailure.self) {
      try await launcher.execute(
        .profileExecutable(
          application: executableURL,
          arguments: [],
          validation: BrowserProfileLaunchValidation()
        ))
    }
    #expect(process.invocations.isEmpty)
  }

  @Test func newWindowUsesTheBrowserCommandWithoutChangingProfileOrURL() throws {
    let launcher = BrowserLauncherTesttestLauncher()
    let link = URL(string: "https://example.invalid/p?a=one%20two#fragment")!
    let chromePlan = try launcher.makePlan(
      url: link, application: BrowserLauncherTestapplication(family: .chromium),
      target: BrowserLauncherTesttarget(family: .chromium, profile: nil, opensInNewWindow: true))
    #expect(chromePlan.action == .executable(
      application: applicationURL.appending(path: "Contents/MacOS/Google Chrome"),
      arguments: ["--new-window", link.absoluteString]))
    #expect(throws: LaunchFailure.self) {
      try launcher.makePlan(
        url: link, application: BrowserLauncherTestapplication(family: .chromium),
        target: BrowserLauncherTesttarget(family: .chromium, profile: "Profile 1", opensInNewWindow: true))
    }
    for mode in [BrowserMode.normal, .private] {
      let firefoxPlan = try launcher.makePlan(
        url: link, application: BrowserLauncherTestapplication(family: .firefox),
        target: BrowserLauncherTesttarget(
          id: BrowserCatalog.targetID(
            bundleIdentifier: BrowserLauncherTestbundleID(for: .firefox), profileIdentifier: nil, mode: mode),
          family: .firefox, profile: nil, mode: mode, opensInNewWindow: true))
      #expect(firefoxPlan.action == .executable(
        application: applicationURL.appending(path: "Contents/MacOS/firefox"),
        arguments: [mode == .private ? "-private-window" : "-new-window", link.absoluteString]))
    }
  }

  @Test func browserProfileAccessStaysOpenThroughValidationAndDispatch() async throws {
    try await BrowserLauncherTestwithFirefoxProfile { profile in
      let browser = BrowserLauncherTestapplication(family: .firefox)
      let scope = BrowserLauncherTestProfileLeaseProbe(root: profile.deletingLastPathComponent())
      let process = BrowserLauncherTestRecordingProcessRunner()
      let launcher = BrowserLauncher(
        trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [browser.id: browser.applicationURL]),
        processRunner: process, workspace: BrowserLauncherTestRecordingWorkspace(),
        executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
        duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter(),
        profileLaunchValidator: scope, profileRootAccess: scope)
      let selected = BrowserLauncherTesttarget(family: .firefox, profile: "Work", profileLaunchPath: profile.path)

      try await launcher.launch(url: url, application: browser, target: selected)

      #expect(process.invocations.count == 1)
      #expect(!scope.isOpen)
    }
  }

  @Test(arguments: [
    BrowserLauncherTesttarget(family: .safari, profile: "Personal"),
    BrowserLauncherTesttarget(family: .safari, profile: nil, mode: .private),
  ])
  func safariRejectsUnverifiedProfileAndDetectedTargetIdentity(safariTarget: RouteTarget) {
    let launcher = BrowserLauncherTesttestLauncher()

    #expect(throws: LaunchFailure.self) {
      try launcher.makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .safari, executable: nil),
        target: safariTarget
      )
    }
  }

  @Test(arguments: failClosedLaunchExpectations, ProfileEvidenceField.allCases)
  func newFamiliesRejectEveryProfileTarget(
    _ expectation: FailClosedLaunchExpectation,
    field: ProfileEvidenceField
  ) throws {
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
        target: BrowserLauncherTestprofileEvidenceTarget(browserID: expectation.bundleIdentifier, field: field)
      )
    }
  }

  @Test func unicodeURLAndProfileRemainDistinctSingleTokens() throws {
    let unicodeURL = URL(string: "https://example.com/%E8%B7%AF%E5%BE%84?q=%F0%9F%8C%9F")!
    let profilePath = "/profiles/工作 👩🏽‍💻"
    let launcher = BrowserLauncherTesttestLauncher()

    let plan = try launcher.makePlan(
      url: unicodeURL,
      application: BrowserLauncherTestapplication(family: .firefox),
      target: BrowserLauncherTesttarget(
        family: .firefox,
        profile: "工作 👩🏽‍💻",
        profileLaunchPath: profilePath,
        origin: .manual
      )
    )

    guard case .profileExecutable(_, let arguments, _) = plan.action else {
      Issue.record("Expected executable launch plan")
      return
    }
    #expect(arguments == ["-profile", profilePath, "-new-tab", unicodeURL.absoluteString])
    #expect(arguments[1] == profilePath)
    #expect(arguments[3] == unicodeURL.absoluteString)
  }

}
