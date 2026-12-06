import AppKit
import Foundation
import Testing
import os

@testable import PickViaCore

extension BrowserLauncherTests {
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
    let fileManager = FileManager.default
    let root = URL(fileURLWithPath: "/private/tmp/PickViaUnicodeProfile-\(UUID().uuidString)", isDirectory: true)
    let profile = root.appending(path: "工作 👩🏽‍💻", directoryHint: .isDirectory)
    try fileManager.createDirectory(at: profile, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: root) }
    let unicodeURL = URL(string: "https://example.com/%E8%B7%AF%E5%BE%84?q=%F0%9F%8C%9F")!
    let launcher = BrowserLauncherTesttestLauncher()

    let plan = try launcher.makePlan(
      url: unicodeURL,
      application: BrowserLauncherTestapplication(family: .firefox),
      target: BrowserLauncherTesttarget(
        family: .firefox,
        profile: "工作 👩🏽‍💻",
        profileLaunchPath: profile.path,
        origin: .manual
      )
    )

    guard case .executable(_, let arguments) = plan.action else {
      Issue.record("Expected executable launch plan")
      return
    }
    #expect(arguments == ["-profile", profile.path, "-new-tab", unicodeURL.absoluteString])
    #expect(arguments[1] == profile.path)
    #expect(arguments[3] == unicodeURL.absoluteString)
  }

}
