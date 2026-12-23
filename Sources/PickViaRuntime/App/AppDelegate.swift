import AppKit
import CoreServices
import Foundation
import Observation
import PickViaCore

@MainActor
package protocol AppLaunchScheduling: AnyObject {
  func schedule(_ action: @escaping @MainActor @Sendable () -> Void)
}

@MainActor
package final class MainRunLoopAppLaunchScheduler: AppLaunchScheduling {
  package init() {}
  package func schedule(_ action: @escaping @MainActor @Sendable () -> Void) { DispatchQueue.main.async(execute: action) }
}

@MainActor
private final class WeakAppModelBox {
  weak var model: AppModel?
}

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
  public let model: AppModel
  public let navigation: SettingsNavigation
  package let settingsProcessCoordinator: SettingsProcessCoordinator
  private let windowSpaceCoordinator: any AppWindowSpaceCoordinating
  private let launchScheduler: any AppLaunchScheduling
  private let launchEventProvider: @MainActor () -> NSAppleEventDescriptor?
  private let routeLauncher: RouteLauncher?
  private let updater: any AppUpdating
  private let applicationInstaller: any ApplicationInstalling
  private var idleTermination: IdleTerminationCoordinator?
  nonisolated(unsafe) private var idleWindowObservers: [any NSObjectProtocol] = []
  private let openSettings: @MainActor () -> Void
  private let showAbout: @MainActor () -> Void
  private let checkForUpdates: @MainActor () -> Void
  private let quitApplication: @MainActor () -> Void
  private let startsStatusBar: Bool
  private let startsIdleTermination: Bool
  private var receivedLaunchContent = false
  private var pendingConfigurationRecoveryPresentation = false
  private var pendingUpdaterStart = false
  private var pendingUpdateRelaunchHandler: (@MainActor () -> Void)?
  private var isObservingRoutingDeferrals = false

  package lazy var statusBarController = StatusBarController(
    model: model,
    navigation: navigation,
    settingsNavigationAction: settingsNavigationAction,
    aboutAction: aboutAction,
    openClipboardLinks: { [weak self] in self?.openClipboardLinks() },
    checkForUpdates: checkForUpdates,
    continueHandoffFixture: { [weak self] in
      #if PICKVIA_E2E_AUTOMATION
        self?.continueHandoffFixture()
      #endif
    }
  )

  package var settingsNavigationAction: SettingsNavigationAction {
    .init(model: model, navigation: navigation, openSettings: openSettings)
  }
  package var aboutAction: AboutAction { .init(model: model, navigation: navigation, showAboutPanel: showAbout) }

  public override convenience init() {
    let navigation = SettingsNavigation()
    let modelBox = WeakAppModelBox()
    let coordinator = SettingsProcessCoordinator(
      loginItemStatusProvider: { modelBox.model?.loginItemStatus ?? .off }
    )
    let open: @MainActor () -> Void = {
      coordinator.open(
        destination: navigation.destination,
        contextualChooser: modelBox.model?.isContextualChooserSettingsSessionActive ?? false,
        configurationRecovery: modelBox.model?.configurationRecovery ?? .none
      )
    }
    #if PICKVIA_E2E_AUTOMATION
      let updater: any AppUpdating = NoopAppUpdater()
      let applicationInstaller: any ApplicationInstalling = NoopApplicationInstaller()
    #else
      let updater: any AppUpdating = SparkleAppUpdater()
      let applicationInstaller: any ApplicationInstalling = ApplicationInstaller()
    #endif
    let checkUpdates: @MainActor () -> Void = {
      guard let model = modelBox.model, navigation.canShowReleaseControls(model: model) else { return }
      updater.checkForUpdates()
    }
    let production = AppModel.production(
      navigation: navigation,
      openSettings: open,
      isInternalApplication: { application in
        coordinator.activeProcessIdentifier == application.processIdentifier
      }
    )
    modelBox.model = production.model
    self.init(
      model: production.model,
      navigation: navigation,
      settingsProcessCoordinator: coordinator,
      routeLauncher: production.routeLauncher,
      updater: updater,
      applicationInstaller: applicationInstaller,
      openSettings: open,
      showAbout: { navigation.destination = .about; open() },
      checkForUpdates: checkUpdates,
      startsStatusBar: true,
      startsIdleTermination: true
    )
    wireSettingsProcessCoordinator()
    wireUpdater()
  }

  package init(
    model: AppModel,
    navigation: SettingsNavigation = SettingsNavigation(),
    settingsProcessCoordinator: SettingsProcessCoordinator = SettingsProcessCoordinator(),
    windowSpaceCoordinator: any AppWindowSpaceCoordinating = AppWindowSpaceCoordinator(),
    launchScheduler: any AppLaunchScheduling = MainRunLoopAppLaunchScheduler(),
    launchEventProvider: @escaping @MainActor () -> NSAppleEventDescriptor? = {
      NSAppleEventManager.shared().currentAppleEvent
    },
    routeLauncher: RouteLauncher? = nil,
    updater: any AppUpdating = NoopAppUpdater(),
    applicationInstaller: any ApplicationInstalling = NoopApplicationInstaller(),
    openSettings: @escaping @MainActor () -> Void,
    showAbout: @escaping @MainActor () -> Void = { NSApp.orderFrontStandardAboutPanel(nil) },
    checkForUpdates: @escaping @MainActor () -> Void = {},
    quitApplication: @escaping @MainActor () -> Void = { NSApp.terminate(nil) },
    startsStatusBar: Bool = false,
    startsIdleTermination: Bool = false
  ) {
    self.model = model
    self.navigation = navigation
    self.settingsProcessCoordinator = settingsProcessCoordinator
    self.windowSpaceCoordinator = windowSpaceCoordinator
    self.launchScheduler = launchScheduler
    self.launchEventProvider = launchEventProvider
    self.routeLauncher = routeLauncher
    self.updater = updater
    self.applicationInstaller = applicationInstaller
    self.openSettings = openSettings
    self.showAbout = showAbout
    self.checkForUpdates = checkForUpdates
    self.quitApplication = quitApplication
    self.startsStatusBar = startsStatusBar
    self.startsIdleTermination = startsIdleTermination
    super.init()
  }

  package func wireUpdater() {
    navigation.releaseUpdates.applyAutomaticChecksFromHost(updater.automaticallyChecksForUpdates)
    updater.onWillInstallOrRelaunch = { [weak self] in
      self?.settingsProcessCoordinator.terminateIfRunning()
    }
    updater.onShouldPostponeRelaunch = { [weak self] installHandler in
      guard let self, self.hasActiveRoutingOrChooser else { return false }
      self.pendingUpdateRelaunchHandler = installHandler
      self.observePendingRoutingDeferrals()
      return true
    }
    updater.onAutomaticChecksChanged = { [weak self] enabled in
      guard let self else { return }
      navigation.releaseUpdates.applyAutomaticChecksFromHost(enabled)
      settingsProcessCoordinator.sendAutomaticUpdateChecks(enabled)
    }
    updater.onSessionStateChanged = { [weak self] in
      #if !PICKVIA_E2E_AUTOMATION
        self?.idleTermination?.scheduleEvaluation()
      #endif
    }
  }

  package func wireSettingsProcessCoordinator() {
    model.onConfigSaved = { [weak self] in
      self?.settingsProcessCoordinator.sendReloadConfig()
    }
    model.routingPolicySettings.onPoliciesSaved = { [weak self] in
      self?.settingsProcessCoordinator.sendReloadPolicies()
    }
    settingsProcessCoordinator.onEvent = { [weak self] event in
      guard let self else { return }
      switch event {
      case .ready:
        model.refreshLoginItemStatus()
        settingsProcessCoordinator.sendLoginItemStatus(model.loginItemStatus)
        settingsProcessCoordinator.sendAutomaticUpdateChecks(updater.automaticallyChecksForUpdates)
      case .configChanged:
        model.reloadPersistedConfigFromHelper()
      case .policiesChanged:
        model.reloadPersistedPoliciesFromHelper()
      case .preferencesChanged:
        model.reloadPersistedPreferencesFromHelper()
        navigation.menuBar.reloadFromPreferences()
      case .previewChooser(let kind):
        model.previewChooser(kind: kind)
      case .setLoginItem(let enabled):
        model.setLaunchAtLogin(enabled)
        let error = model.errorMessage == AppModel.loginItemChangeError
          ? AppModel.loginItemChangeError
          : nil
        settingsProcessCoordinator.sendLoginItemStatus(model.loginItemStatus, errorMessage: error)
      case .refreshLoginItemStatus:
        model.refreshLoginItemStatus()
        settingsProcessCoordinator.sendLoginItemStatus(model.loginItemStatus)
      case .openLoginItems:
        model.openLoginItems()
      case .checkForUpdates:
        guard navigation.canShowReleaseControls(model: model) else { return }
        checkForUpdates()
      case .setAutomaticUpdateChecks(let enabled):
        updater.automaticallyChecksForUpdates = enabled
        let current = updater.automaticallyChecksForUpdates
        navigation.releaseUpdates.applyAutomaticChecksFromHost(current)
        settingsProcessCoordinator.sendAutomaticUpdateChecks(current)
      case .settingsClosed:
        model.settingsDidClose()
        idleTermination?.scheduleEvaluation()
      case .quitApp:
        quitApplication()
      }
    }
    settingsProcessCoordinator.onTerminated = { [weak self] in
      guard let self else { return }
      model.reloadPersistedConfigFromHelper()
      model.reloadPersistedPoliciesFromHelper()
      model.reloadPersistedPreferencesFromHelper()
      navigation.menuBar.reloadFromPreferences()
      if model.isContextualChooserSettingsSessionActive
        || model.configurationRecovery == .recoveredCorruption
      {
        model.settingsDidClose()
      }
      idleTermination?.scheduleEvaluation()
    }
  }

  deinit {
    for observer in idleWindowObservers {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  public func application(_ application: NSApplication, open urls: [URL]) {
    idleTermination?.noteActivity()
    if !urls.isEmpty { receivedLaunchContent = true }
    let context = SystemRoutingContext.capture()
    for url in urls {
      if url.isFileURL { model.accept(nativeFileURL: url, context: context) }
      else { model.accept(url: url, context: context) }
    }
  }

  public func application(_ application: NSApplication, continue activity: NSUserActivity,
    restorationHandler: @escaping ([NSUserActivityRestoring]) -> Void) -> Bool {
    idleTermination?.noteActivity()
    guard activity.activityType == NSUserActivityTypeBrowsingWeb, let url = activity.webpageURL,
      let invocation = try? RouteInvocation(url: url), invocation.route.kind == .web else { return false }
    receivedLaunchContent = true
    model.accept(invocation, context: RoutingContext())
    restorationHandler([])
    return true
  }

  public func applicationDidFinishLaunching(_ notification: Notification) {
    let interactive = Self.isInteractiveLaunch(
      launchEventProvider(),
      defaultLaunch: notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool
    )
    #if !PICKVIA_E2E_AUTOMATION
      if interactive
        && !receivedLaunchContent
        && !model.hasActiveRoutingWork
        && !navigation.isRoutingPickerPresented
        && applicationInstaller.installIfNeeded()
      {
        quitApplication()
        return
      }
    #endif
    if startsStatusBar {
      statusBarController.start()
    }
    launchScheduler.schedule { [weak self] in
      guard let self else { return }
      #if PICKVIA_E2E_AUTOMATION
        if let driver = Self.settingsE2EDriverName() {
          settingsProcessCoordinator.launchE2EDriver(driver)
          return
        }
        if ProcessInfo.processInfo.environment["PICKVIA_E2E_OPEN_CLIPBOARD"] == "1" { openClipboardLinks() }
        return
      #else
        if model.configurationRecovery != .none {
          model.ensureStartupDiscoveryCompleted()
          if model.hasActiveRoutingWork || navigation.isRoutingPickerPresented {
            pendingConfigurationRecoveryPresentation = true
            observePendingConfigurationRecovery()
          } else {
            presentConfigurationRecoverySettings()
          }
        } else if interactive && !receivedLaunchContent {
          model.ensureStartupDiscoveryCompleted()
          if model.isOnboardingComplete {
            _ = settingsNavigationAction.open(.general)
          } else {
            settingsProcessCoordinator.openWelcome()
          }
        }
        if startsIdleTermination {
          self.startIdleTerminationMonitoring()
        }
        if (!interactive || receivedLaunchContent) && hasActiveRoutingOrChooser {
          pendingUpdaterStart = true
          observePendingRoutingDeferrals()
        } else {
          updater.startIfNeeded()
        }
      #endif
    }
  }

  public func applicationWillTerminate(_ notification: Notification) {
    statusBarController.stop()
    settingsProcessCoordinator.terminateIfRunning()
  }

  private func presentConfigurationRecoverySettings() {
    pendingConfigurationRecoveryPresentation = false
    guard model.configurationRecovery != .none else {
      #if !PICKVIA_E2E_AUTOMATION
        idleTermination?.scheduleEvaluation()
      #endif
      return
    }
    navigation.destination = .browsers
    openSettings()
    #if !PICKVIA_E2E_AUTOMATION
      idleTermination?.scheduleEvaluation()
    #endif
  }

  private func observePendingConfigurationRecovery() {
    guard pendingConfigurationRecoveryPresentation else { return }
    withObservationTracking {
      _ = model.hasActiveRoutingWork
      _ = navigation.isRoutingPickerPresented
      _ = model.configurationRecovery
      _ = model.isContextualChooserSettingsSessionActive
      _ = settingsProcessCoordinator.isRunning
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in
        self?.evaluatePendingConfigurationRecovery()
      }
    }
  }

  private func evaluatePendingConfigurationRecovery() {
    guard pendingConfigurationRecoveryPresentation else { return }
    if model.configurationRecovery == .none
      || model.isContextualChooserSettingsSessionActive
      || settingsProcessCoordinator.isRunning
    {
      pendingConfigurationRecoveryPresentation = false
      #if !PICKVIA_E2E_AUTOMATION
        idleTermination?.scheduleEvaluation()
      #endif
      return
    }
    if !model.hasActiveRoutingWork && !navigation.isRoutingPickerPresented {
      presentConfigurationRecoverySettings()
      return
    }
    observePendingConfigurationRecovery()
  }

  private var hasActiveRoutingOrChooser: Bool {
    model.hasActiveRoutingWork || navigation.isRoutingPickerPresented
  }

  private func observePendingRoutingDeferrals() {
    guard !isObservingRoutingDeferrals,
      pendingUpdaterStart || pendingUpdateRelaunchHandler != nil
    else {
      return
    }
    isObservingRoutingDeferrals = true
    withObservationTracking {
      _ = model.hasActiveRoutingWork
      _ = navigation.isRoutingPickerPresented
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in
        self?.evaluatePendingRoutingDeferrals()
      }
    }
  }

  private func evaluatePendingRoutingDeferrals() {
    isObservingRoutingDeferrals = false
    guard pendingUpdaterStart || pendingUpdateRelaunchHandler != nil else { return }
    guard !hasActiveRoutingOrChooser else {
      observePendingRoutingDeferrals()
      return
    }
    if pendingUpdaterStart {
      pendingUpdaterStart = false
      updater.startIfNeeded()
    }
    if let handler = pendingUpdateRelaunchHandler {
      pendingUpdateRelaunchHandler = nil
      handler()
    }
    #if !PICKVIA_E2E_AUTOMATION
      idleTermination?.scheduleEvaluation()
    #endif
  }

  package static func isInteractiveLaunch(_ event: NSAppleEventDescriptor?, defaultLaunch: Bool?) -> Bool {
    guard defaultLaunch != false, event?.eventClass == AEEventClass(kCoreEventClass),
      event?.eventID == AEEventID(kAEOpenApplication) else { return false }
    let reason = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
    return reason == nil || reason == 0
  }

  package func openClipboardLinks() {
    idleTermination?.noteActivity()
    let pasteboard: NSPasteboard
    #if PICKVIA_E2E_AUTOMATION
      guard let root = ProcessInfo.processInfo.environment["PICKVIA_E2E_SUPPORT_DIR"] else { return }
      pasteboard = NSPasteboard(name: .init("dev.bozhenpeng.PickVia.E2E." + URL(filePath: root).lastPathComponent))
    #else
      pasteboard = .general
    #endif
    if openSelectedLinks(from: pasteboard, context: RoutingContext()) { return }
    let alert = NSAlert()
    alert.messageText = L10n.tr("No supported link in the clipboard")
    alert.informativeText = L10n.tr("Copy a link, or copy one link per line, then try again.")
    alert.runModal()
  }

  @discardableResult
  package func openSelectedLinks(from pasteboard: NSPasteboard, context: RoutingContext) -> Bool {
    guard let links = LinkPasteboard.invocations(in: pasteboard) else { return false }
    for link in links { model.accept(link, context: context) }
    return true
  }

  #if PICKVIA_E2E_AUTOMATION
    static func settingsE2EDriverName() -> String? {
      let env = ProcessInfo.processInfo.environment
      if env["PICKVIA_E2E_SETUP_FIXTURE"] == "1" { return "onboarding" }
      guard let control = E2EControl.load(environment: env) else { return nil }
      return settingsE2EDriverName(directory: control.applicationSupportDirectory)
    }

    package static func settingsE2EDriverName(directory: URL) -> String? {
      func hasMarker(_ name: String) -> Bool {
        let url = directory.appending(path: name)
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        return values?.isRegularFile == true && values?.isSymbolicLink == false && values?.fileSize == 0
      }
      if hasMarker("run-core-settings") { return "core-settings" }
      if hasMarker("run-browser-target-editing") { return "browser-target-editing" }
      if hasMarker("run-safari-profiles") { return "safari-profiles" }
      return nil
    }

    func continueHandoffFixture() {
      let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
      activity.webpageURL = URL(string: "https://handoff.fixture.invalid/page?q=a%2Bb&tag=x&tag=y#exact")!
      _ = application(.shared, continue: activity, restorationHandler: { _ in })
    }
  #endif

  public func applicationWillBecomeActive(_ notification: Notification) { windowSpaceCoordinator.prepareVisibleWindowsForActivation() }
  public func applicationDidBecomeActive(_ notification: Notification) {
    model.refreshDefaultStatus()
    model.recheckBlockedPermissionsOnActivation()
  }
  public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    model.ensureStartupDiscoveryCompleted()
    model.refreshLoginItemStatus()
    return settingsNavigationAction.open(.general)
  }
  public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

  #if !PICKVIA_E2E_AUTOMATION
    package var isIdleForTermination: Bool {
      let menuBarHidden = !navigation.menuBar.showsMenuBarItem
      let hasNormalWindow = NSApp.windows.contains {
        $0.isVisible && !($0 is NSPanel) && $0.level == .normal
      }
      return menuBarHidden
        && !settingsProcessCoordinator.isRunning
        && !updater.isSessionInProgress
        && pendingUpdateRelaunchHandler == nil
        && !pendingConfigurationRecoveryPresentation
        && !navigation.isRoutingPickerPresented
        && model.permissionGuide.session == nil
        && !model.isRescanningBrowsers
        && !model.isRescanningMail
        && !model.hasActiveRoutingWork
        && model.hasCompletedStartupDiscovery
        && !hasNormalWindow
    }

    private func startIdleTerminationMonitoring() {
      guard idleTermination == nil, let routeLauncher else { return }
      model.onRoutingActivity = { [weak self] in
        self?.idleTermination?.noteActivity()
      }
      let coordinator = IdleTerminationCoordinator(
        idleDelay: .seconds(20),
        isIdleNow: { [weak self] in
          self?.isIdleForTermination ?? false
        },
        hasBackgroundSessions: { [routeLauncher] in
          await routeLauncher.hasActiveDuckDuckGoManagedSessions()
        }
      )
      self.idleTermination = coordinator
      let center = NotificationCenter.default
      let closeObserver = center.addObserver(
        forName: NSWindow.willCloseNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        Task { @MainActor [weak self] in
          self?.idleTermination?.scheduleEvaluation()
        }
      }
      let keyObserver = center.addObserver(
        forName: NSWindow.didBecomeKeyNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        Task { @MainActor [weak self] in
          self?.idleTermination?.scheduleEvaluation()
        }
      }
      idleWindowObservers = [closeObserver, keyObserver]
      observeIdleTerminationState()
      coordinator.scheduleEvaluation()
    }

    private func observeIdleTerminationState() {
      withObservationTracking {
        _ = navigation.menuBar.showsMenuBarItem
        _ = settingsProcessCoordinator.isRunning
        _ = navigation.isRoutingPickerPresented
        _ = model.permissionGuide.session
        _ = model.hasCompletedStartupDiscovery
        _ = model.isRescanningBrowsers
        _ = model.isRescanningMail
        _ = model.hasActiveRoutingWork
      } onChange: { [weak self] in
        Task { @MainActor [weak self] in
          self?.observeIdleTerminationState()
          self?.idleTermination?.scheduleEvaluation()
        }
      }
    }
  #endif
}
extension AppModel {
  static func production(
    navigation: SettingsNavigation,
    openSettings: @escaping @MainActor () -> Void,
    isInternalApplication: @escaping @MainActor (NSRunningApplication) -> Bool = { _ in false }
  ) -> (
    model: AppModel, routeLauncher: RouteLauncher?
  ) {
    #if PICKVIA_E2E_AUTOMATION
      guard E2EAutomationMarker.isPresent(in: .main),
        let control = E2EApplicationEnvironment.validatedControl(environment: ProcessInfo.processInfo.environment,
          onFailure: { E2EControlFailure.terminateProcess() }) else { preconditionFailure("Invalid E2E environment") }
      let directory = control.applicationSupportDirectory
      let policyStore = ProcessInfo.processInfo.environment["PICKVIA_E2E_MANUAL_UI"] == "1"
        ? RoutingPolicyStore(directory: directory) : nil
      let fixtures = ProcessInfo.processInfo.environment["PICKVIA_E2E_POLICY_FIXTURES"] == "1"
        ? E2EPolicyFixtures(control: control) : nil
      if ProcessInfo.processInfo.environment["PICKVIA_E2E_POLICY_FIXTURES"] == "1" && (fixtures == nil || policyStore == nil) {
        E2EControlFailure.terminateProcess()
      }
    #else
      let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "PickVia", directoryHint: .isDirectory)
      let policyStore: RoutingPolicyStore? = RoutingPolicyStore(directory: directory)
    #endif
    #if PICKVIA_E2E_AUTOMATION
      let settingsDriver = AppDelegate.settingsE2EDriverName(directory: directory)
      let setupFixture = ProcessInfo.processInfo.environment["PICKVIA_E2E_SETUP_FIXTURE"] == "1"
      let runsSettingsHelperDriver = setupFixture || settingsDriver != nil
      let grant: E2EValidatedProfileGrant?
      do { grant = try E2EProfileGrantInstaller.installIfPresent(control: control, descriptors: BrowserDescriptor.supported) }
      catch { E2EControlFailure.terminateProcess(); preconditionFailure("Invalid E2E profile grant") }
      if setupFixture && fixtures == nil { E2EControlFailure.terminateProcess() }
      let preferences = AppComposition.makePreferences(onboardingDirectory: setupFixture ? directory : nil)
      if fixtures != nil && !setupFixture {
        preferences.set(Onboarding.completedStep, forKey: PreferenceKey.onboardingStep)
        preferences.set(Onboarding.currentVersion, forKey: PreferenceKey.onboardingVersion)
      }
      let fileCatalog = fixtures?.fileCatalog ?? FileCatalog(lookup: { _ in [] }, lookupType: { _ in [] },
        applicationURL: { _ in nil }, allowedPaths: [], allowsInput: { _ in false })
    #else
      let preferences = AppComposition.makePreferences()
      let fileCatalog = FileCatalog()
    #endif
    navigation.menuBar.configure(preferences: preferences)
    let settings = RoutingPolicySettings(store: policyStore, fileCatalog: fileCatalog)
    let clipboard: any ClipboardWriting
    #if PICKVIA_E2E_AUTOMATION
      let coreChooser = runsSettingsHelperDriver ? nil : E2ECoreChooser(directory: directory)
      clipboard = coreChooser.map { SystemClipboardWriter(pasteboard: $0.pasteboard) } ?? SystemClipboardWriter()
    #else
      clipboard = SystemClipboardWriter()
    #endif
    let activity = ChooserPresentationActivity()
    let permissionGuide = PermissionGuidePanelController(
      usesLiquidGlassProvider: { preferences.bool(forKey: PreferenceKey.usesLiquidGlass) ?? true },
      reducesMotionProvider: { preferences.bool(forKey: PreferenceKey.reducesPickerMotion) ?? false }
    )
    activity.permissionGuide = permissionGuide
    let onReturnFromPermissionGuide = AppComposition.makePermissionGuideReturnHandler(
      activity: activity,
      navigation: navigation,
      openSettings: openSettings
    )
    let ordinary = ChooserPanelController(
      showsURLProvider: { preferences.bool(forKey: PreferenceKey.showsURLInChooser) ?? true },
      densityProvider: { ChooserDensity.fromPersistedValue(preferences.integer(forKey: PreferenceKey.chooserDensity)) },
      assignedKeysProvider: { settings.policies.pickerKeys?.assignments(for: $0) ?? [:] },
      targetStylesProvider: { settings.policies.pickerStyles ?? [:] },
      usesLiquidGlassProvider: { preferences.bool(forKey: PreferenceKey.usesLiquidGlass) ?? true },
      reduceMotionProvider: { preferences.bool(forKey: PreferenceKey.reducesPickerMotion) ?? false },
      clipboard: clipboard,
      openSettings: AppComposition.makeChooserSettingsHandler(navigation: navigation, openSettings: openSettings,
        chooserSettingsDidOpen: { [weak activity] kind in activity?.model?.chooserSettingsDidOpen(for: kind) }),
      onPresentationChange: { [weak navigation] shown in
        navigation?.isRoutingPickerPresented = shown
      },
      isInternalApplication: isInternalApplication)
    activity.chooser = ordinary
    let catalog: any BrowserDiscovering
    let mail: any MailDiscovering
    let launcher: any RouteLaunching
    let defaults: any DefaultHandlerServicing
    let login: any LoginItemServicing
    let chooser: any ChooserPresenting
    #if PICKVIA_E2E_AUTOMATION
      catalog = fixtures.map { $0 as any BrowserDiscovering } ?? E2EApplicationEnvironment.browserCatalog(control: control,
        profileRootOverrides: grant.map { [$0.descriptor.bundleIdentifier: $0.root] } ?? [:])
      let blocksPrivate = control.simulatesBlockedChromiumPrivate(in: ProcessInfo.processInfo.environment)
      let browserLauncher = BrowserLauncher(provenanceContext: E2EApplicationEnvironment.launchProvenanceContext(control: control),
        provenanceSink: E2ELaunchProvenanceWriter(fifo: control.provenanceFIFO),
        duckDuckGoStateDirectory: directory.appending(path: "DuckDuckGo", directoryHint: .isDirectory),
        fixturePrivateBrowsingBlockedFor: blocksPrivate ? control.expectedBundleIdentifier : nil,
        processRunner: blocksPrivate ? E2EPrivateBrowserProcessGuard(control: control) : SystemProcessRunner())
      launcher = fixtures.map { $0 as any RouteLaunching } ?? RouteLauncher(browserLauncher: browserLauncher,
        mailLauncher: MailLauncher(pickViaBundleIdentifier: Bundle.main.bundleIdentifier!), fileLauncher: FileLauncher(catalog: fileCatalog))
      mail = fixtures.map { $0 as any MailDiscovering } ?? MailCatalog(pickViaBundleIdentifier: Bundle.main.bundleIdentifier!)
      let simulatedDefaults = E2EPolicySystemSettings(onboardingDirectory: setupFixture ? directory : nil)
      defaults = simulatedDefaults
      login = simulatedDefaults
      chooser = AppComposition.makeChooser(ordinary: ordinary, e2eControl: control, profileGrant: grant, statusWriter: E2EStatusWriter())
    #else
      catalog = BrowserCatalog()
      mail = MailCatalog(pickViaBundleIdentifier: Bundle.main.bundleIdentifier!)
      launcher = RouteLauncher(browserLauncher: BrowserLauncher(),
        mailLauncher: MailLauncher(pickViaBundleIdentifier: Bundle.main.bundleIdentifier!), fileLauncher: FileLauncher(catalog: fileCatalog))
      defaults = MacOSDefaultHandlerService()
      login = MacOSLoginItemService()
      chooser = ordinary
    #endif
    let model = AppComposition.makeModel(configStore: JSONConfigStore(directory: directory), browserCatalog: catalog, mailCatalog: mail,
      preferences: preferences, defaultBrowser: defaults, loginItem: login, chooser: chooser, launcher: launcher,
      routingPolicySettings: settings, routingPolicyEnabled: policyStore != nil,
      permissionGuidePresenter: permissionGuide,
      onReturnFromPermissionGuide: onReturnFromPermissionGuide)
    activity.model = model
    #if PICKVIA_E2E_AUTOMATION
      if !runsSettingsHelperDriver {
        model.loadForFastLaunch()
      }
    #else
      model.loadForFastLaunch()
    #endif
    #if !PICKVIA_E2E_AUTOMATION
      model.startAutoRescanSchedule()
    #endif
    activity.observeAppearanceChanges()
    #if PICKVIA_E2E_AUTOMATION
      if let coreChooser {
        Task {
          await coreChooser.run(ordinary, settings: settings,
            settingsAction: .init(model: model, navigation: navigation, openSettings: openSettings))
        }
      }
      if !runsSettingsHelperDriver,
        let firefoxChooser = E2EFirefoxChooser(control: control, environment: ProcessInfo.processInfo.environment)
      {
        Task {
          await firefoxChooser.run(ordinary, requestSettled: { ordinary.requestIDForFixture != $0 })
        }
      }
    #endif
    return (model, launcher as? RouteLauncher)
  }
}

@MainActor
package final class ChooserPresentationActivity {
  package weak var chooser: ChooserPanelController?
  package weak var permissionGuide: PermissionGuidePanelController?
  package weak var model: AppModel?

  package init() {}

  package func observeAppearanceChanges() {
    guard let model else { return }
    withObservationTracking {
      _ = model.usesLiquidGlass
      _ = model.reducesPickerMotion
    } onChange: { [weak self] in
      // Observation fires before the setter finishes persisting the new choice.
      Task { @MainActor [weak self] in
        self?.observeAppearanceChanges()
        self?.chooser?.refreshAppearance()
        self?.permissionGuide?.refreshAppearance()
      }
    }
  }
}
@MainActor
package enum AppComposition {
  package static func makePreferences(onboardingDirectory: URL? = nil) -> any PreferencesStoring {
    #if PICKVIA_E2E_AUTOMATION
      E2EEphemeralPreferences(onboardingDirectory: onboardingDirectory)
    #else
      UserDefaultsPreferences()
    #endif
  }

  #if PICKVIA_E2E_AUTOMATION
    package static func makeChooser(
      ordinary: any ChooserPresenting,
      e2eControl: E2EControl,
      profileGrant: E2EValidatedProfileGrant? = nil,
      statusWriter: any E2EStatusWriting,
      environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> any ChooserPresenting {
      // Manual Computer Use runs retain E2E storage isolation but exercise the real chooser.
      if environment["PICKVIA_E2E_MANUAL_UI"] == "1" {
        return ordinary
      }
      return E2EChooserPresenter(
        base: ordinary,
        control: e2eControl,
        profileGrant: profileGrant,
        statusWriter: statusWriter,
        expectsPrivateBrowsingBlock: e2eControl.simulatesBlockedChromiumPrivate(in: environment)
      )
    }
  #endif

  package static func makeModel(
    configStore: any ConfigStoring, browserCatalog: any BrowserDiscovering, mailCatalog: any MailDiscovering,
    preferences: any PreferencesStoring, defaultBrowser: any DefaultHandlerServicing, loginItem: any LoginItemServicing,
    chooser: any ChooserPresenting, launcher: any RouteLaunching,
    routingPolicySettings: RoutingPolicySettings = RoutingPolicySettings(), routingPolicyEnabled: Bool = true,
    safariProfilePreferences: SafariProfilePreferences = SafariProfilePreferences(),
    safariProfileRouter: (any SafariProfileRouting)? = nil,
    permissionGuidePresenter: any PermissionGuidePresenting = NoopPermissionGuidePresenter(),
    onReturnFromPermissionGuide: @escaping @MainActor () -> Void = {}
  ) -> AppModel {
    let provider = MutableTargetSnapshot(webmailDestinations: routingPolicySettings.policies.webmailDestinations ?? [],
      allowsWebmail: routingPolicyEnabled)
    let coordinator = RoutingCoordinator(targetProvider: provider, chooser: chooser, launcher: launcher,
      policyForKind: { routingPolicyEnabled ? routingPolicySettings.policies[$0] : RoutingPolicy() },
      fileRouting: { routingPolicySettings.fileRouting(for: $0, allowingFiles: routingPolicyEnabled) },
      acceptsFile: { routingPolicyEnabled && routingPolicySettings.fileCatalog.acceptsInput($0) })
    return AppModel(configStore: configStore, browserCatalog: browserCatalog, mailCatalog: mailCatalog,
      preferences: preferences, defaultBrowser: defaultBrowser, loginItem: loginItem,
      routing: coordinator,
      targetSnapshot: provider,
      routingPolicySettings: routingPolicySettings,
      safariProfilePreferences: safariProfilePreferences,
      safariProfileRouter: safariProfileRouter ?? SafariProfileRouter.shared,
      permissionGuidePresenter: permissionGuidePresenter,
      onReturnFromPermissionGuide: onReturnFromPermissionGuide)
  }
  package static func makeChooserSettingsHandler(
    navigation: SettingsNavigation,
    openSettings: @escaping @MainActor () -> Void,
    chooserSettingsDidOpen: @escaping @MainActor (RouteKind) -> Void = { _ in }
  ) -> @MainActor (RouteKind) -> Void {
    { kind in
      chooserSettingsDidOpen(kind)
      switch kind {
      case .web:
        navigation.destination = .browsers
      case .mail:
        navigation.destination = .mail
      case .file:
        navigation.destination = .files
      }
      openSettings()
    }
  }
  package static func makePermissionGuideReturnHandler(
    activity: ChooserPresentationActivity,
    navigation: SettingsNavigation,
    openSettings: @escaping @MainActor () -> Void,
    focusWelcome: @escaping @MainActor () -> Void = {
      NSApp.activate(ignoringOtherApps: true)
      if let welcomeWindow = NSApp.windows.first(where: {
        $0.identifier?.rawValue == "welcome" && $0.isVisible
      }) {
        welcomeWindow.makeKeyAndOrderFront(nil)
      }
    }
  ) -> @MainActor () -> Void {
    { [activity] in
      if activity.model?.isOnboardingComplete == true {
        navigation.destination = .browsers
        openSettings()
      } else {
        focusWelcome()
      }
    }
  }
}

#if PICKVIA_E2E_AUTOMATION
  package enum E2EAutomationMarker {
    package static let value = "PICKVIA_E2E_AUTOMATION_ENABLED"

    package static func isPresent(in bundle: Bundle) -> Bool {
      bundle.object(forInfoDictionaryKey: "PickViaE2EAutomationMarker") as? String == value
    }
  }

  package enum E2EApplicationEnvironment {
    package static func validatedControl(
      environment: [String: String],
      onFailure: () -> Void
    ) -> E2EControl? {
      guard let control = E2EControl.load(environment: environment) else {
        onFailure()
        return nil
      }
      return control
    }

    package static func launchProvenanceContext(
      control: E2EControl
    ) -> BrowserLaunchProvenanceContext {
      BrowserLaunchProvenanceContext(
        sessionNonce: control.sessionNonce,
        requestNonce: control.requestNonce,
        targetID: control.targetID,
        expectedBundleIdentifier: control.expectedBundleIdentifier,
        mode: control.expectedMode
      )
    }

    package static func browserCatalog(
      control: E2EControl,
      descriptors: [BrowserDescriptor] = BrowserDescriptor.supported,
      applicationLocator: any ApplicationLocating = WorkspaceApplicationLocator(),
      fileSystem: any FileSystem = FoundationFileSystem(),
      profileRootOverrides: [String: URL] = [:],
      duckDuckGoCompatibilityChecker: any DuckDuckGoBuildCompatibilityChecking =
        DuckDuckGoBuildCompatibilityChecker()
    ) -> BrowserCatalog {
      BrowserCatalog(
        descriptors: descriptors,
        applicationLocator: applicationLocator,
        fileSystem: fileSystem,
        profileRootOverrides: profileRootOverrides,
        duckDuckGoCompatibilityChecker: duckDuckGoCompatibilityChecker,
        preservesGrantedChromiumProfileRootPath: true,
        homeDirectory: control.applicationSupportDirectory
      )
    }
  }

  @MainActor
  package final class E2EEphemeralPreferences: PreferencesStoring {
    private var booleans: [String: Bool] = [:]
    private var integers: [String: Int] = [:]
    private var stringArrays: [String: [String]] = [:]
    private let onboardingFile: URL?

    package init(onboardingDirectory: URL? = nil) {
      let file = onboardingDirectory?.appending(path: "onboarding-preferences.json")
      onboardingFile = file
      if let file,
        let data = try? Data(contentsOf: file),
        let saved = try? JSONDecoder().decode([String: Int].self, from: data)
      {
        for key in [PreferenceKey.onboardingStep, PreferenceKey.onboardingVersion] {
          integers[key] = saved[key]
        }
      }
    }

    package func bool(forKey key: String) -> Bool? { booleans[key] }
    package func integer(forKey key: String) -> Int? { integers[key] }
    package func stringArray(forKey key: String) -> [String]? { stringArrays[key] }
    package func set(_ value: Bool, forKey key: String) { booleans[key] = value }
    package func set(_ value: [String]?, forKey key: String) { stringArrays[key] = value }
    package func set(_ value: Int, forKey key: String) {
      integers[key] = value
      guard let onboardingFile, key == PreferenceKey.onboardingStep || key == PreferenceKey.onboardingVersion else { return }
      let state = integers.filter { key, _ in key == PreferenceKey.onboardingStep || key == PreferenceKey.onboardingVersion }
      guard let bytes = try? JSONEncoder().encode(state) else { return }
      try? bytes.write(to: onboardingFile, options: .atomic)
    }
  }

  package enum E2EControlFailure {
    private static let diagnostic = "PickVia E2E configuration is invalid.\n"

    package static func terminateProcess(
      writeDiagnostic: (String) -> Void = { message in
        FileHandle.standardError.write(Data(message.utf8))
      },
      terminate: (Int32) -> Void = { status in Darwin.exit(status) }
    ) {
      writeDiagnostic(diagnostic)
      terminate(Int32(EX_CONFIG))
    }
  }
#endif
