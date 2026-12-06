import Foundation

public enum MailLaunchPlan: Equatable, Sendable {
  case workspace(application: URL, url: URL)
}

public struct MailLauncher: Sendable {
  private static let launchFailure = LaunchFailure(message: "Could not open the selected mail app.")
  private let trustedApplicationResolver: any ApplicationLocating
  private let workspace: any WorkspaceOpening
  private let pickViaBundleIdentifier: String

  public init(trustedApplicationResolver: any ApplicationLocating = WorkspaceApplicationLocator(),
    workspace: any WorkspaceOpening = SystemWorkspace(), pickViaBundleIdentifier: String = Bundle.main.bundleIdentifier ?? "") {
    self.trustedApplicationResolver = trustedApplicationResolver
    self.workspace = workspace
    self.pickViaBundleIdentifier = pickViaBundleIdentifier
  }

  public func makePlan(url: URL, application: RoutedApplication, target: RouteTarget) throws -> MailLaunchPlan {
    guard (try? URLValidator.validate(url))?.kind == .mail, case .mail = target.capability,
      application.id == target.applicationID, application.isAvailable(for: .mail),
      target.availability == .available, target.isEnabled,
      application.bundleIdentifier != pickViaBundleIdentifier,
      let location = trustedApplicationResolver.applicationURL(forBundleIdentifier: application.bundleIdentifier)
    else { throw Self.launchFailure }
    return .workspace(application: location, url: url)
  }

  public func execute(_ plan: MailLaunchPlan) async throws {
    _ = try await dispatch(plan)
  }

  private func dispatch(_ plan: MailLaunchPlan) async throws -> BrowserLaunchObservation? {
    do {
      switch plan {
      case .workspace(let application, let url):
        let pid = try await workspace.open(url, withApplicationAt: application)
        return BrowserLaunchObservation(processIdentifier: pid, mechanism: .workspace)
      }
    } catch BrowserLaunchObservationError.workspaceCompletionDidNotReturnExactApplication {
      throw BrowserLauncher.unverifiedDelivery
    } catch { throw Self.launchFailure }
  }

  public func launch(url: URL, application: RoutedApplication, target: RouteTarget) async throws {
    _ = try await launchObservingReceiver(url: url, application: application, target: target)
  }

  func launchObservingReceiver(url: URL, application: RoutedApplication, target: RouteTarget) async throws
    -> BrowserLaunchObservation? {
    try await dispatch(makePlan(url: url, application: application, target: target))
  }
}
