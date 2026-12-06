import Foundation

public struct RouteLauncher: RouteLaunching, Sendable {
  let browserLauncher: BrowserLauncher
  let mailLauncher: MailLauncher
  let fileLauncher: FileLauncher

  public init(browserLauncher: BrowserLauncher = BrowserLauncher(), mailLauncher: MailLauncher = MailLauncher(),
    fileLauncher: FileLauncher = FileLauncher()) {
    self.browserLauncher = browserLauncher
    self.mailLauncher = mailLauncher
    self.fileLauncher = fileLauncher
  }

  public func launch(url: URL, application: RoutedApplication, target: RouteTarget,
    discoveredChromiumProfile: RouteTarget?) async throws -> BrowserLaunchObservation? {
    switch target.capability {
    case .browser:
      return try await browserLauncher.launch(url: url, application: application, target: target,
        discoveredChromiumProfile: discoveredChromiumProfile)
    case .mail:
      return try await mailLauncher.launchObservingReceiver(url: url, application: application, target: target)
    case .file:
      return try await fileLauncher.launch(url: url, application: application, target: target)
    case .webmail:
      throw LaunchFailure(message: "The browser for this webmail target is unavailable.")
    }
  }
}
