import AppKit
import CoreServices
import Foundation
import Observation
import PickViaCore
import SwiftUI

@MainActor
protocol AppLaunchScheduling: AnyObject {
  func schedule(_ action: @escaping @MainActor @Sendable () -> Void)
}

@MainActor
final class MainRunLoopAppLaunchScheduler: AppLaunchScheduling {
  func schedule(_ action: @escaping @MainActor @Sendable () -> Void) { DispatchQueue.main.async(execute: action) }
}

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
  public let model: AppModel
  public let navigation: SettingsNavigation
  let settingsSceneOpener: SettingsSceneOpener
  private let windowSpaceCoordinator: any AppWindowSpaceCoordinating
  private let chooserPrewarmer: any ChooserPrewarming
  private let launchScheduler: any AppLaunchScheduling
  private let openSettings: @MainActor () -> Void
  private let showAbout: @MainActor () -> Void
  private var receivedLaunchContent = false

  var settingsNavigationAction: SettingsNavigationAction {
    .init(model: model, navigation: navigation, openSettings: openSettings)
  }
  var aboutAction: AboutAction { .init(model: model, navigation: navigation, showAboutPanel: showAbout) }

  public override convenience init() {
    let navigation = SettingsNavigation()
    let opener = SettingsSceneOpener()
    let open: @MainActor () -> Void = {
      NSApp.activate(ignoringOtherApps: true)
      navigation.menuBar.prepareForSettings(using: opener)
    }
    let production = AppModel.production(navigation: navigation, openSettings: open)
    self.init(model: production.model, navigation: navigation,
      settingsSceneOpener: opener, chooserPrewarmer: production.chooserPrewarmer, openSettings: open,
      showAbout: { navigation.destination = .about; open() })
    model.registerShortcutActions()
  }

  init(model: AppModel, navigation: SettingsNavigation = SettingsNavigation(),
    settingsSceneOpener: SettingsSceneOpener = SettingsSceneOpener(),
    windowSpaceCoordinator: any AppWindowSpaceCoordinating = AppWindowSpaceCoordinator(),
    chooserPrewarmer: any ChooserPrewarming = InactiveChooserPrewarmer.shared,
    launchScheduler: any AppLaunchScheduling = MainRunLoopAppLaunchScheduler(),
    openSettings: @escaping @MainActor () -> Void,
    showAbout: @escaping @MainActor () -> Void = { NSApp.orderFrontStandardAboutPanel(nil) }) {
    self.model = model
    self.navigation = navigation
    self.settingsSceneOpener = settingsSceneOpener
    self.windowSpaceCoordinator = windowSpaceCoordinator
    self.chooserPrewarmer = chooserPrewarmer
    self.launchScheduler = launchScheduler
    self.openSettings = openSettings
    self.showAbout = showAbout
    super.init()
  }

  public func application(_ application: NSApplication, open urls: [URL]) {
    if !urls.isEmpty { receivedLaunchContent = true }
    let context = SystemRoutingContext.capture()
    for url in urls {
      if url.isFileURL { model.accept(nativeFileURL: url, context: context) }
      else { model.accept(url: url, context: context) }
    }
  }

  public func application(_ application: NSApplication, continue activity: NSUserActivity,
    restorationHandler: @escaping ([NSUserActivityRestoring]) -> Void) -> Bool {
    guard activity.activityType == NSUserActivityTypeBrowsingWeb, let url = activity.webpageURL,
      let invocation = try? RouteInvocation(url: url), invocation.route.kind == .web else { return false }
    receivedLaunchContent = true
    model.accept(invocation, context: RoutingContext())
    restorationHandler([])
    return true
  }

  public func applicationDidFinishLaunching(_ notification: Notification) {
    let interactive = Self.isInteractiveLaunch(NSAppleEventManager.shared().currentAppleEvent,
      defaultLaunch: notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool)
    launchScheduler.schedule { [weak self] in
      guard let self else { return }
      chooserPrewarmer.prepare(applications: model.browsers, targets: model.targets)
      #if PICKVIA_E2E_AUTOMATION
        if ProcessInfo.processInfo.environment["PICKVIA_E2E_OPEN_CLIPBOARD"] == "1" { openClipboardLinks() }
        return
      #else
        if model.configurationRecovery != .none { navigation.destination = .browsers; openSettings(); return }
        if interactive && !receivedLaunchContent {
          if model.isOnboardingComplete { _ = settingsNavigationAction.open(.general) }

        }
      #endif
    }
  }

  static func isInteractiveLaunch(_ event: NSAppleEventDescriptor?, defaultLaunch: Bool?) -> Bool {
    guard defaultLaunch != false, event?.eventClass == AEEventClass(kCoreEventClass),
      event?.eventID == AEEventID(kAEOpenApplication) else { return false }
    let reason = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
    return reason == nil || reason == 0
  }

  func openClipboardLinks() {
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
  func openSelectedLinks(from pasteboard: NSPasteboard, context: RoutingContext) -> Bool {
    guard let links = LinkPasteboard.invocations(in: pasteboard) else { return false }
    for link in links { model.accept(link, context: context) }
    return true
  }

  #if PICKVIA_E2E_AUTOMATION
    func continueHandoffFixture() {
      let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
      activity.webpageURL = URL(string: "https://handoff.fixture.invalid/page?q=a%2Bb&tag=x&tag=y#exact")
      _ = application(.shared, continue: activity, restorationHandler: { _ in })
    }
  #endif

  public func applicationWillBecomeActive(_ notification: Notification) { windowSpaceCoordinator.prepareVisibleWindowsForActivation() }
  public func applicationDidBecomeActive(_ notification: Notification) {
    model.refreshDefaultStatus()
    model.recheckBlockedPermissionsOnActivation()
  }
  public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    model.refreshLoginItemStatus()
    return settingsNavigationAction.open(.general)
  }
  public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
@MainActor
private final class InactiveChooserPrewarmer: ChooserPrewarming {
  static let shared = InactiveChooserPrewarmer()

  func prepare(applications: [RoutedApplication], targets: [RouteTarget]) {}
}

extension AppModel {
  static func production(navigation: SettingsNavigation, openSettings: @escaping @MainActor () -> Void) -> (
    model: AppModel, chooserPrewarmer: any ChooserPrewarming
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
      let grant: E2EValidatedProfileGrant?
      do { grant = try E2EProfileGrantInstaller.installIfPresent(control: control, descriptors: BrowserDescriptor.supported) }
      catch { E2EControlFailure.terminateProcess(); preconditionFailure("Invalid E2E profile grant") }
      let setupFixture = ProcessInfo.processInfo.environment["PICKVIA_E2E_SETUP_FIXTURE"] == "1"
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
      let coreChooser = E2ECoreChooser(directory: directory)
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
      })
    activity.chooser = ordinary
    let catalog: any BrowserDiscovering
    let mail: any MailDiscovering
    let launcher: any RouteLaunching
    let defaults: any DefaultHandlerServicing
    let login: any LoginItemServicing
    let chooser: any ChooserPresenting
    #if PICKVIA_E2E_AUTOMATION
      let copy: E2EChromiumCopy?
      if let path = ProcessInfo.processInfo.environment[E2EChromiumCopy.environmentKey] {
        guard policyStore == nil, let found = E2EChromiumCopy(path: path, control: control, profileIdentifier: grant?.profileIdentifier)
        else { E2EControlFailure.terminateProcess(); preconditionFailure("Invalid E2E browser copy") }
        copy = found
      } else { copy = nil }
      let browserTargetEditing = E2EBrowserTargetEditing(directory: directory, control: control)
      let safariProfilesFixture = E2ESafariProfiles(directory: directory, control: control)
      if let browserTargetEditing {
        catalog = browserTargetEditing.fixture
      } else if let safariProfilesFixture {
        catalog = safariProfilesFixture.catalog
      } else {
        catalog = fixtures.map { $0 as any BrowserDiscovering } ?? E2EApplicationEnvironment.browserCatalog(control: control,
          applicationLocator: copy.map { $0 as any ApplicationLocating } ?? WorkspaceApplicationLocator(),
          profileRootOverrides: grant.map { [$0.descriptor.bundleIdentifier: $0.root] } ?? [:])
      }
      let blocksPrivate = control.simulatesBlockedChromiumPrivate(in: ProcessInfo.processInfo.environment)
      let browserLauncher = BrowserLauncher(provenanceContext: E2EApplicationEnvironment.launchProvenanceContext(control: control),
        provenanceSink: E2ELaunchProvenanceWriter(fifo: control.provenanceFIFO),
        duckDuckGoStateDirectory: directory.appending(path: "DuckDuckGo", directoryHint: .isDirectory),
        fixturePrivateBrowsingBlockedFor: blocksPrivate ? control.expectedBundleIdentifier : nil,
        processRunner: blocksPrivate ? E2EPrivateBrowserProcessGuard(control: control) : SystemProcessRunner(),
        trustedApplicationResolver: copy.map { $0 as any ApplicationLocating } ?? WorkspaceApplicationLocator())
      if let browserTargetEditing {
        launcher = browserTargetEditing.fixture
      } else if let safariProfilesFixture {
        launcher = RouteLauncher(browserLauncher: safariProfilesFixture.browserLauncher,
          mailLauncher: MailLauncher(pickViaBundleIdentifier: Bundle.main.bundleIdentifier!), fileLauncher: FileLauncher(catalog: fileCatalog))
      } else {
        launcher = fixtures.map { $0 as any RouteLaunching } ?? RouteLauncher(browserLauncher: browserLauncher,
          mailLauncher: MailLauncher(pickViaBundleIdentifier: Bundle.main.bundleIdentifier!), fileLauncher: FileLauncher(catalog: fileCatalog))
      }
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
    #if PICKVIA_E2E_AUTOMATION
      let model = AppComposition.makeModel(configStore: JSONConfigStore(directory: directory), browserCatalog: catalog, mailCatalog: mail,
        preferences: preferences, defaultBrowser: defaults, loginItem: login, chooser: chooser, launcher: launcher,
        routingPolicySettings: settings, routingPolicyEnabled: policyStore != nil,
        safariProfilePreferences: safariProfilesFixture?.preferences ?? SafariProfilePreferences(),
        safariProfileRouter: safariProfilesFixture?.router,
        permissionGuidePresenter: permissionGuide,
        onReturnFromPermissionGuide: onReturnFromPermissionGuide)
    #else
      let model = AppComposition.makeModel(configStore: JSONConfigStore(directory: directory), browserCatalog: catalog, mailCatalog: mail,
        preferences: preferences, defaultBrowser: defaults, loginItem: login, chooser: chooser, launcher: launcher,
        routingPolicySettings: settings, routingPolicyEnabled: policyStore != nil,
        permissionGuidePresenter: permissionGuide,
        onReturnFromPermissionGuide: onReturnFromPermissionGuide)
    #endif
    activity.model = model
    try? model.load()
    #if !PICKVIA_E2E_AUTOMATION
      model.startAutoRescanSchedule()
    #endif
    activity.observeAppearanceChanges()
    #if PICKVIA_E2E_AUTOMATION
      if setupFixture, let onboarding = E2ECoreOnboarding(directory: directory,
        action: .init(model: model, navigation: navigation, openSettings: openSettings), defaults: simulatedDefaults) {
        Task { await onboarding.run() }
      }
      if let coreChooser {
        Task {
          await coreChooser.run(ordinary, settings: settings,
            settingsAction: .init(model: model, navigation: navigation, openSettings: openSettings))
        }
      }
      if let firefoxChooser = E2EFirefoxChooser(control: control, environment: ProcessInfo.processInfo.environment) {
        Task {
          await firefoxChooser.run(ordinary, requestSettled: { ordinary.requestIDForFixture != $0 })
        }
      }
      if let browserTargetEditing {
        Task {
          await browserTargetEditing.run(model: model, picker: ordinary,
            settingsAction: .init(model: model, navigation: navigation, openSettings: openSettings))
        }
      }
      if let safariProfilesFixture {
        Task {
          await safariProfilesFixture.run(model: model, picker: ordinary,
            settingsAction: .init(model: model, navigation: navigation, openSettings: openSettings))
        }
      }
    #endif
    return (model, ordinary)
  }
}

@MainActor
final class ChooserPresentationActivity {
  weak var chooser: ChooserPanelController?
  weak var permissionGuide: PermissionGuidePanelController?
  weak var model: AppModel?

  func observeAppearanceChanges() {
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
enum AppComposition {
  static func makePreferences(onboardingDirectory: URL? = nil) -> any PreferencesStoring {
    #if PICKVIA_E2E_AUTOMATION
      E2EEphemeralPreferences(onboardingDirectory: onboardingDirectory)
    #else
      UserDefaultsPreferences()
    #endif
  }

  #if PICKVIA_E2E_AUTOMATION
    static func makeChooser(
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

  static func makeModel(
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
  static func makeChooserSettingsHandler(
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
  static func makePermissionGuideReturnHandler(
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
  enum E2EAutomationMarker {
    static let value = "PICKVIA_E2E_AUTOMATION_ENABLED"

    static func isPresent(in bundle: Bundle) -> Bool {
      bundle.object(forInfoDictionaryKey: "PickViaE2EAutomationMarker") as? String == value
    }
  }

  enum E2EApplicationEnvironment {
    static func validatedControl(
      environment: [String: String],
      onFailure: () -> Void
    ) -> E2EControl? {
      guard let control = E2EControl.load(environment: environment) else {
        onFailure()
        return nil
      }
      return control
    }

    static func launchProvenanceContext(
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

    static func browserCatalog(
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
  final class E2EEphemeralPreferences: PreferencesStoring {
    private var booleans: [String: Bool] = [:]
    private var integers: [String: Int] = [:]
    private let onboardingFile: URL?

    init(onboardingDirectory: URL? = nil) {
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

    func bool(forKey key: String) -> Bool? { booleans[key] }
    func integer(forKey key: String) -> Int? { integers[key] }
    func set(_ value: Bool, forKey key: String) { booleans[key] = value }
    func set(_ value: Int, forKey key: String) {
      integers[key] = value
      guard let onboardingFile, key == PreferenceKey.onboardingStep || key == PreferenceKey.onboardingVersion else { return }
      let state = integers.filter { key, _ in key == PreferenceKey.onboardingStep || key == PreferenceKey.onboardingVersion }
      guard let bytes = try? JSONEncoder().encode(state) else { return }
      try? bytes.write(to: onboardingFile, options: .atomic)
    }
  }

  enum E2EControlFailure {
    private static let diagnostic = "PickVia E2E configuration is invalid.\n"

    static func terminateProcess(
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
