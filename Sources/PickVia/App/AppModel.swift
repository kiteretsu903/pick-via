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

private extension PickViaShortcutKind {
  var routeKind: RouteKind {
    switch self {
    case .browser: .web
    case .mail: .mail
    }
  }
}

@MainActor
@Observable
public final class AppModel {
  private static let webDefaultUnconfirmed = "PickVia was not made the default browser for HTTP and HTTPS. You can try again."
  private static let mailDefaultUnconfirmed = "PickVia was not made the default mail app. You can try again."

  public private(set) var config: PickViaConfig = .initial
  public private(set) var defaultStatus: DefaultHandlerStatus = .unknown
  public private(set) var loginItemStatus: LoginItemStatus = .off
  public var launchesAtLogin: Bool { loginItemStatus == .enabled }
  public private(set) var errorMessage: String?
  private(set) var isRequestingDefault = false
  public private(set) var mailErrorMessage: String?
  public private(set) var configurationRecovery: ConfigurationRecoveryState = .none
  public private(set) var safariProfilesEnabled: Bool
  public private(set) var hasSafariAccessibilityAccess: Bool
  public private(set) var isRescanningBrowsers = false
  public private(set) var isRescanningMail = false
  public private(set) var browserRescanSummary: RescanSummary?
  public private(set) var mailRescanSummary: RescanSummary?
  public private(set) var safariRefreshErrorMessage: String?
  public private(set) var safariFoundProfileCount: Int?
  public let routingPolicySettings: RoutingPolicySettings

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

  var reducesPickerMotion: Bool {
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

  var languageSelection: String {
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
      }
    }
  }

  public private(set) var onboardingStep: Int {
    didSet {
      guard isLoaded else { return }
      preferences.set(onboardingStep, forKey: PreferenceKey.onboardingStep)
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
  public var browserSettingsIssueSummary: BrowserSettingsIssueSummary {
    makeBrowserSettingsIssueSummary(
      authoritativeScan: latestAuthoritativeBrowserScan,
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

  public var hasBrowserScanIssues: Bool {
    !accessDeniedBrowsers.isEmpty || !damagedMetadataBrowsers.isEmpty || safariRefreshErrorMessage != nil
  }

  public var needsProfileAccessPermission: Bool {
    !accessDeniedBrowsers.isEmpty || (safariProfilesEnabled && !safariProfilePreferences.hasAccessibilityAccess)
  }

  public func openFilesAndFoldersSettings(prioritizingBrowserID: RoutedApplication.ID? = nil) {
    permissionGuide.presentFilesAndFolders(
      browsers: accessDeniedBrowsers,
      prioritizingBrowserID: prioritizingBrowserID
    )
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
  private var latestAuthoritativeBrowserScan: BrowserScanResult?
  private var lastAutoRescanDate: Date?
  private var autoRescanScheduleActive = false
  private var safariAwaitingAccessibilityGrant = false
  public let permissionGuide: PermissionGuideCoordinator
  private let autoRescanScheduler = AutoRescanScheduler()
  private(set) var isContextualChooserSettingsSessionActive = false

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
    configurePermissionGuide()
  }

  public func load() throws {
    guard !isLoaded else { return }
    loadGeneralPreferences()
    refreshSafariAccessibilityAccess()

    let loadOutcome = configStore.loadOutcome()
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
    let runtimeFallback = mailCatalog.runtimeSanitizedFallback(
      BrowserCatalog.runtimeSanitizedFallback(loadedConfig)
    )

    if configurationRecovery != .loadFailed {
      let shouldPrune = generalPreferences.autoRescanAndClean
      let browserScan = browserCatalog.scanResult()
      recordAuthoritativeScan(browserScan)
      let afterBrowserReconcile = browserCatalog.reconcile(
        discovered: browserScan.browsers,
        with: loadedConfig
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
      if browserScan.browsers.contains(where: { $0.metadataStatus == .metadataDamaged }),
        configurationRecovery == .none
      {
        errorMessage =
          "Some browser profile metadata could not be read. Existing targets were preserved."
      }

      let mailScan = mailCatalog.scanResult()
      let afterMailReconcile = mailCatalog.reconcile(mailScan, with: afterBrowser)
      let mailPrune = shouldPrune
        ? MailCatalog.pruneUnavailable(from: afterMailReconcile)
        : nil
      let reconciled = mailPrune?.config ?? afterMailReconcile

      var savedSucceeded = false
      if reconciled != loadedConfig {
        do {
          config = try saveConfiguration(reconciled)
          savedSucceeded = true
        } catch {
          config = runtimeFallback
          errorMessage =
            "Browser discovery produced a configuration that could not be committed."
        }
      } else {
        config = reconciled
        savedSucceeded = true
      }
      if savedSucceeded,
        shouldPrune,
        !(browserPrune?.removedTargetIDs.isEmpty ?? true)
          || !(mailPrune?.removedTargetIDs.isEmpty ?? true)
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
    isLoaded = true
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
    if isLoaded { persist() }
  }

  public func advanceOnboarding() {
    switch onboardingStep {
    case Onboarding.firstStep:
      onboardingStep = Onboarding.browserReviewStep
    case Onboarding.browserReviewStep where canContinueOnboardingReview:
      onboardingStep = Onboarding.defaultBrowserStep
    default:
      break
    }
  }

  func goBackInOnboarding() {
    switch onboardingStep {
    case Onboarding.browserReviewStep, Onboarding.defaultBrowserStep, Onboarding.defaultMailStep:
      onboardingStep -= 1
      errorMessage = nil
      mailErrorMessage = nil
    default:
      break
    }
  }

  var setupOwnsWebDefault: Bool { ownsDefaultLinks(.web) }
  var setupOwnsMailDefault: Bool { ownsDefaultLinks(.mail) }

  func continueWithCurrentDefault(_ group: DefaultLinkGroup) {
    refreshDefaultStatus()
    switch (group, onboardingStep) {
    case (.web, Onboarding.defaultBrowserStep) where canRequestDefaultBrowser && setupOwnsWebDefault:
      errorMessage = nil
      onboardingStep = Onboarding.mailReviewStep
    case (.mail, Onboarding.defaultMailStep) where canContinueMailReview && setupOwnsMailDefault:
      mailErrorMessage = nil
      onboardingStep = Onboarding.completedStep
    default:
      break
    }
  }

  private func ownsDefaultLinks(_ group: DefaultLinkGroup) -> Bool {
    return group == .web ? defaultStatus.isDefaultBrowser : defaultStatus.mailto == .isDefault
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
    guard !isRescanningBrowsers else {
      return browserRescanSummary ?? RescanSummary(removedCount: 0)
    }
    isRescanningBrowsers = true
    defer { isRescanningBrowsers = false }

    var preservingBrowserIDs = Set<RoutedApplication.ID>()
    if safariProfilesEnabled {
      do {
        let items = try await safariProfileRouter.refresh()
        safariProfilePreferences.save(items)
        safariFoundProfileCount = items.count
        safariRefreshErrorMessage = nil
        safariAwaitingAccessibilityGrant = false
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        safariFoundProfileCount = nil
        safariRefreshErrorMessage = error.localizedDescription
        safariAwaitingAccessibilityGrant =
          safariProfilesEnabled && !safariProfilePreferences.hasAccessibilityAccess
        preservingBrowserIDs.insert("com.apple.Safari")
      }
    } else {
      safariFoundProfileCount = nil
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
        foundProfileCount: safariFoundProfileCount
      )
    }
    return summary
  }

  @discardableResult
  public func userRequestedMailRescan() throws -> RescanSummary {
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
          safariProfilePreferences.save(items)
          safariFoundProfileCount = items.count
          safariRefreshErrorMessage = nil
          safariAwaitingAccessibilityGrant = false
        } else if shouldPreserveSafariProfilesWithoutLiveRefresh {
          safariAwaitingAccessibilityGrant =
            safariProfilesEnabled && !safariProfilePreferences.hasAccessibilityAccess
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
    guard isLoaded,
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
        safariProfilePreferences.save(items)
        safariFoundProfileCount = items.count
        safariRefreshErrorMessage = nil
        safariAwaitingAccessibilityGrant = false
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
        safariProfilePreferences.save(items)
        safariFoundProfileCount = items.count
        safariRefreshErrorMessage = nil
        safariAwaitingAccessibilityGrant = false
        permissionGuide.syncExternalSafariState(
          hasAccessibility: true,
          foundProfileCount: items.count
        )
      } catch is CancellationError {
        return
      } catch {
        safariFoundProfileCount = nil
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
      onTick: { [weak self] in
        _ = await self?.runDailyAutoRescanIfDue()
      },
      onWake: { [weak self] in
        _ = await self?.runDailyAutoRescanIfDue()
      }
    )
  }

  public func refreshDefaultStatus() {
    defaultStatus = defaultBrowser.status()
    onboardingStep = normalizedOnboardingStep(
      onboardingStep,
      persistedVersion: Onboarding.currentVersion
    )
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

  func chooserDomainRuleReviewDidOpen(for request: RoutingRequest, rule: RoutingRule) {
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

  func accept(_ invocation: RouteInvocation, context: RoutingContext) {
    deliverWhenReady(invocation, context: context)
    errorMessage = nil
  }


  func registerShortcutActions() {
    shortcutActions().register()
  }

  func shortcutActions() -> PickViaShortcutActions {
    PickViaShortcutActions(destinations: { [weak self] kind in
      guard let self else { throw PickViaShortcutFailure(message: "PickVia routing is unavailable.") }
      return namedShortcutDestinations(kind)
    }, open: { [weak self] kind, targetID, url in
      guard let self else {
        throw PickViaShortcutFailure(message: "PickVia routing is unavailable.")
      }
      do { try await routing.openShortcutURL(url, in: targetID, kind: kind.routeKind) }
      catch let error as LaunchFailure { throw PickViaShortcutFailure(message: L10n.tr(error.message)) }
    })
  }
  func namedShortcutDestinations(_ kind: PickViaShortcutKind) -> [PickViaShortcutDestination] {
    let snapshot = routing.shortcutDestinations(for: kind.routeKind)
    return snapshot.targets.compactMap { target in
      guard let app = snapshot.applications.first(where: { $0.id == target.applicationID }) else { return nil }
      let name = target.label == app.displayName ? target.label : "\(app.displayName) · \(target.label)"
      return PickViaShortcutDestination(id: target.id, name: name)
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
    routing.accept(invocation, context: context)
  }
  enum RoutingPreviewError: Error, Equatable {
    case invalidInput
  }


  func previewRoutingPolicy(
    _ policy: RoutingPolicy, url: URL, kind: RouteKind, context: RoutingContext
  ) async -> Result<RoutingDecision, RoutingPreviewError> {
    guard kind == .web || kind == .mail, let validated = try? URLValidator.validate(url), validated.kind == kind else {
      return .failure(.invalidInput)
    }
    let request = RoutingRequest(kind: kind, url: validated.url, context: context, isPreview: true)
    return .success(RoutingPolicyEvaluator.decide(request, policy: policy, available: routingSnapshot(for: kind)))
  }
  var webmailDestinations: [WebmailDestination] {
    routingPolicySettings.policies.webmailDestinations ?? []
  }

  func routingSnapshot(for kind: RouteKind) -> RoutingTargetSnapshot {
    if let targetSnapshot { return targetSnapshot.availableSnapshot(for: kind) }
    let fallback = MutableTargetSnapshot(webmailDestinations: webmailDestinations)
    fallback.publish(config)
    return fallback.availableSnapshot(for: kind)
  }
  func webmailBrowserChoices(for provider: WebmailProvider) -> [RouteTarget] {
    routingSnapshot(for: .web).eligible(for: RoutingRequest(kind: .web, url: provider.endpoint)).targets
  }

  func webmailBrowserLabel(for targetID: RouteTarget.ID) -> String? {
    guard let target = config.targets.first(where: { $0.id == targetID && $0.routeKind == .web }),
      let application = config.applications.first(where: { $0.id == target.applicationID })
    else { return nil }
    return target.label == application.displayName ? target.label : "\(application.displayName) · \(target.label)"
  }

  func addWebmailTarget(provider: WebmailProvider, browserTargetID: RouteTarget.ID) throws {
    let destination = WebmailDestination(provider: provider, browserTargetID: browserTargetID)
    guard webmailBrowserChoices(for: provider).contains(where: { $0.id == browserTargetID }),
      !webmailDestinations.contains(where: { $0.id == destination.id })
    else { throw RoutingPolicyError.invalidWebmailDestination }
    try saveWebmailDestinations(webmailDestinations + [destination])
  }

  func setWebmailTargetEnabled(id: RouteTarget.ID, enabled: Bool) throws {
    var destinations = webmailDestinations
    guard let index = destinations.firstIndex(where: { $0.id == id }) else {
      throw RoutingPolicyError.invalidWebmailDestination
    }
    destinations[index].isEnabled = enabled
    try saveWebmailDestinations(destinations)
  }

  func removeWebmailTarget(id: RouteTarget.ID) throws {
    try saveWebmailDestinations(webmailDestinations.filter { $0.id != id })
  }

  private func saveWebmailDestinations(_ destinations: [WebmailDestination]) throws {
    try routingPolicySettings.saveWebmail(destinations)
    targetSnapshot?.publishWebmail(destinations)
    if !isContextualChooserSettingsSessionActive { routing.refreshCurrent() }
  }

  public func previewChooser(kind: RouteKind) {
    switch kind {
    case .web: routing.preview(URL(string: "https://pickvia.invalid/chooser-preview")!)
    case .mail: routing.preview(URL(string: "mailto:pickvia-preview@invalid")!)
    case .file: break
    }
  }

  public func requestDefaultBrowser() async {
    guard canRequestDefaultBrowser, !isRequestingDefault else { return }
    isRequestingDefault = true
    defer { isRequestingDefault = false }
    // macOS may complete registration before reporting a declined operation.
    _ = try? await defaultBrowser.requestDefault(for: ["http", "https"])
    refreshDefaultStatus()
    if defaultStatus.isDefaultBrowser { errorMessage = nil; onboardingStep = max(onboardingStep, Onboarding.mailReviewStep) }
    else { errorMessage = Self.webDefaultUnconfirmed }
  }
  public func continueMailReview() {
    recheckWebOwnershipDuringMailSetup()
    guard
      onboardingStep == Onboarding.mailReviewStep,
      canContinueMailReview
    else { return }
    onboardingStep = Onboarding.defaultMailStep
  }

  public func requestDefaultMail() async {
    guard !isRequestingDefault else { return }
    isRequestingDefault = true
    defer { isRequestingDefault = false }
    _ = try? await defaultBrowser.requestDefault(for: ["mailto"])
    refreshDefaultStatus()
    if defaultStatus.mailto == .isDefault {
      mailErrorMessage = nil
      if isMailSetupStep(onboardingStep) { onboardingStep = Onboarding.completedStep }
    }
    else { mailErrorMessage = Self.mailDefaultUnconfirmed }
  }
  public func skipMailSetup() {
    recheckWebOwnershipDuringMailSetup()
    guard isMailSetupStep(onboardingStep) else { return }
    mailErrorMessage = nil
    onboardingStep = Onboarding.completedStep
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

  private static let loginItemChangeError = "The launch-at-login setting could not be changed."

  func refreshLoginItemStatus() {
    let current = loginItem.registrationStatus
    if current != loginItemStatus && errorMessage == Self.loginItemChangeError { errorMessage = nil }
    loginItemStatus = current
  }

  func openLoginItems() { loginItem.openLoginItems() }

  public func renameTarget(id: RouteTarget.ID, label: String) throws {
    let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !label.isEmpty else { throw TargetEditingError.blankLabel }
    try persistTargetUpdates([
      TargetUpdate(runtimeTargetID: id, edit: .rename(label))
    ])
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

    let selectedRuntimeTargetID: RouteTarget.ID?
    if profileIdentifier == nil {
      selectedRuntimeTargetID = nil
    } else {
      guard
        let profileIdentifier,
        !profileIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        let candidate = detectedProfileTarget(
          browserID: browser.id,
          profileIdentifier: profileIdentifier,
          in: config
        )
      else { throw TargetEditingError.invalidProfileIdentity }
      selectedRuntimeTargetID = candidate.id
    }

    guard
      browserRouteIsAvailable(
        browserID: browser.id,
        hasProfile: selectedRuntimeTargetID != nil,
        mode: target.mode,
        in: config
      )
    else { throw TargetEditingError.routeCapabilityUnsupported }

    try persistTargetUpdates([
      TargetUpdate(
        runtimeTargetID: id,
        edit: .setBrowserProfile(selectedRuntimeTargetID: selectedRuntimeTargetID)
      )
    ])
  }

  public func setSafariProfilesEnabled(_ enabled: Bool) {
    safariProfilePreferences.setEnabled(enabled)
    safariProfilesEnabled = safariProfilePreferences.isEnabled
    refreshSafariAccessibilityAccess()
    if !safariProfilesEnabled {
      safariFoundProfileCount = nil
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
      safariProfilePreferences.save(items)
      safariFoundProfileCount = items.count
      safariRefreshErrorMessage = nil
      safariAwaitingAccessibilityGrant = false
      refreshSafariAccessibilityAccess()
      _ = try performBrowserScan(pruneUnavailable: false)
      permissionGuide.syncExternalSafariState(
        hasAccessibility: hasSafariAccessibilityAccess,
        foundProfileCount: items.count
      )
      return items
    } catch {
      refreshSafariAccessibilityAccess()
      safariFoundProfileCount = nil
      safariRefreshErrorMessage = error.localizedDescription
      safariAwaitingAccessibilityGrant =
        safariProfilesEnabled && !hasSafariAccessibilityAccess
      throw error
    }
  }

  private func configurePermissionGuide() {
    let catalog = browserCatalog
    permissionGuide.probeBrowserAccess = { bundleIDs in
      await Task.detached {
        var statuses: [String: ProfileMetadataStatus] = [:]
        for bundleID in bundleIDs {
          statuses[bundleID] = catalog.scanResult(for: bundleID)?.metadataStatus ?? .notApplicable
        }
        return statuses
      }.value
    }
    permissionGuide.recoverFilesAndFolders = { [weak self] in
      self?.recoverFilesAndFoldersForPermissionGuide()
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

  private func refreshSafariAccessibilityAccess() {
    hasSafariAccessibilityAccess = safariProfilePreferences.hasAccessibilityAccess
  }

  private func recoverFilesAndFoldersForPermissionGuide() -> FilesAndFoldersRecoveryResult? {
    guard isLoaded, configurationRecovery != .loadFailed, !isRescanningBrowsers else { return nil }
    let preserving: Set<RoutedApplication.ID> =
      shouldPreserveSafariProfilesWithoutLiveRefresh ? ["com.apple.Safari"] : []
    guard
      let pruneResult = try? performBrowserScan(
        pruneUnavailable: autoRescanAndClean,
        preservingBrowserIDs: preserving
      )
    else {
      return nil
    }
    if pruneResult.removedItemCount > 0 || browserRescanSummary != nil {
      browserRescanSummary = RescanSummary(removedCount: pruneResult.removedItemCount)
    }
    return FilesAndFoldersRecoveryResult(
      accessDeniedIDs: Set(accessDeniedBrowsers.map(\.id)),
      damagedMetadataIDs: Set(damagedMetadataBrowsers.map(\.id)),
      removedCount: pruneResult.removedItemCount,
      autoCleanEnabled: autoRescanAndClean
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
    isRescanningBrowsers = true
    defer { isRescanningBrowsers = false }

    let items: [SafariProfileMenuItem]
    do {
      items = try await safariProfileRouter.refresh()
    } catch is CancellationError {
      return .stillDenied
    } catch {
      refreshSafariAccessibilityAccess()
      safariFoundProfileCount = nil
      safariRefreshErrorMessage = error.localizedDescription
      if !hasSafariAccessibilityAccess {
        safariAwaitingAccessibilityGrant = safariProfilesEnabled
        return .stillDenied
      }
      safariAwaitingAccessibilityGrant = false
      return .failed(error.localizedDescription)
    }

    safariProfilePreferences.save(items)
    safariFoundProfileCount = items.count
    safariRefreshErrorMessage = nil
    safariAwaitingAccessibilityGrant = false

    do {
      let pruneResult = try performBrowserScan(
        pruneUnavailable: autoRescanAndClean,
        preservingBrowserIDs: []
      )
      if pruneResult.removedItemCount > 0 || browserRescanSummary != nil {
        browserRescanSummary = RescanSummary(removedCount: pruneResult.removedItemCount)
      }
      return .succeeded(foundProfileCount: items.count)
    } catch {
      return .failed(errorMessage ?? error.localizedDescription)
    }
  }

  private func syncPermissionGuideFilesAndFolders(removedCount: Int) {
    permissionGuide.syncExternalFilesAndFoldersState(
      accessDeniedIDs: Set(accessDeniedBrowsers.map(\.id)),
      damagedMetadataIDs: Set(damagedMetadataBrowsers.map(\.id)),
      removedCount: removedCount,
      autoCleanEnabled: autoRescanAndClean
    )
  }

  func setTargetOpensInNewWindow(id: RouteTarget.ID, enabled: Bool) throws {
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
    guard let browser = supportedAvailableBrowser(id: browserID, in: config) else {
      throw TargetEditingError.browserUnavailableOrUnsupported
    }
    let selectedProfile: RouteTarget?
    if profileIdentifier == nil {
      selectedProfile = nil
    } else {
      guard
        let profileIdentifier,
        !profileIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        let profileTarget = detectedProfileTarget(
          browserID: browserID,
          profileIdentifier: profileIdentifier,
          in: config
        )
      else { throw TargetEditingError.invalidProfileIdentity }
      selectedProfile = profileTarget
    }

    guard
      browserRouteIsAvailable(
        browserID: browser.id,
        hasProfile: selectedProfile != nil,
        mode: mode,
        in: config
      )
    else { throw TargetEditingError.routeCapabilityUnsupported }

    let id = UUID().uuidString
    let sortOrder =
      (config.targets.lazy.filter { $0.routeKind == .web }.map(\.sortOrder).max() ?? -1) + 1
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
    try persistInsertedTarget(target)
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

  func savePickerCustomization(key: String, style: PickerTargetStyle, for target: RouteTarget,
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
    preservingBrowserIDs: Set<RoutedApplication.ID> = []
  ) throws -> BrowserPruneResult {
    let scan = browserCatalog.scanResult()
    recordAuthoritativeScan(scan)
    let reconciled = browserCatalog.reconcile(
      discovered: scan.browsers,
      with: config
    )
    let pruneResult: BrowserPruneResult
    if pruneUnavailable {
      pruneResult = BrowserCatalog.pruneUnavailable(
        from: reconciled,
        authoritativeScan: scan,
        preservingBrowserIDs: preservingBrowserIDs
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
      in: config,
      with: pruneResult.config
    )

    do {
      config = try saveConfiguration(updated)
      targetSnapshot?.publish(config)
      refreshRoutingUnlessContextualSettings()
    } catch {
      errorMessage = "Browser discovery produced a configuration that could not be committed."
      throw error
    }
    if !pruneResult.removedTargetIDs.isEmpty {
      try? routingPolicySettings.prunePickerCustomizations(
        retaining: pickerCustomizationTargetIDs
      )
    }
    errorMessage = scan.browsers.contains(where: { $0.metadataStatus == .metadataDamaged })
      ? "Some browser profile metadata could not be read. Existing targets were preserved."
      : nil
    return pruneResult
  }

  @discardableResult
  private func performMailScan(pruneUnavailable: Bool) throws -> MailPruneResult {
    let scan = mailCatalog.scanResult()
    let reconciled = mailCatalog.reconcile(scan, with: config)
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
      in: config,
      with: pruneResult.config
    )

    do {
      config = try saveConfiguration(updated)
      targetSnapshot?.publish(config)
      refreshRoutingUnlessContextualSettings()
      mailErrorMessage = nil
    } catch {
      mailErrorMessage =
        "Mail application discovery produced a configuration that could not be committed."
      throw error
    }
    if !pruneResult.removedTargetIDs.isEmpty {
      try? routingPolicySettings.prunePickerCustomizations(
        retaining: pickerCustomizationTargetIDs
      )
    }
    return pruneResult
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
    var updatedTargets = config.targets
    for update in updates {
      guard
        let index = updatedTargets.firstIndex(where: {
          $0.id == update.runtimeTargetID
        })
      else { throw TargetEditingError.targetNotFound }

      updatedTargets[index] = try applying(
        update.edit,
        to: updatedTargets[index],
        in: config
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
      let other = updatedTargets.filter { $0.routeKind != routeKind }
      updatedTargets = routeKind == .web ? ordered + other : other + ordered
    }

    try commitTargets(updatedTargets)
  }

  private func persistInsertedTarget(_ target: RouteTarget) throws {
    try commitTargets(config.targets + [target])
  }

  private func persistRemovedTarget(runtimeTargetID: RouteTarget.ID) throws {
    guard config.targets.contains(where: { $0.id == runtimeTargetID }) else {
      throw TargetEditingError.targetNotFound
    }
    try commitTargets(config.targets.filter { $0.id != runtimeTargetID })
  }

  private func commitTargets(
    _ updatedTargets: [RouteTarget],
    addingApplication: (RouteKind, RoutedApplication)? = nil
  ) throws {
    var apps = config.applications
    if let (kind, app) = addingApplication {
      if let index = apps.firstIndex(where: { $0.id == app.id }) {
        apps[index] = replacingCapability(kind, in: apps[index], from: app)
      } else {
        apps.append(app)
      }
    }
    let updated = PickViaConfig(
      schemaVersion: config.schemaVersion,
      applications: apps,
      targets: updatedTargets
    )
    config = try saveConfiguration(updated)
    targetSnapshot?.publish(config)
    errorMessage = nil
    mailErrorMessage = nil
  }

  private func saveConfiguration(_ candidate: PickViaConfig) throws -> PickViaConfig {
    _ = try configStore.save(candidate)
    return candidate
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
    case .setBrowserProfile(let selectedRuntimeTargetID):
      guard case .browser(let options) = capability else {
        throw TargetEditingError.routeKindMismatch
      }
      let selectedTarget: RouteTarget?
      if let selectedRuntimeTargetID {
        guard
          let candidate = sourceConfig.targets.first(where: {
            $0.id == selectedRuntimeTargetID
          }),
          candidate.routeKind == .web,
          candidate.applicationID == target.applicationID,
          candidate.origin == .detected,
          candidate.availability == .available
        else { throw TargetEditingError.invalidProfileIdentity }
        selectedTarget = candidate
      } else {
        selectedTarget = nil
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

  private func recordAuthoritativeScan(_ scan: BrowserScanResult) {
    latestAuthoritativeBrowserScan = scan
  }

  private var hasConfirmedDefaultStatus: Bool {
    defaultStatus.isDefaultBrowser
  }

  private func isMailSetupStep(_ step: Int) -> Bool {
    step == Onboarding.mailReviewStep || step == Onboarding.defaultMailStep
  }

  private func recheckWebOwnershipDuringMailSetup() {
    guard isMailSetupStep(onboardingStep) else { return }
    refreshDefaultStatus()
  }

  private func normalizedOnboardingStep(
    _ persistedStep: Int,
    persistedVersion: Int
  ) -> Int {
    if persistedVersion < Onboarding.currentVersion {
      let legacyStep = min(
        max(persistedStep, Onboarding.firstStep),
        4
      )
      if legacyStep == 4 {
        return hasConfirmedDefaultStatus
          ? Onboarding.completedStep
          : Onboarding.defaultBrowserStep
      }
      return legacyStep
    }

    let bounded = min(
      max(persistedStep, Onboarding.firstStep),
      Onboarding.completedStep
    )
    guard bounded < Onboarding.completedStep else {
      return Onboarding.completedStep
    }
    if isMailSetupStep(bounded) && !setupOwnsWebDefault {
      return Onboarding.defaultBrowserStep
    }
    if bounded >= Onboarding.mailReviewStep && !hasConfirmedDefaultStatus {
      return Onboarding.defaultBrowserStep
    }
    return bounded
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
  case invalidMailApplication
  case mailDiscoveryUnavailable
  case targetNotFound
  case browserNotFound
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

public enum ConfigurationRecoveryState: Equatable {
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
  case setBrowserProfile(selectedRuntimeTargetID: RouteTarget.ID?)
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

enum PreferenceKey {
  static let showsURLInChooser = "showsURLInChooser"
  static let chooserDensity = "chooserDensity"
  static let usesLiquidGlass = "usesLiquidGlass"
  static let reducesPickerMotion = "reducesPickerMotion"
  static let autoRescanAndClean = "autoRescanAndClean"
  static let onboardingVersion = "onboardingVersion"
  static let onboardingStep = "onboardingStep"
  static let showsMenuBarItem = "showsMenuBarItem"
  static let menuBarAppearance = "menuBarAppearance"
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
    interval: Duration = .seconds(3600),
    onTick: @escaping @MainActor () async -> Void,
    onWake: @escaping @MainActor () async -> Void
  ) {
    loopTask?.cancel()
    wakeTask?.cancel()
    loopTask = Task {
      while !Task.isCancelled {
        try? await Task.sleep(for: interval)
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

enum Onboarding {
  static let currentVersion = 2
  static let firstStep = 1
  static let browserReviewStep = 2
  static let defaultBrowserStep = 3
  static let mailReviewStep = 4
  static let defaultMailStep = 5
  static let completedStep = 6
}
