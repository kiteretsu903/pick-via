import Foundation
import XCTest

@testable import PickVia
@testable import PickViaCore

func AppModelTestcapabilityTarget(
  browser: RoutedApplication,
  profileIdentifier: String?,
  mode: BrowserMode
) -> RouteTarget {
  RouteTarget(
    id: BrowserCatalog.targetID(
      bundleIdentifier: browser.bundleIdentifier,
      profileIdentifier: profileIdentifier,
      mode: mode
    ),
    browserID: browser.id,
    label: profileIdentifier ?? browser.displayName,
    profileIdentifier: profileIdentifier,
    profileDisplayName: profileIdentifier,
    profileIdentity: profileIdentifier,
    mode: mode,
    isEnabled: true,
    sortOrder: 0,
    origin: .detected,
    availability: .available
  )
}

enum AppModelTestTestError: Error {
  case declined
  case denied
}

enum AppModelTestFixtures {
  static let browser = RoutedApplication(
    id: "com.example.browser",
    family: .chromium,
    displayName: "Example Browser",
    bundleIdentifier: "com.example.browser",
    applicationURL: URL(fileURLWithPath: "/Applications/Example.app"),
    executableURL: URL(fileURLWithPath: "/Applications/Example.app/Contents/MacOS/Example"),
    isAvailable: true
  )

  static func target(
    label: String = "Default",
    isEnabled: Bool = true,
    availability: TargetAvailability = .available
  ) -> RouteTarget {
    RouteTarget(
      id: "target",
      browserID: browser.id,
      label: label,
      profileIdentifier: "Default",
      profileDisplayName: "Default",
      mode: .normal,
      isEnabled: isEnabled,
      sortOrder: 0,
      origin: .detected,
      availability: availability
    )
  }

  static let config = PickViaConfig(
    schemaVersion: PickViaConfig.currentSchemaVersion,
    applications: [browser],
    targets: [target()]
  )

  static let chrome = RoutedApplication(
    id: "com.google.Chrome",
    family: .chromium,
    displayName: "Google Chrome",
    bundleIdentifier: "com.google.Chrome",
    applicationURL: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
    executableURL: URL(
      fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"),
    isAvailable: true
  )

  static let chromeBeta = RoutedApplication(
    id: "com.google.Chrome.beta",
    family: .chromium,
    displayName: "Google Chrome Beta",
    bundleIdentifier: "com.google.Chrome.beta",
    applicationURL: URL(fileURLWithPath: "/Applications/Google Chrome Beta.app"),
    executableURL: nil,
    isAvailable: true
  )

  static let firefox = RoutedApplication(
    id: "org.mozilla.firefox",
    family: .firefox,
    displayName: "Firefox",
    bundleIdentifier: "org.mozilla.firefox",
    applicationURL: URL(fileURLWithPath: "/Applications/Firefox.app"),
    executableURL: URL(fileURLWithPath: "/Applications/Firefox.app/Contents/MacOS/firefox"),
    isAvailable: true
  )

  static let discoveredChrome = DiscoveredBrowser(
    application: chrome,
    profiles: [DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil)]
  )

  static let discoveredChromeWithProfiles = DiscoveredBrowser(
    application: chrome,
    profiles: [
      DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil),
      DiscoveredProfile(identifier: "Profile 2", displayName: "Personal", directoryURL: nil),
    ]
  )

  static let browserConfig = editableConfig

  static let appleMail = RoutedApplication(
    id: "com.apple.mail",
    displayName: "Mail",
    bundleIdentifier: "com.apple.mail",
    capabilities: [.mail(isAvailable: true)],
    applicationURL: URL(fileURLWithPath: "/System/Applications/Mail.app")
  )

  static let outlook = RoutedApplication(
    id: "com.microsoft.Outlook",
    displayName: "Microsoft Outlook",
    bundleIdentifier: "com.microsoft.Outlook",
    capabilities: [.mail(isAvailable: true)],
    applicationURL: URL(fileURLWithPath: "/Applications/Microsoft Outlook.app")
  )

  static let appleMailDiscovery = DiscoveredMailApplication(
    bundleIdentifier: appleMail.bundleIdentifier,
    displayName: appleMail.displayName,
    applicationURL: appleMail.applicationURL
  )

  static let outlookDiscovery = DiscoveredMailApplication(
    bundleIdentifier: outlook.bundleIdentifier,
    displayName: outlook.displayName,
    applicationURL: outlook.applicationURL
  )

  static let appleMailTarget = RouteTarget(
    id: RouteTarget.mailID(bundleIdentifier: appleMail.bundleIdentifier),
    applicationID: appleMail.id,
    label: appleMail.displayName,
    isEnabled: true,
    sortOrder: 4,
    origin: .detected,
    availability: .available,
    capability: .mail
  )

  static let outlookTarget = RouteTarget(
    id: RouteTarget.mailID(bundleIdentifier: outlook.bundleIdentifier),
    applicationID: outlook.id,
    label: outlook.displayName,
    isEnabled: true,
    sortOrder: 8,
    origin: .detected,
    availability: .available,
    capability: .mail
  )

  static let mailConfig = PickViaConfig(
    schemaVersion: PickViaConfig.currentSchemaVersion,
    applications: [appleMail],
    targets: [appleMailTarget]
  )

  static let webAndMailConfig = PickViaConfig(
    schemaVersion: PickViaConfig.currentSchemaVersion,
    applications: editableConfig.applications + [appleMail],
    targets: editableConfig.targets + [appleMailTarget]
  )

  static let webAndTwoMailConfig = PickViaConfig(
    schemaVersion: PickViaConfig.currentSchemaVersion,
    applications: editableConfig.applications + [appleMail, outlook],
    targets: editableConfig.targets + [appleMailTarget, outlookTarget]
  )

  static func installedBrowser(
    _ bundleIdentifier: String,
    status: ProfileMetadataStatus,
    profiles: [DiscoveredProfile] = []
  ) -> DiscoveredBrowser {
    let descriptor = BrowserDescriptor.descriptor(forBundleIdentifier: bundleIdentifier)!
    return DiscoveredBrowser(
      application: RoutedApplication(
        id: descriptor.bundleIdentifier,
        family: descriptor.family,
        displayName: descriptor.displayName,
        bundleIdentifier: descriptor.bundleIdentifier,
        applicationURL: URL(fileURLWithPath: "/Applications/\(descriptor.displayName).app"),
        executableURL: nil,
        isAvailable: true
      ),
      profiles: profiles,
      metadataStatus: status
    )
  }

  static func discoveredFirefox(profiles: [DiscoveredProfile]) -> DiscoveredBrowser {
    DiscoveredBrowser(
      application: RoutedApplication(
        id: "org.mozilla.firefox",
        family: .firefox,
        displayName: "Firefox",
        bundleIdentifier: "org.mozilla.firefox",
        applicationURL: URL(fileURLWithPath: "/Applications/Firefox.app"),
        executableURL: URL(fileURLWithPath: "/Applications/Firefox.app/Contents/MacOS/firefox"),
        isAvailable: true
      ),
      profiles: profiles
    )
  }

  static let editableConfig = PickViaConfig(
    schemaVersion: PickViaConfig.currentSchemaVersion,
    applications: [chrome],
    targets: [
      RouteTarget(
        id: "work", browserID: chrome.id, label: "Work", profileIdentifier: "Profile 1",
        profileDisplayName: "Work", mode: .normal, isEnabled: true, sortOrder: 9, origin: .detected,
        availability: .available),
      RouteTarget(
        id: "work-private", browserID: chrome.id, label: "Work Private",
        profileIdentifier: "Profile 1", profileDisplayName: "Work", mode: .private,
        isEnabled: false, sortOrder: 20, origin: .detected, availability: .unavailable),
    ]
  )

  static let profileEditConfig = PickViaConfig(
    schemaVersion: PickViaConfig.currentSchemaVersion,
    applications: [chrome],
    targets: editableConfig.targets + [
      RouteTarget(
        id: "personal", browserID: chrome.id, label: "Personal", profileIdentifier: "Profile 2",
        profileDisplayName: "Personal", mode: .normal, isEnabled: true, sortOrder: 21,
        origin: .detected, availability: .available)
    ]
  )

  static let safariConfig = PickViaConfig(
    schemaVersion: PickViaConfig.currentSchemaVersion,
    applications: [
      RoutedApplication(
        id: "com.apple.Safari", family: .safari, displayName: "Safari",
        bundleIdentifier: "com.apple.Safari",
        applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"), executableURL: nil,
        isAvailable: true)
    ],
    targets: [
      RouteTarget(
        id: "safari", browserID: "com.apple.Safari", label: "Safari", profileIdentifier: nil,
        profileDisplayName: nil, mode: .normal, isEnabled: true, sortOrder: 0, origin: .detected,
        availability: .available)
    ]
  )

  static func copy(_ target: RouteTarget, label: String) -> RouteTarget {
    RouteTarget(
      id: target.id,
      browserID: target.applicationID,
      label: label,
      profileIdentifier: target.profileIdentifier,
      profileDisplayName: target.profileDisplayName,
      profileIdentity: target.profileIdentity,
      profileLaunchPath: target.profileLaunchPath,
      mode: target.mode,
      isEnabled: target.isEnabled,
      sortOrder: target.sortOrder,
      origin: target.origin,
      availability: target.availability
    )
  }

  static func copy(
    _ application: RoutedApplication,
    mailIsAvailable: Bool
  ) -> RoutedApplication {
    RoutedApplication(
      id: application.id,
      displayName: application.displayName,
      bundleIdentifier: application.bundleIdentifier,
      capabilities: application.capabilities.map { capability in
        capability.routeKind == .mail
          ? .mail(isAvailable: mailIsAvailable)
          : capability
      },
      applicationURL: application.applicationURL,
      browserExecutableURL: application.browserExecutableURL
    )
  }
}

final class AppModelTestConfigStoreStub: ConfigStoring, @unchecked Sendable {
  var config: PickViaConfig
  private(set) var loadCallCount = 0
  private(set) var saved: [PickViaConfig] = []
  private(set) var saveAttemptCount = 0
  var saveError: Error?
  let configuredLoadOutcome: ConfigLoadOutcome?

  init(
    config: PickViaConfig,
    saveError: Error? = nil,
    loadOutcome: ConfigLoadOutcome? = nil
  ) {
    self.config = config
    self.saveError = saveError
    self.configuredLoadOutcome = loadOutcome
  }
  func loadOutcome() -> ConfigLoadOutcome {
    loadCallCount += 1
    return configuredLoadOutcome ?? .loaded(config)
  }
  func load() throws -> PickViaConfig {
    loadCallCount += 1
    return config
  }
  @discardableResult
  func save(_ config: PickViaConfig) throws -> PickViaConfig {
    saveAttemptCount += 1
    if let saveError { throw saveError }
    let validated = try config.validatedAndMigrated()
    saved.append(validated)
    return validated
  }
  func resetSaved() { saved.removeAll() }
}

final class AppModelTestFailOnceConfigStore: ConfigStoring, @unchecked Sendable {
  private let wrapped: any ConfigStoring
  private var error: Error?

  init(wrapping wrapped: any ConfigStoring, error: any Error) {
    self.wrapped = wrapped
    self.error = error
  }

  func load() throws -> PickViaConfig {
    try wrapped.load()
  }

  func loadOutcome() -> ConfigLoadOutcome {
    wrapped.loadOutcome()
  }

  @discardableResult
  func save(_ config: PickViaConfig) throws -> PickViaConfig {
    if let error {
      self.error = nil
      throw error
    }
    return try wrapped.save(config)
  }
}

final class AppModelTestBrowserCatalogStub: BrowserDiscovering, @unchecked Sendable {
  var discovered: [DiscoveredBrowser]
  var reconciled: PickViaConfig
  private(set) var reconcileInputs: [PickViaConfig] = []
  private let reconciler: ((PickViaConfig) -> PickViaConfig)?
  private var configuredScanResult: BrowserScanResult?
  private let targeted: [String: DiscoveredBrowser]
  private(set) var scanResultCallCount = 0
  private(set) var targetedScanBundleIdentifiers: [String] = []

  init(
    discovered: [DiscoveredBrowser] = [],
    reconciled: PickViaConfig = .initial,
    scanResult: BrowserScanResult? = nil,
    targeted: [String: DiscoveredBrowser] = [:],
    reconciler: ((PickViaConfig) -> PickViaConfig)? = nil
  ) {
    self.discovered = discovered
    self.reconciled = reconciled
    self.reconciler = reconciler
    self.configuredScanResult = scanResult
    self.targeted = targeted
  }
  func scanResult(for bundleIdentifier: String) -> DiscoveredBrowser? {
    targetedScanBundleIdentifiers.append(bundleIdentifier)
    return targeted[bundleIdentifier]
  }

  func scanResult() -> BrowserScanResult {
    scanResultCallCount += 1
    return configuredScanResult
      ?? BrowserScanResult(
        browsers: discovered,
        profileAccessIssues: [],
        isAuthoritative: !discovered.isEmpty || reconciled != .initial
      )
  }
  func reconcile(discovered: [DiscoveredBrowser], with config: PickViaConfig) -> PickViaConfig {
    reconcileInputs.append(config)
    return reconciler?(config) ?? reconciled
  }
  func resetReconcileInputs() { reconcileInputs.removeAll() }
  func resetScanCalls() { scanResultCallCount = 0 }
  func resetTargetedScanCalls() { targetedScanBundleIdentifiers.removeAll() }
  func setScanResult(_ scanResult: BrowserScanResult) { configuredScanResult = scanResult }
}

final class AppModelTestMailCatalogStub: MailDiscovering, @unchecked Sendable {
  private var configuredScan: MailScanResult
  private let reconciler: ((MailScanResult, PickViaConfig) -> PickViaConfig)?
  private let fallback: PickViaConfig?
  private(set) var scanResultCallCount = 0
  private(set) var reconcileInputs: [PickViaConfig] = []
  private(set) var runtimeFallbackInputs: [PickViaConfig] = []

  init(
    scan: MailScanResult,
    runtimeFallback: PickViaConfig? = nil,
    reconciler: ((MailScanResult, PickViaConfig) -> PickViaConfig)? = nil
  ) {
    configuredScan = scan
    fallback = runtimeFallback
    self.reconciler = reconciler
  }

  static func authoritative(
    _ applications: [DiscoveredMailApplication]
  ) -> AppModelTestMailCatalogStub {
    AppModelTestMailCatalogStub(
      scan: MailScanResult(applications: applications, isAuthoritative: true)
    )
  }

  static var nonAuthoritative: AppModelTestMailCatalogStub {
    AppModelTestMailCatalogStub(
      scan: MailScanResult(applications: [], isAuthoritative: false)
    )
  }

  static var missing: AppModelTestMailCatalogStub {
    .authoritative([])
  }

  func scanResult() -> MailScanResult {
    scanResultCallCount += 1
    return configuredScan
  }

  func reconcile(_ scan: MailScanResult, with config: PickViaConfig) -> PickViaConfig {
    reconcileInputs.append(config)
    return reconciler?(scan, config) ?? MailCatalog.reconcile(scan, with: config)
  }

  func runtimeSanitizedFallback(_ config: PickViaConfig) -> PickViaConfig {
    runtimeFallbackInputs.append(config)
    return fallback ?? config
  }

  func setScan(_ scan: MailScanResult) {
    configuredScan = scan
  }
}

final class AppModelTestProfileAccessManagerSpy: ProfileAccessManaging, @unchecked Sendable {
  private var persistenceByBundleIdentifier: [String: ProfileGrantPersistence]
  private let installOutcome: ProfileGrantPersistence
  private let installError: Error?
  private(set) var installed: [(root: URL, bundleIdentifier: String)] = []
  private(set) var removedBundleIdentifiers: [String] = []

  init(
    persistence: [String: ProfileGrantPersistence] = [:],
    installOutcome: ProfileGrantPersistence = .persistent,
    installError: Error? = nil
  ) {
    persistenceByBundleIdentifier = persistence
    self.installOutcome = installOutcome
    self.installError = installError
  }

  func beginAccess(for bundleIdentifier: String) -> ProfileRootAccess {
    .missing
  }

  func installGrant(
    root: URL,
    for bundleIdentifier: String
  ) throws -> ProfileGrantPersistence {
    installed.append((root, bundleIdentifier))
    if let installError { throw installError }
    persistenceByBundleIdentifier[bundleIdentifier] = installOutcome
    return installOutcome
  }

  func persistence(for bundleIdentifier: String) -> ProfileGrantPersistence? {
    persistenceByBundleIdentifier[bundleIdentifier]
  }

  func removeGrant(for bundleIdentifier: String) throws {
    removedBundleIdentifiers.append(bundleIdentifier)
    persistenceByBundleIdentifier[bundleIdentifier] = nil
  }
}

final class AppModelTestProfileRootValidatorFileSystem: FileSystem, @unchecked Sendable {
  let files: [URL: Data]

  init(files: [URL: Data]) {
    self.files = files
  }

  func createDirectory(at url: URL) throws {}
  func fileExists(at url: URL) -> Bool { files[url] != nil }
  func read(from url: URL) throws -> Data {
    guard let data = files[url] else { throw CocoaError(.fileReadNoSuchFile) }
    return data
  }
  func writeAtomically(_ data: Data, to url: URL) throws {}
  func moveItem(at source: URL, to destination: URL) throws {}
  func replaceItem(at destination: URL, with source: URL) throws {}
}

@MainActor
final class AppModelTestPreferencesStub: PreferencesStoring {
  var booleans: [String: Bool]
  var integers: [String: Int]
  private(set) var setBooleans: [String: Bool] = [:]
  private(set) var setIntegers: [String: Int] = [:]

  init(booleans: [String: Bool] = [:], integers: [String: Int] = [:]) {
    self.booleans = booleans
    self.integers = integers
  }

  func bool(forKey key: String) -> Bool? { booleans[key] }
  func integer(forKey key: String) -> Int? { integers[key] }
  func set(_ value: Bool, forKey key: String) {
    setBooleans[key] = value
    booleans[key] = value
  }
  func set(_ value: Int, forKey key: String) {
    setIntegers[key] = value
    integers[key] = value
  }
}

@MainActor
final class AppModelTestDefaultBrowserSpy: DefaultHandlerServicing {
  var statuses: [DefaultHandlerStatus]
  var requestError: Error?
  private(set) var statusCallCount = 0
  private(set) var requestedSchemes: [String] = []

  init(
    status: DefaultHandlerStatus = .unknown,
    requestError: Error? = nil
  ) {
    statuses = [status]
    self.requestError = requestError
  }

  init(statuses: [DefaultHandlerStatus], requestError: Error? = nil) {
    precondition(!statuses.isEmpty)
    self.statuses = statuses
    self.requestError = requestError
  }

  func status() -> DefaultHandlerStatus {
    let index = min(statusCallCount, statuses.count - 1)
    statusCallCount += 1
    return statuses[index]
  }
  func requestDefault(for schemes: [String]) async throws {
    requestedSchemes.append(contentsOf: schemes)
    if let requestError { throw requestError }
  }

}

@MainActor
final class AppModelTestLoginItemStub: LoginItemServicing {
  var isEnabled: Bool
  var setError: Error?
  private(set) var requestedValues: [Bool] = []
  private(set) var openCalls = 0
  var nextStatus: LoginItemStatus?
  private var didSet = false

  var registrationStatus: LoginItemStatus {
    if didSet, let nextStatus { return nextStatus }
    return isEnabled ? .enabled : .off
  }

  init(isEnabled: Bool = false, setError: Error? = nil) {
    self.isEnabled = isEnabled
    self.setError = setError
  }

  func setEnabled(_ enabled: Bool) throws {
    requestedValues.append(enabled)
    if let setError { throw setError }
    didSet = true
    isEnabled = enabled
  }

  func openLoginItems() { openCalls += 1 }
}

@MainActor
final class AppModelTestRoutingSpy: AppRouting {
  private(set) var acceptedURLs: [URL] = []
  private(set) var previewedURLs: [URL] = []
  private(set) var refreshCallCount = 0

  func accept(_ invocation: RouteInvocation, context: RoutingContext) {
    acceptedURLs.append(invocation.route.url)
  }
  func prepareDeferredRequest(_ invocation: RouteInvocation, context: RoutingContext) -> @MainActor () -> Void {
    { self.accept(invocation, context: context) }
  }
  func shortcutDestinations(for kind: RouteKind) -> RoutingTargetSnapshot { .init(applications: [], targets: []) }
  func openShortcutURL(_ url: URL, in targetID: RouteTarget.ID, kind: RouteKind) async throws {}
  func preview(_ url: URL) { previewedURLs.append(url) }
  func refreshCurrent() { refreshCallCount += 1 }
  func setContextualChooserSettingsOpen(_ isOpen: Bool) {}
  func excludeNewChooserRule(_ ruleID: RoutingRule.ID, for requestID: UUID) {}
}
