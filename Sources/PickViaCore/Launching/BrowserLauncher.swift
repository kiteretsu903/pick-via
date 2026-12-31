import AppKit
import Darwin
import Foundation

package func installedBrowserBundleIdentifier(at application: URL) -> String? {
  ApplicationInfoPlist.bundleIdentifier(at: application)
}

public struct PlannedBrowserLaunch: Equatable, Sendable {
  public let action: LaunchPlan
  fileprivate let applicationURL: URL
  fileprivate let bundleIdentifier: String
  fileprivate let requiresChromiumPrivateBrowsing: Bool
  fileprivate let chromiumReceiver: ChromiumReceiverBinding?
  #if PICKVIA_E2E_AUTOMATION
    fileprivate let firefoxProfileDirectory: URL?

    init(
      action: LaunchPlan,
      applicationURL: URL,
      bundleIdentifier: String,
      requiresChromiumPrivateBrowsing: Bool,
      chromiumReceiver: ChromiumReceiverBinding? = nil,
      firefoxProfileDirectory: URL? = nil
    ) {
      self.action = action
      self.applicationURL = applicationURL
      self.bundleIdentifier = bundleIdentifier
      self.requiresChromiumPrivateBrowsing = requiresChromiumPrivateBrowsing
      self.chromiumReceiver = chromiumReceiver
      self.firefoxProfileDirectory = firefoxProfileDirectory
    }
  #endif
}

public enum LaunchPlan: Equatable, Sendable {
  case executable(application: URL, arguments: [String])
  case safariProfile(application: URL, url: URL, menuIdentifier: String)
  case workspace(application: URL, url: URL)
  case duckDuckGo(application: URL, url: URL, mode: BrowserMode)
}

struct ChromiumReceiverBinding: Equatable, Sendable {
  let applicationURL: URL
  let bundleIdentifier: String
  let root: URL
}

enum BrowserProfileError: Error, Equatable {
  case unsupportedChromiumPath

  var userMessage: String {
    switch self {
    case .unsupportedChromiumPath:
      "Choose a Chromium profile whose folder and browser data folder have no trailing whitespace."
    }
  }
}

public protocol ProcessRunning: Sendable {
  @discardableResult
  func run(
    executable application: URL,
    arguments: [String]
  ) throws -> Int32

  func runBrowser(at application: URL, executable: URL, arguments: [String]) async throws -> Int32
}

extension ProcessRunning {
  public func runBrowser(at application: URL, executable: URL, arguments: [String]) async throws -> Int32 {
    try run(executable: executable, arguments: arguments)
  }
}

public protocol WorkspaceOpening: Sendable {
  @discardableResult
  func open(_ url: URL, withApplicationAt application: URL) async throws -> Int32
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
    return process.processIdentifier
  }

  public func runBrowser(at application: URL, executable: URL, arguments: [String]) async throws -> Int32 {
    let bundle = application.standardizedFileURL.resolvingSymlinksInPath()
    guard let name = ApplicationInfoPlist.read(at: bundle)?["CFBundleExecutable"] as? String,
      name == executable.lastPathComponent,
      bundle.appending(path: "Contents/MacOS/\(name)").resolvingSymlinksInPath().path == executable.path
    else { throw BrowserLauncher.selectedInstallationChanged }

    // Launch Services keeps the browser responsible for its own privacy requests.
    // A fresh instance receives argv even when it forwards to a running browser.
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    configuration.arguments = arguments
    #if PICKVIA_E2E_AUTOMATION
      // Launch Services doesn't inherit the fixture's disposable home.
      if let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] {
        configuration.environment = ["CFFIXED_USER_HOME": home, "HOME": home]
      }
    #endif
    let browser = try await NSWorkspace.shared.openApplication(at: bundle, configuration: configuration)
    return browser.processIdentifier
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
    let requestedApplicationURL = Self.canonicalFileURL(application)
    guard
      let requestedBundleIdentifier = ApplicationInfoPlist.bundleIdentifier(at: requestedApplicationURL)
    else {
      throw BrowserLaunchObservationError.workspaceApplicationIdentityUnavailable
    }
    let requestedApplicationPath = requestedApplicationURL.path
    return try await withCheckedThrowingContinuation {
      (continuation: CheckedContinuation<Int32, any Error>) in
      let configuration = NSWorkspace.OpenConfiguration()
      configuration.allowsRunningApplicationSubstitution = false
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
  private let safariProfileRouter: (any SafariProfileRouting)?
  private let allowsChromiumPrivateBrowsing: @Sendable (String) -> Bool
  package var profileFolders: ProfileFolderAccess?
  private let descriptors: [BrowserDescriptor]

  #if PICKVIA_E2E_AUTOMATION
    private var currentChromiumReceiver: @Sendable (URL, URL) -> ChromiumProfileReceiver.State?
    private var provenanceContext: BrowserLaunchProvenanceContext?
    private var provenanceSink: (any BrowserLaunchProvenanceSinking)?
  #endif

  public init(
    trustedApplicationResolver: any ApplicationLocating = WorkspaceApplicationLocator(),
    processRunner: any ProcessRunning = SystemProcessRunner(),
    workspace: any WorkspaceOpening = SystemWorkspace(),
    executableValidator: any ExecutableValidating = FoundationExecutableValidator()
  ) {
    self.init(
      trustedApplicationResolver: trustedApplicationResolver,
      processRunner: processRunner,
      workspace: workspace,
      executableValidator: executableValidator,
      duckDuckGoRouter: DuckDuckGoProcessCoordinator()
    )
  }

  #if PICKVIA_E2E_AUTOMATION
    public init(
      provenanceContext: BrowserLaunchProvenanceContext,
      provenanceSink: any BrowserLaunchProvenanceSinking,
      duckDuckGoStateDirectory: URL,
      processRunner: any ProcessRunning = SystemProcessRunner(),
      workspace: any WorkspaceOpening = SystemWorkspace(),
      trustedApplicationResolver: any ApplicationLocating = WorkspaceApplicationLocator(),
      safariProfileRouter: (any SafariProfileRouting)? = nil
    ) {
      self.init(
        trustedApplicationResolver: trustedApplicationResolver,
        processRunner: processRunner,
        workspace: workspace,
        executableValidator: FoundationExecutableValidator(),
        duckDuckGoRouter: DuckDuckGoProcessCoordinator(
          stateStore: DuckDuckGoManagedStateStore(rootDirectory: duckDuckGoStateDirectory),
          startsStartupCleanup: true, observesProcessExits: true),
        safariProfileRouter: safariProfileRouter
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
    safariProfileRouter: (any SafariProfileRouting)? = nil,
    allowsChromiumPrivateBrowsing: @escaping @Sendable (String) -> Bool =
      ChromiumProfileReceiver.allowsManagedPrivateBrowsing,
    descriptors: [BrowserDescriptor] = BrowserDescriptor.supported
  ) {
    self.trustedApplicationResolver = trustedApplicationResolver
    self.processRunner = processRunner
    self.workspace = workspace
    self.executableValidator = executableValidator
    self.duckDuckGoRouter = duckDuckGoRouter
    self.safariProfileRouter = safariProfileRouter
    self.allowsChromiumPrivateBrowsing = allowsChromiumPrivateBrowsing
    self.descriptors = descriptors
    #if PICKVIA_E2E_AUTOMATION
      currentChromiumReceiver = ChromiumProfileReceiver.current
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
      safariProfileRouter: (any SafariProfileRouting)? = nil,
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
        safariProfileRouter: safariProfileRouter,
        descriptors: descriptors
      )
      self.currentChromiumReceiver = currentChromiumReceiver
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
    let result = try buildLaunchPlan(opening: url, application: application, target: target,
      discoveredChromiumProfile: discoveredChromiumProfile)
    #if PICKVIA_E2E_AUTOMATION
      return PlannedBrowserLaunch(
        action: result.action,
        applicationURL: application.applicationURL,
        bundleIdentifier: application.bundleIdentifier,
        requiresChromiumPrivateBrowsing: target.mode == .private && application.browserFamily == .chromium,
        chromiumReceiver: result.chromiumReceiver,
        firefoxProfileDirectory: result.firefoxProfileDirectory
      )
    #else
      return PlannedBrowserLaunch(
        action: result.action,
        applicationURL: application.applicationURL,
        bundleIdentifier: application.bundleIdentifier,
        requiresChromiumPrivateBrowsing: target.mode == .private && application.browserFamily == .chromium,
        chromiumReceiver: result.chromiumReceiver
      )
    #endif
  }

  private func buildLaunchPlan(
    opening url: URL, application: RoutedApplication, target: RouteTarget,
    discoveredChromiumProfile: RouteTarget?
  ) throws -> (action: LaunchPlan, chromiumReceiver: ChromiumReceiverBinding?, firefoxProfileDirectory: URL?) {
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
        return (.workspace(application: trustedApplicationURL, url: url), nil, nil)
      case .workspace, .executable:
        break
      }
    }

    let access = hasProfileEvidence ? profileFolders?.startAccess(for: descriptor.bundleIdentifier) : nil
    defer { access?.stopAccessingSecurityScopedResource() }
    switch descriptor.launchStrategy {
    case .workspace:
      guard descriptor.profileStrategy == .safariAccessibility,
        hasProfileEvidence,
        options.mode == .normal,
        let menuIdentifier = options.profileIdentifier,
        SafariProfileMenuItem(identifier: menuIdentifier) != nil
      else { throw Self.launchFailure }
      return (
        .safariProfile(application: trustedApplicationURL, url: url, menuIdentifier: menuIdentifier),
        nil, nil)

    case .duckDuckGo:
      return (.duckDuckGo(application: trustedApplicationURL, url: url, mode: options.mode), nil, nil)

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
      var chromiumReceiver: ChromiumReceiverBinding?
      if hasProfileEvidence {
        guard
          let profile = options.profileIdentifier,
          let profileLaunchPath = options.profileLaunchPath,
          target.origin == .detected || discoveredChromiumProfile?.authorizesChromiumProfile(of: target) == true,
          let root = validatedChromiumProfileRoot(
            profileLaunchPath: profileLaunchPath, profileIdentifier: profile)
        else {
          throw Self.launchFailure
        }
        let profileArguments = ["--user-data-dir=\(root.path)", "\(profileArgument)\(profile)"]
        guard profileArguments.map(ChromiumProfileReceiver.trimArgument) == profileArguments
        else { throw BrowserProfileError.unsupportedChromiumPath }
        arguments.append(contentsOf: profileArguments)
        chromiumReceiver = ChromiumReceiverBinding(
          applicationURL: trustedApplicationURL,
          bundleIdentifier: application.bundleIdentifier,
          root: root
        )
      }
      if options.mode == .private {
        guard case .argument(let privateArgument) = descriptor.privateStrategy else {
          throw Self.launchFailure
        }
        arguments.append(privateArgument)
      }
      if newWindow { arguments.append("--new-window") }
      arguments.append(url.absoluteString)
      return (.executable(application: executable, arguments: arguments), chromiumReceiver, nil)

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
      var firefoxProfileDirectory: URL?
      if let profilePath = options.profileLaunchPath {
        var isDirectory: ObjCBool = false
        guard
          (profilePath as NSString).isAbsolutePath,
          FileManager.default.fileExists(atPath: profilePath, isDirectory: &isDirectory),
          isDirectory.boolValue
        else { throw Self.launchFailure }
        arguments.append(contentsOf: ["-profile", profilePath])
        firefoxProfileDirectory = URL(fileURLWithPath: profilePath, isDirectory: true)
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
      return (.executable(application: executable, arguments: arguments), nil, firefoxProfileDirectory)
    }
  }

  private func validatedChromiumProfileRoot(
    profileLaunchPath: String,
    profileIdentifier: String
  ) -> URL? {
    guard
      (profileLaunchPath as NSString).isAbsolutePath,
      ChromiumProfileParser.isSafeProfileIdentifier(profileIdentifier)
    else { return nil }

    let profile = URL(fileURLWithPath: profileLaunchPath, isDirectory: true)
    let root = profile.deletingLastPathComponent()
    var isProfileDirectory: ObjCBool = false
    var isMarkerDirectory: ObjCBool = false
    guard
      profile.lastPathComponent == profileIdentifier,
      root.appending(path: profileIdentifier, directoryHint: .isDirectory).path == profile.path,
      FileManager.default.fileExists(atPath: profile.path, isDirectory: &isProfileDirectory),
      isProfileDirectory.boolValue,
      FileManager.default.fileExists(
        atPath: root.appending(path: "Local State").path,
        isDirectory: &isMarkerDirectory
      ),
      !isMarkerDirectory.boolValue
    else { return nil }
    return root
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
      installation.path == browser.applicationURL.standardizedFileURL.resolvingSymlinksInPath().path,
      trustedApplicationResolver.matchesBrowserInstallation(
        at: resolved,
        bundleIdentifier: browser.bundleIdentifier
      )
    else { throw Self.selectedInstallationChanged }
    return installation
  }

  public func execute(_ plan: PlannedBrowserLaunch) async throws {
    try await execute(plan.action, installation: plan)
  }

  func execute(_ plan: LaunchPlan, installation: PlannedBrowserLaunch? = nil) async throws {
    do {
      _ = try await executeObservedPlan(plan, installation: installation)
    } catch {
      throw Self.mapExecutionError(error)
    }
  }

  private func runBrowser(_ executable: URL, arguments: [String], installation: PlannedBrowserLaunch?) async throws -> Int32 {
    if let installation {
      return try await processRunner.runBrowser(at: installation.applicationURL, executable: executable,
        arguments: arguments)
    }
    return try processRunner.run(executable: executable, arguments: arguments)
  }

  private static func mapExecutionError(_ error: any Error) -> any Error {
    switch error {
    case let error as DuckDuckGoRoutingError: error
    case let error as BrowserProfileError: error
    case let error as LaunchFailure where error == Self.selectedInstallationChanged || error == Self.unverifiedDelivery: error
    case let error as ChromiumProfileReceiverError: error
    case let error as SafariProfileError: error
    default: Self.launchFailure
    }
  }

  #if PICKVIA_E2E_AUTOMATION
    @discardableResult
    func executeWithProvenance(
      _ plan: LaunchPlan, installation: PlannedBrowserLaunch? = nil
    ) async throws -> BrowserLaunchObservation {
      guard let provenanceContext, let provenanceSink else {
        do {
          return try await executeObservedPlan(plan, installation: installation)
        } catch {
          throw Self.mapExecutionError(error)
        }
      }
      do {
        let profileLaunch = firefoxProfileLaunch(plan, installation: installation, mode: provenanceContext.mode)
        let resident = profileLaunch.flatMap {
          E2EFirefoxProfileReceiver.capture(profile: $0.profile, executable: $0.executable)
        }
        let chromiumLaunch = chromiumProfileLaunch(plan, installation: installation)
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
    }

    private func chromiumProfileLaunch(
      _ plan: LaunchPlan,
      installation: PlannedBrowserLaunch?
    ) -> ChromiumProfileLaunch? {
      guard case .executable(let executable, _) = plan,
        let binding = installation?.chromiumReceiver
      else { return nil }
      return ChromiumProfileLaunch(executable: executable, binding: binding)
    }

    private func chromiumProfileReceiver(_ launch: ChromiumProfileLaunch) -> E2EChromiumProfileReceiver? {
      E2EChromiumProfileReceiver.capture(
        launch.binding,
        executable: launch.executable,
        current: currentChromiumReceiver
      )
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
      -> (profile: E2EFirefoxProfileReceiver.ProfileDirectoryIdentity, executable: URL)?
    {
      guard let bundleIdentifier = installation?.bundleIdentifier,
        BrowserDescriptor.firefoxNamedPrivateBundleIdentifiers.contains(bundleIdentifier)
          || (bundleIdentifier == "app.zen-browser.zen" && mode == .normal),
        case .executable(let executable, let arguments) = plan,
        arguments.count >= 3, arguments[0] == "-profile",
        mode == .normal || (arguments.count == 4 && arguments[2] == "-private-window"),
        let directory = installation?.firefoxProfileDirectory,
        directory.path == arguments[1],
        let profile = E2EFirefoxProfileReceiver.profileIdentity(at: directory)
      else { return nil }
      return (profile, executable)
    }

    private static func mechanism(for plan: LaunchPlan) -> BrowserLaunchMechanism {
      switch plan {
      case .executable: .process
      case .safariProfile: .safariAccessibility
      case .workspace: .workspace
      case .duckDuckGo: .duckDuckGo
      }
    }

    private func executeObservedPlan(
      _ plan: LaunchPlan,
      installation: PlannedBrowserLaunch?,
      expectedChromiumReceiver: ChromiumProfileReceiver.State? = nil
    ) async throws -> BrowserLaunchObservation {
      let processIdentifier: Int32
      let mechanism: BrowserLaunchMechanism
      do {
        if let installation, installation.requiresChromiumPrivateBrowsing,
          !allowsChromiumPrivateBrowsing(installation.bundleIdentifier)
        {
          throw ChromiumProfileReceiverError.managedPrivateBrowsing
        }
        switch plan {
        case .executable(let application, let arguments):
          if let receiver = installation?.chromiumReceiver {
            guard ChromiumProfileReceiver.allowsManagedDataDirectory(
              bundleIdentifier: receiver.bundleIdentifier, selectedRoot: receiver.root)
            else { throw ChromiumProfileReceiverError.managedDataDirectory }
            let current = currentChromiumReceiver(receiver.applicationURL, receiver.root)
            if let expectedChromiumReceiver, current != expectedChromiumReceiver {
              throw BrowserLaunchUnprovenObservationError.adapterObservationUnavailable
            }
            guard current != nil else { throw ChromiumProfileReceiverError.restartBrowser }
          }
          processIdentifier = try await runBrowser(application, arguments: arguments, installation: installation)
          mechanism = .process
        case .safariProfile(let application, let url, let menuIdentifier):
          let router: any SafariProfileRouting = if let safariProfileRouter {
            safariProfileRouter
          } else {
            await SafariProfileRouter.shared
          }
          processIdentifier = try await router.open(
            url: url, applicationURL: application, menuIdentifier: menuIdentifier)
          mechanism = .safariAccessibility
        case .workspace(let application, let url):
          processIdentifier = try await workspace.open(url, withApplicationAt: application)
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
        throw BrowserLaunchUnprovenObservationError.adapterObservationUnavailable
      }
      guard
        let observation = BrowserLaunchObservation(
          processIdentifier: processIdentifier,
          mechanism: mechanism
        )
      else {
        throw BrowserLaunchUnprovenObservationError.adapterObservationUnavailable
      }
      return observation
    }
  #else
    private func executeObservedPlan(
      _ plan: LaunchPlan,
      installation: PlannedBrowserLaunch?
    ) async throws {
      do {
        if let installation, installation.requiresChromiumPrivateBrowsing,
          !allowsChromiumPrivateBrowsing(installation.bundleIdentifier)
        {
          throw ChromiumProfileReceiverError.managedPrivateBrowsing
        }
        switch plan {
        case .executable(let application, let arguments):
          if let receiver = installation?.chromiumReceiver {
            let access = profileFolders?.startAccess(for: receiver.bundleIdentifier)
            defer { access?.stopAccessingSecurityScopedResource() }
            guard ChromiumProfileReceiver.allowsManagedDataDirectory(
              bundleIdentifier: receiver.bundleIdentifier, selectedRoot: receiver.root)
            else { throw ChromiumProfileReceiverError.managedDataDirectory }
          }
          _ = try await runBrowser(application, arguments: arguments, installation: installation)
        case .safariProfile(let application, let url, let menuIdentifier):
          let router: any SafariProfileRouting = if let safariProfileRouter {
            safariProfileRouter
          } else {
            await SafariProfileRouter.shared
          }
          _ = try await router.open(
            url: url, applicationURL: application, menuIdentifier: menuIdentifier)
        case .workspace(let application, let url):
          _ = try await workspace.open(url, withApplicationAt: application)
        case .duckDuckGo(let application, let url, let mode):
          _ = try await duckDuckGoRouter.open(url: url, applicationURL: application, mode: mode)
        }
      } catch BrowserLaunchObservationError.workspaceCompletionDidNotReturnExactApplication {
        throw Self.unverifiedDelivery
      }
    }
  #endif

  public func hasActiveDuckDuckGoManagedSessions() async -> Bool {
    guard let coordinator = duckDuckGoRouter as? DuckDuckGoProcessCoordinator else { return false }
    return await coordinator.hasActiveManagedSessions()
  }

  public func launch(
    url: URL,
    application: RoutedApplication,
    target: RouteTarget,
    discoveredChromiumProfile: RouteTarget? = nil
  ) async throws {
    // Before makePlan succeeds there is no trustworthy mechanism to report. The E2E driver
    // therefore treats this bounded missing-provenance case as a harness failure.
    let plan = try makePlan(
      url: url, application: application, target: target,
      discoveredChromiumProfile: discoveredChromiumProfile)
    #if PICKVIA_E2E_AUTOMATION
      try await executeWithProvenance(plan.action, installation: plan)
    #else
      try await execute(plan)
    #endif
  }
}
