import AppKit
import Darwin
import Foundation

func requirePhysicalBrowserPath(_ url: URL) throws {
  guard url.isFileURL else { throw BrowserLauncher.selectedInstallationChanged }
  let resolvedPath = url.standardizedFileURL.resolvingSymlinksInPath().path
  guard resolvedPath == url.path else { throw BrowserLauncher.selectedInstallationChanged }
}

package func installedBrowserBundleIdentifier(at application: URL) -> String? {
  guard let data = try? Data(contentsOf: application.appending(path: "Contents/Info.plist")),
    let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
  else { return nil }
  return info["CFBundleIdentifier"] as? String
}

package func requireBrowserInstallation(at application: URL, bundleIdentifier: String) throws {
  try requirePhysicalBrowserPath(application)
  guard installedBrowserBundleIdentifier(at: application) == bundleIdentifier
  else { throw BrowserLauncher.selectedInstallationChanged }
}

public struct PlannedBrowserLaunch: Equatable, Sendable {
  public let action: LaunchPlan
  fileprivate let applicationURL: URL
  fileprivate let bundleIdentifier: String
  fileprivate let requiresChromiumPrivateBrowsing: Bool
}

public enum LaunchPlan: Equatable, Sendable {
  case executable(application: URL, arguments: [String])
  case profileExecutable(
    application: URL,
    arguments: [String],
    validation: BrowserProfileLaunchValidation
  )
  case workspace(application: URL, url: URL)
  case duckDuckGo(application: URL, url: URL, mode: BrowserMode)
}

public struct BrowserProfileLaunchValidation: Equatable, Sendable {
  fileprivate let entries: [Entry]
  fileprivate let chromiumReceiver: ChromiumReceiverBinding?

  init() {
    entries = []
    chromiumReceiver = nil
  }

  init(entries: [Entry], chromiumReceiver: ChromiumReceiverBinding? = nil)
  {
    self.entries = entries
    self.chromiumReceiver = chromiumReceiver
  }

  struct Entry: Equatable, Sendable {
    let url: URL
    let kind: Kind
    let device: UInt64
    let inode: UInt64
    let owner: UInt32
    let mode: UInt16
    let size: Int64
    let modificationSeconds: Int64
    let modificationNanoseconds: Int64
    let changeSeconds: Int64
    let changeNanoseconds: Int64
  }

  enum Kind: Equatable, Sendable {
    case directory
    case regularFile
  }

  func profileBinding(at path: String) -> String? {
    entries.first(where: { $0.kind == .directory && $0.url.path == path }).map { entry in
      BrowserProfileDirectoryIdentity.identifier(path: path, device: entry.device, inode: entry.inode)
    }
  }
}

struct ChromiumReceiverBinding: Equatable, Sendable {
  let applicationURL: URL
  let bundleIdentifier: String
  let root: URL
}

enum BrowserProfileError: Error, Equatable {
  case confirmationRequired
  case accessUnavailable
  case unsupportedChromiumPath

  var userMessage: String {
    switch self {
    case .confirmationRequired: "Review this profile in Browser settings before opening it."
    case .accessUnavailable: "Update access for this browser in Profile Access before opening it."
    case .unsupportedChromiumPath:
      "Choose a Chromium profile whose folder and browser data folder have no trailing whitespace."
    }
  }
}

public protocol BrowserProfileLaunchPathValidating: Sendable {
  func chromiumValidation(
    root: URL,
    profile: URL,
    marker: URL
  ) -> BrowserProfileLaunchValidation?
  func firefoxValidation(profile: URL) -> BrowserProfileLaunchValidation?
  func isCurrent(_ validation: BrowserProfileLaunchValidation) -> Bool
}

public struct FoundationBrowserProfileLaunchPathValidator:
  BrowserProfileLaunchPathValidating, Sendable
{
  public init() {}

  public func chromiumValidation(
    root: URL,
    profile: URL,
    marker: URL
  ) -> BrowserProfileLaunchValidation? {
    guard Self.capture(marker, kind: .regularFile) != nil else { return nil }
    return validation(for: [(root, .directory), (profile, .directory)])
  }

  public func firefoxValidation(profile: URL) -> BrowserProfileLaunchValidation? {
    validation(for: [(profile, .directory)])
  }

  public func isCurrent(_ validation: BrowserProfileLaunchValidation) -> Bool {
    !validation.entries.isEmpty
      && validation.entries.allSatisfy { entry in
        Self.capture(entry.url, kind: entry.kind) == entry
      }
  }

  private func validation(
    for entries: [(URL, BrowserProfileLaunchValidation.Kind)]
  ) -> BrowserProfileLaunchValidation? {
    let captured = entries.compactMap { Self.capture($0.0, kind: $0.1) }
    guard captured.count == entries.count else { return nil }
    return BrowserProfileLaunchValidation(entries: captured)
  }

  private static func capture(
    _ url: URL,
    kind: BrowserProfileLaunchValidation.Kind
  ) -> BrowserProfileLaunchValidation.Entry? {
    let candidate = url
    guard
      candidate.isFileURL,
      (candidate.path as NSString).isAbsolutePath,
      resolvedPath(candidate) == candidate.path
    else { return nil }
    var metadata = stat()
    guard candidate.path.withCString({ lstat($0, &metadata) }) == 0 else { return nil }
    let expectedType: mode_t = kind == .directory ? mode_t(S_IFDIR) : mode_t(S_IFREG)
    guard metadata.st_mode & mode_t(S_IFMT) == expectedType else { return nil }
    return BrowserProfileLaunchValidation.Entry(
      url: candidate,
      kind: kind,
      device: UInt64(bitPattern: Int64(metadata.st_dev)),
      inode: UInt64(metadata.st_ino),
      owner: metadata.st_uid,
      mode: UInt16(metadata.st_mode & 0o7777),
      size: kind == .regularFile ? Int64(metadata.st_size) : 0,
      modificationSeconds: kind == .regularFile ? Int64(metadata.st_mtimespec.tv_sec) : 0,
      modificationNanoseconds: kind == .regularFile ? Int64(metadata.st_mtimespec.tv_nsec) : 0,
      changeSeconds: kind == .regularFile ? Int64(metadata.st_ctimespec.tv_sec) : 0,
      changeNanoseconds: kind == .regularFile ? Int64(metadata.st_ctimespec.tv_nsec) : 0
    )
  }

  private static func resolvedPath(_ url: URL) -> String? {
    url.withUnsafeFileSystemRepresentation { path -> String? in
      guard let path, let resolved = realpath(path, nil) else { return nil }
      defer { free(resolved) }
      return String(cString: resolved)
    }
  }
}

public protocol ProcessRunning: Sendable {
  @discardableResult
  func run(
    executable application: URL,
    arguments: [String]
  ) throws -> Int32
}

public protocol WorkspaceOpening: Sendable {
  @discardableResult
  func open(_ url: URL, withApplicationAt application: URL) async throws -> Int32
  func openBrowserURL(_ url: URL, at application: URL, bundleIdentifier: String) async throws -> Int32

}

extension WorkspaceOpening {
  public func openBrowserURL(_ url: URL, at application: URL, bundleIdentifier: String) async throws -> Int32 {
    try requireBrowserInstallation(at: application, bundleIdentifier: bundleIdentifier)
    return try await open(url, withApplicationAt: application)
  }

}

public protocol ExecutableValidating: Sendable {
  func isExecutableFile(at url: URL) -> Bool
}

#if PICKVIA_E2E_AUTOMATION
  public struct BrowserLaunchProvenanceContext: Equatable, Sendable {
    public let sessionNonce: String
    public let requestNonce: String
    public let targetID: String
    public let expectedBundleIdentifier: String
    public let mode: BrowserMode

    public init(
      sessionNonce: String,
      requestNonce: String,
      targetID: String,
      expectedBundleIdentifier: String,
      mode: BrowserMode
    ) {
      self.sessionNonce = sessionNonce
      self.requestNonce = requestNonce
      self.targetID = targetID
      self.expectedBundleIdentifier = expectedBundleIdentifier
      self.mode = mode
    }
  }

  public enum BrowserLaunchProvenanceEvent: Equatable, Sendable {
    case observed(BrowserLaunchObservation)
    case launchUnproven(BrowserLaunchMechanism)
    case launchError(BrowserLaunchMechanism)
  }

  public protocol BrowserLaunchProvenanceSinking: Sendable {
    @discardableResult
    func record(
      _ event: BrowserLaunchProvenanceEvent,
      context: BrowserLaunchProvenanceContext
    ) -> Bool
  }
#endif

public struct FoundationExecutableValidator: ExecutableValidating {
  public init() {}

  public func isExecutableFile(at url: URL) -> Bool {
    FileManager.default.isExecutableFile(atPath: url.path)
  }
}

public struct SystemProcessRunner: ProcessRunning {
  public init() {}

  @discardableResult
  public func run(
    executable application: URL,
    arguments: [String]
  ) throws -> Int32 {
    let process = Process()
    process.executableURL = application
    process.arguments = arguments
    try process.run()
    guard process.processIdentifier > 0 else {
      throw BrowserLaunchObservationError.invalidProcessIdentifier
    }
    return process.processIdentifier
  }
}

struct WorkspaceApplicationSnapshot: Equatable, Sendable {
  let processIdentifier: Int32
  let bundleIdentifier: String?
  let bundleURL: URL?
}

protocol WorkspaceApplicationOpening: Sendable {
  func open(
    _ urls: [URL],
    withApplicationAt applicationURL: URL,
    configuration: NSWorkspace.OpenConfiguration,
    completionHandler:
      @escaping @Sendable (
        WorkspaceApplicationSnapshot?, (any Error)?
      ) -> Void
  )
}

private struct NSWorkspaceApplicationOpener: WorkspaceApplicationOpening {
  func open(
    _ urls: [URL],
    withApplicationAt applicationURL: URL,
    configuration: NSWorkspace.OpenConfiguration,
    completionHandler:
      @escaping @Sendable (
        WorkspaceApplicationSnapshot?, (any Error)?
      ) -> Void
  ) {
    let finish: @Sendable (NSRunningApplication?, (any Error)?) -> Void = { application, error in
      completionHandler(
        application.map {
          WorkspaceApplicationSnapshot(
            processIdentifier: $0.processIdentifier,
            bundleIdentifier: $0.bundleIdentifier,
            bundleURL: $0.bundleURL
          )
        },
        error
      )
    }
    NSWorkspace.shared.open(urls, withApplicationAt: applicationURL, configuration: configuration,
      completionHandler: finish)
  }
}

enum BrowserLaunchObservationError: Error, Equatable, Sendable {
  case invalidProcessIdentifier
  case workspaceApplicationIdentityUnavailable
  case workspaceCompletionDidNotReturnExactApplication
}

#if PICKVIA_E2E_AUTOMATION
  enum BrowserLaunchUnprovenObservationError: Error, Equatable, Sendable {
    case adapterObservationUnavailable
  }
#endif

public struct SystemWorkspace: WorkspaceOpening {
  private let opener: any WorkspaceApplicationOpening

  public init() {
    opener = NSWorkspaceApplicationOpener()
  }

  init(opener: any WorkspaceApplicationOpening) {
    self.opener = opener
  }

  @discardableResult
  public func open(_ url: URL, withApplicationAt application: URL) async throws -> Int32 {
    try await open(url, withApplicationAt: application, beforeDispatch: {})
  }

  public func openBrowserURL(_ url: URL, at application: URL, bundleIdentifier: String) async throws -> Int32 {
    try await open(url, withApplicationAt: application, bundleIdentifier: bundleIdentifier) {
      try requireBrowserInstallation(at: application, bundleIdentifier: bundleIdentifier)
    }
  }

  private func open(
    _ url: URL, withApplicationAt application: URL, bundleIdentifier: String? = nil,
    beforeDispatch: () throws -> Void
  ) async throws -> Int32 {
    let requestedApplicationURL = bundleIdentifier == nil ? Self.canonicalFileURL(application) : application
    guard
      let requestedBundleIdentifier = bundleIdentifier ?? Bundle(url: requestedApplicationURL)?.bundleIdentifier
    else {
      throw BrowserLaunchObservationError.workspaceApplicationIdentityUnavailable
    }
    let requestedApplicationPath = Self.canonicalFileURL(requestedApplicationURL).path
    return try await withCheckedThrowingContinuation {
      (continuation: CheckedContinuation<Int32, any Error>) in
      let configuration = NSWorkspace.OpenConfiguration()
      configuration.allowsRunningApplicationSubstitution = false
      do {
        try beforeDispatch()
      } catch {
        continuation.resume(throwing: error)
        return
      }
      opener.open(
        [url],
        withApplicationAt: requestedApplicationURL,
        configuration: configuration
      ) { application, error in
        if let error {
          continuation.resume(throwing: error)
          return
        }
        do {
          continuation.resume(
            returning: try Self.processIdentifier(
              requestedApplicationPath: requestedApplicationPath,
              requestedBundleIdentifier: requestedBundleIdentifier,
              returnedApplications: application.map { [$0] }
            )
          )
        } catch {
          continuation.resume(throwing: error)
        }
      }
    }
  }

  static func processIdentifier(
    requestedApplicationPath: String,
    requestedBundleIdentifier: String,
    returnedApplications: [WorkspaceApplicationSnapshot]?
  ) throws -> Int32 {
    guard
      let returnedApplications,
      returnedApplications.count == 1,
      let application = returnedApplications.first,
      application.bundleIdentifier == requestedBundleIdentifier,
      let returnedBundleURL = application.bundleURL,
      canonicalFileURL(returnedBundleURL).path == requestedApplicationPath,
      application.processIdentifier > 0
    else {
      throw BrowserLaunchObservationError.workspaceCompletionDidNotReturnExactApplication
    }
    return application.processIdentifier
  }

  private static func canonicalFileURL(_ url: URL) -> URL {
    url.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
  }
}

public struct BrowserLauncher: Sendable {
  static let selectedInstallationChanged = LaunchFailure(
    message: "The selected browser installation changed. Rescan browsers and choose it again."
  )
  static let unverifiedDelivery = LaunchFailure(
    message: "The link may already have opened. Check the selected app before opening it again."
  )
  private static let launchFailure = LaunchFailure(
    message: "Could not open the selected browser target."
  )

  private let processRunner: any ProcessRunning
  private let workspace: any WorkspaceOpening
  private let executableValidator: any ExecutableValidating
  private let trustedApplicationResolver: any ApplicationLocating
  private let duckDuckGoRouter: any DuckDuckGoRouting
  private let profileLaunchValidator: any BrowserProfileLaunchPathValidating
  private let profileRootAccess: any ProfileRootAccessProviding
  private let currentChromiumReceiver: @Sendable (URL, URL) -> ChromiumProfileReceiver.State?
  private let allowsChromiumPrivateBrowsing: @Sendable (String) -> Bool
  private let descriptors: [BrowserDescriptor]

  #if PICKVIA_E2E_AUTOMATION
    private var provenanceContext: BrowserLaunchProvenanceContext?
    private var provenanceSink: (any BrowserLaunchProvenanceSinking)?
  #endif

  public init(
    trustedApplicationResolver: any ApplicationLocating = WorkspaceApplicationLocator(),
    processRunner: any ProcessRunning = SystemProcessRunner(),
    workspace: any WorkspaceOpening = SystemWorkspace(),
    executableValidator: any ExecutableValidating = FoundationExecutableValidator(),
    profileLaunchValidator: any BrowserProfileLaunchPathValidating =
      FoundationBrowserProfileLaunchPathValidator(),
    profileRootAccess: any ProfileRootAccessProviding = MissingProfileAccessManager()
  ) {
    self.init(
      trustedApplicationResolver: trustedApplicationResolver,
      processRunner: processRunner,
      workspace: workspace,
      executableValidator: executableValidator,
      duckDuckGoRouter: DuckDuckGoProcessCoordinator(),
      profileLaunchValidator: profileLaunchValidator,
      profileRootAccess: profileRootAccess
    )
  }

  #if PICKVIA_E2E_AUTOMATION
    public init(
      provenanceContext: BrowserLaunchProvenanceContext,
      provenanceSink: any BrowserLaunchProvenanceSinking,
      duckDuckGoStateDirectory: URL,
      profileRootAccess: any ProfileRootAccessProviding = MissingProfileAccessManager(),
      fixturePrivateBrowsingBlockedFor: String? = nil,
      processRunner: any ProcessRunning = SystemProcessRunner(),
      trustedApplicationResolver: any ApplicationLocating = WorkspaceApplicationLocator()
    ) {
      self.init(
        trustedApplicationResolver: trustedApplicationResolver,
        processRunner: processRunner,
        workspace: SystemWorkspace(),
        executableValidator: FoundationExecutableValidator(),
        duckDuckGoRouter: DuckDuckGoProcessCoordinator(
          stateStore: DuckDuckGoManagedStateStore(rootDirectory: duckDuckGoStateDirectory),
          startsStartupCleanup: true, observesProcessExits: true),
        profileLaunchValidator: FoundationBrowserProfileLaunchPathValidator(),
        profileRootAccess: profileRootAccess,
        allowsChromiumPrivateBrowsing: { bundleIdentifier in
          bundleIdentifier != fixturePrivateBrowsingBlockedFor
            && ChromiumProfileReceiver.allowsManagedPrivateBrowsing(bundleIdentifier: bundleIdentifier)
        }
      )
      self.provenanceContext = provenanceContext
      self.provenanceSink = provenanceSink
    }
  #endif

  init(
    trustedApplicationResolver: any ApplicationLocating,
    processRunner: any ProcessRunning,
    workspace: any WorkspaceOpening,
    executableValidator: any ExecutableValidating,
    duckDuckGoRouter: any DuckDuckGoRouting,
    profileLaunchValidator: any BrowserProfileLaunchPathValidating =
      FoundationBrowserProfileLaunchPathValidator(),
    profileRootAccess: any ProfileRootAccessProviding = MissingProfileAccessManager(),
    currentChromiumReceiver: @escaping @Sendable (URL, URL) -> ChromiumProfileReceiver.State? =
      ChromiumProfileReceiver.current,
    allowsChromiumPrivateBrowsing: @escaping @Sendable (String) -> Bool =
      ChromiumProfileReceiver.allowsManagedPrivateBrowsing,
    descriptors: [BrowserDescriptor] = BrowserDescriptor.supported
  ) {
    self.trustedApplicationResolver = trustedApplicationResolver
    self.processRunner = processRunner
    self.workspace = workspace
    self.executableValidator = executableValidator
    self.duckDuckGoRouter = duckDuckGoRouter
    self.profileLaunchValidator = profileLaunchValidator
    self.profileRootAccess = profileRootAccess
    self.currentChromiumReceiver = currentChromiumReceiver
    self.allowsChromiumPrivateBrowsing = allowsChromiumPrivateBrowsing
    self.descriptors = descriptors
    #if PICKVIA_E2E_AUTOMATION
      provenanceContext = nil
      provenanceSink = nil
    #endif
  }

  #if PICKVIA_E2E_AUTOMATION
    init(
      provenanceContext: BrowserLaunchProvenanceContext,
      provenanceSink: any BrowserLaunchProvenanceSinking,
      trustedApplicationResolver: any ApplicationLocating,
      processRunner: any ProcessRunning,
      workspace: any WorkspaceOpening,
      executableValidator: any ExecutableValidating,
      duckDuckGoRouter: any DuckDuckGoRouting,
      profileLaunchValidator: any BrowserProfileLaunchPathValidating =
        FoundationBrowserProfileLaunchPathValidator(),
      currentChromiumReceiver: @escaping @Sendable (URL, URL) -> ChromiumProfileReceiver.State? =
        ChromiumProfileReceiver.current,
      descriptors: [BrowserDescriptor] = BrowserDescriptor.supported
    ) {
      self.init(
        trustedApplicationResolver: trustedApplicationResolver,
        processRunner: processRunner,
        workspace: workspace,
        executableValidator: executableValidator,
        duckDuckGoRouter: duckDuckGoRouter,
        profileLaunchValidator: profileLaunchValidator,
        currentChromiumReceiver: currentChromiumReceiver,
        descriptors: descriptors
      )
      self.provenanceContext = provenanceContext
      self.provenanceSink = provenanceSink
    }
  #endif

  public func makePlan(
    url: URL,
    application: RoutedApplication,
    target: RouteTarget,
    discoveredChromiumProfile: RouteTarget? = nil
  ) throws -> PlannedBrowserLaunch {
    try plannedBrowserLaunch(opening: url, application: application, target: target,
      discoveredChromiumProfile: discoveredChromiumProfile)
  }

  private func plannedBrowserLaunch(
    opening url: URL, application: RoutedApplication, target: RouteTarget,
    discoveredChromiumProfile: RouteTarget?
  ) throws -> PlannedBrowserLaunch {
    let action = try makePlan(opening: url, application: application, target: target,
      discoveredChromiumProfile: discoveredChromiumProfile)
    return PlannedBrowserLaunch(action: action, applicationURL: application.applicationURL,
      bundleIdentifier: application.bundleIdentifier,
      requiresChromiumPrivateBrowsing: target.mode == .private && application.browserFamily == .chromium)
  }

  private func makePlan(
    opening url: URL, application: RoutedApplication, target: RouteTarget,
    discoveredChromiumProfile: RouteTarget?
  ) throws -> LaunchPlan {
    guard
      case .browser(let options) = target.capability,
      application.id == target.applicationID,
      application.id == application.bundleIdentifier,
      let browserFamily = application.browserFamily,
      let descriptor = descriptors.first(where: {
        $0.bundleIdentifier == application.bundleIdentifier
      }),
      descriptor.family == browserFamily
    else {
      throw Self.launchFailure
    }

    let hasProfileEvidence = options.hasProfile
    let policy = descriptor.routeCapabilityPolicy
    guard descriptor.supportsRoute(hasProfile: hasProfileEvidence, mode: options.mode) else {
      throw Self.launchFailure
    }
    let newWindow = options.opensInNewWindow
    if newWindow,
      !descriptor.supportsNewWindow(hasProfile: hasProfileEvidence, mode: options.mode)
    {
      throw Self.launchFailure
    }
    guard
      application.isAvailable(for: .web),
      target.availability == .available
    else { throw Self.launchFailure }

    let trustedApplicationURL = try selectedApplicationURL(for: application)

    if !hasProfileEvidence, options.mode == .normal {
      switch policy.normal {
      case .unsupported:
        throw Self.launchFailure
      case .workspace where !newWindow:
        return .workspace(application: trustedApplicationURL, url: url)
      case .workspace, .executable:
        break
      }
    }

    switch descriptor.launchStrategy {
    case .workspace:
      throw Self.launchFailure

    case .duckDuckGo:
      return .duckDuckGo(
        application: trustedApplicationURL,
        url: url,
        mode: options.mode
      )

    case .chromium(let relativeExecutable, let profileArgument):
      guard
        let executable = trustedExecutable(
          applicationURL: trustedApplicationURL,
          relativePath: relativeExecutable),
        executableValidator.isExecutableFile(at: executable)
      else {
        throw Self.launchFailure
      }
      var arguments: [String] = []
      var profileRoot: (root: URL, validation: BrowserProfileLaunchValidation)?
      if hasProfileEvidence {
        guard
          let profile = options.profileIdentifier,
          let profileLaunchPath = options.profileLaunchPath,
          target.origin == .detected || discoveredChromiumProfile?.authorizesChromiumProfile(of: target) == true,
          let validated = validatedChromiumProfileRoot(
            profileLaunchPath: profileLaunchPath, profileIdentifier: profile)
        else {
          throw Self.launchFailure
        }
        guard let binding = options.profileDirectoryBinding,
          validated.validation.profileBinding(at: profileLaunchPath) == binding
        else { throw BrowserProfileError.confirmationRequired }
        let profileArguments = ["--user-data-dir=\(validated.root.path)", "\(profileArgument)\(profile)"]
        guard profileArguments.map(ChromiumProfileReceiver.trimArgument) == profileArguments
        else { throw BrowserProfileError.unsupportedChromiumPath }
        arguments.append(contentsOf: profileArguments)
        profileRoot = (validated.root, BrowserProfileLaunchValidation(
          entries: validated.validation.entries,
          chromiumReceiver: ChromiumReceiverBinding(applicationURL: trustedApplicationURL,
            bundleIdentifier: application.bundleIdentifier, root: validated.root)))
      }
      if options.mode == .private {
        guard case .argument(let privateArgument) = descriptor.privateStrategy else {
          throw Self.launchFailure
        }
        arguments.append(privateArgument)
      }
      if newWindow { arguments.append("--new-window") }
      arguments.append(url.absoluteString)
      if let profileRoot {
        return .profileExecutable(
          application: executable,
          arguments: arguments,
          validation: profileRoot.validation
        )
      }
      return .executable(application: executable, arguments: arguments)

    case .firefox(let relativeExecutable):
      guard
        let executable = trustedExecutable(
          applicationURL: trustedApplicationURL,
          relativePath: relativeExecutable),
        executableValidator.isExecutableFile(at: executable)
      else {
        throw Self.launchFailure
      }
      var arguments: [String] = []
      var profileValidation: BrowserProfileLaunchValidation?
      if let profilePath = options.profileLaunchPath {
        let profileURL = URL(fileURLWithPath: profilePath, isDirectory: true)
        guard
          (profilePath as NSString).isAbsolutePath,
          let validation = profileLaunchValidator.firefoxValidation(profile: profileURL)
        else { throw Self.launchFailure }
        guard let binding = options.profileDirectoryBinding,
          validation.profileBinding(at: profilePath) == binding
        else { throw BrowserProfileError.confirmationRequired }
        arguments.append(contentsOf: ["-profile", profilePath])
        profileValidation = BrowserProfileLaunchValidation(entries: validation.entries)
      } else if hasProfileEvidence {
        throw Self.launchFailure
      }
      if options.mode == .private {
        guard case .argument(let privateArgument) = descriptor.privateStrategy else {
          throw Self.launchFailure
        }
        arguments.append(privateArgument)
      } else {
        arguments.append(newWindow ? "-new-window" : "-new-tab")
      }
      arguments.append(url.absoluteString)
      if let profileValidation {
        return .profileExecutable(
          application: executable,
          arguments: arguments,
          validation: profileValidation
        )
      }
      return .executable(application: executable, arguments: arguments)
    }
  }

  private func validatedChromiumProfileRoot(
    profileLaunchPath: String,
    profileIdentifier: String
  ) -> (root: URL, validation: BrowserProfileLaunchValidation)? {
    guard
      (profileLaunchPath as NSString).isAbsolutePath,
      ChromiumProfileParser.isSafeProfileIdentifier(profileIdentifier)
    else { return nil }

    let profile = URL(fileURLWithPath: profileLaunchPath, isDirectory: true)
    let root = profile.deletingLastPathComponent()
    guard
      profile.lastPathComponent == profileIdentifier,
      root.appending(path: profileIdentifier, directoryHint: .isDirectory).path
        == profile.path,
      let validation = profileLaunchValidator.chromiumValidation(
        root: root,
        profile: profile,
        marker: root.appending(path: "Local State")
      )
    else { return nil }
    return (root, validation)
  }

  private func trustedExecutable(applicationURL: URL, relativePath: String) -> URL? {
    let application = applicationURL.standardizedFileURL.resolvingSymlinksInPath()
    guard application.isFileURL, application.pathExtension == "app" else { return nil }
    let executable = application.appending(path: relativePath)
      .standardizedFileURL
      .resolvingSymlinksInPath()
    let bundlePrefix = application.path.hasSuffix("/") ? application.path : application.path + "/"
    guard executable.path.hasPrefix(bundlePrefix) else { return nil }
    return executable
  }

  private func selectedApplicationURL(for browser: RoutedApplication) throws -> URL {
    guard let resolved = trustedApplicationResolver.applicationURL(forBundleIdentifier: browser.bundleIdentifier)
    else { throw Self.selectedInstallationChanged }
    let installation = resolved.standardizedFileURL.resolvingSymlinksInPath()
    guard installation.isFileURL,
      browser.applicationURL.isFileURL,
      installation.path == browser.applicationURL.standardizedFileURL.path
    else { throw Self.selectedInstallationChanged }
    return installation
  }

  private func validateCurrentProfile(_ validation: BrowserProfileLaunchValidation) throws {
    guard profileLaunchValidator.isCurrent(validation) else { throw Self.launchFailure }
  }

  @discardableResult
  public func execute(_ plan: PlannedBrowserLaunch) async throws -> BrowserLaunchObservation {
    try await execute(plan.action, installation: plan)
  }

  @discardableResult
  func execute(_ plan: LaunchPlan, installation: PlannedBrowserLaunch? = nil) async throws -> BrowserLaunchObservation {
    do {
      return try await executeObservedPlan(plan, installation: installation)
    } catch {
      throw Self.mapExecutionError(error)
    }
  }

  private static func mapExecutionError(_ error: any Error) -> any Error {
    switch error {
    case let error as DuckDuckGoRoutingError: error
    case let error as BrowserProfileError: error
    case let error as LaunchFailure where error == Self.selectedInstallationChanged || error == Self.unverifiedDelivery: error
    case let error as ChromiumProfileReceiverError: error
    default: Self.launchFailure
    }
  }

  #if PICKVIA_E2E_AUTOMATION
    func executeWithProvenance(
      _ plan: LaunchPlan, installation: PlannedBrowserLaunch? = nil
    ) async throws -> BrowserLaunchObservation {
      guard let provenanceContext, let provenanceSink else {
        return try await execute(plan, installation: installation)
      }
      do {
        let profileLaunch = firefoxProfileLaunch(plan, installation: installation, mode: provenanceContext.mode)
        let resident = profileLaunch.flatMap {
          E2EFirefoxProfileReceiver.capture(profile: $0.profile, executable: $0.executable)
        }
        let chromiumLaunch = chromiumProfileLaunch(plan)
        let chromiumResident = chromiumLaunch.flatMap { chromiumProfileReceiver($0) }
        guard chromiumLaunch == nil || chromiumResident != nil else {
          throw BrowserLaunchUnprovenObservationError.adapterObservationUnavailable
        }
        let observation = try await executeObservedPlan(plan, installation: installation,
          expectedChromiumReceiver: chromiumResident?.receiverState)
        let evidence: BrowserLaunchObservation
        if let chromiumLaunch, let chromiumResident {
          switch chromiumResident {
          case .cold:
            guard let child = E2EChromiumProfileReceiver.generation(observation.processIdentifier) else {
              throw BrowserLaunchUnprovenObservationError.adapterObservationUnavailable
            }
            try await confirmNewChromiumReceiver(chromiumLaunch, child: child)
            evidence = observation
          case .running(let generation):
            guard chromiumProfileReceiver(chromiumLaunch) == chromiumResident,
              let receiver = BrowserLaunchObservation(processIdentifier: generation.pid, mechanism: .process)
            else { throw BrowserLaunchUnprovenObservationError.adapterObservationUnavailable }
            // Chromium's launch command can exit after the resident receives it.
            evidence = receiver
          }
        } else if let profileLaunch, let resident {
          guard E2EFirefoxProfileReceiver.capture(profile: profileLaunch.profile,
            executable: profileLaunch.executable) == resident,
            let receiver = BrowserLaunchObservation(processIdentifier: resident.pid, mechanism: .process)
          else { throw BrowserLaunchUnprovenObservationError.adapterObservationUnavailable }
          // Firefox's command process can exit after forwarding to the lock owner.
          evidence = receiver
        } else {
          evidence = observation
        }
        _ = provenanceSink.record(.observed(evidence), context: provenanceContext)
        return observation
      } catch is BrowserLaunchUnprovenObservationError {
        _ = provenanceSink.record(
          .launchUnproven(Self.mechanism(for: plan)),
          context: provenanceContext
        )
        throw Self.launchFailure
      } catch let failure as LaunchFailure where failure == Self.unverifiedDelivery {
        _ = provenanceSink.record(.launchUnproven(Self.mechanism(for: plan)), context: provenanceContext)
        throw failure
      } catch {
        _ = provenanceSink.record(
          .launchError(Self.mechanism(for: plan)),
          context: provenanceContext
        )
        throw Self.mapExecutionError(error)
      }
    }

    private struct ChromiumProfileLaunch {
      let executable: URL
      let binding: ChromiumReceiverBinding
      let directories: BrowserProfileLaunchValidation
    }

    private func chromiumProfileLaunch(_ plan: LaunchPlan) -> ChromiumProfileLaunch? {
      guard case .profileExecutable(let executable, _, let validation) = plan,
        let binding = validation.chromiumReceiver
      else { return nil }
      // The resident can legitimately update Local State while receiving a link.
      let directories = BrowserProfileLaunchValidation(entries: validation.entries.filter { $0.kind == .directory })
      return ChromiumProfileLaunch(executable: executable, binding: binding, directories: directories)
    }

    private func chromiumProfileReceiver(_ launch: ChromiumProfileLaunch) -> E2EChromiumProfileReceiver? {
      guard profileLaunchValidator.isCurrent(launch.directories),
        let receiver = E2EChromiumProfileReceiver.capture(launch.binding,
          executable: launch.executable, current: currentChromiumReceiver),
        profileLaunchValidator.isCurrent(launch.directories)
      else { return nil }
      return receiver
    }

    private func confirmNewChromiumReceiver(_ launch: ChromiumProfileLaunch,
      child: E2EChromiumProfileReceiver.Generation) async throws
    {
      let clock = ContinuousClock()
      let deadline = clock.now + .seconds(6)
      repeat {
        try Task.checkCancellation()
        if case .running(let generation) = chromiumProfileReceiver(launch) {
          guard generation == child else {
            throw BrowserLaunchUnprovenObservationError.adapterObservationUnavailable
          }
          return
        }
        try await Task.sleep(for: .milliseconds(40))
      } while clock.now < deadline
      throw BrowserLaunchUnprovenObservationError.adapterObservationUnavailable
    }

    private func firefoxProfileLaunch(_ plan: LaunchPlan, installation: PlannedBrowserLaunch?, mode: BrowserMode)
      -> (profile: BrowserProfileLaunchValidation.Entry, executable: URL)?
    {
      guard let bundleIdentifier = installation?.bundleIdentifier,
        BrowserDescriptor.firefoxNamedPrivateBundleIdentifiers.contains(bundleIdentifier)
          || (bundleIdentifier == "app.zen-browser.zen" && mode == .normal),
        case .profileExecutable(let executable, let arguments, let validation) = plan,
        arguments.count >= 3, arguments[0] == "-profile",
        mode == .normal || (arguments.count == 4 && arguments[2] == "-private-window"),
        let profile = validation.entries.first(where: { $0.kind == .directory && $0.url.path == arguments[1] })
      else { return nil }
      return (profile, executable)
    }

    private static func mechanism(for plan: LaunchPlan) -> BrowserLaunchMechanism {
      switch plan {
      case .executable, .profileExecutable: .process
      case .workspace: .workspace
      case .duckDuckGo: .duckDuckGo
      }
    }
  #endif

  private func executeObservedPlan(
    _ plan: LaunchPlan, installation: PlannedBrowserLaunch?,
    expectedChromiumReceiver: ChromiumProfileReceiver.State? = nil
  ) async throws -> BrowserLaunchObservation {
    let processIdentifier: Int32
    let mechanism: BrowserLaunchMechanism
    do {
      func verifyInstallation() throws {
        guard let installation else { return }
        try requirePhysicalBrowserPath(installation.applicationURL)
        guard trustedApplicationResolver.matchesBrowserInstallation(at: installation.applicationURL,
          bundleIdentifier: installation.bundleIdentifier)
        else { throw Self.selectedInstallationChanged }
      }
      try verifyInstallation()
      if let installation, installation.requiresChromiumPrivateBrowsing,
        !allowsChromiumPrivateBrowsing(installation.bundleIdentifier)
      {
        throw ChromiumProfileReceiverError.managedPrivateBrowsing
      }
      switch plan {
      case .executable(let application, let arguments):
        try requirePhysicalBrowserPath(application)
        processIdentifier = try processRunner.run(
          executable: application,
          arguments: arguments
        )
        mechanism = .process
      case .profileExecutable(let application, let arguments, let validation):
        try validateCurrentProfile(validation)
        try requirePhysicalBrowserPath(application)
        if let receiver = validation.chromiumReceiver {
          guard ChromiumProfileReceiver.allowsManagedDataDirectory(
            bundleIdentifier: receiver.bundleIdentifier, selectedRoot: receiver.root)
          else { throw ChromiumProfileReceiverError.managedDataDirectory }
          let current = currentChromiumReceiver(receiver.applicationURL, receiver.root)
          #if PICKVIA_E2E_AUTOMATION
            if let expectedChromiumReceiver, current != expectedChromiumReceiver {
              throw BrowserLaunchUnprovenObservationError.adapterObservationUnavailable
            }
          #endif
          guard current != nil else { throw ChromiumProfileReceiverError.restartBrowser }
        }
        processIdentifier = try processRunner.run(
          executable: application,
          arguments: arguments
        )
        mechanism = .process
      case .workspace(let application, let url):
        if let installation {
          processIdentifier = try await workspace.openBrowserURL(url, at: application,
            bundleIdentifier: installation.bundleIdentifier)
        } else {
          processIdentifier = try await workspace.open(url, withApplicationAt: application)
        }
        mechanism = .workspace
      case .duckDuckGo(let application, let url, let mode):
        processIdentifier = try await duckDuckGoRouter.open(url: url, applicationURL: application, mode: mode)
        mechanism = .duckDuckGo
      }
    } catch BrowserLaunchObservationError.workspaceCompletionDidNotReturnExactApplication {
      throw Self.unverifiedDelivery
    } catch BrowserLaunchObservationError.invalidProcessIdentifier,
      DuckDuckGoRoutingError.processIdentityMismatch
    {
      #if PICKVIA_E2E_AUTOMATION
        throw BrowserLaunchUnprovenObservationError.adapterObservationUnavailable
      #else
        throw BrowserLaunchObservationError.invalidProcessIdentifier
      #endif
    }
    guard
      let observation = BrowserLaunchObservation(
        processIdentifier: processIdentifier,
      mechanism: mechanism
      )
    else {
      #if PICKVIA_E2E_AUTOMATION
        throw BrowserLaunchUnprovenObservationError.adapterObservationUnavailable
      #else
        throw BrowserLaunchObservationError.invalidProcessIdentifier
      #endif
    }
    return observation
  }

  @discardableResult
  public func launch(
    url: URL,
    application: RoutedApplication,
    target: RouteTarget,
    discoveredChromiumProfile: RouteTarget? = nil
  ) async throws -> BrowserLaunchObservation {
    let profileLease = try beginProfileAccess(for: target)
    defer { profileLease?.end() }
    // Before makePlan succeeds there is no trustworthy mechanism to report. The E2E driver
    // therefore treats this bounded missing-provenance case as a harness failure.
    let plan = try makePlan(
      url: url, application: application, target: target,
      discoveredChromiumProfile: discoveredChromiumProfile)
    #if PICKVIA_E2E_AUTOMATION
      return try await executeWithProvenance(plan.action, installation: plan)
    #else
      return try await execute(plan)
    #endif
  }

  @discardableResult
  private func beginProfileAccess(for target: RouteTarget) throws -> ProfileRootLease? {
    guard target.browserOptions?.profileLaunchPath != nil else { return nil }
    switch profileRootAccess.beginAccess(for: target.applicationID) {
    case .missing: return nil
    case .granted(let lease, _): return lease
    case .revoked: throw BrowserProfileError.accessUnavailable
    }
  }
}
