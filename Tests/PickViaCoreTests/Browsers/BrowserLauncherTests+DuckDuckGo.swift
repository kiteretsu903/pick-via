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

  @Test func duckDuckGoPlansPreserveNormalAndFireModes() throws {
    let launcher = BrowserLauncherTestduckDuckGoLauncher(router: BrowserLauncherTestRecordingDuckDuckGoRouter())

    for mode in [BrowserMode.normal, .private] {
      let plan = try launcher.makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .duckDuckGo, executable: nil),
        target: BrowserLauncherTesttarget(family: .duckDuckGo, profile: nil, mode: mode)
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

  @Test(arguments: ProfileEvidenceField.allCases)
  func duckDuckGoRejectsEveryProfileBearingTarget(field: ProfileEvidenceField) {
    #expect(throws: LaunchFailure.self) {
      try BrowserLauncherTestduckDuckGoLauncher(router: BrowserLauncherTestRecordingDuckDuckGoRouter()).makePlan(
        url: url,
        application: BrowserLauncherTestapplication(family: .duckDuckGo, executable: nil),
        target: BrowserLauncherTestprofileEvidenceTarget(browserID: DuckDuckGoBuildCompatibilityChecker.bundleIdentifier, field: field)
      )
    }
  }

  @Test func executeForwardsDuckDuckGoPlanToInjectedRouter() async throws {
    let router = BrowserLauncherTestRecordingDuckDuckGoRouter(processIdentifier: 6_001)
    let launcher = BrowserLauncherTestduckDuckGoLauncher(router: router)

    try await launcher.execute(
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
