import AppKit
import Foundation
import Observation
import PickViaCore

public struct RescanSummary: Equatable, Sendable {
  public let removedCount: Int

  public init(removedCount: Int) {
    self.removedCount = removedCount
  }

  public var browserText: String {
    switch removedCount {
    case 0: L10n.tr("All browser profiles are up to date.")
    case 1: L10n.tr("Rescanned and removed 1 missing item.")
    default: L10n.tr("Rescanned and removed {0} missing items.", String(removedCount))
    }
  }

  public var mailText: String {
    switch removedCount {
    case 0: L10n.tr("All mail apps are up to date.")
    case 1: L10n.tr("Rescanned and removed 1 missing mail app.")
    default: L10n.tr("Rescanned and removed {0} missing mail apps.", String(removedCount))
    }
  }
}

@MainActor
@Observable
public final class AppModel {
  package static let webDefaultUnconfirmed = "PickVia was not made the default browser for HTTP and HTTPS. You can try again."
  private static let mailDefaultUnconfirmed = "PickVia was not made the default mail app. You can try again."

  public private(set) var config: PickViaConfig = .initial
  public private(set) var defaultStatus: DefaultHandlerStatus = .unknown
  public private(set) var loginItemStatus: LoginItemStatus = .off
  public var launchesAtLogin: Bool { loginItemStatus == .enabled }
  public private(set) var errorMessage: String?
  package private(set) var isRequestingDefault = false
  public private(set) var mailErrorMessage: String?
  public private(set) var configurationRecovery: ConfigurationRecoveryState = .none
  public private(set) var safariProfilesEnabled: Bool
  public private(set) var hasSafariAccessibilityAccess: Bool
  public private(set) var isRescanningBrowsers = false
  public private(set) var isRescanningMail = false
  public private(set) var browserRescanSummary: RescanSummary?
  public private(set) var mailRescanSummary: RescanSummary?
  public private(set) var safariRefreshErrorMessage: String?
  private var safariProfileNames: [String]?
  public var safariFoundProfileCount: Int? { safariProfileNames?.count }
  public let routingPolicySettings: RoutingPolicySettings
  public private(set) var hasActiveRoutingWork = false

  public var configurationRecoveryMessage: String? {
    switch configurationRecovery {
    case .none:
      nil
    case .recoveredCorruption:
      "PickVia recovered a corrupt configuration. Review Browser settings before continuing."
    case .loadFailed:
      "PickVia could not read its configuration. The existing file was left unchanged."
    }
  }

  private var generalPreferences = GeneralPreferences()

  public var showsURLInChooser: Bool {
    get { generalPreferences.showsURLInChooser }
    set {
      updateGeneralPreferences({ $0.showsURLInChooser = newValue }) {
        preferences.set(newValue, forKey: PreferenceKey.showsURLInChooser)
      }
    }
  }

  public var chooserDensity: ChooserDensity {
    get { generalPreferences.chooserDensity }
    set {
      updateGeneralPreferences({ $0.chooserDensity = newValue }) {
        preferences.set(newValue.rawValue, forKey: PreferenceKey.chooserDensity)
      }
    }
  }


  public var usesLiquidGlass: Bool {
    get { generalPreferences.usesLiquidGlass }
    set {
      updateGeneralPreferences({ $0.usesLiquidGlass = newValue }) {
        preferences.set(newValue, forKey: PreferenceKey.usesLiquidGlass)
      }
    }
  }

  package var reducesPickerMotion: Bool {
    get { generalPreferences.reducesPickerMotion }
    set {
      updateGeneralPreferences({ $0.reducesPickerMotion = newValue }) {
        preferences.set(newValue, forKey: PreferenceKey.reducesPickerMotion)
      }
    }
  }

  public var autoRescanAndClean: Bool {
    get { generalPreferences.autoRescanAndClean }
    set {
      updateGeneralPreferences({ $0.autoRescanAndClean = newValue }) {
        preferences.set(newValue, forKey: PreferenceKey.autoRescanAndClean)
      }
      syncAutoRescanSchedule()
    }
  }

  package var languageSelection: String {
    get { generalPreferences.language }
    set {
      updateGeneralPreferences({ $0.language = newValue }) {
        #if PICKVIA_E2E_AUTOMATION
          let defaults = UserDefaults.standard
          var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
          arguments[L10n.preferenceKey] = newValue
          defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        #else
          UserDefaults.standard.set(newValue, forKey: L10n.preferenceKey)
        #endif
        L10n.invalidateCache()
      }
    }
  }

  public private(set) var onboardingStep: Int {
    didSet {
      guard isLoaded, !isReloadingPersistedPreferences else { return }
      preferences.set(onboardingStep, forKey: PreferenceKey.onboardingStep)
      onPreferencesChanged?()
    }
  }

  public var browsers: [RoutedApplication] { config.browsers }
  public var targets: [RouteTarget] { config.targets }
  public var mailApplications: [RoutedApplication] {
    config.applications.filter { $0.supports(.mail) }
  }
  public var mailTargets: [RouteTarget] {
    config.targets.filter { $0.routeKind == .mail }
  }
  // A catalog scan can load an empty Safari cache without ever reading the profile menu.
  package var safariProfilesVerified: Bool {
    safariProfilesEnabled && hasSafariAccessibilityAccess && safariFoundProfileCount != nil
  }

  public var browserSettingsIssueSummary: BrowserSettingsIssueSummary {
    makeBrowserSettingsIssueSummary(
      authoritativeScan: latestAuthoritativeBrowserScan,
      safariProfilesVerified: safariProfilesVerified,
      config: config
    )
  }

  public var accessDeniedBrowsers: [RoutedApplication] {
    latestAuthoritativeBrowserScan?.browsers
      .filter { $0.metadataStatus == .accessDenied }
      .map(\.application) ?? []
  }

  public var damagedMetadataBrowsers: [RoutedApplication] {
    latestAuthoritativeBrowserScan?.browsers
      .filter { $0.metadataStatus == .metadataDamaged }
      .map(\.application) ?? []
  }

  public func metadataStatus(for browserID: RoutedApplication.ID) -> ProfileMetadataStatus? {
    latestAuthoritativeBrowserScan?.browsers.first { $0.application.id == browserID }?.metadataStatus
  }

  package func profileDiscoverySummary(for browserID: RoutedApplication.ID) -> String? {
    if browserID == MacOSControlPermission.safariBundleIdentifier {
      guard safariProfilesEnabled, hasSafariAccessibilityAccess, let count = safariFoundProfileCount else { return nil }
      return Self.profileCountText(count)
    }
    guard let browser = latestAuthoritativeBrowserScan?.browsers.first(where: { $0.application.id == browserID }),
      browser.descriptor?.hasFileBackedProfiles == true else { return nil }
    switch browser.metadataStatus {
    case .metadataAbsent:
      return L10n.tr("No profiles found")
    case .loaded:
      if browser.profiles.count == 1, browser.profiles.first?.isDefault == true {
        return L10n.tr("Using the default profile")
      }
      return Self.profileCountText(browser.profiles.count)
    case .notRequested, .accessDenied, .metadataDamaged, .notApplicable:
      return nil
    }
  }

  package static func profileCountText(_ count: Int) -> String {
    switch count {
    case 0: L10n.tr("No profiles found")
    case 1: L10n.tr("1 profile found")
    default: L10n.tr("{0} profiles found", String(count))
    }
  }

  public var hasBrowserScanIssues: Bool {
    !accessDeniedBrowsers.isEmpty || !damagedMetadataBrowsers.isEmpty || safariRefreshErrorMessage != nil
  }

  public var needsProfileAccessPermission: Bool {
    !accessDeniedBrowsers.isEmpty || (safariProfilesEnabled && !safariProfilePreferences.hasAccessibilityAccess)
  }

  package func findProfiles(for browserID: RoutedApplication.ID) async throws {
    guard !isRescanningBrowsers, metadataStatus(for: browserID) == .notRequested else { return }
    isRescanningBrowsers = true
    defer { isRescanningBrowsers = false }
    preferences.set(true, forKey: PreferenceKey.profileDiscoveryKey(for: browserID))
    onPreferencesChanged?()
    let catalog = browserCatalog
    let result = await Task.detached(priority: .userInitiated) {
      catalog.scanResult(for: browserID)
    }.value
    _ = try performBrowserScan(
      pruneUnavailable: false, targeted: ([browserID], [result].compactMap { $0 })
    )
  }

  private var profileFolders: ProfileFolderAccess? {
    (browserCatalog as? BrowserCatalog)?.profileFolders
  }

  package func hasSavedProfileFolder(for id: String) -> Bool {
    profileFolders?.hasBookmark(for: id) == true
  }

  package func forgetProfileFolder(for id: String) async {
    guard !isRescanningBrowsers, let profileFolders else { return }
    isRescanningBrowsers = true
    defer { isRescanningBrowsers = false }
    do {
      try await onProfileFolderChanged?(id, nil)
    } catch {
      errorMessage = "PickVia could not remove the saved browser folder access."
      return
    }
    preferences.set(false, forKey: PreferenceKey.profileDiscoveryKey(for: id))
    profileFolders.forget(id)
    onPreferencesChanged?()
    let result = browserCatalog.scanResult(for: id)
    _ = try? performBrowserScan(pruneUnavailable: false, targeted: ([id], [result].compactMap { $0 }))
  }

  func receiveProfileFolderChange(for id: String, transfer: Data?) -> Bool {
    guard let profileFolders else { return false }
    if let transfer {
      do {
        try profileFolders.receive(transfer, for: id)
      } catch {
        return false
      }
    } else {
      preferences.set(false, forKey: PreferenceKey.profileDiscoveryKey(for: id))
      profileFolders.forget(id)
      let result = browserCatalog.scanResult(for: id)
      recordAuthoritativeScan(replacingBrowserResults(for: [id], with: [result].compactMap { $0 }))
    }
    return true
  }

  package func chooseProfileFolder(for id: String) async {
    guard !isRescanningBrowsers, metadataStatus(for: id) == .accessDenied,
      let folders = profileFolders, let folder = folders.folder(for: id),
      let browser = browsers.first(where: { $0.id == id }) else { return }
    isRescanningBrowsers = true
    defer { isRescanningBrowsers = false }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = false
    panel.directoryURL = folder
    panel.message = L10n.tr("Choose the “{0}” folder for {1}.", folder.lastPathComponent, browser.displayName)
    panel.prompt = L10n.tr("Choose Folder")
    NSApp.activate()
    guard panel.runModal() == .OK, let selection = panel.url else { return }
    let accessing = selection.startAccessingSecurityScopedResource()
    defer { if accessing { selection.stopAccessingSecurityScopedResource() } }

    func showError(_ message: String) {
      let alert = NSAlert()
      alert.messageText = message
      alert.informativeText = folder.path
      alert.runModal()
    }
    let bookmark: Data
    let transfer: Data
    do {
      guard let data = try folders.bookmark(for: selection, id: id) else {
        showError(L10n.tr("Choose the “{0}” folder for {1}.", folder.lastPathComponent, browser.displayName))
        return
      }
      bookmark = data
      transfer = try selection.bookmarkData(options: [])
    } catch {
      showError(L10n.tr("PickVia could not save access to the selected browser folder."))
      return
    }
    let catalog = browserCatalog
    let result = await Task.detached(priority: .userInitiated) {
      catalog.scanResult(for: id)
    }.value
    guard let result else {
      showError(L10n.tr("Browser missing"))
      return
    }
    if result.metadataStatus == .accessDenied {
      showError(L10n.tr("PickVia still can’t read this folder. Check its permissions in Finder."))
      return
    }
    if result.metadataStatus == .loaded {
      do {
        try await onProfileFolderChanged?(id, transfer)
      } catch {
        showError(L10n.tr("PickVia could not save access to the selected browser folder."))
        return
      }
      folders.save(bookmark, for: id)
    }
    await applySelectedFolderScan(result)
  }

  func applySelectedFolderScan(_ result: DiscoveredBrowser) async {
    let id = result.application.id
    guard result.metadataStatus != .loaded, let session = permissionGuide.session,
      session.kind == .filesAndFolders, session.phase == .waiting
    else {
      _ = try? performBrowserScan(pruneUnavailable: false, targeted: ([id], [result]))
      return
    }
    // The temporary read cannot be repeated after the panel's scope ends. Recheck earlier grants
    // now, since this result may finish the batch without another poll.
    let granted = session.items.filter { $0.status == .granted }.map(\.id)
    let checked = granted.isEmpty ? [] : await permissionGuide.probeBrowserAccess(granted)
    _ = try? performBrowserScan(pruneUnavailable: false, targeted: ([id] + granted, [result] + checked))
    syncPermissionGuideFilesAndFolders(removedCount: 0)
  }

  // Merge into the latest scan after the asynchronous read. Other browsers may have refreshed meanwhile.
  private func replacingBrowserResults(for ids: [String], with scanned: [DiscoveredBrowser]) -> BrowserScanResult {
    let updated = (latestAuthoritativeBrowserScan?.browsers ?? []).compactMap { browser in
      let id = browser.application.id
      return ids.contains(id) ? scanned.first { $0.application.id == id } : browser
    }
    return BrowserScanResult(browsers: updated)
  }

  public func openFilesAndFoldersSettings(for browserID: RoutedApplication.ID? = nil) {
    permissionGuide.presentFilesAndFolders(browsers: accessDeniedBrowsers, for: browserID)
  }

  public func openSafariPermissionSettings() {
    refreshSafariAccessibilityAccess()
    let alreadyGranted = hasSafariAccessibilityAccess
    if !alreadyGranted {
      safariAwaitingAccessibilityGrant = true
    }
    permissionGuide.presentSafariAccessibility(isAlreadyGranted: alreadyGranted)
  }

  public var isOnboardingComplete: Bool {
    onboardingStep == Onboarding.completedStep
  }

  public var canRequestDefaultBrowser: Bool {
    canContinueOnboardingReview
  }

  public var canContinueOnboardingReview: Bool {
    config.targets.contains { target in
      guard
        target.routeKind == .web,
        target.isEnabled,
        target.availability == .available,
        let browser = config.browsers.first(where: { $0.id == target.applicationID })
      else { return false }
      return browser.isAvailable(for: .web)
    }
  }

  public var canContinueMailReview: Bool {
    _ = config
    return !routingSnapshot(for: .mail).targets.isEmpty
  }

  private let configStore: any ConfigStoring
  private let browserCatalog: any BrowserDiscovering
  private let mailCatalog: any MailDiscovering
  private let preferences: any PreferencesStoring
  private let defaultBrowser: any DefaultHandlerServicing
  private let loginItem: any LoginItemServicing
  private let routing: any AppRouting
  private let targetSnapshot: MutableTargetSnapshot?
  private let safariProfilePreferences: SafariProfilePreferences
  private let safariProfileRouter: any SafariProfileRouting
  private let now: () -> Date
  private var isLoaded = false
  package private(set) var hasCompletedStartupDiscovery = false
  private var startupDiscoveryTask: Task<Void, Never>?
  private var latestAuthoritativeBrowserScan: BrowserScanResult?
  private var lastAutoRescanDate: Date?
  private var autoRescanScheduleActive = false
  private var safariAwaitingAccessibilityGrant = false
  public let permissionGuide: PermissionGuideCoordinator
  private let autoRescanScheduler = AutoRescanScheduler()
  package private(set) var isContextualChooserSettingsSessionActive = false
  package var onProfileFolderChanged: (@MainActor (String, Data?) async throws -> Void)?
  package var onConfigSaved: (@MainActor (Set<String>) -> Void)?
  package var onPreferencesChanged: (@MainActor () -> Void)?
  package var onPreviewChooser: (@MainActor (RouteKind) -> Void)?
  @ObservationIgnored package var onRoutingActivity: (@MainActor () -> Void)?
  @ObservationIgnored private var isReloadingPersistedPreferences = false
  @ObservationIgnored private var browserScanGeneration: UInt64 = 0

  public init(
    configStore: any ConfigStoring,
    browserCatalog: any BrowserDiscovering,
    mailCatalog: any MailDiscovering = MissingMailCatalog(),
    preferences: any PreferencesStoring,
    defaultBrowser: any DefaultHandlerServicing,
    loginItem: any LoginItemServicing,
    routing: any AppRouting,
    targetSnapshot: MutableTargetSnapshot? = nil,
    routingPolicySettings: RoutingPolicySettings = RoutingPolicySettings(),
    safariProfilePreferences: SafariProfilePreferences = SafariProfilePreferences(),
    safariProfileRouter: any SafariProfileRouting = SafariProfileRouter.shared,
    now: @escaping () -> Date = Date.init,
    permissionGuidePresenter: any PermissionGuidePresenting = NoopPermissionGuidePresenter(),
    openSystemSettingsURL: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) },
    onReturnFromPermissionGuide: @escaping @MainActor () -> Void = {},
    permissionGuidePollInterval: Duration = .seconds(1),
    permissionGuideSleep: @escaping @Sendable (Duration) async throws -> Void = {
      try await Task.sleep(for: $0)
    }
  ) {
    self.configStore = configStore
    self.browserCatalog = browserCatalog
    self.mailCatalog = mailCatalog
    self.preferences = preferences
    self.defaultBrowser = defaultBrowser
    self.loginItem = loginItem
    self.routing = routing
    self.targetSnapshot = targetSnapshot
    self.routingPolicySettings = routingPolicySettings
    self.safariProfilePreferences = safariProfilePreferences
    self.safariProfileRouter = safariProfileRouter
    self.now = now
    self.permissionGuide = PermissionGuideCoordinator(
      presenter: permissionGuidePresenter,
      openURL: openSystemSettingsURL,
      pollInterval: permissionGuidePollInterval,
      sleep: permissionGuideSleep,
      onReturnToPickVia: onReturnFromPermissionGuide
    )
    safariProfilesEnabled = safariProfilePreferences.isEnabled
    hasSafariAccessibilityAccess = safariProfilePreferences.hasAccessibilityAccess
    onboardingStep = 1
    hasActiveRoutingWork = routing.hasActiveWork
    routing.onWorkStateChange = { [weak self] active in
      guard let self else { return }
      self.hasActiveRoutingWork = active
      self.onRoutingActivity?()
    }
    configurePermissionGuide()
  }

  public func load() {
    guard !isLoaded else { return }
    loadGeneralPreferences()
    refreshSafariAccessibilityAccess()
    finishSynchronousLoad(outcome: configStore.loadOutcome())
  }

  public func loadForFastLaunch() {
    guard !isLoaded else { return }
    loadGeneralPreferences()
    refreshSafariAccessibilityAccess()

    let outcome = configStore.loadOutcome()
    guard case .loaded(let loadedConfig) = outcome,
      !loadedConfig.applications.isEmpty,
      !loadedConfig.targets.isEmpty
    else {
      finishSynchronousLoad(outcome: outcome)
      return
    }

    retainExistingProfileDiscovery(in: loadedConfig)
    let hydratedConfig = hydrateApplicationLocations(in: loadedConfig)
    config = hydratedConfig
    targetSnapshot?.publish(hydratedConfig)
    safariAwaitingAccessibilityGrant =
      safariProfilesEnabled && !safariProfilePreferences.hasAccessibilityAccess

    let persistedVersion = preferences.integer(forKey: PreferenceKey.onboardingVersion) ?? 1
    let persistedStep = preferences.integer(forKey: PreferenceKey.onboardingStep) ?? Onboarding.firstStep
    if persistedVersion == Onboarding.currentVersion && persistedStep == Onboarding.completedStep {
      onboardingStep = Onboarding.completedStep
    } else {
      refreshLoginItemStatus()
      defaultStatus = defaultBrowser.status()
      onboardingStep = normalizedOnboardingStep(persistedStep, persistedVersion: persistedVersion)
      if persistedVersion != Onboarding.currentVersion {
        preferences.set(onboardingStep, forKey: PreferenceKey.onboardingStep)
        preferences.set(Onboarding.currentVersion, forKey: PreferenceKey.onboardingVersion)
      } else if onboardingStep != persistedStep {
        preferences.set(onboardingStep, forKey: PreferenceKey.onboardingStep)
      }
    }

    isLoaded = true
    hasCompletedStartupDiscovery = false

    let browserCatalog = self.browserCatalog
    let mailCatalog = self.mailCatalog
    startupDiscoveryTask = Task { @MainActor [weak self] in
      await Task.yield()
      while !Task.isCancelled {
        let initialGeneration: UInt64? = self.flatMap {
          $0.hasCompletedStartupDiscovery ? nil : $0.browserScanGeneration
        }
        guard let scanGeneration = initialGeneration else { return }
        let (browserScan, mailScan) = await Task.detached(priority: .utility) {
          (browserCatalog.scanResult(), mailCatalog.scanResult())
        }.value
        guard let self, !Task.isCancelled, !self.hasCompletedStartupDiscovery else { return }
        if self.browserScanGeneration == scanGeneration {
          self.applyStartupDiscovery(browserScan: browserScan, mailScan: mailScan)
          return
        }
      }
    }
  }

  private func hydrateApplicationLocations(in loadedConfig: PickViaConfig) -> PickViaConfig {
    var changed = false
    let hydratedApps = loadedConfig.applications.map { app -> RoutedApplication in
      guard app.applicationURL.path == "/" else { return app }
      if app.supports(.web),
        let location = browserCatalog.fastApplicationLocation(forBundleIdentifier: app.bundleIdentifier)
      {
        changed = true
        return RoutedApplication(
          id: app.id,
          displayName: app.displayName,
          bundleIdentifier: app.bundleIdentifier,
          capabilities: app.capabilities,
          applicationURL: location.applicationURL,
          browserExecutableURL: location.executableURL
        )
      }
      if app.supports(.mail),
        let url = mailCatalog.fastApplicationURL(forBundleIdentifier: app.bundleIdentifier)
      {
        changed = true
        return RoutedApplication(
          id: app.id,
          displayName: app.displayName,
          bundleIdentifier: app.bundleIdentifier,
          capabilities: app.capabilities,
          applicationURL: url,
          browserExecutableURL: app.browserExecutableURL
        )
      }
      return app
    }
    guard changed else { return loadedConfig }
    return PickViaConfig(
      schemaVersion: loadedConfig.schemaVersion,
      applications: hydratedApps,
      targets: loadedConfig.targets
    )
  }

  public func ensureStartupDiscoveryCompleted() {
    guard isLoaded, !hasCompletedStartupDiscovery else { return }
    startupDiscoveryTask?.cancel()
    startupDiscoveryTask = nil
    guard configurationRecovery != .loadFailed else {
      hasCompletedStartupDiscovery = true
      return
    }
    let browserScan = browserCatalog.scanResult()
    let mailScan = mailCatalog.scanResult()
    applyStartupDiscovery(browserScan: browserScan, mailScan: mailScan)
  }

  // v2.0.0 stored detected profile identities before per-browser discovery preferences existed.
  // Keep those working on upgrade. A browser-level target alone never opts a browser in.
  private func retainExistingProfileDiscovery(in config: PickViaConfig) {
    guard preferences.integer(forKey: PreferenceKey.onboardingStep) != nil
      || preferences.integer(forKey: PreferenceKey.onboardingVersion) != nil else { return }
    let ids = Set(config.targets.compactMap { target -> String? in
      guard target.origin == .detected, target.profileIdentity != nil, target.availability == .available
      else { return nil }
      return target.applicationID
    })
    for id in ids where BrowserDescriptor.descriptor(forBundleIdentifier: id)?.hasFileBackedProfiles == true {
      let key = PreferenceKey.profileDiscoveryKey(for: id)
      if preferences.bool(forKey: key) == nil { preferences.set(true, forKey: key) }
    }
  }

  private func finishSynchronousLoad(outcome loadOutcome: ConfigLoadOutcome) {
    let loadedConfig: PickViaConfig
    switch loadOutcome {
    case .missing(let loaded), .loaded(let loaded):
      loadedConfig = loaded
    case .recoveredCorruption(let recovered):
      loadedConfig = recovered
      configurationRecovery = .recoveredCorruption
    case .failure:
      loadedConfig = .initial
      configurationRecovery = .loadFailed
    }

    if configurationRecovery != .loadFailed {
      retainExistingProfileDiscovery(in: loadedConfig)
      let shouldPrune = generalPreferences.autoRescanAndClean
      let browserScan = browserCatalog.scanResult()
      recordAuthoritativeScan(browserScan)
      if browserScan.browsers.contains(where: { $0.metadataStatus == .metadataDamaged }),
        configurationRecovery == .none
      {
        errorMessage =
          "Couldn’t read your browser profiles."
      }
      let mailScan = mailCatalog.scanResult()
      let outcome = commitStartupDiscovery(
        baseFallback: loadedConfig,
        browserScan: browserScan,
        mailScan: mailScan,
        shouldPrune: shouldPrune
      )
      config = hydrateApplicationLocations(in: outcome.reconciled)
      if outcome.savedChanged && outcome.savedSucceeded {
        onConfigSaved?([])
      }
      if outcome.savedSucceeded,
        shouldPrune,
        !(outcome.browserPrune?.removedTargetIDs.isEmpty ?? true)
          || !(outcome.mailPrune?.removedTargetIDs.isEmpty ?? true)
      {
        try? routingPolicySettings.prunePickerCustomizations(
          retaining: pickerCustomizationTargetIDs
        )
      }
      if shouldPrune {
        lastAutoRescanDate = now()
      }
      targetSnapshot?.publish(config)
      safariAwaitingAccessibilityGrant = safariProfilesEnabled && !safariProfilePreferences.hasAccessibilityAccess
    } else {
      config = .initial
    }
    refreshLoginItemStatus()
    defaultStatus = defaultBrowser.status()
    let persistedVersion =
      preferences.integer(forKey: PreferenceKey.onboardingVersion) ?? 1
    let persistedStep =
      preferences.integer(forKey: PreferenceKey.onboardingStep) ?? Onboarding.firstStep
    onboardingStep = normalizedOnboardingStep(
      persistedStep,
      persistedVersion: persistedVersion
    )
    if persistedVersion != Onboarding.currentVersion {
      preferences.set(onboardingStep, forKey: PreferenceKey.onboardingStep)
      preferences.set(
        Onboarding.currentVersion,
        forKey: PreferenceKey.onboardingVersion
      )
    } else if onboardingStep != persistedStep {
      preferences.set(onboardingStep, forKey: PreferenceKey.onboardingStep)
    }
    hasCompletedStartupDiscovery = true
    isLoaded = true
  }

  private func applyStartupDiscovery(browserScan: BrowserScanResult, mailScan: MailScanResult) {
    startupDiscoveryTask = nil
    guard configurationRecovery != .loadFailed else {
      hasCompletedStartupDiscovery = true
      return
    }

    let currentConfig = config
    let shouldPrune = generalPreferences.autoRescanAndClean
    recordAuthoritativeScan(browserScan)
    if browserScan.browsers.contains(where: { $0.metadataStatus == .metadataDamaged }),
      configurationRecovery == .none
    {
      errorMessage =
        "Couldn’t read your browser profiles."
    }

    let outcome = commitStartupDiscovery(
      baseFallback: currentConfig,
      browserScan: browserScan,
      mailScan: mailScan,
      shouldPrune: shouldPrune
    )
    let hydrated = hydrateApplicationLocations(in: outcome.reconciled)
    config = hydrated
    if outcome.savedChanged || hydrated != currentConfig {
      targetSnapshot?.publish(config)
      refreshRoutingUnlessContextualSettings()
      if outcome.savedChanged && outcome.savedSucceeded {
        onConfigSaved?([])
      }
    }

    if outcome.savedSucceeded,
      shouldPrune,
      !(outcome.browserPrune?.removedTargetIDs.isEmpty ?? true)
        || !(outcome.mailPrune?.removedTargetIDs.isEmpty ?? true)
    {
      try? routingPolicySettings.prunePickerCustomizations(
        retaining: pickerCustomizationTargetIDs
      )
    }
    if shouldPrune {
      lastAutoRescanDate = now()
    }
    refreshLoginItemStatus()
    refreshDefaultStatus()
    hasCompletedStartupDiscovery = true
  }

  private struct StartupCommitOutcome {
    let reconciled: PickViaConfig
    let savedChanged: Bool
    let savedSucceeded: Bool
    let browserPrune: BrowserPruneResult?
    let mailPrune: MailPruneResult?
  }

  private func reconcileStartupConfig(
    against base: PickViaConfig,
    browserScan: BrowserScanResult,
    mailScan: MailScanResult,
    shouldPrune: Bool
  ) -> (reconciled: PickViaConfig, browserPrune: BrowserPruneResult?, mailPrune: MailPruneResult?) {
    let afterBrowserReconcile = reconcileBrowsers(
      discovered: browserScan.browsers,
      with: base
    )
    let startupPreservingBrowserIDs: Set<RoutedApplication.ID> =
      shouldPreserveSafariProfilesWithoutLiveRefresh ? ["com.apple.Safari"] : []
    let browserPrune = shouldPrune
      ? BrowserCatalog.pruneUnavailable(
        from: afterBrowserReconcile,
        authoritativeScan: browserScan,
        preservingBrowserIDs: startupPreservingBrowserIDs
      )
      : nil
    let afterBrowser = browserPrune?.config ?? afterBrowserReconcile

    let afterMailReconcile = mailCatalog.reconcile(mailScan, with: afterBrowser)
    let mailPrune = shouldPrune
      ? MailCatalog.pruneUnavailable(from: afterMailReconcile)
      : nil
    let reconciled = mailPrune?.config ?? afterMailReconcile
    return (reconciled, browserPrune, mailPrune)
  }

  private func commitStartupDiscovery(
    baseFallback: PickViaConfig,
    browserScan: BrowserScanResult,
    mailScan: MailScanResult,
    shouldPrune: Bool
  ) -> StartupCommitOutcome {
    let reference = config
    do {
      return try configStore.update(fallback: baseFallback) { persisted in
        let base = mergingRuntimeLocations(from: reference, into: persisted)
        let result = reconcileStartupConfig(
          against: base,
          browserScan: browserScan,
          mailScan: mailScan,
          shouldPrune: shouldPrune
        )
        let changed = result.reconciled != base
        let outcome = StartupCommitOutcome(
          reconciled: result.reconciled,
          savedChanged: changed,
          savedSucceeded: true,
          browserPrune: result.browserPrune,
          mailPrune: result.mailPrune
        )
        return (config: result.reconciled, shouldSave: changed, result: outcome)
      }
    } catch {
      let fallbackResult = reconcileStartupConfig(
        against: baseFallback,
        browserScan: browserScan,
        mailScan: mailScan,
        shouldPrune: shouldPrune
      )
      errorMessage =
        "Browser discovery produced a configuration that could not be committed."
      return StartupCommitOutcome(
        reconciled: fallbackResult.reconciled,
        savedChanged: fallbackResult.reconciled != baseFallback,
        savedSucceeded: false,
        browserPrune: fallbackResult.browserPrune,
        mailPrune: fallbackResult.mailPrune
      )
    }
  }

  private func loadGeneralPreferences() {
    let language = UserDefaults.standard.string(forKey: L10n.preferenceKey) ?? L10n.system
    generalPreferences = GeneralPreferences(
      showsURLInChooser: preferences.bool(forKey: PreferenceKey.showsURLInChooser) ?? true,
      chooserDensity: .fromPersistedValue(preferences.integer(forKey: PreferenceKey.chooserDensity)),
      reducesPickerMotion: preferences.bool(forKey: PreferenceKey.reducesPickerMotion) ?? false,
      usesLiquidGlass: preferences.bool(forKey: PreferenceKey.usesLiquidGlass) ?? true,
      language: GeneralPreferences.isLanguageIdentifier(language) ? language : L10n.system,
      autoRescanAndClean: preferences.bool(forKey: PreferenceKey.autoRescanAndClean) ?? true)
  }

  private func updateGeneralPreferences(
    _ edit: (inout GeneralPreferences) -> Void, persist: () -> Void
  ) {
    var updated = generalPreferences
    edit(&updated)
    guard GeneralPreferences.isLanguageIdentifier(updated.language) else { return }
    generalPreferences = updated
    if isLoaded {
      persist()
      onPreferencesChanged?()
    }
  }

  package func reloadPersistedConfigFromHelper(deniedBrowserIDs: Set<String> = []) {
    guard isLoaded else { return }
    guard case .loaded(let loadedConfig) = configStore.loadOutcome() else { return }
    browserScanGeneration &+= 1
    let preloaded = refreshDiagnosticScanStatusIfNeeded(in: loadedConfig, deniedBrowserIDs: deniedBrowserIDs)
    let hydrated = hydrateApplicationLocations(in: loadedConfig)
    let updated = populatingMissingProfileLaunchPaths(in: hydrated, preloaded: preloaded)
    config = updated
    targetSnapshot?.publish(updated)
    refreshRoutingUnlessContextualSettings()
  }

  private func refreshDiagnosticScanStatusIfNeeded(
    in loadedConfig: PickViaConfig, deniedBrowserIDs: Set<String>
  ) -> [String: DiscoveredBrowser] {
    guard let existing = latestAuthoritativeBrowserScan else { return [:] }
    // A grant can be revoked in Settings while another browser is still waiting.
    let flagged = existing.browsers.filter {
      deniedBrowserIDs.contains($0.application.id)
        || $0.metadataStatus == .accessDenied || $0.metadataStatus == .metadataDamaged
        || ($0.metadataStatus == .notRequested
          && preferences.bool(forKey: PreferenceKey.profileDiscoveryKey(for: $0.application.id)) == true)
    }
    let knownIDs = Set(existing.browsers.map(\.application.id))
    let added = loadedConfig.browsers.filter {
      !knownIDs.contains($0.id) && $0.isAvailable(for: .web)
        && BrowserDescriptor.descriptor(forBundleIdentifier: $0.bundleIdentifier)?.hasFileBackedProfiles == true
    }
    guard !flagged.isEmpty || !added.isEmpty else { return [:] }
    var preloaded: [String: DiscoveredBrowser] = [:]
    for app in flagged.map(\.application) + added {
      preloaded[app.bundleIdentifier] = browserCatalog.scanResult(for: app.bundleIdentifier)
    }
    let flaggedIDs = Set(flagged.map(\.application.id))
    var updatedBrowsers = existing.browsers.compactMap { entry -> DiscoveredBrowser? in
      guard flaggedIDs.contains(entry.application.id) else { return entry }
      return preloaded[entry.application.bundleIdentifier]
    }
    updatedBrowsers.append(contentsOf: added.compactMap { preloaded[$0.bundleIdentifier] })
    latestAuthoritativeBrowserScan = BrowserScanResult(browsers: updatedBrowsers)
    return preloaded
  }

  package func reloadPersistedPoliciesFromHelper() {
    guard isLoaded else { return }
    routingPolicySettings.reloadFromStore()
    targetSnapshot?.publishWebmail(routingPolicySettings.policies.webmailDestinations ?? [])
    refreshRoutingUnlessContextualSettings()
  }

  package func reloadPersistedPreferencesFromHelper() {
    guard isLoaded else { return }
    browserScanGeneration &+= 1
    L10n.invalidateCache()
    loadGeneralPreferences()
    isReloadingPersistedPreferences = true
    defer { isReloadingPersistedPreferences = false }
    refreshDefaultStatus()
    refreshSafariAccessibilityAccess()
    safariProfilesEnabled = safariProfilePreferences.isEnabled
    if let step = preferences.integer(forKey: PreferenceKey.onboardingStep) {
      let version = preferences.integer(forKey: PreferenceKey.onboardingVersion) ?? 1
      onboardingStep = normalizedOnboardingStep(step, persistedVersion: version)
    }
    syncAutoRescanSchedule()
  }

  public func advanceOnboarding() {
    switch onboardingStep {
    case Onboarding.defaultBrowserStep:
      errorMessage = nil
      onboardingStep = Onboarding.browserReviewStep
    case Onboarding.browserReviewStep where canContinueOnboardingReview:
      errorMessage = nil
      onboardingStep = Onboarding.readyStep
    case Onboarding.readyStep:
      errorMessage = nil
      onboardingStep = Onboarding.completedStep
    default:
      break
    }
  }

  package func goBackInOnboarding() {
    switch onboardingStep {
    case Onboarding.browserReviewStep, Onboarding.readyStep:
      onboardingStep -= 1
      errorMessage = nil
    default:
      break
    }
  }

  package var setupOwnsWebDefault: Bool { defaultStatus.isDefaultBrowser }

  package func continueWithCurrentWebDefault() {
    defaultStatus = defaultBrowser.status()
    guard onboardingStep == Onboarding.defaultBrowserStep, setupOwnsWebDefault else { return }
    errorMessage = nil
    onboardingStep = Onboarding.browserReviewStep
  }

  public static let dailyAutoRescanInterval: TimeInterval = 24 * 60 * 60

  public func rescan() throws {
    _ = try performBrowserScan(pruneUnavailable: false)
  }

  public func rescanMailApplications() throws {
    _ = try performMailScan(pruneUnavailable: false)
  }

  @discardableResult
  public func userRequestedRescan() async throws -> RescanSummary {
    ensureStartupDiscoveryCompleted()
    guard !isRescanningBrowsers else {
      return browserRescanSummary ?? RescanSummary(removedCount: 0)
    }
    isRescanningBrowsers = true
    defer { isRescanningBrowsers = false }

    var preservingBrowserIDs = Set<RoutedApplication.ID>()
    if safariProfilesEnabled {
      do {
        let items = try await safariProfileRouter.refresh()
        recordRefreshedSafariProfiles(items)
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        safariProfileNames = nil
        safariRefreshErrorMessage = error.localizedDescription
        safariAwaitingAccessibilityGrant =
          safariProfilesEnabled && !safariProfilePreferences.hasAccessibilityAccess
        preservingBrowserIDs.insert("com.apple.Safari")
      }
    } else {
      safariProfileNames = nil
      safariRefreshErrorMessage = nil
      safariAwaitingAccessibilityGrant = false
    }

    let pruneResult = try performBrowserScan(
      pruneUnavailable: true,
      preservingBrowserIDs: preservingBrowserIDs
    )
    let summary = RescanSummary(removedCount: pruneResult.removedItemCount)
    browserRescanSummary = summary
    refreshSafariAccessibilityAccess()
    syncPermissionGuideFilesAndFolders(removedCount: pruneResult.removedItemCount)
    if safariProfilesEnabled {
      permissionGuide.syncExternalSafariState(
        hasAccessibility: hasSafariAccessibilityAccess,
        profileNames: safariProfileNames
      )
    }
    return summary
  }

  @discardableResult
  public func userRequestedMailRescan() throws -> RescanSummary {
    ensureStartupDiscoveryCompleted()
    guard !isRescanningMail else {
      return mailRescanSummary ?? RescanSummary(removedCount: 0)
    }
    isRescanningMail = true
    defer { isRescanningMail = false }

    let pruneResult = try performMailScan(pruneUnavailable: true)
    let summary = RescanSummary(removedCount: pruneResult.removedItemCount)
    mailRescanSummary = summary
    return summary
  }

  @discardableResult
  public func runDailyAutoRescanIfDue() async -> Bool {
    guard isLoaded,
      autoRescanAndClean,
      configurationRecovery != .loadFailed,
      !isRescanningBrowsers,
      !isRescanningMail
    else { return false }

    let current = now()
    if let last = lastAutoRescanDate,
      current.timeIntervalSince(last) < Self.dailyAutoRescanInterval
    {
      return false
    }

    isRescanningBrowsers = true
    isRescanningMail = true
    defer {
      isRescanningBrowsers = false
      isRescanningMail = false
    }

    var preservingBrowserIDs = Set<RoutedApplication.ID>()
    if safariProfilesEnabled {
      do {
        if let items = try await safariProfileRouter.refreshIfRunning() {
          guard !Task.isCancelled, autoRescanAndClean else { return false }
          recordRefreshedSafariProfiles(items)
        } else if shouldPreserveSafariProfilesWithoutLiveRefresh {
          safariAwaitingAccessibilityGrant = !safariProfilePreferences.hasAccessibilityAccess
          preservingBrowserIDs.insert("com.apple.Safari")
        }
      } catch is CancellationError {
        return false
      } catch {
        safariAwaitingAccessibilityGrant =
          safariProfilesEnabled && !safariProfilePreferences.hasAccessibilityAccess
        preservingBrowserIDs.insert("com.apple.Safari")
      }
    } else {
      safariAwaitingAccessibilityGrant = false
    }

    guard !Task.isCancelled, autoRescanAndClean else { return false }
    lastAutoRescanDate = current

    _ = try? performBrowserScan(
      pruneUnavailable: true,
      preservingBrowserIDs: preservingBrowserIDs
    )
    _ = try? performMailScan(pruneUnavailable: true)
    return true
  }

  public func refreshSafariProfilesIfRunningForStartup() async {
    if let pendingStartup = startupDiscoveryTask {
      await pendingStartup.value
    }
    guard !Task.isCancelled,
      isLoaded,
      autoRescanAndClean,
      safariProfilesEnabled,
      configurationRecovery != .loadFailed,
      !isRescanningBrowsers
    else { return }

    isRescanningBrowsers = true
    defer { isRescanningBrowsers = false }
    do {
      if let items = try await safariProfileRouter.refreshIfRunning() {
        guard !Task.isCancelled, autoRescanAndClean else { return }
        recordRefreshedSafariProfiles(items)
        _ = try? performBrowserScan(pruneUnavailable: true)
      }
    } catch is CancellationError {
      return
    } catch {
      // Background startup check preserves cached Safari profiles on failure.
    }
  }

  public func recheckBlockedPermissionsOnActivation() {
    refreshSafariAccessibilityAccess()
    guard isLoaded, configurationRecovery != .loadFailed, !isRescanningBrowsers else { return }
    let hasBlockedBrowsers = !accessDeniedBrowsers.isEmpty
    let safariReadyToRecover =
      safariAwaitingAccessibilityGrant
      && permissionGuide.session?.kind != .safariAccessibility
      && safariProfilesEnabled
      && hasSafariAccessibilityAccess
    guard hasBlockedBrowsers || safariReadyToRecover else { return }

    if safariReadyToRecover {
      Task { @MainActor [weak self] in
        await self?.recoverBlockedPermissionsOnActivation(refreshSafari: true)
      }
    } else {
      let preserving: Set<RoutedApplication.ID> =
        shouldPreserveSafariProfilesWithoutLiveRefresh ? ["com.apple.Safari"] : []
      if let pruneResult = try? performBrowserScan(
        pruneUnavailable: autoRescanAndClean,
        preservingBrowserIDs: preserving
      ) {
        if pruneResult.removedItemCount > 0 || browserRescanSummary != nil {
          browserRescanSummary = RescanSummary(removedCount: pruneResult.removedItemCount)
        }
        syncPermissionGuideFilesAndFolders(removedCount: pruneResult.removedItemCount)
      }
    }
  }

  public func recoverBlockedPermissionsOnActivation(refreshSafari: Bool) async {
    refreshSafariAccessibilityAccess()
    guard isLoaded, configurationRecovery != .loadFailed, !isRescanningBrowsers else { return }
    isRescanningBrowsers = true
    defer { isRescanningBrowsers = false }

    var preservingBrowserIDs = Set<RoutedApplication.ID>()
    if refreshSafari, safariProfilesEnabled, safariProfilePreferences.hasAccessibilityAccess {
      do {
        let items = try await safariProfileRouter.refresh()
        recordRefreshedSafariProfiles(items)
        permissionGuide.syncExternalSafariState(
          hasAccessibility: true,
          profileNames: items.map(\.name)
        )
      } catch is CancellationError {
        return
      } catch {
        safariProfileNames = nil
        safariRefreshErrorMessage = error.localizedDescription
        safariAwaitingAccessibilityGrant =
          safariProfilesEnabled && !safariProfilePreferences.hasAccessibilityAccess
        preservingBrowserIDs.insert("com.apple.Safari")
      }
    } else if shouldPreserveSafariProfilesWithoutLiveRefresh {
      preservingBrowserIDs.insert("com.apple.Safari")
    }

    if let pruneResult = try? performBrowserScan(
      pruneUnavailable: autoRescanAndClean,
      preservingBrowserIDs: preservingBrowserIDs
    ) {
      if pruneResult.removedItemCount > 0 || browserRescanSummary != nil {
        browserRescanSummary = RescanSummary(removedCount: pruneResult.removedItemCount)
      }
      syncPermissionGuideFilesAndFolders(removedCount: pruneResult.removedItemCount)
    }
  }

  public func startAutoRescanSchedule() {
    autoRescanScheduleActive = true
    syncAutoRescanSchedule()
    if autoRescanAndClean {
      autoRescanScheduler.startStartup { [weak self] in
        await self?.refreshSafariProfilesIfRunningForStartup()
      }
    }
  }

  public func stopAutoRescanSchedule() {
    autoRescanScheduleActive = false
    autoRescanScheduler.stop()
  }

  private var shouldPreserveSafariProfilesWithoutLiveRefresh: Bool {
    safariProfilesEnabled
      && (!safariProfilePreferences.hasAccessibilityAccess
        || safariProfilePreferences.discoveredProfiles.isEmpty)
  }

  private func syncAutoRescanSchedule() {
    guard autoRescanScheduleActive, autoRescanAndClean else {
      autoRescanScheduler.stop()
      return
    }
    autoRescanScheduler.start(
      nextDelay: { [weak self] in
        self?.nextAutoRescanDelay() ?? Self.dailyAutoRescanInterval
      },
      onTick: { [weak self] in
        _ = await self?.runDailyAutoRescanIfDue()
      },
      onWake: { [weak self] in
        _ = await self?.runDailyAutoRescanIfDue()
      }
    )
  }

  private func nextAutoRescanDelay() -> TimeInterval {
    guard let last = lastAutoRescanDate else { return Self.dailyAutoRescanInterval }
    return max(60, Self.dailyAutoRescanInterval - now().timeIntervalSince(last))
  }

  public func refreshDefaultStatus() {
    let wasDefaultBrowser = defaultStatus.isDefaultBrowser
    defaultStatus = defaultBrowser.status()
    if !wasDefaultBrowser,
      defaultStatus.isDefaultBrowser,
      onboardingStep == Onboarding.defaultBrowserStep,
      !isReloadingPersistedPreferences
    {
      errorMessage = nil
      onboardingStep = Onboarding.browserReviewStep
    } else {
      onboardingStep = normalizedOnboardingStep(
        onboardingStep,
        persistedVersion: Onboarding.currentVersion
      )
    }
  }

  public func settingsDidClose() {
    isContextualChooserSettingsSessionActive = false
    routing.setContextualChooserSettingsOpen(false)
    routing.refreshCurrent()
    if configurationRecovery == .recoveredCorruption {
      configurationRecovery = .none
    }
  }

  public func chooserSettingsDidOpen(for _: RouteKind) {
    isContextualChooserSettingsSessionActive = true
    routing.setContextualChooserSettingsOpen(true)
  }

  package func chooserDomainRuleReviewDidOpen(for request: RoutingRequest, rule: RoutingRule) {
    chooserSettingsDidOpen(for: request.kind)
    if request.kind == .mail {
      routing.excludeNewChooserRule(rule.id, for: request.id)
    }
  }

  public func accept(url: URL, context: RoutingContext = RoutingContext()) {
    do {
      accept(try RouteInvocation(url: url), context: context)
    } catch {
      errorMessage = "Enter a valid link."
    }
  }

  package func accept(_ invocation: RouteInvocation, context: RoutingContext) {
    if !hasCompletedStartupDiscovery {
      if invocation.route.kind == .mail {
        reconcileMailEligibilityIfNeeded()
      }
      if invocation.route.kind == .web
        || (invocation.route.kind == .mail
          && routingPolicySettings.policies.webmailDestinations?.contains(where: \.isEnabled) == true)
      {
        populateMissingProfileLaunchPathsIfNeeded()
      }
    }
    deliverWhenReady(invocation, context: context)
    errorMessage = nil
  }

  private func reconcileMailEligibilityIfNeeded() {
    let scan = mailCatalog.scanResult()
    let reconciled = mailCatalog.reconcile(scan, with: config)
    if reconciled != config {
      config = reconciled
      targetSnapshot?.publish(reconciled)
    }
  }

  private func populateMissingProfileLaunchPathsIfNeeded() {
    let updated = populatingMissingProfileLaunchPaths(in: config)
    if updated != config {
      config = updated
      targetSnapshot?.publish(updated)
    }
  }

  private func populatingMissingProfileLaunchPaths(
    in currentConfig: PickViaConfig,
    preloaded: [String: DiscoveredBrowser] = [:]
  ) -> PickViaConfig {
    var neededBundleIDs: [String] = []
    var seen: Set<String> = []
    let appsByID = Dictionary(uniqueKeysWithValues: currentConfig.applications.map { ($0.id, $0) })
    for target in currentConfig.targets
    where target.routeKind == .web && target.isEnabled && target.availability == .available {
      guard let options = target.browserOptions,
        let app = appsByID[target.applicationID],
        app.isAvailable(for: .web),
        app.applicationURL.path != "/",
        let descriptor = BrowserDescriptor.descriptor(forBundleIdentifier: app.bundleIdentifier)
      else { continue }
      let needsProfileLaunchPath =
        options.hasProfile
        && options.profileLaunchPath == nil
        && (descriptor.family == .firefox || descriptor.family == .chromium)
      guard needsProfileLaunchPath,
        seen.insert(app.bundleIdentifier).inserted
      else { continue }
      neededBundleIDs.append(app.bundleIdentifier)
    }
    guard !neededBundleIDs.isEmpty else { return currentConfig }

    let discovered = neededBundleIDs.compactMap {
      preloaded[$0] ?? browserCatalog.scanResult(for: $0)
    }
    guard !discovered.isEmpty else { return currentConfig }
    let discoveredAppIDs = Set(discovered.map(\.application.id))
    let slice = PickViaConfig(
      schemaVersion: currentConfig.schemaVersion,
      applications: currentConfig.applications.filter { discoveredAppIDs.contains($0.id) },
      targets: currentConfig.targets.filter {
        $0.routeKind == .web && discoveredAppIDs.contains($0.applicationID)
      }
    )
    let reconciledSlice = reconcileBrowsers(discovered: discovered, with: slice)
    let updatedApps = currentConfig.applications.map { app in
      reconciledSlice.applications.first { $0.id == app.id } ?? app
    }
    let reconciledTargetsByID = Dictionary(
      uniqueKeysWithValues: reconciledSlice.targets.map { ($0.id, $0) }
    )
    let updatedTargets = currentConfig.targets.compactMap { target -> RouteTarget? in
      guard target.routeKind == .web, discoveredAppIDs.contains(target.applicationID) else { return target }
      return reconciledTargetsByID[target.id]
    }
    return PickViaConfig(
      schemaVersion: currentConfig.schemaVersion,
      applications: updatedApps,
      targets: updatedTargets
    )
  }


  package func shortcutDestinationItems(for kind: RouteKind) -> [(id: String, name: String)] {
    if !hasCompletedStartupDiscovery && kind == .mail {
      reconcileMailEligibilityIfNeeded()
    }
    let snapshot = routing.shortcutDestinations(for: kind)
    return snapshot.targets.compactMap { target in
      guard let app = snapshot.applications.first(where: { $0.id == target.applicationID }) else { return nil }
      let name = target.label == app.displayName ? target.label : "\(app.displayName) · \(target.label)"
      return (target.id, name)
    }
  }

  package func openShortcutURL(
    _ url: URL,
    in targetID: RouteTarget.ID,
    kind: RouteKind
  ) async throws {
    onRoutingActivity?()
    if !hasCompletedStartupDiscovery {
      if kind == .mail {
        reconcileMailEligibilityIfNeeded()
      }
      populateMissingProfileLaunchPathsIfNeeded()
    }
    do {
      try await routing.openShortcutURL(url, in: targetID, kind: kind)
    } catch let error as LaunchFailure {
      throw LaunchFailure(message: L10n.tr(error.message))
    }
  }

  public func accept(nativeFileURL fileURL: URL, context: RoutingContext = RoutingContext()) {
    guard let invocation = validatedFileInvocation(fileURL) else {
      errorMessage = "Enter a valid local file."
      return
    }
    deliverWhenReady(invocation, context: context)
    errorMessage = nil
  }

  private func validatedFileInvocation(_ url: URL) -> RouteInvocation? {
    guard routingPolicySettings.fileCatalog.acceptsInput(url) else { return nil }
    return try? RouteInvocation(nativeFileURL: url)
  }

  private func deliverWhenReady(_ invocation: RouteInvocation, context: RoutingContext) {
    onRoutingActivity?()
    routing.accept(invocation, context: context)
  }
  package enum RoutingPreviewError: Error, Equatable {
    case invalidInput
  }


  package func previewRoutingPolicy(
    _ policy: RoutingPolicy, url: URL, kind: RouteKind, context: RoutingContext
  ) async -> Result<RoutingDecision, RoutingPreviewError> {
    guard kind == .web || kind == .mail, let validated = try? URLValidator.validate(url), validated.kind == kind else {
      return .failure(.invalidInput)
    }
    let request = RoutingRequest(kind: kind, url: validated.url, context: context, isPreview: true)
    return .success(RoutingPolicyEvaluator.decide(request, policy: policy, available: routingSnapshot(for: kind)))
  }
  package var webmailDestinations: [WebmailDestination] {
    routingPolicySettings.policies.webmailDestinations ?? []
  }

  package func routingSnapshot(for kind: RouteKind) -> RoutingTargetSnapshot {
    if let targetSnapshot { return targetSnapshot.availableSnapshot(for: kind) }
    let fallback = MutableTargetSnapshot(webmailDestinations: webmailDestinations)
    fallback.publish(config)
    return fallback.availableSnapshot(for: kind)
  }
  package func webmailBrowserChoices(for provider: WebmailProvider) -> [RouteTarget] {
    routingSnapshot(for: .web).eligible(for: RoutingRequest(kind: .web, url: provider.endpoint)).targets
  }

  package func webmailBrowserLabel(for targetID: RouteTarget.ID) -> String? {
    guard let target = config.targets.first(where: { $0.id == targetID && $0.routeKind == .web }),
      let application = config.applications.first(where: { $0.id == target.applicationID })
    else { return nil }
    return target.label == application.displayName ? target.label : "\(application.displayName) · \(target.label)"
  }

  package func addWebmailTarget(provider: WebmailProvider, browserTargetID: RouteTarget.ID) throws {
    let destination = WebmailDestination(provider: provider, browserTargetID: browserTargetID)
    guard webmailBrowserChoices(for: provider).contains(where: { $0.id == browserTargetID }),
      !webmailDestinations.contains(where: { $0.id == destination.id })
    else { throw RoutingPolicyError.invalidWebmailDestination }
    try saveWebmailDestinations(webmailDestinations + [destination])
  }

  package func setWebmailTargetEnabled(id: RouteTarget.ID, enabled: Bool) throws {
    var destinations = webmailDestinations
    guard let index = destinations.firstIndex(where: { $0.id == id }) else {
      throw RoutingPolicyError.invalidWebmailDestination
    }
    destinations[index].isEnabled = enabled
    try saveWebmailDestinations(destinations)
  }

  package func removeWebmailTarget(id: RouteTarget.ID) throws {
    try saveWebmailDestinations(webmailDestinations.filter { $0.id != id })
  }

  private func saveWebmailDestinations(_ destinations: [WebmailDestination]) throws {
    try routingPolicySettings.saveWebmail(destinations)
    targetSnapshot?.publishWebmail(destinations)
    if !isContextualChooserSettingsSessionActive { routing.refreshCurrent() }
  }

  public func previewChooser(kind: RouteKind) {
    if let onPreviewChooser {
      onPreviewChooser(kind)
      return
    }
    switch kind {
    case .web: routing.preview(URL(string: "https://pickvia.invalid/chooser-preview")!)
    case .mail: routing.preview(URL(string: "mailto:pickvia-preview@invalid")!)
    case .file: break
    }
  }

  public func requestDefaultBrowser() async {
    guard canRequestDefaultBrowser, !isRequestingDefault else { return }
    errorMessage = nil
    isRequestingDefault = true
    defer { isRequestingDefault = false }
    // macOS may complete registration before reporting a declined operation.
    let registrationIssue: String?
    do {
      try await defaultBrowser.requestDefault(for: ["http", "https"])
      registrationIssue = Self.webDefaultUnconfirmed
    } catch CocoaError.userCancelled {
      registrationIssue = nil
    } catch let error as NSError where error.domain == NSOSStatusErrorDomain && error.code == Int(userCanceledErr) {
      registrationIssue = nil
    } catch {
      registrationIssue = "Could not set PickVia as your default browser."
    }
    refreshDefaultStatus()
    if defaultStatus.isDefaultBrowser {
      errorMessage = nil
      if onboardingStep == Onboarding.defaultBrowserStep {
        onboardingStep = Onboarding.browserReviewStep
      }
    } else {
      errorMessage = registrationIssue
    }
  }

  public func requestDefaultMail() async {
    guard !isRequestingDefault else { return }
    isRequestingDefault = true
    defer { isRequestingDefault = false }
    _ = try? await defaultBrowser.requestDefault(for: ["mailto"])
    refreshDefaultStatus()
    if defaultStatus.mailto == .isDefault {
      mailErrorMessage = nil
    } else {
      mailErrorMessage = Self.mailDefaultUnconfirmed
    }
  }

  public func setLaunchAtLogin(_ enabled: Bool) {
    refreshLoginItemStatus()
    guard loginItemStatus != .unavailable, loginItemStatus.isRegistered != enabled else { return }
    // macOS may change the item before reporting a failed operation.
    _ = try? loginItem.setEnabled(enabled)
    refreshLoginItemStatus()
    let confirmed = enabled ? loginItemStatus.isRegistered : loginItemStatus == .off
    if !confirmed { errorMessage = Self.loginItemChangeError }
    else if errorMessage == Self.loginItemChangeError { errorMessage = nil }
  }

  package static let loginItemChangeError = "The launch-at-login setting could not be changed."

  package func refreshLoginItemStatus() {
    let current = loginItem.registrationStatus
    if current != loginItemStatus && errorMessage == Self.loginItemChangeError { errorMessage = nil }
    loginItemStatus = current
  }

  package func applyConfigurationRecoveryFromHost(_ state: ConfigurationRecoveryState) {
    guard state != .none else { return }
    configurationRecovery = state
  }

  package func applyLoginItemStatusFromHost(
    _ status: LoginItemStatus,
    errorMessage hostError: String?
  ) {
    refreshLoginItemStatus()
    if let hostError {
      errorMessage = hostError
    }
  }

  package func openLoginItems() { loginItem.openLoginItems() }

  public func renameTarget(id: RouteTarget.ID, label: String) throws {
    let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !label.isEmpty else { throw TargetEditingError.blankLabel }
    try persistTargetUpdates([
      TargetUpdate(runtimeTargetID: id, edit: .rename(label))
    ])
  }

  public func hasToggleableBrowserTargets(for browserID: RoutedApplication.ID) -> Bool {
    !eligibleBrowserMasterTargets(for: browserID, in: config).isEmpty
  }

  public func isBrowserSectionEnabled(for browserID: RoutedApplication.ID) -> Bool {
    eligibleBrowserMasterTargets(for: browserID, in: config).contains(where: \.isEnabled)
  }

  public func setBrowserTargetsEnabled(
    browserID: RoutedApplication.ID,
    isEnabled: Bool
  ) throws {
    let snapshotKey = PreferenceKey.browserDisabledSnapshotKey(for: browserID)
    let savedSnapshot = preferences.stringArray(forKey: snapshotKey)
    var snapshotToPersist: [String]?
    var shouldUpdateSnapshot = false

    try commitConfigTransaction { current in
      guard current.browsers.contains(where: { $0.id == browserID }) else {
        throw TargetEditingError.browserUnavailableOrUnsupported
      }
      let eligibleTargets = eligibleBrowserMasterTargets(for: browserID, in: current)
      let eligibleIDs = Set(eligibleTargets.map(\.id))

      if !isEnabled {
        let previouslyEnabledIDs = eligibleTargets.filter(\.isEnabled).map(\.id)
        if !previouslyEnabledIDs.isEmpty {
          snapshotToPersist = previouslyEnabledIDs
          shouldUpdateSnapshot = true
        }
        let updatedTargets = try current.targets.map { target in
          guard target.routeKind == .web, target.applicationID == browserID, target.isEnabled else {
            return target
          }
          return try applying(.setEnabled(false), to: target, in: current)
        }
        return PickViaConfig(
          schemaVersion: current.schemaVersion,
          applications: current.applications,
          targets: updatedTargets
        )
      } else {
        let idsToEnable: Set<RouteTarget.ID>
        if let savedSnapshot {
          let restorable = Set(savedSnapshot).intersection(eligibleIDs)
          if !restorable.isEmpty {
            idsToEnable = restorable
          } else {
            idsToEnable = Set(eligibleTargets.filter { $0.mode == .normal }.map(\.id))
          }
          snapshotToPersist = nil
          shouldUpdateSnapshot = true
        } else {
          idsToEnable = Set(eligibleTargets.filter { $0.mode == .normal }.map(\.id))
        }
        let updatedTargets = try current.targets.map { target in
          guard idsToEnable.contains(target.id), !target.isEnabled else {
            return target
          }
          return try applying(.setEnabled(true), to: target, in: current)
        }
        return PickViaConfig(
          schemaVersion: current.schemaVersion,
          applications: current.applications,
          targets: updatedTargets
        )
      }
    }

    if shouldUpdateSnapshot {
      preferences.set(snapshotToPersist, forKey: snapshotKey)
      onPreferencesChanged?()
    }
  }

  public func setTargetEnabled(id: RouteTarget.ID, isEnabled: Bool) throws {
    guard let target = config.targets.first(where: { $0.id == id }) else {
      throw TargetEditingError.targetNotFound
    }
    if isEnabled, target.routeKind == .web {
      guard
        browserRouteIsAvailable(
          browserID: target.applicationID,
          hasProfile: targetHasProfileEvidence(target),
          mode: target.mode,
          in: config
        )
      else { throw TargetEditingError.routeCapabilityUnsupported }
    }
    try persistTargetUpdates([
      TargetUpdate(
        runtimeTargetID: id,
        edit: .setEnabled(isEnabled)
      )
    ])
    if isEnabled, target.routeKind == .web {
      clearBrowserDisabledSnapshotIfPresent(for: target.applicationID)
    }
  }

  public func setTargetMode(id: RouteTarget.ID, mode: BrowserMode) throws {
    guard let target = config.targets.first(where: { $0.id == id }) else {
      throw TargetEditingError.targetNotFound
    }
    guard target.routeKind == .web else {
      throw TargetEditingError.routeKindMismatch
    }
    guard target.origin == .manual || target.mode == mode else {
      throw TargetEditingError.detectedTargetIdentityIsImmutable
    }
    guard let browser = supportedAvailableBrowser(id: target.applicationID, in: config) else {
      throw TargetEditingError.browserUnavailableOrUnsupported
    }
    guard
      browserRouteIsAvailable(
        browserID: browser.id,
        hasProfile: targetHasProfileEvidence(target),
        mode: mode,
        in: config
      )
    else { throw TargetEditingError.privateModeUnsupported }
    try persistTargetUpdates([
      TargetUpdate(runtimeTargetID: id, edit: .setBrowserMode(mode))
    ])
  }

  public func setTargetProfile(
    id: RouteTarget.ID,
    profileIdentifier: String?
  ) throws {
    guard let target = config.targets.first(where: { $0.id == id }) else {
      throw TargetEditingError.targetNotFound
    }
    guard target.routeKind == .web else {
      throw TargetEditingError.routeKindMismatch
    }
    guard target.origin == .manual || target.profileIdentifier == profileIdentifier else {
      throw TargetEditingError.detectedTargetIdentityIsImmutable
    }
    guard let browser = supportedAvailableBrowser(id: target.applicationID, in: config) else {
      throw TargetEditingError.browserUnavailableOrUnsupported
    }
    if target.origin == .detected {
      return
    }

    let selectedProfile: RouteTarget?
    if let profileIdentifier {
      guard
        !profileIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        let candidate = detectedProfileTarget(
          browserID: browser.id,
          profileIdentifier: profileIdentifier,
          in: config
        )
      else { throw TargetEditingError.invalidProfileIdentity }
      selectedProfile = candidate
    } else {
      selectedProfile = nil
    }

    guard
      browserRouteIsAvailable(
        browserID: browser.id,
        hasProfile: selectedProfile != nil,
        mode: target.mode,
        in: config
      )
    else { throw TargetEditingError.routeCapabilityUnsupported }

    try persistTargetUpdates([
      TargetUpdate(
        runtimeTargetID: id,
        edit: .setBrowserProfile(selectedProfile: selectedProfile)
      )
    ])
  }

  public func setSafariProfilesEnabled(_ enabled: Bool) {
    safariProfilePreferences.setEnabled(enabled)
    safariProfilesEnabled = safariProfilePreferences.isEnabled
    onPreferencesChanged?()
    refreshSafariAccessibilityAccess()
    if !safariProfilesEnabled {
      safariProfileNames = nil
      safariRefreshErrorMessage = nil
      safariAwaitingAccessibilityGrant = false
      if permissionGuide.session?.kind == .safariAccessibility {
        permissionGuide.dismiss()
      }
    } else {
      safariAwaitingAccessibilityGrant = !hasSafariAccessibilityAccess
    }
    _ = try? performBrowserScan(pruneUnavailable: false)
  }

  @discardableResult
  public func refreshSafariProfiles() async throws -> [SafariProfileMenuItem] {
    guard !isRescanningBrowsers else { throw SafariProfileError.busy }
    isRescanningBrowsers = true
    defer { isRescanningBrowsers = false }

    do {
      let items = try await safariProfileRouter.refresh()
      recordRefreshedSafariProfiles(items)
      refreshSafariAccessibilityAccess()
      _ = try performBrowserScan(pruneUnavailable: false)
      permissionGuide.syncExternalSafariState(
        hasAccessibility: hasSafariAccessibilityAccess,
        profileNames: items.map(\.name)
      )
      return items
    } catch {
      refreshSafariAccessibilityAccess()
      safariProfileNames = nil
      safariRefreshErrorMessage = error.localizedDescription
      safariAwaitingAccessibilityGrant =
        safariProfilesEnabled && !hasSafariAccessibilityAccess
      throw error
    }
  }

  private func configurePermissionGuide() {
    let catalog = browserCatalog
    permissionGuide.chooseFolder = { [weak self] id in
      await self?.chooseProfileFolder(for: id)
    }
    permissionGuide.probeBrowserAccess = { bundleIDs in
      await Task.detached {
        bundleIDs.compactMap { catalog.scanResult(for: $0) }
      }.value
    }
    permissionGuide.recoverFilesAndFolders = { [weak self] ids, scanned in
      self?.recoverFilesAndFoldersForPermissionGuide(ids: ids, scanned: scanned)
    }
    permissionGuide.hasSafariAccessibility = { [weak self] in
      guard let self else { return false }
      self.refreshSafariAccessibilityAccess()
      return self.hasSafariAccessibilityAccess
    }
    permissionGuide.recoverSafariProfiles = { [weak self] in
      guard let self else { return .stillDenied }
      return await self.recoverSafariProfilesForPermissionGuide()
    }
  }

  package func checkSafariPermissionChange() async {
    guard permissionGuide.session?.kind != .safariAccessibility, !isRescanningBrowsers else { return }
    let previous = hasSafariAccessibilityAccess
    refreshSafariAccessibilityAccess()
    if !previous && hasSafariAccessibilityAccess && safariAwaitingAccessibilityGrant {
      await recoverBlockedPermissionsOnActivation(refreshSafari: true)
    }
  }

  private func refreshSafariAccessibilityAccess() {
    let trusted = safariProfilePreferences.hasAccessibilityAccess
    if hasSafariAccessibilityAccess && !trusted {
      safariAwaitingAccessibilityGrant = safariProfilesEnabled
      safariProfileNames = nil
      safariRefreshErrorMessage = nil
    }
    hasSafariAccessibilityAccess = trusted
  }

  private func recoverFilesAndFoldersForPermissionGuide(
    ids: [String], scanned: [DiscoveredBrowser]
  ) -> FilesAndFoldersRecoveryResult? {
    guard isLoaded, configurationRecovery != .loadFailed, !isRescanningBrowsers else { return nil }
    guard let pruneResult = try? performBrowserScan(
      pruneUnavailable: autoRescanAndClean,
      targeted: (ids, scanned)
    ) else { return nil }
    if pruneResult.removedItemCount > 0 || browserRescanSummary != nil {
      browserRescanSummary = RescanSummary(removedCount: pruneResult.removedItemCount)
    }
    return folderAccessResult(removedCount: pruneResult.removedItemCount)
  }

  private func folderAccessResult(removedCount: Int) -> FilesAndFoldersRecoveryResult {
    let statuses = latestAuthoritativeBrowserScan?.browsers.map { ($0.application.id, $0.metadataStatus) } ?? []
    return FilesAndFoldersRecoveryResult(
      statuses: Dictionary(statuses, uniquingKeysWith: { first, _ in first }),
      removedCount: removedCount
    )
  }

  private func recoverSafariProfilesForPermissionGuide() async -> SafariPermissionRecoveryResult {
    refreshSafariAccessibilityAccess()
    guard hasSafariAccessibilityAccess else {
      safariAwaitingAccessibilityGrant = safariProfilesEnabled
      return .stillDenied
    }
    guard !isRescanningBrowsers else {
      return .failed("Another browser scan is already in progress. Try again.")
    }
    // Commit a new opt-in only after the grant. Reconcile once below, with the fresh menu.
    if !safariProfilesEnabled {
      safariProfilePreferences.setEnabled(true)
      safariProfilesEnabled = safariProfilePreferences.isEnabled
      onPreferencesChanged?()
    }
    isRescanningBrowsers = true
    defer { isRescanningBrowsers = false }

    let items: [SafariProfileMenuItem]
    do {
      items = try await safariProfileRouter.refresh()
    } catch is CancellationError {
      return .stillDenied
    } catch {
      refreshSafariAccessibilityAccess()
      safariProfileNames = nil
      safariRefreshErrorMessage = error.localizedDescription
      if !hasSafariAccessibilityAccess {
        safariAwaitingAccessibilityGrant = safariProfilesEnabled
        return .stillDenied
      }
      safariAwaitingAccessibilityGrant = false
      return .failed(error.localizedDescription)
    }

    recordRefreshedSafariProfiles(items)

    do {
      let pruneResult = try performBrowserScan(
        pruneUnavailable: autoRescanAndClean,
        preservingBrowserIDs: []
      )
      if pruneResult.removedItemCount > 0 || browserRescanSummary != nil {
        browserRescanSummary = RescanSummary(removedCount: pruneResult.removedItemCount)
      }
      return .succeeded(profileNames: items.map(\.name))
    } catch {
      return .failed(errorMessage ?? error.localizedDescription)
    }
  }

  private func syncPermissionGuideFilesAndFolders(removedCount: Int) {
    permissionGuide.syncExternalFilesAndFoldersState(folderAccessResult(removedCount: removedCount))
  }

  package func setTargetOpensInNewWindow(id: RouteTarget.ID, enabled: Bool) throws {
    guard let target = config.targets.first(where: { $0.id == id }) else {
      throw TargetEditingError.targetNotFound
    }
    guard target.routeKind == .web else { throw TargetEditingError.routeKindMismatch }
    if enabled {
      guard let descriptor = BrowserDescriptor.descriptor(forBundleIdentifier: target.applicationID),
        descriptor.supportsNewWindow(hasProfile: targetHasProfileEvidence(target), mode: target.mode)
      else { throw TargetEditingError.routeCapabilityUnsupported }
    }
    try persistTargetUpdates([
      TargetUpdate(
        runtimeTargetID: id, edit: .setBrowserOpensInNewWindow(enabled))
    ])
  }

  public func setMailTargetEnabled(
    id: RouteTarget.ID,
    isEnabled: Bool
  ) throws {
    guard let target = config.targets.first(where: { $0.id == id }) else {
      throw TargetEditingError.targetNotFound
    }
    guard target.routeKind == .mail else {
      throw TargetEditingError.routeKindMismatch
    }
    try persistTargetUpdates([
      TargetUpdate(
        runtimeTargetID: id,
        edit: .setEnabled(isEnabled)
      )
    ])
  }

  public func moveMailTargets(
    fromOffsets offsets: IndexSet,
    toOffset destination: Int
  ) throws {
    var orderedMail = mailTargets.sorted(by: targetDisplayOrder)
    guard
      !offsets.isEmpty,
      offsets.allSatisfy({ orderedMail.indices.contains($0) }),
      (0...orderedMail.count).contains(destination)
    else { throw TargetEditingError.invalidMove }

    let moved = offsets.map { orderedMail[$0] }
    for index in offsets.reversed() {
      orderedMail.remove(at: index)
    }
    let insertionIndex = destination - offsets.filter { $0 < destination }.count
    orderedMail.insert(contentsOf: moved, at: insertionIndex)
    try persistTargetUpdates(
      orderedMail.enumerated().map { index, target in
        TargetUpdate(
          runtimeTargetID: target.id,
          edit: .setSortOrder(index)
        )
      },
      ordering: .mail,
      by: orderedMail.map(\.id)
    )
  }

  public func moveBrowser(
    id: RoutedApplication.ID,
    direction: PickerApplicationOrder.Direction
  ) throws {
    try commitConfigTransaction { current in
      let browserIndices = current.applications.indices.filter {
        current.applications[$0].supports(.web)
      }
      guard let position = browserIndices.firstIndex(where: { current.applications[$0].id == id }) else {
        throw TargetEditingError.invalidMove
      }
      let targetPosition = position + (direction == .earlier ? -1 : 1)
      guard browserIndices.indices.contains(targetPosition) else {
        throw TargetEditingError.invalidMove
      }

      var updatedApplications = current.applications
      updatedApplications.swapAt(browserIndices[position], browserIndices[targetPosition])
      let updatedWebTargets = reindexedWebTargets(
        in: current,
        browserOrder: updatedApplications.filter { $0.supports(.web) }
      )
      let otherTargets = current.targets.filter { $0.routeKind != .web }
      return PickViaConfig(
        schemaVersion: current.schemaVersion,
        applications: updatedApplications,
        targets: updatedWebTargets + otherTargets
      )
    }
  }

  public func moveBrowserTargets(
    browserID: RoutedApplication.ID,
    fromOffsets offsets: IndexSet,
    toOffset destination: Int
  ) throws {
    try commitConfigTransaction { current in
      guard current.browsers.contains(where: { $0.id == browserID }) else {
        throw TargetEditingError.invalidMove
      }
      var browserTargets = current.targets
        .filter { $0.routeKind == .web && $0.applicationID == browserID }
        .sorted(by: targetDisplayOrder)
      guard
        !offsets.isEmpty,
        offsets.allSatisfy({ browserTargets.indices.contains($0) }),
        (0...browserTargets.count).contains(destination)
      else { throw TargetEditingError.invalidMove }

      let moved = offsets.map { browserTargets[$0] }
      for index in offsets.reversed() {
        browserTargets.remove(at: index)
      }
      let insertionIndex = destination - offsets.filter { $0 < destination }.count
      browserTargets.insert(contentsOf: moved, at: insertionIndex)

      let updatedWebTargets = reindexedWebTargets(
        in: current,
        browserOrder: current.browsers,
        overridingBrowserID: browserID,
        with: browserTargets
      )
      let otherTargets = current.targets.filter { $0.routeKind != .web }
      return PickViaConfig(
        schemaVersion: current.schemaVersion,
        applications: current.applications,
        targets: updatedWebTargets + otherTargets
      )
    }
  }

  private func reindexedWebTargets(
    in current: PickViaConfig,
    browserOrder: [RoutedApplication],
    overridingBrowserID: RoutedApplication.ID? = nil,
    with overriddenTargets: [RouteTarget]? = nil
  ) -> [RouteTarget] {
    let existingWebTargets = current.targets
      .filter { $0.routeKind == .web }
      .sorted(by: targetDisplayOrder)
    let webTargetsByBrowser = Dictionary(grouping: existingWebTargets, by: \.applicationID)
    var orderedWebTargets: [RouteTarget] = []
    orderedWebTargets.reserveCapacity(existingWebTargets.count)
    var consumedBrowserIDs = Set<RoutedApplication.ID>()
    for browser in browserOrder where consumedBrowserIDs.insert(browser.id).inserted {
      if browser.id == overridingBrowserID, let overriddenTargets {
        orderedWebTargets.append(contentsOf: overriddenTargets)
      } else if let targets = webTargetsByBrowser[browser.id] {
        orderedWebTargets.append(contentsOf: targets)
      }
    }
    for target in existingWebTargets where !consumedBrowserIDs.contains(target.applicationID) {
      orderedWebTargets.append(target)
    }
    return orderedWebTargets.enumerated().map { index, target in
      RouteTarget(
        id: target.id,
        applicationID: target.applicationID,
        label: target.label,
        isEnabled: target.isEnabled,
        sortOrder: index,
        origin: target.origin,
        availability: target.availability,
        capability: target.capability
      )
    }
  }

  public func moveTargets(fromOffsets offsets: IndexSet, toOffset destination: Int) throws {
    var ordered = config.targets.filter { $0.routeKind == .web }.sorted(by: targetDisplayOrder)
    guard
      !offsets.isEmpty,
      offsets.allSatisfy({ ordered.indices.contains($0) }),
      (0...ordered.count).contains(destination)
    else { throw TargetEditingError.invalidMove }

    let moved = offsets.map { ordered[$0] }
    for index in offsets.reversed() {
      ordered.remove(at: index)
    }
    let insertionIndex = destination - offsets.filter { $0 < destination }.count
    ordered.insert(contentsOf: moved, at: insertionIndex)
    try persistTargetUpdates(
      ordered.enumerated().map { index, target in
        TargetUpdate(
          runtimeTargetID: target.id,
          edit: .setSortOrder(index)
        )
      },
      ordering: .web,
      by: ordered.map(\.id)
    )
  }

  @discardableResult
  public func addManualTarget(
    browserID: RoutedApplication.ID,
    profileIdentifier: String?,
    label: String,
    mode: BrowserMode
  ) throws -> RouteTarget.ID {
    let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !label.isEmpty else { throw TargetEditingError.blankLabel }
    let trimmedProfileIdentifier: String?
    if let profileIdentifier {
      let trimmed = profileIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { throw TargetEditingError.invalidProfileIdentity }
      trimmedProfileIdentifier = trimmed
    } else {
      trimmedProfileIdentifier = nil
    }

    let id = UUID().uuidString
    try commitConfigTransaction { current in
      guard let browser = supportedAvailableBrowser(id: browserID, in: current) else {
        throw TargetEditingError.browserUnavailableOrUnsupported
      }
      let selectedProfile: RouteTarget?
      if trimmedProfileIdentifier != nil, let profileIdentifier {
        guard
          let profileTarget = detectedProfileTarget(
            browserID: browserID,
            profileIdentifier: profileIdentifier,
            in: current
          )
        else { throw TargetEditingError.invalidProfileIdentity }
        selectedProfile = profileTarget
      } else {
        selectedProfile = nil
      }

      guard
        browserRouteIsAvailable(
          browserID: browser.id,
          hasProfile: selectedProfile != nil,
          mode: mode,
          in: current
        )
      else { throw TargetEditingError.routeCapabilityUnsupported }

      let sortOrder =
        (current.targets.lazy.filter { $0.routeKind == .web }.map(\.sortOrder).max() ?? -1) + 1
      let target = RouteTarget(
        id: id,
        browserID: browserID,
        label: label,
        profileIdentifier: selectedProfile?.profileIdentifier,
        profileDisplayName: selectedProfile?.profileDisplayName,
        profileIdentity: selectedProfile?.profileIdentity,
        profileLaunchPath: selectedProfile?.profileLaunchPath,
        mode: mode,
        isEnabled: true,
        sortOrder: sortOrder,
        origin: .manual,
        availability: .available
      )
      return PickViaConfig(
        schemaVersion: current.schemaVersion,
        applications: current.applications,
        targets: current.targets + [target]
      )
    }
    clearBrowserDisabledSnapshotIfPresent(for: browserID)
    return id
  }

  public func removeManualTarget(id: RouteTarget.ID) throws {
    guard let target = config.targets.first(where: { $0.id == id }) else {
      throw TargetEditingError.targetNotFound
    }
    guard target.routeKind == .web else { throw TargetEditingError.routeKindMismatch }
    guard target.origin == .manual else { throw TargetEditingError.detectedTargetCannotBeRemoved }
    try persistRemovedTarget(runtimeTargetID: id)
    // The target has already been removed. A later customization save retries cleanup
    // if the separate routing policy file could not be updated here.
    try? routingPolicySettings.prunePickerCustomizations(retaining: pickerCustomizationTargetIDs)
  }

  package func savePickerCustomization(key: String, style: PickerTargetStyle, for target: RouteTarget,
    replacingExistingKey: Bool = false) throws {
    let exists: Bool
    if case .file(let handlerID) = target.capability {
      exists = routingPolicySettings.fileHandlers.contains { $0.id == handlerID }
    } else { exists = config.targets.contains { $0.id == target.id && $0.routeKind == target.routeKind } }
    guard exists else { throw TargetEditingError.targetNotFound }
    try routingPolicySettings.savePickerCustomization(key: key, style: style, for: target.id, kind: target.routeKind,
      retaining: pickerCustomizationTargetIDs, replacingExistingKey: replacingExistingKey)
  }
  private var pickerCustomizationTargetIDs: Set<RouteTarget.ID> {
    Set(config.targets.map(\.id))
  }

  @discardableResult
  private func performBrowserScan(
    pruneUnavailable: Bool,
    preservingBrowserIDs: Set<RoutedApplication.ID> = [],
    targeted: (ids: [String], results: [DiscoveredBrowser])? = nil
  ) throws -> BrowserPruneResult {
    let scan = targeted.map { replacingBrowserResults(for: $0.ids, with: $0.results) }
      ?? browserCatalog.scanResult()
    recordAuthoritativeScan(scan)
    let reference = config
    let outcome: (config: PickViaConfig, pruneResult: BrowserPruneResult)
    do {
      outcome = try configStore.update(fallback: reference) { persisted in
        let base = mergingRuntimeLocations(from: reference, into: persisted)
        let reconciled: PickViaConfig
        var protectedIDs = preservingBrowserIDs
        if let targeted {
          // The other process may have changed unrelated browsers since our last scan.
          let partial = BrowserCatalog.reconcile(
            discovered: targeted.results, with: base, limitedTo: Set(targeted.ids)
          )
          reconciled = applyingMutedBrowsers(to: partial, relativeTo: base)
          let loaded = Set(targeted.results.filter { $0.metadataStatus == .loaded }.map(\.application.id))
          protectedIDs.formUnion(base.browsers.map(\.id).filter { !loaded.contains($0) })
        } else {
          reconciled = reconcileBrowsers(discovered: scan.browsers, with: base)
        }
        let pruneResult: BrowserPruneResult
        if pruneUnavailable {
          pruneResult = BrowserCatalog.pruneUnavailable(
            from: reconciled,
            authoritativeScan: scan,
            preservingBrowserIDs: protectedIDs
          )
        } else {
          pruneResult = BrowserPruneResult(
            config: reconciled,
            removedTargetIDs: [],
            removedBrowserIDs: [],
            removedItemCount: 0
          )
        }
        let updated = replacingRouteSlice(
          .web,
          in: base,
          with: pruneResult.config
        )
        return (config: updated, shouldSave: true, result: (updated, pruneResult))
      }
    } catch {
      errorMessage = "Browser discovery produced a configuration that could not be committed."
      throw error
    }

    config = hydrateApplicationLocations(in: outcome.config)
    targetSnapshot?.publish(config)
    refreshRoutingUnlessContextualSettings()
    onConfigSaved?(Set(accessDeniedBrowsers.map(\.id)))
    if !outcome.pruneResult.removedTargetIDs.isEmpty {
      try? routingPolicySettings.prunePickerCustomizations(
        retaining: pickerCustomizationTargetIDs
      )
    }
    errorMessage = scan.browsers.contains(where: { $0.metadataStatus == .metadataDamaged })
      ? "Couldn’t read your browser profiles."
      : nil
    return outcome.pruneResult
  }

  @discardableResult
  private func performMailScan(pruneUnavailable: Bool) throws -> MailPruneResult {
    let scan = mailCatalog.scanResult()
    let reference = config
    let outcome: (config: PickViaConfig, pruneResult: MailPruneResult, hasExternalWebTargets: Bool)
    do {
      outcome = try configStore.update(fallback: reference) { persisted in
        let base = mergingRuntimeLocations(from: reference, into: persisted)
        let externalWebTargets = containsExternalWebTargets(in: persisted, relativeTo: reference)
        let reconciled = mailCatalog.reconcile(scan, with: base)
        let pruneResult: MailPruneResult
        if pruneUnavailable {
          pruneResult = MailCatalog.pruneUnavailable(from: reconciled)
        } else {
          pruneResult = MailPruneResult(
            config: reconciled,
            removedTargetIDs: [],
            removedApplicationIDs: [],
            removedItemCount: 0
          )
        }
        let updated = replacingRouteSlice(
          .mail,
          in: base,
          with: pruneResult.config
        )
        return (config: updated, shouldSave: true, result: (updated, pruneResult, externalWebTargets))
      }
    } catch {
      mailErrorMessage =
        "Mail application discovery produced a configuration that could not be committed."
      throw error
    }

    config = hydratingExternalLocations(
      in: outcome.config,
      hasExternalWebTargets: outcome.hasExternalWebTargets
    )
    targetSnapshot?.publish(config)
    refreshRoutingUnlessContextualSettings()
    mailErrorMessage = nil
    onConfigSaved?([])
    if !outcome.pruneResult.removedTargetIDs.isEmpty {
      try? routingPolicySettings.prunePickerCustomizations(
        retaining: pickerCustomizationTargetIDs
      )
    }
    return outcome.pruneResult
  }

  private func refreshRoutingUnlessContextualSettings() {
    guard !isContextualChooserSettingsSessionActive else { return }
    routing.refreshCurrent()
  }

  private func persistTargetUpdates(
    _ updates: [TargetUpdate],
    ordering routeKind: RouteKind? = nil,
    by orderedRuntimeTargetIDs: [RouteTarget.ID] = []
  ) throws {
    try commitConfigTransaction { current in
      var updatedTargets = current.targets
      for update in updates {
        guard
          let index = updatedTargets.firstIndex(where: {
            $0.id == update.runtimeTargetID
          })
        else { throw TargetEditingError.targetNotFound }

        updatedTargets[index] = try applying(
          update.edit,
          to: updatedTargets[index],
          in: current
        )
      }

      if let routeKind {
        let ordered = try orderedRuntimeTargetIDs.map { runtimeTargetID in
          guard
            let target = updatedTargets.first(where: { $0.id == runtimeTargetID }),
            target.routeKind == routeKind
          else { throw TargetEditingError.targetNotFound }
          return target
        }
        let orderedIDs = Set(ordered.map(\.id))
        let remainingSameKind = updatedTargets.filter {
          $0.routeKind == routeKind && !orderedIDs.contains($0.id)
        }
        let other = updatedTargets.filter { $0.routeKind != routeKind }
        let combined = ordered + remainingSameKind
        updatedTargets = routeKind == .web ? combined + other : other + combined
      }

      return PickViaConfig(
        schemaVersion: current.schemaVersion,
        applications: current.applications,
        targets: updatedTargets
      )
    }
  }

  private func persistRemovedTarget(runtimeTargetID: RouteTarget.ID) throws {
    try commitConfigTransaction { current in
      guard current.targets.contains(where: { $0.id == runtimeTargetID }) else {
        throw TargetEditingError.targetNotFound
      }
      return PickViaConfig(
        schemaVersion: current.schemaVersion,
        applications: current.applications,
        targets: current.targets.filter { $0.id != runtimeTargetID }
      )
    }
  }

  private func commitConfigTransaction(
    _ transform: (PickViaConfig) throws -> PickViaConfig
  ) throws {
    let reference = config
    let outcome = try configStore.update(fallback: reference) { persisted in
      let base = mergingRuntimeLocations(from: reference, into: persisted)
      let externalWebTargets = containsExternalWebTargets(in: persisted, relativeTo: reference)
      let transformed = try transform(base)
      return (config: transformed, shouldSave: true, result: (config: transformed, hasExternalWebTargets: externalWebTargets))
    }
    config = hydratingExternalLocations(
      in: outcome.config,
      hasExternalWebTargets: outcome.hasExternalWebTargets
    )
    targetSnapshot?.publish(config)
    errorMessage = nil
    mailErrorMessage = nil
    onConfigSaved?([])
  }

  private func mergingRuntimeLocations(
    from reference: PickViaConfig,
    into persisted: PickViaConfig
  ) -> PickViaConfig {
    let referenceApps = Dictionary(uniqueKeysWithValues: reference.applications.map { ($0.id, $0) })
    let mergedApps = persisted.applications.map { app in
      guard app.applicationURL.path == "/",
        let ref = referenceApps[app.id],
        ref.applicationURL.path != "/"
      else { return app }
      return RoutedApplication(
        id: app.id,
        displayName: app.displayName,
        bundleIdentifier: app.bundleIdentifier,
        capabilities: app.capabilities,
        applicationURL: ref.applicationURL,
        browserExecutableURL: app.browserExecutableURL ?? ref.browserExecutableURL
      )
    }
    let referenceTargets = Dictionary(uniqueKeysWithValues: reference.targets.map { ($0.id, $0) })
    let mergedTargets = persisted.targets.map { target in
      guard case .browser(let options) = target.capability,
        options.profileLaunchPath == nil,
        let ref = referenceTargets[target.id],
        case .browser(let refOptions) = ref.capability,
        let launchPath = refOptions.profileLaunchPath,
        options.profileIdentity == refOptions.profileIdentity
      else { return target }
      let mergedOptions = BrowserTargetOptions(
        profileIdentifier: options.profileIdentifier,
        profileDisplayName: options.profileDisplayName,
        profileIdentity: options.profileIdentity,
        profileLaunchPath: launchPath,
        mode: options.mode,
        validationError: options.validationError,
        opensInNewWindow: options.opensInNewWindow
      )
      return RouteTarget(
        id: target.id,
        applicationID: target.applicationID,
        label: target.label,
        isEnabled: target.isEnabled,
        sortOrder: target.sortOrder,
        origin: target.origin,
        availability: target.availability,
        capability: .browser(mergedOptions)
      )
    }
    return PickViaConfig(
      schemaVersion: persisted.schemaVersion,
      applications: mergedApps,
      targets: mergedTargets
    )
  }

  private func containsExternalWebTargets(
    in persisted: PickViaConfig,
    relativeTo reference: PickViaConfig
  ) -> Bool {
    let knownIDs = Set(reference.targets.map(\.id))
    return persisted.targets.contains { $0.routeKind == .web && !knownIDs.contains($0.id) }
  }

  private func hydratingExternalLocations(
    in updated: PickViaConfig,
    hasExternalWebTargets: Bool
  ) -> PickViaConfig {
    let hydrated = hydrateApplicationLocations(in: updated)
    return hasExternalWebTargets ? populatingMissingProfileLaunchPaths(in: hydrated) : hydrated
  }

  private func applying(
    _ edit: TargetSemanticEdit,
    to target: RouteTarget,
    in sourceConfig: PickViaConfig
  ) throws -> RouteTarget {
    var label = target.label
    var isEnabled = target.isEnabled
    var sortOrder = target.sortOrder
    var availability = target.availability
    var capability = target.capability

    switch edit {
    case .rename(let value):
      label = value
    case .setEnabled(let value):
      isEnabled = value
    case .setSortOrder(let value):
      sortOrder = value
    case .setBrowserMode(let mode):
      guard case .browser(let options) = capability else {
        throw TargetEditingError.routeKindMismatch
      }
      let descriptor = BrowserDescriptor.descriptor(forBundleIdentifier: target.applicationID)
      let opensInNewWindow =
        options.opensInNewWindow
        && descriptor?.supportsNewWindow(hasProfile: options.hasProfile, mode: mode) == true
      if target.origin == .manual { availability = .available }
      capability = .browser(
        BrowserTargetOptions(
          profileIdentifier: options.profileIdentifier,
          profileDisplayName: options.profileDisplayName,
          profileIdentity: options.profileIdentity,
          profileLaunchPath: options.profileLaunchPath,
          mode: mode,
          validationError: target.origin == .manual ? nil : options.validationError,
          opensInNewWindow: opensInNewWindow
        )
      )
    case .setBrowserOpensInNewWindow(let enabled):
      guard case .browser(var options) = capability else {
        throw TargetEditingError.routeKindMismatch
      }
      options.opensInNewWindow = enabled
      capability = .browser(options)
    case .setBrowserProfile(let selectedTarget):
      guard case .browser(let options) = capability else {
        throw TargetEditingError.routeKindMismatch
      }
      let descriptor = BrowserDescriptor.descriptor(forBundleIdentifier: target.applicationID)
      let opensInNewWindow =
        options.opensInNewWindow
        && descriptor?.supportsNewWindow(hasProfile: selectedTarget != nil, mode: options.mode) == true
      if target.origin == .manual { availability = .available }
      capability = .browser(
        BrowserTargetOptions(
          profileIdentifier: selectedTarget?.profileIdentifier,
          profileDisplayName: selectedTarget?.profileDisplayName,
          profileIdentity: selectedTarget?.profileIdentity,
          profileLaunchPath: selectedTarget?.profileLaunchPath,
          mode: options.mode,
          validationError: target.origin == .manual ? nil : options.validationError,
          opensInNewWindow: opensInNewWindow
        )
      )
    }

    return RouteTarget(
      id: target.id,
      applicationID: target.applicationID,
      label: label,
      isEnabled: isEnabled,
      sortOrder: sortOrder,
      origin: target.origin,
      availability: availability,
      capability: capability
    )
  }

  private func clearBrowserDisabledSnapshotIfPresent(for browserID: RoutedApplication.ID) {
    let key = PreferenceKey.browserDisabledSnapshotKey(for: browserID)
    guard preferences.stringArray(forKey: key) != nil else { return }
    preferences.set(nil as [String]?, forKey: key)
    onPreferencesChanged?()
  }

  private func isBrowserSectionMuted(_ browserID: RoutedApplication.ID) -> Bool {
    preferences.stringArray(forKey: PreferenceKey.browserDisabledSnapshotKey(for: browserID)) != nil
  }

  private func reconcileBrowsers(
    discovered: [DiscoveredBrowser],
    with base: PickViaConfig
  ) -> PickViaConfig {
    let reconciled = browserCatalog.reconcile(discovered: discovered, with: base)
    return applyingMutedBrowsers(to: reconciled, relativeTo: base)
  }

  private func applyingMutedBrowsers(
    to reconciled: PickViaConfig,
    relativeTo base: PickViaConfig
  ) -> PickViaConfig {
    let existingWebTargetIDs = Set(base.targets.lazy.filter { $0.routeKind == .web }.map(\.id))
    var changed = false
    let targets = reconciled.targets.map { target -> RouteTarget in
      guard target.routeKind == .web,
        target.isEnabled,
        !existingWebTargetIDs.contains(target.id),
        isBrowserSectionMuted(target.applicationID)
      else { return target }
      changed = true
      return RouteTarget(
        id: target.id,
        applicationID: target.applicationID,
        label: target.label,
        isEnabled: false,
        sortOrder: target.sortOrder,
        origin: target.origin,
        availability: target.availability,
        capability: target.capability
      )
    }
    guard changed else { return reconciled }
    return PickViaConfig(
      schemaVersion: reconciled.schemaVersion,
      applications: reconciled.applications,
      targets: targets
    )
  }

  private func recordRefreshedSafariProfiles(_ items: [SafariProfileMenuItem]) {
    browserScanGeneration &+= 1
    safariProfilePreferences.save(items)
    safariProfileNames = items.map(\.name)
    safariRefreshErrorMessage = nil
    safariAwaitingAccessibilityGrant = false
    onPreferencesChanged?()
  }

  private func recordAuthoritativeScan(_ scan: BrowserScanResult) {
    browserScanGeneration &+= 1
    latestAuthoritativeBrowserScan = scan
  }

  private func normalizedOnboardingStep(
    _ persistedStep: Int,
    persistedVersion: Int
  ) -> Int {
    // Published v1.0 wrote onboardingStep 1...4 without onboardingVersion (4 = completed).
    if persistedVersion <= 1 {
      return persistedStep >= 4 ? Onboarding.completedStep : Onboarding.defaultBrowserStep
    }
    // Published v1.1–v1.5.1 wrote onboardingVersion = 2 with steps 1...6 (6 = completed,
    // 4/5 = mail review/default after browser setup was already completed).
    if persistedVersion == 2 {
      if persistedStep >= 6 {
        return Onboarding.completedStep
      }
      if persistedStep >= 4 {
        return Onboarding.readyStep
      }
      return Onboarding.defaultBrowserStep
    }

    return min(
      max(persistedStep, Onboarding.firstStep),
      Onboarding.completedStep
    )
  }
}

public struct MissingMailCatalog: MailDiscovering {
  public init() {}

  public func scanResult() -> MailScanResult {
    MailScanResult(applications: [])
  }

  public func reconcile(
    _ scan: MailScanResult,
    with config: PickViaConfig
  ) -> PickViaConfig {
    config
  }
}

public enum TargetEditingError: Error, Equatable {
  case targetNotFound
  case blankLabel
  case privateModeUnsupported
  case browserUnavailableOrUnsupported
  case invalidProfileIdentity
  case routeCapabilityUnsupported
  case detectedTargetIdentityIsImmutable
  case detectedTargetCannotBeRemoved
  case invalidMove
  case routeKindMismatch
}

public enum ConfigurationRecoveryState: String, Codable, Equatable, Sendable {
  case none
  case recoveredCorruption
  case loadFailed
}

private struct TargetUpdate {
  let runtimeTargetID: RouteTarget.ID
  let edit: TargetSemanticEdit
}

private enum TargetSemanticEdit {
  case rename(String)
  case setEnabled(Bool)
  case setSortOrder(Int)
  case setBrowserMode(BrowserMode)
  case setBrowserOpensInNewWindow(Bool)
  case setBrowserProfile(selectedProfile: RouteTarget?)
}

private func replacingRouteSlice(
  _ routeKind: RouteKind,
  in base: PickViaConfig,
  with proposed: PickViaConfig
) -> PickViaConfig {
  let proposedByID = Dictionary(
    uniqueKeysWithValues: proposed.applications
      .filter { $0.supports(routeKind) }
      .map { ($0.id, $0) }
  )
  var applications = base.applications.compactMap { existing -> RoutedApplication? in
    if let replacement = proposedByID[existing.id] {
      return replacingCapability(
        routeKind,
        in: existing,
        from: replacement
      )
    }
    guard existing.supports(routeKind) else { return existing }
    let remaining = existing.capabilities.filter { $0.routeKind != routeKind }
    guard !remaining.isEmpty else { return nil }
    return RoutedApplication(
      id: existing.id,
      displayName: existing.displayName,
      bundleIdentifier: existing.bundleIdentifier,
      capabilities: remaining,
      applicationURL: existing.applicationURL,
      browserExecutableURL: routeKind == .web ? nil : existing.browserExecutableURL
    )
  }
  let existingApplicationIDs = Set(applications.map(\.id))
  applications.append(
    contentsOf: proposed.applications.filter {
      $0.supports(routeKind) && !existingApplicationIDs.contains($0.id)
    }
  )

  let webTargets =
    (routeKind == .web ? proposed.targets : base.targets)
    .filter { $0.routeKind == .web }
  let mailTargets =
    (routeKind == .mail ? proposed.targets : base.targets)
    .filter { $0.routeKind == .mail }
  return PickViaConfig(
    schemaVersion: proposed.schemaVersion,
    applications: applications,
    targets: webTargets + mailTargets
  )
}

private func replacingCapability(
  _ routeKind: RouteKind,
  in existing: RoutedApplication,
  from replacement: RoutedApplication
) -> RoutedApplication {
  let replacementCapability = replacement.capabilities.first {
    $0.routeKind == routeKind
  }
  var capabilities = existing.capabilities.filter {
    $0.routeKind != routeKind
  }
  if let replacementCapability {
    capabilities.append(replacementCapability)
  }
  let metadata =
    routeKind == .mail && existing.supports(.web)
    ? existing : replacement
  return RoutedApplication(
    id: metadata.id,
    displayName: metadata.displayName,
    bundleIdentifier: metadata.bundleIdentifier,
    capabilities: capabilities,
    applicationURL: metadata.applicationURL,
    browserExecutableURL: metadata.browserExecutableURL
  )
}

private func targetDisplayOrder(_ lhs: RouteTarget, _ rhs: RouteTarget) -> Bool {
  if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
  return lhs.id < rhs.id
}

private func supportedAvailableBrowser(
  id: RoutedApplication.ID,
  in config: PickViaConfig
) -> RoutedApplication? {
  config.browsers.first(where: { $0.id == id && $0.isAvailable })
}

private func eligibleBrowserMasterTargets(
  for browserID: RoutedApplication.ID,
  in config: PickViaConfig
) -> [RouteTarget] {
  guard let browser = config.browsers.first(where: { $0.id == browserID }),
    browser.isAvailable(for: .web)
  else { return [] }
  return config.targets.filter { target in
    target.routeKind == .web
      && target.applicationID == browserID
      && target.availability == .available
      && browserRouteIsAvailable(
        browserID: browserID,
        hasProfile: targetHasProfileEvidence(target),
        mode: target.mode,
        in: config
      )
  }
}

private func browserRouteIsAvailable(
  browserID: RoutedApplication.ID,
  hasProfile: Bool,
  mode: BrowserMode,
  in config: PickViaConfig
) -> Bool {
  guard
    let browser = config.browsers.first(where: { $0.id == browserID }),
    let descriptor = BrowserDescriptor.descriptor(
      forBundleIdentifier: browser.bundleIdentifier
    )
  else { return false }
  guard descriptor.supportsRoute(hasProfile: hasProfile, mode: mode) else { return false }
  if !hasProfile, mode == .private {
    return BrowserPrivateCapabilityResolver.isAvailable(
      descriptor: descriptor,
      applicationID: browserID,
      targets: config.targets
    )
  }
  return true
}

private func targetHasProfileEvidence(_ target: RouteTarget) -> Bool {
  target.browserOptions?.hasProfile == true
}

private func detectedProfileTarget(
  browserID: RoutedApplication.ID,
  profileIdentifier: String,
  in config: PickViaConfig
) -> RouteTarget? {
  guard
    let browser = config.browsers.first(where: { $0.id == browserID }),
    BrowserDescriptor.descriptor(
      forBundleIdentifier: browser.bundleIdentifier
    )?.supportsProfiles == true
  else { return nil }
  return config.targets.first {
    $0.routeKind == .web
      && $0.applicationID == browserID
      && ($0.profileIdentifier == profileIdentifier
        || ($0.profileIdentity ?? $0.profileIdentifier) == profileIdentifier)
      && $0.origin == .detected
      && $0.availability == .available
  }
}

package enum PreferenceKey {
  package static let showsURLInChooser = "showsURLInChooser"
  package static let chooserDensity = "chooserDensity"
  package static let usesLiquidGlass = "usesLiquidGlass"
  package static let reducesPickerMotion = "reducesPickerMotion"
  package static let autoRescanAndClean = "autoRescanAndClean"
  package static let onboardingVersion = "onboardingVersion"
  package static let onboardingStep = "onboardingStep"
  package static let showsMenuBarItem = "showsMenuBarItem"
  package static let menuBarAppearance = "menuBarAppearance"
  package static let browserDisabledSnapshotPrefix = "browserDisabledTargetsSnapshot."

  package static func profileDiscoveryKey(for bundleID: String) -> String {
    "profileDiscovery." + bundleID
  }

  package static func browserDisabledSnapshotKey(for browserID: RoutedApplication.ID) -> String {
    browserDisabledSnapshotPrefix + browserID
  }
}

@MainActor
private final class AutoRescanScheduler {
  private var loopTask: Task<Void, Never>?
  private var wakeTask: Task<Void, Never>?
  private var startupTask: Task<Void, Never>?

  deinit {
    loopTask?.cancel()
    wakeTask?.cancel()
    startupTask?.cancel()
  }

  func startStartup(_ work: @escaping @MainActor () async -> Void) {
    startupTask?.cancel()
    startupTask = Task {
      await work()
    }
  }

  func start(
    nextDelay: @escaping @MainActor () -> TimeInterval,
    onTick: @escaping @MainActor () async -> Void,
    onWake: @escaping @MainActor () async -> Void
  ) {
    loopTask?.cancel()
    wakeTask?.cancel()
    loopTask = Task {
      while !Task.isCancelled {
        let delay = max(60, nextDelay())
        try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(600))
        guard !Task.isCancelled else { break }
        await onTick()
      }
    }
    wakeTask = Task {
      let notifications = NSWorkspace.shared.notificationCenter.notifications(
        named: NSWorkspace.didWakeNotification
      )
      for await _ in notifications {
        guard !Task.isCancelled else { break }
        await onWake()
      }
    }
  }

  func stop() {
    loopTask?.cancel()
    loopTask = nil
    wakeTask?.cancel()
    wakeTask = nil
    startupTask?.cancel()
    startupTask = nil
  }
}

package enum Onboarding {
  package static let currentVersion = 3
  package static let firstStep = 1
  package static let defaultBrowserStep = 1
  package static let browserReviewStep = 2
  package static let readyStep = 3
  package static let completedStep = 4
}
