import AppKit
import Foundation
import Testing
import os

@testable import PickViaCore

let applicationURL = URL(fileURLWithPath: "/Applications/Browser.app", isDirectory: true)
let executableURL = applicationURL.appending(path: "Contents/MacOS/Browser")

func BrowserLauncherTestwithChromiumProfileRoot(
  includeLocalState: Bool = true,
  _ body: (URL, URL) throws -> Void
) throws {
  let fileManager = FileManager.default
  let root = URL(
    fileURLWithPath: "/private/tmp/PickViaChromiumProfileTests-\(UUID().uuidString)",
    isDirectory: true
  )
  defer { try? fileManager.removeItem(at: root) }
  let profile = root.appending(path: "PickVia E2E", directoryHint: .isDirectory)
  try fileManager.createDirectory(at: profile, withIntermediateDirectories: true)
  if includeLocalState {
    try Data("{}".utf8).write(to: root.appending(path: "Local State"))
  }
  try body(root, profile)
}

func BrowserLauncherTestwithChromiumProfileRootAsync(
  _ body: (URL, URL) async throws -> Void
) async throws {
  let fileManager = FileManager.default
  let root = URL(
    fileURLWithPath: "/private/tmp/PickViaChromiumProfileTests-\(UUID().uuidString)",
    isDirectory: true
  )
  defer { try? fileManager.removeItem(at: root) }
  let profile = root.appending(path: "PickVia E2E", directoryHint: .isDirectory)
  try fileManager.createDirectory(at: profile, withIntermediateDirectories: true)
  try Data("{}".utf8).write(to: root.appending(path: "Local State"))
  try await body(root, profile)
}

func BrowserLauncherTestwithFirefoxProfile(
  _ body: (URL) async throws -> Void
) async throws {
  let fileManager = FileManager.default
  let root = URL(
    fileURLWithPath: "/private/tmp/PickViaFirefoxProfileTests-\(UUID().uuidString)",
    isDirectory: true
  )
  defer { try? fileManager.removeItem(at: root) }
  let profile = root.appending(path: "PickVia E2E", directoryHint: .isDirectory)
  try fileManager.createDirectory(at: profile, withIntermediateDirectories: true)
  try await body(profile)
}

func BrowserLauncherTestphysicalProfileLauncher(
  processRunner: any ProcessRunning
) -> BrowserLauncher {
  BrowserLauncher(
    trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
      "com.google.Chrome": applicationURL,
      "org.mozilla.firefox": applicationURL,
    ]),
    processRunner: processRunner,
    workspace: BrowserLauncherTestRecordingWorkspace(),
    executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
    duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
  )
}

struct WorkspaceBrowser: Sendable {
  let bundleIdentifier: String
  let family: BrowserFamily
}

let workspaceOnlyBrowsers: [WorkspaceBrowser] = [
  WorkspaceBrowser(bundleIdentifier: "com.apple.SafariTechnologyPreview", family: .safari),
  WorkspaceBrowser(bundleIdentifier: "com.operasoftware.Opera", family: .opera),
  WorkspaceBrowser(bundleIdentifier: "company.thebrowser.Browser", family: .arc),
  WorkspaceBrowser(bundleIdentifier: "com.kagi.kagimacOS", family: .orion),
]

enum ProfileEvidenceField: CaseIterable, Sendable {
  case identifier
  case displayName
  case identity
  case launchPath
}

enum EmptyIdentifierCompanion: CaseIterable, Sendable {
  case none
  case displayName
  case identity
  case launchPath
}

func BrowserLauncherTestapplication(
  family: BrowserFamily,
  bundleIdentifier: String? = nil,
  installationURL: URL = applicationURL,
  executable: URL? = executableURL,
  isAvailable: Bool = true
) -> RoutedApplication {
  let bundleIdentifier = bundleIdentifier ?? BrowserLauncherTestbundleID(for: family)
  return RoutedApplication(
    id: bundleIdentifier,
    family: family,
    displayName: "Browser",
    bundleIdentifier: bundleIdentifier,
    applicationURL: installationURL,
    executableURL: executable,
    isAvailable: isAvailable
  )
}

func BrowserLauncherTesttarget(
  id: RouteTarget.ID? = nil,
  family: BrowserFamily? = nil,
  browserID: RoutedApplication.ID? = nil,
  profile: String?,
  profileIdentity: String? = nil,
  profileLaunchPath: String? = nil,
  mode: BrowserMode = .normal,
  availability: TargetAvailability = .available,
  origin: TargetOrigin = .detected,
  opensInNewWindow: Bool = false
) -> RouteTarget {
  let browserID = browserID ?? BrowserLauncherTestbundleID(for: family ?? .chromium)
  return RouteTarget(
    id: id ?? "target-\(profile ?? "default")-\(mode.rawValue)",
    browserID: browserID,
    label: "Target",
    profileIdentifier: profile,
    profileDisplayName: profile,
    profileIdentity: profileIdentity,
    profileLaunchPath: profileLaunchPath,
    mode: mode,
    isEnabled: true,
    sortOrder: 0,
    origin: origin,
    availability: availability,
    opensInNewWindow: opensInNewWindow
  )
}

func BrowserLauncherTestprofileEvidenceTarget(
  browserID: RoutedApplication.ID,
  field: ProfileEvidenceField
) -> RouteTarget {
  RouteTarget(
    id: "profile-evidence-\(field)",
    browserID: browserID,
    label: "Profile Evidence",
    profileIdentifier: field == .identifier ? "Profile 1" : nil,
    profileDisplayName: field == .displayName ? "Profile 1" : nil,
    profileIdentity: field == .identity ? "profile-identity" : nil,
    profileLaunchPath: field == .launchPath ? "/profiles/one" : nil,
    mode: .normal,
    isEnabled: true,
    sortOrder: 0,
    origin: .detected,
    availability: .available
  )
}

func BrowserLauncherTestemptyIdentifierTarget(companion: EmptyIdentifierCompanion) -> RouteTarget {
  RouteTarget(
    id: "empty-identifier-\(companion)",
    browserID: "com.google.Chrome",
    label: "Empty Identifier",
    profileIdentifier: "",
    profileDisplayName: companion == .displayName ? "Profile 1" : nil,
    profileIdentity: companion == .identity ? "profile-identity" : nil,
    profileLaunchPath: companion == .launchPath ? "/profiles/one" : nil,
    mode: .normal,
    isEnabled: true,
    sortOrder: 0,
    origin: .detected,
    availability: .available
  )
}

func BrowserLauncherTestbundleID(for family: BrowserFamily) -> String {
  switch family {
  case .safari: "com.apple.Safari"
  case .duckDuckGo: DuckDuckGoBuildCompatibilityChecker.bundleIdentifier
  case .chromium: "com.google.Chrome"
  case .firefox: "org.mozilla.firefox"
  case .opera: "com.operasoftware.Opera"
  case .arc: "company.thebrowser.Browser"
  case .orion: "com.kagi.kagimacOS"
  }
}

func BrowserLauncherTesttestLauncher() -> BrowserLauncher {
  BrowserLauncher(
    trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(
      urls: Dictionary(uniqueKeysWithValues: BrowserDescriptor.supported.map { ($0.bundleIdentifier, applicationURL) })),
    processRunner: BrowserLauncherTestRecordingProcessRunner(),
    workspace: BrowserLauncherTestRecordingWorkspace(),
    executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
    duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter()
  )
}

func BrowserLauncherTestduckDuckGoLauncher(
  router: any DuckDuckGoRouting
) -> BrowserLauncher {
  BrowserLauncher(
    trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
      DuckDuckGoBuildCompatibilityChecker.bundleIdentifier: applicationURL
    ]),
    processRunner: BrowserLauncherTestRecordingProcessRunner(),
    workspace: BrowserLauncherTestRecordingWorkspace(),
    executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
    duckDuckGoRouter: router
  )
}

actor BrowserLauncherTestRecordingDuckDuckGoRouter: DuckDuckGoRouting {
  struct Invocation: Equatable, Sendable {
    let url: URL
    let applicationURL: URL
    let mode: BrowserMode
  }

  private(set) var invocations: [Invocation] = []
  let processIdentifier: Int32
  let errorCode: Int?
  let routingError: DuckDuckGoRoutingError?

  init(
    processIdentifier: Int32 = 6_001,
    errorCode: Int? = nil,
    routingError: DuckDuckGoRoutingError? = nil
  ) {
    self.processIdentifier = processIdentifier
    self.errorCode = errorCode
    self.routingError = routingError
  }

  func open(
    url: URL,
    applicationURL: URL,
    mode: BrowserMode
  ) async throws -> Int32 {
    invocations.append(
      .init(url: url, applicationURL: applicationURL, mode: mode)
    )
    if let errorCode {
      throw NSError(domain: NSCocoaErrorDomain, code: errorCode)
    }
    if let routingError { throw routingError }
    return processIdentifier
  }
}

struct BrowserLauncherTestStubTrustedApplicationResolver: ApplicationLocating {
  let urls: [String: URL]

  func applicationURL(forBundleIdentifier bundleIdentifier: String) -> URL? {
    urls[bundleIdentifier]
  }

  func matchesBrowserInstallation(at application: URL, bundleIdentifier: String) -> Bool {
    urls[bundleIdentifier]?.standardizedFileURL.resolvingSymlinksInPath().path == application.path
  }
}

struct BrowserLauncherTestInstalledBundleFixtureLocator: ApplicationLocating {
  let id: String
  let path: URL

  func applicationURL(forBundleIdentifier bundleIdentifier: String) -> URL? {
    bundleIdentifier == id ? path : nil
  }
}

enum ExecutionKind: Sendable {
  case process
  case workspace
}

enum LaunchAdapterKind: CaseIterable, Sendable {
  case process
  case workspace
  case duckDuckGo
}

enum AvailabilityKind: Sendable {
  case application
  case target
}

final class BrowserLauncherTestRecordingProcessRunner: ProcessRunning, @unchecked Sendable {
  struct Invocation: Equatable {
    let application: URL
    let arguments: [String]
  }

  private(set) var invocations: [Invocation] = []
  private let processIdentifier: Int32
  private let error: (any Error)?

  init(processIdentifier: Int32 = 4_001, error: (any Error)? = nil) {
    self.processIdentifier = processIdentifier
    self.error = error
  }

  private(set) var launchedApplications: [URL] = []

  func runBrowser(at application: URL, executable: URL, arguments: [String]) async throws -> Int32 {
    launchedApplications.append(application)
    return try run(executable: executable, arguments: arguments)
  }

  func run(
    executable application: URL,
    arguments: [String]
  ) throws -> Int32 {
    invocations.append(.init(application: application, arguments: arguments))
    if let error { throw error }
    return processIdentifier
  }
}

final class BrowserLauncherTestRecordingWorkspace: WorkspaceOpening, @unchecked Sendable {
  struct Invocation: Equatable {
    let application: URL
    let url: URL
  }

  private(set) var invocations: [Invocation] = []
  private let processIdentifier: Int32
  private let error: (any Error)?

  init(processIdentifier: Int32 = 5_001, error: (any Error)? = nil) {
    self.processIdentifier = processIdentifier
    self.error = error
  }

  func open(
    _ url: URL,
    withApplicationAt application: URL
  ) async throws -> Int32 {
    invocations.append(.init(application: application, url: url))
    if let error { throw error }
    return processIdentifier
  }
}

final class BrowserLauncherTestRecordingWorkspaceApplicationOpener:
  WorkspaceApplicationOpening, @unchecked Sendable
{
  private let lock = NSLock()
  private let application: WorkspaceApplicationSnapshot?
  private(set) var allowsRunningApplicationSubstitution: [Bool] = []
  private(set) var activates: [Bool] = []
  private(set) var createsNewInstances: [Bool] = []
  private(set) var receivedURLs: [[URL]] = []

  init(application: WorkspaceApplicationSnapshot?) {
    self.application = application
  }

  func open(
    _ urls: [URL],
    withApplicationAt applicationURL: URL,
    configuration: NSWorkspace.OpenConfiguration,
    completionHandler:
      @escaping @Sendable (
        WorkspaceApplicationSnapshot?, (any Error)?
      ) -> Void
  ) {
    lock.withLock {
      activates.append(configuration.activates)
      createsNewInstances.append(configuration.createsNewApplicationInstance)
      receivedURLs.append(urls)
      allowsRunningApplicationSubstitution.append(
        configuration.allowsRunningApplicationSubstitution
      )
    }
    completionHandler(application, nil)
  }
}

final class BrowserLauncherTestStubExecutableValidator: ExecutableValidating, @unchecked Sendable {
  private let isExecutable: Bool
  private(set) var requestedURLs: [URL] = []

  init(isExecutable: Bool) {
    self.isExecutable = isExecutable
  }

  func isExecutableFile(at url: URL) -> Bool {
    requestedURLs.append(url)
    return isExecutable
  }
}
