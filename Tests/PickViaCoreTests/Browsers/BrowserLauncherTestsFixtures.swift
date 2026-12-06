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

struct ChannelLaunchExpectation: Sendable {
  let bundleIdentifier: String
  let family: BrowserFamily
  let applicationName: String
  let executableRelativePath: String
  let profileLaunchPath: String?
  let normalArguments: [String]
  let profileArguments: [String]
  let privateArguments: [String]
}

struct FailClosedLaunchExpectation: Sendable {
  let bundleIdentifier: String
  let family: BrowserFamily
}

let failClosedLaunchExpectations: [FailClosedLaunchExpectation] = [
  FailClosedLaunchExpectation(bundleIdentifier: "com.operasoftware.Opera", family: .opera),
  FailClosedLaunchExpectation(bundleIdentifier: "company.thebrowser.Browser", family: .arc),
  FailClosedLaunchExpectation(bundleIdentifier: "com.kagi.kagimacOS", family: .orion),
]

let newChannelLaunchExpectations: [ChannelLaunchExpectation] = [
  BrowserLauncherTestchromiumChannelLaunch(
    "com.google.Chrome.dev", "Google Chrome Dev", "--incognito"),
  BrowserLauncherTestchromiumChannelLaunch(
    "com.google.Chrome.canary", "Google Chrome Canary", "--incognito"),
  BrowserLauncherTestchromiumChannelLaunch("net.imput.helium", "Helium", "--incognito"),
  BrowserLauncherTestchromiumChannelLaunch(
    "com.microsoft.edgemac.Beta", "Microsoft Edge Beta", "--inprivate"),
  BrowserLauncherTestchromiumChannelLaunch(
    "com.microsoft.edgemac.Dev", "Microsoft Edge Dev", "--inprivate"),
  BrowserLauncherTestchromiumChannelLaunch(
    "com.microsoft.edgemac.Canary", "Microsoft Edge Canary", "--inprivate"),
  BrowserLauncherTestchromiumChannelLaunch(
    "com.brave.Browser.beta", "Brave Browser Beta", "--incognito"),
  BrowserLauncherTestchromiumChannelLaunch(
    "com.brave.Browser.nightly", "Brave Browser Nightly", "--incognito"),
  BrowserLauncherTestchromiumChannelLaunch("com.brave.Browser.origin", "Brave Origin", "--incognito"),
  BrowserLauncherTestchromiumChannelLaunch("com.brave.Browser.origin.beta", "Brave Origin Beta", "--incognito"),
  BrowserLauncherTestchromiumChannelLaunch("com.brave.Browser.origin.nightly", "Brave Origin Nightly", "--incognito"),
  BrowserLauncherTestchromiumChannelLaunch("ai.perplexity.comet", "Comet", "--incognito"),
  BrowserLauncherTestchromiumChannelLaunch(
    "com.vivaldi.Vivaldi.snapshot", "Vivaldi Snapshot", "--incognito"),
  BrowserLauncherTestfirefoxChannelLaunch(
    "org.mozilla.firefoxdeveloperedition", "Firefox Developer Edition"),
  BrowserLauncherTestfirefoxChannelLaunch("org.mozilla.nightly", "Firefox Nightly"),
  BrowserLauncherTestfirefoxChannelLaunch("app.zen-browser.zen", "Zen", executableName: "zen"),
]

func BrowserLauncherTestchromiumChannelLaunch(
  _ bundleIdentifier: String,
  _ applicationName: String,
  _ privateArgument: String
) -> ChannelLaunchExpectation {
  ChannelLaunchExpectation(
    bundleIdentifier: bundleIdentifier,
    family: .chromium,
    applicationName: applicationName,
    executableRelativePath: "Contents/MacOS/\(applicationName)",
    profileLaunchPath: "/profiles/PickVia E2E",
    normalArguments: ["https://example.com"],
    profileArguments: ["--user-data-dir=/profiles", "--profile-directory=PickVia E2E", "https://example.com"],
    privateArguments: [privateArgument, "https://example.com"]
  )
}

func BrowserLauncherTestfirefoxChannelLaunch(
  _ bundleIdentifier: String,
  _ applicationName: String,
  executableName: String = "firefox"
) -> ChannelLaunchExpectation {
  let profilePath = "/profiles/PickVia E2E"
  return ChannelLaunchExpectation(
    bundleIdentifier: bundleIdentifier,
    family: .firefox,
    applicationName: applicationName,
    executableRelativePath: "Contents/MacOS/\(executableName)",
    profileLaunchPath: profilePath,
    normalArguments: ["-new-tab", "https://example.com"],
    profileArguments: ["-profile", profilePath, "-new-tab", "https://example.com"],
    privateArguments: ["-private-window", "https://example.com"]
  )
}

enum DuckDuckGoProfileField: CaseIterable, Sendable {
  case identifier
  case displayName
  case identity
  case launchPath
}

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
  opensInNewWindow: Bool = false,
  profileDirectoryBinding: String? = nil,
  hasProfileDirectoryBinding: Bool = true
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
    opensInNewWindow: opensInNewWindow,
    profileDirectoryBinding: hasProfileDirectoryBinding ? (
      profileDirectoryBinding ?? profileLaunchPath.map(BrowserLauncherTesttestProfileDirectoryBinding)
    ) : nil
  )
}

func BrowserLauncherTestduckDuckGoTarget(
  profileField: DuckDuckGoProfileField? = nil,
  mode: BrowserMode = .normal
) -> RouteTarget {
  RouteTarget(
    id: BrowserCatalog.targetID(
      bundleIdentifier: DuckDuckGoBuildCompatibilityChecker.bundleIdentifier,
      profileIdentifier: nil,
      mode: mode
    ),
    browserID: DuckDuckGoBuildCompatibilityChecker.bundleIdentifier,
    label: "DuckDuckGo",
    profileIdentifier: profileField == .identifier ? "Profile 1" : nil,
    profileDisplayName: profileField == .displayName ? "Profile 1" : nil,
    profileIdentity: profileField == .identity ? "profile-identity" : nil,
    profileLaunchPath: profileField == .launchPath ? "/profiles/one" : nil,
    mode: mode,
    isEnabled: true,
    sortOrder: 0,
    origin: .detected,
    availability: .available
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
    trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
      "com.apple.Safari": applicationURL,
      "com.google.Chrome": applicationURL,
      "org.mozilla.firefox": applicationURL,
      "org.mozilla.firefoxdeveloperedition": applicationURL,
    ]),
    processRunner: BrowserLauncherTestRecordingProcessRunner(),
    workspace: BrowserLauncherTestRecordingWorkspace(),
    executableValidator: BrowserLauncherTestStubExecutableValidator(isExecutable: true),
    duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter(),
      profileLaunchValidator: BrowserLauncherTestStubProfileLaunchValidator()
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

func BrowserLauncherTestlauncher(
  descriptor: BrowserDescriptor,
  executableValidator: any ExecutableValidating = BrowserLauncherTestStubExecutableValidator(isExecutable: true)
) -> BrowserLauncher {
  BrowserLauncher(
    trustedApplicationResolver: BrowserLauncherTestStubTrustedApplicationResolver(urls: [
      descriptor.bundleIdentifier: applicationURL
    ]),
    processRunner: BrowserLauncherTestRecordingProcessRunner(),
    workspace: BrowserLauncherTestRecordingWorkspace(),
    executableValidator: executableValidator,
    duckDuckGoRouter: BrowserLauncherTestRecordingDuckDuckGoRouter(),
    profileLaunchValidator: BrowserLauncherTestStubProfileLaunchValidator(),
    descriptors: [descriptor]
  )
}

func BrowserLauncherTestcapabilityDescriptor(
  _ policy: BrowserRouteCapabilityPolicy
) -> BrowserDescriptor {
  BrowserDescriptor(
    bundleIdentifier: "com.example.capability-browser",
    family: .chromium,
    displayName: "Capability Browser",
    profileStrategy: .chromium(root: "unused"),
    launchStrategy: .chromium(
      executableRelativePath: "Contents/MacOS/Capability Browser",
      profileArgument: "--profile="
    ),
    privateStrategy: .argument("--private"),
    routeCapabilityPolicy: policy
  )
}

struct BrowserLauncherTestStubProfileLaunchValidator: BrowserProfileLaunchPathValidating {
  func chromiumValidation(
    root: URL,
    profile: URL,
    marker: URL
  ) -> BrowserProfileLaunchValidation? {
    BrowserLauncherTesttestProfileValidation(profile: profile)
  }

  func firefoxValidation(profile: URL) -> BrowserProfileLaunchValidation? {
    BrowserLauncherTesttestProfileValidation(profile: profile)
  }

  func isCurrent(_ validation: BrowserProfileLaunchValidation) -> Bool {
    true
  }
}

func BrowserLauncherTesttestProfileDirectoryBinding(path: String) -> String {
  BrowserProfileDirectoryIdentity.identifier(forProfilePath: path)
    ?? BrowserProfileDirectoryIdentity.identifier(path: path, device: 1, inode: 1)
}

func BrowserLauncherTesttestProfileValidation(profile: URL) -> BrowserProfileLaunchValidation {
  FoundationBrowserProfileLaunchPathValidator().firefoxValidation(profile: profile)
    ?? BrowserProfileLaunchValidation(entries: [.init(
      url: profile, kind: .directory, device: 1, inode: 1, owner: 0, mode: 0o700, size: 0,
      modificationSeconds: 0, modificationNanoseconds: 0, changeSeconds: 0, changeNanoseconds: 0)])
}

final class BrowserLauncherTestProfileLeaseProbe: ProfileRootAccessProviding,
  BrowserProfileLaunchPathValidating, @unchecked Sendable
{
  private var root: URL
  private let lock = NSLock()
  private let validator = FoundationBrowserProfileLaunchPathValidator()
  private var active = false

  init(root: URL) { self.root = root }

  var isOpen: Bool { lock.withLock { active } }

  func replaceRoot(with url: URL) {
    lock.withLock { root = url }
  }

  func beginAccess(for bundleIdentifier: String) -> ProfileRootAccess {
    let scopedRoot = lock.withLock {
      active = true
      return root
    }
    return .granted(
      ProfileRootLease(root: scopedRoot) {
        self.lock.withLock { self.active = false }
      },
      provenance: .persistentBookmark
    )
  }

  func chromiumValidation(root: URL, profile: URL, marker: URL) -> BrowserProfileLaunchValidation? {
    nil
  }

  func firefoxValidation(profile: URL) -> BrowserProfileLaunchValidation? {
    isOpen ? validator.firefoxValidation(profile: profile) : nil
  }

  func isCurrent(_ validation: BrowserProfileLaunchValidation) -> Bool {
    isOpen && validator.isCurrent(validation)
  }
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
