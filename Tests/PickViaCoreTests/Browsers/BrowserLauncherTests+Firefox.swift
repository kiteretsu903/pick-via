import AppKit
import Foundation
import Testing
import os

@testable import PickViaCore

extension BrowserLauncherTests {
  @Test func firefoxProfileReplacementBeforeExecuteNeverSpawns() async throws {
    try await BrowserLauncherTestwithFirefoxProfile { profile in
      let process = BrowserLauncherTestRecordingProcessRunner()
      let launcher = BrowserLauncherTestphysicalProfileLauncher(processRunner: process)
      let plan = try launcher.makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .firefox),
        target: BrowserLauncherTesttarget(
          family: .firefox,
          profile: "PickVia E2E",
          profileIdentity: FirefoxProfileIdentity.identifier(for: profile),
          profileLaunchPath: profile.path
        )
      )
      let replacement = profile.deletingLastPathComponent().appending(
        path: "replacement", directoryHint: .isDirectory)
      try FileManager.default.moveItem(at: profile, to: replacement)
      try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: false)

      await #expect(throws: LaunchFailure.self) {
        try await launcher.execute(plan)
      }
      #expect(process.invocations.isEmpty)
    }
  }

  @Test func unprofiledChromiumAndFirefoxPlansUseFamilySpecificBrowserLevelRoutes() throws {
    let launcher = BrowserLauncherTesttestLauncher()

    func plan(for family: BrowserFamily, mode: BrowserMode) throws -> LaunchPlan {
      let plan = try launcher.makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: family),
        target: BrowserLauncherTesttarget(
          id: BrowserCatalog.targetID(
            bundleIdentifier: BrowserLauncherTestbundleID(for: family),
            profileIdentifier: nil,
            mode: mode
          ),
          family: family,
          profile: nil,
          mode: mode
        )
      )
      return plan.action
    }

    #expect(
      try plan(for: .chromium, mode: .normal)
        == .workspace(application: applicationURL, url: url))
    #expect(
      try plan(for: .chromium, mode: .private)
        == .executable(
          application: applicationURL.appending(path: "Contents/MacOS/Google Chrome"),
          arguments: ["--incognito", url.absoluteString]
        ))
    #expect(
      try plan(for: .firefox, mode: .normal)
        == .executable(
          application: applicationURL.appending(path: "Contents/MacOS/firefox"),
          arguments: ["-new-tab", url.absoluteString]
        ))
    #expect(
      try plan(for: .firefox, mode: .private)
        == .executable(
          application: applicationURL.appending(path: "Contents/MacOS/firefox"),
          arguments: ["-private-window", url.absoluteString]
        ))
  }

  @Test func unprofiledManualFirefoxUUIDTargetRemainsBrowserLevelRoutable() throws {
    let plan = try BrowserLauncherTesttestLauncher().makePlan(
      url: url,
      application: BrowserLauncherTestapplication(family: .firefox),
      target: BrowserLauncherTesttarget(
        id: "774bb7ed-d61c-4be7-89f1-6c16daf287be",
        family: .firefox,
        profile: nil,
        origin: .manual
      )
    )

    guard case .executable(_, let arguments) = plan.action else {
      Issue.record("Expected executable launch plan")
      return
    }
    #expect(arguments == ["-new-tab", url.absoluteString])
  }

  @Test func aLegacyGeckoProfileStaysUnboundWhenTheBrowserDefaultChanges() async throws {
    try await BrowserLauncherTestwithFirefoxProfile { profile in
      let browser = BrowserLauncherTestapplication(family: .firefox)
      let identity = FirefoxProfileIdentity.identifier(for: profile)
      let id = BrowserCatalog.targetID(
        bundleIdentifier: browser.id, profileIdentifier: identity, mode: .normal)
      let legacy = BrowserLauncherTesttarget(id: id, family: .firefox, profile: "Work", profileIdentity: identity)
      let config = PickViaConfig(schemaVersion: PickViaConfig.currentSchemaVersion,
        applications: [browser], targets: [legacy])
      let markedDefault = DiscoveredBrowser(application: browser, profiles: [
        DiscoveredProfile(identifier: identity, displayName: "Work", directoryURL: profile, isDefault: true)
      ])
      let firstScan = BrowserCatalog.reconcile(discovered: [markedDefault], with: config)
      let persisted = try JSONDecoder().decode(PickViaConfig.self, from: JSONEncoder().encode(firstScan))
      #expect(persisted.targets.contains { $0.id == id && $0.profileDirectoryBinding == nil })

      let noLongerDefault = DiscoveredBrowser(application: browser, profiles: [
        DiscoveredProfile(identifier: identity, displayName: "Work", directoryURL: profile)
      ])
      let secondScan = BrowserCatalog.reconcile(discovered: [noLongerDefault], with: persisted)
      let unbound = try #require(secondScan.targets.first { $0.id == id })
      #expect(unbound.profileDirectoryBinding == nil)
      let launcher = BrowserLauncherTestphysicalProfileLauncher(processRunner: BrowserLauncherTestRecordingProcessRunner())
      #expect(throws: BrowserProfileError.self) {
        try launcher.makePlan(url: url, application: browser, target: unbound)
      }
    }
  }

  @Test func firefoxTransientLaunchPathSelectsExactProfileWithoutUsingPersistedIdentity() throws {
    let launcher = BrowserLauncherTesttestLauncher()
    let profilePath = "/profiles/one.default-release"

    let plan = try launcher.makePlan(
      url: url,
      application: BrowserLauncherTestapplication(family: .firefox),
      target: BrowserLauncherTesttarget(
        family: .firefox,
        profile: "Same Name",
        profileIdentity: FirefoxProfileIdentity.identifier(
          for: URL(fileURLWithPath: profilePath, isDirectory: true)),
        profileLaunchPath: profilePath
      )
    )

    guard case .profileExecutable(_, let arguments, _) = plan.action else {
      Issue.record("Expected executable launch plan")
      return
    }
    #expect(arguments == ["-profile", profilePath, "-new-tab", url.absoluteString])
  }

  @Test func firefoxRejectsOpaqueProfileWhenTransientLaunchPathIsUnavailable() throws {
    let launcher = BrowserLauncherTesttestLauncher()

    #expect(throws: LaunchFailure.self) {
      try launcher.makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .firefox),
        target: BrowserLauncherTesttarget(
          family: .firefox,
          profile: "Same Name",
          profileIdentity: FirefoxProfileIdentity.identifier(
            for: URL(fileURLWithPath: "/profiles/one", isDirectory: true)
          )
        )
      )
    }
  }
}
