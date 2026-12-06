import AppKit
import Foundation
import Testing
import os

@testable import PickViaCore

extension BrowserLauncherTests {
  @Test func duckDuckGoActionableErrorsSurviveTheLauncherBoundary() async {
    let appURL = URL(fileURLWithPath: "/Applications/DuckDuckGo.app")
    let launcher = BrowserLauncherTestduckDuckGoLauncher(
      router: BrowserLauncherTestRecordingDuckDuckGoRouter(routingError: .automationRequired))
    await #expect(throws: DuckDuckGoRoutingError.automationRequired) {
      try await launcher.execute(
        .duckDuckGo(
          application: appURL,
          url: URL(string: "https://example.com")!, mode: .private))
    }
  }

  @Test(arguments: ProfileEvidenceField.allCases)
  func duckDuckGoRejectsProfileEvidenceForIncompatibleProfileStrategy(
    field: ProfileEvidenceField
  ) {
    let descriptor = BrowserDescriptor(
      bundleIdentifier: DuckDuckGoBuildCompatibilityChecker.bundleIdentifier,
      family: .duckDuckGo,
      displayName: "DuckDuckGo",
      profileStrategy: .firefox(root: "unused"),
      launchStrategy: .duckDuckGo,
      privateStrategy: .duckDuckGoFire,
      routeCapabilityPolicy: BrowserRouteCapabilityPolicy(
        normal: .executable,
        browserPrivate: true,
        profile: false,
        profilePrivate: false
      )
    )

    #expect(throws: LaunchFailure.self) {
      try BrowserLauncherTestlauncher(descriptor: descriptor).makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .duckDuckGo, executable: nil),
        target: BrowserLauncherTestprofileEvidenceTarget(browserID: descriptor.bundleIdentifier, field: field)
      )
    }
  }

  @Test func duckDuckGoPlansPreserveNormalAndFireModes() throws {
    let launcher = BrowserLauncherTestduckDuckGoLauncher(router: BrowserLauncherTestRecordingDuckDuckGoRouter())

    for mode in [BrowserMode.normal, .private] {
      let plan = try launcher.makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .duckDuckGo, executable: nil),
        target: BrowserLauncherTestduckDuckGoTarget(mode: mode)
      )

      #expect(
        plan.action
          == .duckDuckGo(
            application: applicationURL,
            url: url,
            mode: mode
          )
      )
    }
  }

  @Test(arguments: DuckDuckGoProfileField.allCases)
  func duckDuckGoRejectsEveryProfileBearingTarget(field: DuckDuckGoProfileField) {
    #expect(throws: LaunchFailure.self) {
      try BrowserLauncherTestduckDuckGoLauncher(router: BrowserLauncherTestRecordingDuckDuckGoRouter()).makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .duckDuckGo, executable: nil),
        target: BrowserLauncherTestduckDuckGoTarget(profileField: field)
      )
    }
  }

  @Test func executeForwardsDuckDuckGoPlanToInjectedRouter() async throws {
    let router = BrowserLauncherTestRecordingDuckDuckGoRouter(processIdentifier: 6_001)
    let launcher = BrowserLauncherTestduckDuckGoLauncher(router: router)

    let observation = try await launcher.execute(
      .duckDuckGo(
        application: applicationURL,
        url: url,
        mode: .private
      )
    )

    #expect(
      await router.invocations == [
        .init(
          url: url,
          applicationURL: applicationURL,
          mode: .private
        )
      ]
    )
    #expect(
      observation
        == BrowserLaunchObservation(processIdentifier: 6_001, mechanism: .duckDuckGo)
    )
  }

  @Test func duckDuckGoRouterErrorBecomesSafeLaunchFailure() async {
    let launcher = BrowserLauncherTestduckDuckGoLauncher(
      router: BrowserLauncherTestRecordingDuckDuckGoRouter(errorCode: -1)
    )

    do {
      try await launcher.execute(
        .duckDuckGo(
          application: applicationURL,
          url: url,
          mode: .private
        )
      )
      Issue.record("Expected execution failure")
    } catch let failure as LaunchFailure {
      #expect(failure.message == "Could not open the selected browser target.")
      #expect(!failure.message.contains(url.absoluteString))
    } catch {
      Issue.record("Expected LaunchFailure, got \(type(of: error))")
    }
  }

}
