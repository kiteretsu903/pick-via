import Foundation
import Observation
import PickViaCore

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
  public private(set) var profileAccessRows: [BrowserProfileAccessRow] = []
  public private(set) var profileAccessPresentation: ProfileAccessPresentationState = .idle
  public private(set) var isProfileAccessSurfaceActive = false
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


  var reducesPickerMotion: Bool {
    get { generalPreferences.reducesPickerMotion }
    set {
      updateGeneralPreferences({ $0.reducesPickerMotion = newValue }) {
        preferences.set(newValue, forKey: PreferenceKey.reducesPickerMotion)
      }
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
    let overrides = targetedProfileAccessOverlays.reduce(
      into: [String: ProfileMetadataStatus]()
    ) { result, entry in
      result[entry.key] = entry.value?.metadataStatus ?? .accessRevoked
    }
    let targetedDiscoveries = targetedProfileAccessOverlays.reduce(
      into: [String: DiscoveredBrowser]()
    ) { result, entry in
      if let browser = entry.value {
        result[entry.key] = browser
      }
    }
    return makeBrowserSettingsIssueSummary(
      authoritativeScan: latestAuthoritativeBrowserScan,
      metadataOverrides: overrides,
      targetedDiscoveries: targetedDiscoveries,
      config: config
    )
  }

  public var isOnboardingComplete: Bool {
    onboardingStep == Onboarding.completedStep && hasConfirmedDefaultStatus
  }

  public var canRequestDefaultBrowser: Bool {
    canContinueOnboardingReview
      && canPresentOrdinaryAppSurface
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


  public var canFinishProfileAccess: Bool {
    guard profileAccessPresentation != .idle else { return false }
    return profileAccessRows.contains { row in
      switch row.state {
      case .granted:
        true
      case .invalidFolder:
        row.hasStoredGrant
      case .accessNeeded, .accessRevoked, .metadataDamaged:
        false
      }
    }
  }


  public var canPresentOrdinaryAppSurface: Bool {
    !isProfileAccessSurfaceActive
  }

  func whenOrdinarySurfaceIsAvailable(_ action: @escaping @MainActor () -> Void) {
    if canPresentOrdinaryAppSurface { action() }
    else { deferredRequests.append(action) }
  }

  private let configStore: any ConfigStoring
  private let browserCatalog: any BrowserDiscovering
  private let mailCatalog: any MailDiscovering
  private let preferences: any PreferencesStoring
  private let defaultBrowser: any DefaultHandlerServicing
  private let loginItem: any LoginItemServicing
  private let routing: any AppRouting
  private let targetSnapshot: MutableTargetSnapshot?
  private let profileAccess: any ProfileAccessManaging
  private let profileRootValidator: BrowserProfileRootValidator
  private var authoritativeConfig: PickViaConfig = .initial
  private var isLoaded = false
  private var latestAuthoritativeBrowserScan: BrowserScanResult?
  private var targetedProfileAccessOverlays: [String: DiscoveredBrowser?] = [:]
  private var deferredRequests: [@MainActor () -> Void] = []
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
    profileAccess: any ProfileAccessManaging = MissingProfileAccessManager(),
    profileRootValidator: BrowserProfileRootValidator = BrowserProfileRootValidator(),
    routingPolicySettings: RoutingPolicySettings = RoutingPolicySettings()
  ) {
    self.configStore = configStore
    self.browserCatalog = browserCatalog
    self.mailCatalog = mailCatalog
    self.preferences = preferences
    self.defaultBrowser = defaultBrowser
    self.loginItem = loginItem
    self.routing = routing
    self.targetSnapshot = targetSnapshot
    self.profileAccess = profileAccess
    self.profileRootValidator = profileRootValidator
    self.routingPolicySettings = routingPolicySettings
    onboardingStep = 1
  }

  public func load() throws {
    guard !isLoaded else { return }
    loadGeneralPreferences()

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
    authoritativeConfig = loadedConfig

    let browserFallback = BrowserCatalog.runtimeSanitizedFallback(loadedConfig)
    let runtimeFallback = mailCatalog.runtimeSanitizedFallback(browserFallback)

    if configurationRecovery != .loadFailed {
      var persistedCandidate = loadedConfig
      var runtimeCandidate = runtimeFallback
      var browserChanged = false
      var mailChanged = false

      let browserScan = browserCatalog.scanResult()
      if browserScan.isAuthoritative {
        recordAuthoritativeScan(browserScan)
        let reconciled = browserCatalog.reconcile(
          discovered: browserScan.browsers,
          with: persistedCandidate
        )
        let nextRuntime = replacingRouteSlice(
          .web,
          in: runtimeCandidate,
          with: reconciled
        )
        let nextPersisted = replacingRouteSlice(
          .web,
          in: persistedCandidate,
          with: reconciled
        )
        browserChanged = nextPersisted != persistedCandidate
        runtimeCandidate = nextRuntime
        persistedCandidate = nextPersisted
        if !browserScan.profileAccessIssues.isEmpty,
          configurationRecovery == .none
        {
          errorMessage =
            "Some browser profile metadata could not be read. Existing targets were preserved."
        }
      } else if configurationRecovery == .none {
        errorMessage = "Browser discovery could not be completed. Existing targets were preserved."
      }
      rebuildProfileAccessRows(using: browserScan)

      let mailScan = mailCatalog.scanResult()
      if mailScan.isAuthoritative {
        let reconciled = mailCatalog.reconcile(mailScan, with: persistedCandidate)
        let nextRuntime = replacingRouteSlice(
          .mail,
          in: runtimeCandidate,
          with: reconciled
        )
        let nextPersisted = replacingRouteSlice(
          .mail,
          in: persistedCandidate,
          with: reconciled
        )
        mailChanged = nextPersisted != persistedCandidate
        runtimeCandidate = nextRuntime
        persistedCandidate = nextPersisted
      } else {
        mailErrorMessage =
          "Mail application discovery could not be completed. Existing choices were preserved."
      }

      if browserChanged || mailChanged {
        do {
          authoritativeConfig = try saveConfiguration(persistedCandidate)
          config = runtimeCandidate
        } catch {
          config = runtimeFallback
          if browserChanged {
            errorMessage =
              "Browser discovery produced a configuration that could not be committed."
          }
          if mailChanged {
            mailErrorMessage =
              "Mail application discovery produced a configuration that could not be committed."
          }
        }
      } else {
        authoritativeConfig = persistedCandidate
        config = runtimeCandidate
      }
      targetSnapshot?.publish(config)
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
      language: GeneralPreferences.isLanguageIdentifier(language) ? language : L10n.system)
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
    guard canPresentOrdinaryAppSurface else { return }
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
    guard canPresentOrdinaryAppSurface else { return }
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

  public func rescan() throws {
    let scan = browserCatalog.scanResult()
    guard scan.isAuthoritative else {
      errorMessage = "Browser discovery could not be completed. Existing targets were preserved."
      rebuildProfileAccessRows(using: scan)
      return
    }
    recordAuthoritativeScan(scan)
    do { try commitAuthoritativeScan(scan, refreshRouting: true) }
    catch {
      errorMessage = "Browser discovery produced a configuration that could not be committed."
      rebuildProfileAccessRows(using: scan)
      throw error
    }
    errorMessage = scan.profileAccessIssues.isEmpty ? nil : "Some browser profile metadata could not be read. Existing targets were preserved."
    rebuildProfileAccessRows(using: scan)
  }


  public func rescanMailApplications() throws {
    let scan = mailCatalog.scanResult()
    guard scan.isAuthoritative else {
      mailErrorMessage =
        "Mail application discovery could not be completed. Existing choices were preserved."
      return
    }

    do {
      let reconciled = mailCatalog.reconcile(scan, with: authoritativeConfig)
      let authoritativeUpdate = replacingRouteSlice(
        .mail,
        in: authoritativeConfig,
        with: reconciled
      )
      let runtimeUpdate = replacingRouteSlice(
        .mail,
        in: config,
        with: reconciled
      )
      authoritativeConfig = try saveConfiguration(authoritativeUpdate)
      config = runtimeUpdate
      targetSnapshot?.publish(runtimeUpdate)
      refreshRoutingUnlessContextualSettings()
      mailErrorMessage = nil
    } catch {
      mailErrorMessage =
        "Mail application discovery produced a configuration that could not be committed."
      throw error
    }
  }

  public func openProfileAccessManager() {
    guard canPresentOrdinaryAppSurface else { return }
    profileAccessRows = manualProfileAccessRows(from: latestAuthoritativeBrowserScan)
    profileAccessPresentation = .manualPending
  }

  public func userRequestedRescan() throws {
    guard canPresentOrdinaryAppSurface else { return }
    profileAccessPresentation = .idle
    try rescan()
  }

  public func grantProfileAccess(for bundleIdentifier: String, root: URL) throws {
    guard
      let index = profileAccessRows.firstIndex(where: {
        $0.bundleIdentifier == bundleIdentifier
      }),
      let descriptor = BrowserDescriptor.descriptor(
        forBundleIdentifier: bundleIdentifier
      )
    else { throw ProfileAccessFlowError.browserNotFound }

    let validation = profileRootValidator.validate(root, for: descriptor)
    switch validation {
    case .invalid(let requiredMarker):
      profileAccessRows[index].state = .invalidFolder(requiredMarker: requiredMarker)
      return
    case .unreadable:
      profileAccessRows[index].state = .invalidFolder(
        requiredMarker: profileAccessRows[index].requiredMarker
      )
      return
    case .valid:
      break
    }

    let persistence: ProfileGrantPersistence
    do {
      persistence = try profileAccess.installGrant(
        root: root,
        for: bundleIdentifier
      )
    } catch {
      errorMessage = "The selected browser folder access could not be saved."
      throw error
    }

    let targeted = browserCatalog.scanResult(for: bundleIdentifier)
    targetedProfileAccessOverlays.updateValue(targeted, forKey: bundleIdentifier)
    profileAccessRows[index].state = targetedProfileAccessState(
      targeted,
      persistence: persistence
    )
    profileAccessRows[index].hasStoredGrant = true
    errorMessage = nil
  }

  public func removeProfileAccess(for bundleIdentifier: String) throws {
    try profileAccess.removeGrant(for: bundleIdentifier)
    targetedProfileAccessOverlays[bundleIdentifier] = nil
    let scan = browserCatalog.scanResult()
    guard scan.isAuthoritative else {
      rebuildProfileAccessRows(using: latestAuthoritativeBrowserScan)
      errorMessage = "Browser discovery could not be completed. Existing targets were preserved."
      throw ProfileAccessFlowError.scanNotAuthoritative
    }
    recordAuthoritativeScan(scan)
    do {
      try commitAuthoritativeScan(scan, refreshRouting: true)
    } catch {
      rebuildProfileAccessRows(using: scan)
      errorMessage = "Browser discovery produced a configuration that could not be committed."
      throw error
    }
    profileAccessRows = manualProfileAccessRows(from: scan)
    errorMessage =
      scan.profileAccessIssues.isEmpty
      ? nil
      : "Some browser profile metadata could not be read. Existing targets were preserved."
  }

  public func finishProfileAccessAndRescan() throws {
    let scan = browserCatalog.scanResult()
    guard scan.isAuthoritative else {
      errorMessage = "Browser discovery could not be completed. Existing targets were preserved."
      profileAccessPresentation = .presented
      throw ProfileAccessFlowError.scanNotAuthoritative
    }
    recordAuthoritativeScan(scan)
    do {
      try commitAuthoritativeScan(scan, refreshRouting: true)
    } catch {
      rebuildProfileAccessRows(using: scan)
      errorMessage = "Browser discovery produced a configuration that could not be committed."
      profileAccessPresentation = .presented
      throw error
    }
    profileAccessRows = manualProfileAccessRows(from: scan)
    profileAccessPresentation = .idle
    errorMessage =
      scan.profileAccessIssues.isEmpty
      ? nil
      : "Some browser profile metadata could not be read. Existing targets were preserved."
  }

  public func skipProfileAccess() {
    profileAccessPresentation = .idle
  }

  public func closeProfileAccess() {
    profileAccessPresentation = .idle
  }

  public func profileAccessDidPresent() {
    guard profileAccessPresentation == .manualPending else { return }
    profileAccessPresentation = .presented
    isProfileAccessSurfaceActive = true
  }
  public func profileAccessDidDismiss() {
    guard isProfileAccessSurfaceActive else { return }
    isProfileAccessSurfaceActive = false
    let requests = deferredRequests
    deferredRequests.removeAll(keepingCapacity: true)
    for dispatch in requests { dispatch() }
  }

  public func reportProfileAccessCommitFailure() {
    profileAccessPresentation = .presented
    errorMessage = "Browser discovery produced a configuration that could not be committed."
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
      guard let self, canPresentOrdinaryAppSurface else {
        throw PickViaShortcutFailure(message: "Finish setting up browser profiles in PickVia and try again.")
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
    if isProfileAccessSurfaceActive {
      deferredRequests.append(routing.prepareDeferredRequest(invocation, context: context))
    } else { routing.accept(invocation, context: context) }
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
    guard canPresentOrdinaryAppSurface else { return }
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

  func setTargetOpensInNewWindow(id: RouteTarget.ID, enabled: Bool) throws {
    guard let target = config.targets.first(where: { $0.id == id }) else {
      throw TargetEditingError.targetNotFound
    }
    guard target.routeKind == .web else { throw TargetEditingError.routeKindMismatch }
    if enabled {
      guard let descriptor = BrowserDescriptor.descriptor(forBundleIdentifier: target.applicationID),
        descriptor.supportsNewWindow(hasProfile: targetHasProfileEvidence(target), mode: target.mode)
      else { throw TargetEditingError.routeCapabilityUnsupported }
      if [.chromium, .firefox].contains(descriptor.family), targetHasProfileEvidence(target) {
        guard let binding = currentBrowserProfileBinding(for: target),
          target.profileDirectoryBinding == binding
        else { throw TargetEditingError.invalidProfileIdentity }
      }
    }
    try persistTargetUpdates([
      TargetUpdate(
        runtimeTargetID: id, edit: .setBrowserOpensInNewWindow(enabled))
    ])
  }


  func confirmCurrentBrowserProfile(
    id: RouteTarget.ID, expectedPath: String, expectedBinding: String
  ) throws {
    guard let target = config.targets.first(where: { $0.id == id }),
      target.availability == .available, targetHasProfileEvidence(target),
      let family = BrowserDescriptor.descriptor(forBundleIdentifier: target.applicationID)?.family,
      [.chromium, .firefox].contains(family),
      target.profileLaunchPath == expectedPath,
      currentBrowserProfileBinding(for: target) == expectedBinding
    else { throw TargetEditingError.invalidProfileIdentity }
    try persistTargetUpdates([
      TargetUpdate(
        runtimeTargetID: id,
        edit: .setBrowserProfileDirectoryBinding(expectedBinding))
    ])
  }

  func currentBrowserProfileBinding(for target: RouteTarget) -> String? {
    guard let path = target.browserOptions?.profileLaunchPath else { return nil }
    switch profileAccess.beginAccess(for: target.applicationID) {
    case .revoked:
      return nil
    case .missing:
      return BrowserProfileDirectoryIdentity.identifier(forProfilePath: path)
    case .granted(let lease, _):
      defer { lease.end() }
      return BrowserProfileDirectoryIdentity.identifier(forProfilePath: path)
    }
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

    let authoritativeSelectedProfile: RouteTarget?
    if let selectedProfile {
      guard
        let target = authoritativeConfig.targets.first(where: {
          $0.id == selectedProfile.id
        })
      else { throw TargetEditingError.targetNotFound }
      authoritativeSelectedProfile = target
    } else {
      authoritativeSelectedProfile = nil
    }

    let id = UUID().uuidString
    let sortOrder =
      (config.targets.lazy.filter { $0.routeKind == .web }.map(\.sortOrder).max() ?? -1) + 1
    let runtimeTarget = RouteTarget(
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
      availability: .available,
      profileDirectoryBinding: selectedProfile?.profileDirectoryBinding
    )
    let authoritativeTarget = RouteTarget(
      id: id,
      browserID: browserID,
      label: label,
      profileIdentifier: authoritativeSelectedProfile?.profileIdentifier,
      profileDisplayName: authoritativeSelectedProfile?.profileDisplayName,
      profileIdentity: authoritativeSelectedProfile?.profileIdentity,
      profileLaunchPath: authoritativeSelectedProfile?.profileLaunchPath,
      mode: mode,
      isEnabled: true,
      sortOrder: sortOrder,
      origin: .manual,
      availability: .available,
      profileDirectoryBinding: authoritativeSelectedProfile?.profileDirectoryBinding
    )
    try persistInsertedTarget(
      runtime: runtimeTarget,
      authoritative: authoritativeTarget
    )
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
    Set(authoritativeConfig.targets.map(\.id)).union(config.targets.map(\.id))
  }

  private func commitAuthoritativeScan(
    _ scan: BrowserScanResult,
    refreshRouting: Bool
  ) throws {
    let reconciled = browserCatalog.reconcile(
      discovered: scan.browsers,
      with: authoritativeConfig
    )
    let authoritativeUpdate = replacingRouteSlice(
      .web,
      in: authoritativeConfig,
      with: reconciled
    )
    let runtimeUpdate = replacingRouteSlice(
      .web,
      in: config,
      with: reconciled
    )

    authoritativeConfig = try saveConfiguration(authoritativeUpdate)
    config = runtimeUpdate
    targetSnapshot?.publish(runtimeUpdate)
    if refreshRouting {
      refreshRoutingUnlessContextualSettings()
    }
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
    var runtimeTargets = config.targets
    var authoritativeTargets = authoritativeConfig.targets
    for update in updates {
      guard
        let runtimeIndex = runtimeTargets.firstIndex(where: {
          $0.id == update.runtimeTargetID
        }),
        let authoritativeIndex = authoritativeTargets.firstIndex(where: {
          $0.id == update.runtimeTargetID
        })
      else { throw TargetEditingError.targetNotFound }

      let currentRuntimeTarget = runtimeTargets[runtimeIndex]
      let currentAuthoritativeTarget = authoritativeTargets[authoritativeIndex]

      runtimeTargets[runtimeIndex] = try applying(
        update.edit,
        to: currentRuntimeTarget,
        in: config
      )
      authoritativeTargets[authoritativeIndex] = try applying(
        update.edit,
        to: currentAuthoritativeTarget,
        in: authoritativeConfig
      )
    }

    if let routeKind {
      let orderedRuntimeTargets = try orderedRuntimeTargetIDs.map { runtimeTargetID in
        guard
          let target = runtimeTargets.first(where: { $0.id == runtimeTargetID }),
          target.routeKind == routeKind
        else { throw TargetEditingError.targetNotFound }
        return target
      }
      let orderedAuthoritativeTargets = try orderedRuntimeTargetIDs.map { runtimeTargetID in
        guard
          let target = authoritativeTargets.first(where: {
            $0.id == runtimeTargetID
          }),
          target.routeKind == routeKind
        else { throw TargetEditingError.targetNotFound }
        return target
      }
      let otherRuntimeTargets = runtimeTargets.filter {
        $0.routeKind != routeKind
      }
      let otherAuthoritativeTargets = authoritativeTargets.filter {
        $0.routeKind != routeKind
      }
      if routeKind == .web {
        runtimeTargets = orderedRuntimeTargets + otherRuntimeTargets
        authoritativeTargets = orderedAuthoritativeTargets + otherAuthoritativeTargets
      } else {
        runtimeTargets = otherRuntimeTargets + orderedRuntimeTargets
        authoritativeTargets = otherAuthoritativeTargets + orderedAuthoritativeTargets
      }
    }

    try commitTargets(
      runtime: runtimeTargets,
      authoritative: authoritativeTargets
    )
  }

  private func persistInsertedTarget(
    runtime runtimeTarget: RouteTarget,
    authoritative authoritativeTarget: RouteTarget
  ) throws {
    try commitTargets(
      runtime: config.targets + [runtimeTarget],
      authoritative: authoritativeConfig.targets + [authoritativeTarget]
    )
  }

  private func persistRemovedTarget(runtimeTargetID: RouteTarget.ID) throws {
    guard
      config.targets.contains(where: { $0.id == runtimeTargetID }),
      authoritativeConfig.targets.contains(where: { $0.id == runtimeTargetID })
    else { throw TargetEditingError.targetNotFound }

    try commitTargets(
      runtime: config.targets.filter { $0.id != runtimeTargetID },
      authoritative: authoritativeConfig.targets.filter {
        $0.id != runtimeTargetID
      }
    )
  }

  private func commitTargets(
    runtime runtimeTargets: [RouteTarget],
    authoritative authoritativeTargets: [RouteTarget],
    addingApplication: (RouteKind, RoutedApplication)? = nil
  ) throws {
    func applications(in configuration: PickViaConfig, for targets: [RouteTarget]) -> [RoutedApplication] {
      var apps = configuration.applications
      if let (kind, app) = addingApplication {
        if let index = apps.firstIndex(where: { $0.id == app.id }) {
          apps[index] = replacingCapability(kind, in: apps[index], from: app)
        } else {
          apps.append(app)
        }
      }
      return apps
    }
    let runtimeUpdate = PickViaConfig(
      schemaVersion: config.schemaVersion,
      applications: applications(in: config, for: runtimeTargets),
      targets: runtimeTargets
    )
    let authoritativeUpdate = PickViaConfig(
      schemaVersion: authoritativeConfig.schemaVersion,
      applications: applications(in: authoritativeConfig, for: authoritativeTargets),
      targets: authoritativeTargets
    )
    authoritativeConfig = try saveConfiguration(authoritativeUpdate)
    config = runtimeUpdate
    targetSnapshot?.publish(runtimeUpdate)
    errorMessage = nil
    mailErrorMessage = nil
  }

  private func saveConfiguration(_ candidate: PickViaConfig) throws -> PickViaConfig {
    try configStore.save(candidate)
  }

  private func applying(
    _ edit: TargetSemanticEdit,
    to target: RouteTarget,
    in sourceConfig: PickViaConfig
  ) throws -> RouteTarget {
    var label = target.label
    var isEnabled = target.isEnabled
    var sortOrder = target.sortOrder
    let availability = target.availability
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
      capability = .browser(
        BrowserTargetOptions(
          profileIdentifier: options.profileIdentifier,
          profileDisplayName: options.profileDisplayName,
          profileIdentity: options.profileIdentity,
          profileLaunchPath: options.profileLaunchPath,
          mode: mode,
          validationError: options.validationError,
          opensInNewWindow: options.opensInNewWindow,
          profileDirectoryBinding: options.profileDirectoryBinding
        )
      )
    case .setBrowserOpensInNewWindow(let enabled):
      guard case .browser(var options) = capability else {
        throw TargetEditingError.routeKindMismatch
      }
      options.opensInNewWindow = enabled
      capability = .browser(options)
    case .setBrowserProfileDirectoryBinding(let binding):
      guard case .browser(var options) = capability else {
        throw TargetEditingError.routeKindMismatch
      }
      options.profileDirectoryBinding = binding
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
      capability = .browser(
        BrowserTargetOptions(
          profileIdentifier: selectedTarget?.profileIdentifier,
          profileDisplayName: selectedTarget?.profileDisplayName,
          profileIdentity: selectedTarget?.profileIdentity,
          profileLaunchPath: selectedTarget?.profileLaunchPath,
          mode: options.mode,
          validationError: options.validationError,
          opensInNewWindow: options.opensInNewWindow,
          profileDirectoryBinding: selectedTarget?.profileDirectoryBinding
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

  private func targetedProfileAccessState(
    _ browser: DiscoveredBrowser?,
    persistence: ProfileGrantPersistence
  ) -> BrowserProfileAccessRowState {
    guard let browser else { return .accessRevoked }
    return switch browser.metadataStatus {
    case .loaded:
      .granted(profileCount: browser.profiles.count, persistence: persistence)
    case .accessRevoked:
      .accessRevoked
    case .metadataDamaged:
      .metadataDamaged
    case .notApplicable, .metadataAbsent, .accessRequired:
      .accessNeeded
    }
  }

  private func recordAuthoritativeScan(_ scan: BrowserScanResult) {
    latestAuthoritativeBrowserScan = scan
    targetedProfileAccessOverlays.removeAll()
  }

  private func rebuildProfileAccessRows(using scan: BrowserScanResult?) {
    profileAccessRows = manualProfileAccessRows(from: scan)
  }


  private func manualProfileAccessRows(from scan: BrowserScanResult?) -> [BrowserProfileAccessRow] {
    guard let scan else { return [] }
    return scan.browsers.compactMap { browser in
      let persistence = profileAccess.persistence(
        for: browser.application.bundleIdentifier
      )
      let state: BrowserProfileAccessRowState
      if let persistence,
        let targetedOverlay = targetedProfileAccessOverlays[
          browser.application.bundleIdentifier
        ]
      {
        state = targetedProfileAccessState(
          targetedOverlay,
          persistence: persistence
        )
      } else {
        switch browser.metadataStatus {
        case .loaded where persistence != nil:
          state = .granted(profileCount: browser.profiles.count, persistence: persistence!)
        case .accessRevoked:
          state = .accessRevoked
        case .metadataDamaged:
          state = .metadataDamaged
        case .notApplicable, .metadataAbsent, .loaded, .accessRequired:
          state = .accessNeeded
        }
      }
      return profileAccessRow(for: browser, state: state)
    }
  }

  private func profileAccessRow(
    for browser: DiscoveredBrowser,
    state: BrowserProfileAccessRowState
  ) -> BrowserProfileAccessRow? {
    guard
      let descriptor = BrowserDescriptor.descriptor(
        forBundleIdentifier: browser.application.bundleIdentifier
      ),
      let expectedRootSuffix = descriptor.profileRoot,
      let requiredMarker = descriptor.requiredProfileMarker
    else { return nil }
    return BrowserProfileAccessRow(
      bundleIdentifier: descriptor.bundleIdentifier,
      displayName: descriptor.displayName,
      family: descriptor.family,
      expectedRootSuffix: expectedRootSuffix,
      requiredMarker: requiredMarker,
      state: state,
      hasStoredGrant: profileAccess.persistence(for: descriptor.bundleIdentifier) != nil
    )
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
    MailScanResult(applications: [], isAuthoritative: true)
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

public enum ProfileAccessFlowError: Error, Equatable {
  case browserNotFound
  case scanNotAuthoritative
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
  case setBrowserProfileDirectoryBinding(String)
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
  var applications = base.applications.map { existing in
    guard let replacement = proposedByID[existing.id] else { return existing }
    return replacingCapability(
      routeKind,
      in: existing,
      from: replacement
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
  static let reducesPickerMotion = "reducesPickerMotion"
  static let onboardingVersion = "onboardingVersion"
  static let onboardingStep = "onboardingStep"
  static let showsMenuBarItem = "showsMenuBarItem"
  static let menuBarAppearance = "menuBarAppearance"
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
