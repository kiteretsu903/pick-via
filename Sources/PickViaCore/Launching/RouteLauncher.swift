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

  public func hasActiveDuckDuckGoManagedSessions() async -> Bool {
    await browserLauncher.hasActiveDuckDuckGoManagedSessions()
  }

  public func launch(url: URL, application: RoutedApplication, target: RouteTarget,
    discoveredChromiumProfile: RouteTarget?) async throws {
    switch target.capability {
    case .browser:
      try await browserLauncher.launch(url: url, application: application, target: target,
        discoveredChromiumProfile: discoveredChromiumProfile)
    case .mail:
      try await mailLauncher.launch(url: url, application: application, target: target)
    case .file:
      try await fileLauncher.launch(url: url, application: application, target: target)
    case .webmail:
      throw LaunchFailure(message: "The browser for this webmail target is unavailable.")
    }
  }
}
