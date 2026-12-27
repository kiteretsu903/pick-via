import AppKit
import Darwin
import Foundation
import Observation
import PickViaCore
import PickViaRuntime
import Security
import SwiftUI

private struct HelperCLIOptions {
  var isInteractiveIPC = false
  var loginItemStatus: LoginItemStatus = .off
  var openDestination: SettingsDestination?
  var contextualChooser = false
  var configurationRecovery: ConfigurationRecoveryState = .none
  var openWelcome = false
  var e2eDriverName: String?

  static func parse(arguments: [String] = CommandLine.arguments) -> HelperCLIOptions {
    var options = HelperCLIOptions()
    var index = 1
    while index < arguments.count {
      let arg = arguments[index]
      switch arg {
      case "--ipc-stdio":
        options.isInteractiveIPC = true
      case "--contextual-chooser":
        options.contextualChooser = true
      case "--recovery":
        if index + 1 < arguments.count {
          index += 1
          options.configurationRecovery =
            ConfigurationRecoveryState(rawValue: arguments[index]) ?? .none
        }
      case "--welcome":
        options.openWelcome = true
      case "--login-item-status":
        if index + 1 < arguments.count {
          index += 1
          options.loginItemStatus = LoginItemStatus(rawLoginStatus: arguments[index]) ?? .off
        }
      case "--open":
        if index + 1 < arguments.count {
          index += 1
          options.openDestination = SettingsDestination(rawValue: arguments[index])
        }
      case "--e2e-driver":
        if index + 1 < arguments.count {
          index += 1
          options.e2eDriverName = arguments[index]
        }
      default:
        break
      }
      index += 1
    }
    return options
  }
}

private final class NoopChooserPresenter: ChooserPresenting {
  func captureChooserAnchor() -> ChooserAnchor? { nil }
  func present(
    request: RoutingRequest,
    applications: [RoutedApplication],
    targets: [RouteTarget],
    error: LaunchFailure?,
    onSelection: @escaping (RouteTarget.ID) -> Void,
    onCancel: @escaping () -> Void
  ) {}
  func dismiss() {}
  func expectRoutedApplicationActivation(at applicationURL: URL) {}
}

private struct NoopRouteLauncher: RouteLaunching {
  func launch(
    url: URL,
    application: RoutedApplication,
    target: RouteTarget,
    discoveredChromiumProfile: RouteTarget?
  ) async throws {}
}

@MainActor
private final class IPCSyncLoginItemService: LoginItemServicing {
  var registrationStatus: LoginItemStatus
  private let sendSetEnabled: @MainActor (Bool) -> Void
  private let sendOpenLoginItems: @MainActor () -> Void

  init(
    initialStatus: LoginItemStatus,
    sendSetEnabled: @escaping @MainActor (Bool) -> Void,
    sendOpenLoginItems: @escaping @MainActor () -> Void
  ) {
    self.registrationStatus = initialStatus
    self.sendSetEnabled = sendSetEnabled
    self.sendOpenLoginItems = sendOpenLoginItems
  }

  var isEnabled: Bool {
    registrationStatus == .enabled || registrationStatus == .needsApproval
  }

  func setEnabled(_ enabled: Bool) throws {
    registrationStatus = enabled ? .enabled : .off
    sendSetEnabled(enabled)
  }

  func openLoginItems() {
    sendOpenLoginItems()
  }
}

private final class IPCStdinReader: @unchecked Sendable {
  private let handle = FileHandle.standardInput
  private let lock = NSLock()
  private var readBuffer = Data()
  private var finished = false

  init(
    onCommand: @escaping @MainActor @Sendable (SettingsHostCommand) -> Void,
    onEOF: @escaping @MainActor @Sendable () -> Void
  ) {
    handle.readabilityHandler = { [weak self] readable in
      let chunk = readable.availableData
      guard let self else { return }
      if chunk.isEmpty {
        readable.readabilityHandler = nil
        self.finish(onCommand: onCommand, onEOF: onEOF)
        return
      }
      self.consume(chunk: chunk, onCommand: onCommand)
    }
  }

  private func consume(
    chunk: Data,
    onCommand: @escaping @MainActor @Sendable (SettingsHostCommand) -> Void
  ) {
    let commands: [SettingsHostCommand] = lock.withLock {
      guard !finished else { return [] }
      readBuffer.append(chunk)
      return SettingsIPCLineCodec.drainJSONLines(from: &readBuffer, flushRemainder: false)
    }
    guard !commands.isEmpty else { return }
    DispatchQueue.main.async {
      MainActor.assumeIsolated {
        for command in commands {
          onCommand(command)
        }
      }
    }
  }

  private func finish(
    onCommand: @escaping @MainActor @Sendable (SettingsHostCommand) -> Void,
    onEOF: @escaping @MainActor @Sendable () -> Void
  ) {
    let commands: [SettingsHostCommand] = lock.withLock {
      guard !finished else { return [] }
      finished = true
      return SettingsIPCLineCodec.drainJSONLines(from: &readBuffer, flushRemainder: true)
    }
    DispatchQueue.main.async {
      MainActor.assumeIsolated {
        for command in commands {
          onCommand(command)
        }
        onEOF()
      }
    }
  }

  func stop() {
    handle.readabilityHandler = nil
  }
}

@MainActor
private final class SettingsHelperAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
  private let options: HelperCLIOptions
  private let windowSpaceCoordinator = AppWindowSpaceCoordinator()
  private let model: AppModel
  private let navigation: SettingsNavigation
  private let loginItemService: IPCSyncLoginItemService?
  private let permissionGuide: PermissionGuidePanelController
  private let isE2EMode: Bool

  private var settingsWindow: NSWindow?
  private var welcomeWindow: NSWindow?
  private var stdinReader: IPCStdinReader?
  // AppModel serializes folder changes with browser scans, so only one reply can be pending.
  private var folderReply: CheckedContinuation<Bool, Never>?
  private var e2eActivity: ChooserPresentationActivity?
  private var terminationWatcher: SettingsHelperTerminationWatcher!
  private var windowReactivator: SettingsWindowReactivator!

  #if PICKVIA_E2E_AUTOMATION
    private let e2ePicker: ChooserPanelController?
    private let e2eControl: E2EControl?
    private let e2eDefaults: E2EPolicySystemSettings?
    private let e2eSafariProfiles: E2ESafariProfiles?
  #endif

  override init() {
    _ = signal(SIGPIPE, SIG_IGN)
    let parsed = HelperCLIOptions.parse()
    self.options = parsed

    let navigation = SettingsNavigation()
    self.navigation = navigation

    let isInteractiveIPC = parsed.isInteractiveIPC
    let emitEvent: @MainActor (SettingsHelperEvent) -> Void = {
      Self.writeEvent($0, isInteractiveIPC: isInteractiveIPC)
    }

    var openSettingsRef: (@MainActor () -> Void)?
    var openWelcomeRef: (@MainActor () -> Void)?
    var dismissWelcomeRef: (@MainActor () -> Void)?

    navigation.openWelcome = { openWelcomeRef?() }
    navigation.dismissWelcome = { dismissWelcomeRef?() }
    navigation.releaseUpdates.onCheckForUpdates = { emitEvent(.checkForUpdates) }
    navigation.releaseUpdates.onSetAutomaticChecks = { enabled in
      emitEvent(.setAutomaticUpdateChecks(enabled))
    }

    let activity = ChooserPresentationActivity()
    self.e2eActivity = activity

    #if PICKVIA_E2E_AUTOMATION
      self.isE2EMode = parsed.e2eDriverName != nil
      guard E2EAutomationMarker.isPresent(in: .main),
        let control = E2EApplicationEnvironment.validatedControl(
          environment: ProcessInfo.processInfo.environment,
          onFailure: { E2EControlFailure.terminateProcess() })
      else {
        E2EControlFailure.terminateProcess()
        preconditionFailure("Invalid E2E environment")
      }
      let directory = control.applicationSupportDirectory
      let setupFixture = parsed.e2eDriverName == "onboarding"
        || ProcessInfo.processInfo.environment["PICKVIA_E2E_SETUP_FIXTURE"] == "1"
      let policyStore = ProcessInfo.processInfo.environment["PICKVIA_E2E_MANUAL_UI"] == "1"
        ? RoutingPolicyStore(directory: directory) : nil
      let fixtures = ProcessInfo.processInfo.environment["PICKVIA_E2E_POLICY_FIXTURES"] == "1"
        ? E2EPolicyFixtures(control: control) : nil
      if ProcessInfo.processInfo.environment["PICKVIA_E2E_POLICY_FIXTURES"] == "1"
        && (fixtures == nil || policyStore == nil)
      {
        E2EControlFailure.terminateProcess()
      }
      let grant: E2EValidatedProfileGrant?
      do {
        grant = try E2EProfileGrantInstaller.installIfPresent(
          control: control, descriptors: BrowserDescriptor.supported)
      } catch {
        E2EControlFailure.terminateProcess()
        preconditionFailure("Invalid E2E profile grant")
      }
      let preferences = AppComposition.makePreferences(
        onboardingDirectory: setupFixture ? directory : nil)
      if fixtures != nil && !setupFixture {
        preferences.set(Onboarding.completedStep, forKey: PreferenceKey.onboardingStep)
        preferences.set(Onboarding.currentVersion, forKey: PreferenceKey.onboardingVersion)
      }
      if isE2EMode {
        navigation.menuBar.configure(preferences: preferences)
      } else {
        navigation.menuBar.configure(preferences: preferences) { emitEvent(.preferencesChanged) }
      }
      let fileCatalog = fixtures?.fileCatalog ?? FileCatalog(
        lookup: { _ in [] }, lookupType: { _ in [] },
        applicationURL: { _ in nil }, allowedPaths: [], allowsInput: { _ in false })
      let policySettings = RoutingPolicySettings(store: policyStore, fileCatalog: fileCatalog)
      let clipboard = SystemClipboardWriter()
      let permissionGuide = PermissionGuidePanelController(
        usesLiquidGlassProvider: { preferences.bool(forKey: PreferenceKey.usesLiquidGlass) ?? true },
        reducesMotionProvider: { preferences.bool(forKey: PreferenceKey.reducesPickerMotion) ?? false }
      )
      self.permissionGuide = permissionGuide
      activity.permissionGuide = permissionGuide

      let openSettings: @MainActor () -> Void = { openSettingsRef?() }
      let onReturnFromPermissionGuide = AppComposition.makePermissionGuideReturnHandler(
        activity: activity,
        navigation: navigation,
        openSettings: openSettings,
        focusWelcome: { openWelcomeRef?() }
      )
      let chooser: any ChooserPresenting
      if isE2EMode {
        let picker = ChooserPanelController(
          showsURLProvider: { preferences.bool(forKey: PreferenceKey.showsURLInChooser) ?? true },
          densityProvider: {
            ChooserDensity.fromPersistedValue(preferences.integer(forKey: PreferenceKey.chooserDensity))
          },
          assignedKeysProvider: { policySettings.policies.pickerKeys?.assignments(for: $0) ?? [:] },
          targetStylesProvider: { policySettings.policies.pickerStyles ?? [:] },
          usesLiquidGlassProvider: { preferences.bool(forKey: PreferenceKey.usesLiquidGlass) ?? true },
          reduceMotionProvider: { preferences.bool(forKey: PreferenceKey.reducesPickerMotion) ?? false },
          clipboard: clipboard,
          openSettings: AppComposition.makeChooserSettingsHandler(
            navigation: navigation,
            openSettings: openSettings,
            chooserSettingsDidOpen: { [weak activity] kind in
              activity?.model?.chooserSettingsDidOpen(for: kind)
            }
          ),
          onPresentationChange: { [weak navigation] shown in
            navigation?.isRoutingPickerPresented = shown
          }
        )
        self.e2ePicker = picker
        activity.chooser = picker
        chooser = AppComposition.makeChooser(
          ordinary: picker,
          e2eControl: control,
          profileGrant: grant,
          statusWriter: E2EStatusWriter()
        )
      } else {
        self.e2ePicker = nil
        chooser = NoopChooserPresenter()
      }
      self.e2eControl = control

      let safariProfilesFixture = parsed.e2eDriverName == "safari-profiles"
        ? E2ESafariProfiles(directory: directory, control: control) : nil
      self.e2eSafariProfiles = safariProfilesFixture

      let catalog: any BrowserDiscovering
      if let safariProfilesFixture {
        catalog = safariProfilesFixture.catalog
      } else {
        catalog = fixtures.map { $0 as any BrowserDiscovering }
          ?? E2EApplicationEnvironment.browserCatalog(
            control: control,
            profileRootOverrides: grant.map { [$0.descriptor.bundleIdentifier: $0.root] } ?? [:]
          )
      }
      let launcher: any RouteLaunching
      if !isE2EMode {
        launcher = NoopRouteLauncher()
      } else if let safariProfilesFixture {
        launcher = RouteLauncher(
          browserLauncher: safariProfilesFixture.browserLauncher,
          mailLauncher: MailLauncher(pickViaBundleIdentifier: Bundle.main.bundleIdentifier!),
          fileLauncher: FileLauncher(catalog: fileCatalog)
        )
      } else if let fixtures {
        launcher = fixtures
      } else {
        let browserLauncher = BrowserLauncher(
          provenanceContext: E2EApplicationEnvironment.launchProvenanceContext(control: control),
          provenanceSink: E2ELaunchProvenanceWriter(fifo: control.provenanceFIFO),
          duckDuckGoStateDirectory: directory.appending(path: "DuckDuckGo", directoryHint: .isDirectory)
        )
        launcher = RouteLauncher(
          browserLauncher: browserLauncher,
          mailLauncher: MailLauncher(pickViaBundleIdentifier: Bundle.main.bundleIdentifier!),
          fileLauncher: FileLauncher(catalog: fileCatalog)
        )
      }
      let mail: any MailDiscovering = fixtures.map { $0 as any MailDiscovering }
        ?? MailCatalog(pickViaBundleIdentifier: Bundle.main.bundleIdentifier!)
      let simulatedDefaults = E2EPolicySystemSettings(
        onboardingDirectory: setupFixture ? directory : nil)
      self.e2eDefaults = simulatedDefaults
      let loginItem: any LoginItemServicing
      if isE2EMode {
        self.loginItemService = nil
        loginItem = simulatedDefaults
      } else {
        let ipcLoginItem = IPCSyncLoginItemService(
          initialStatus: parsed.loginItemStatus,
          sendSetEnabled: { enabled in emitEvent(.setLoginItem(enabled: enabled)) },
          sendOpenLoginItems: { emitEvent(.openLoginItems) }
        )
        self.loginItemService = ipcLoginItem
        loginItem = ipcLoginItem
      }
      let builtModel = AppComposition.makeModel(
        configStore: JSONConfigStore(directory: directory),
        browserCatalog: catalog,
        mailCatalog: mail,
        preferences: preferences,
        defaultBrowser: simulatedDefaults,
        loginItem: loginItem,
        chooser: chooser,
        launcher: launcher,
        routingPolicySettings: policySettings,
        routingPolicyEnabled: policyStore != nil,
        safariProfilePreferences: safariProfilesFixture?.preferences ?? SafariProfilePreferences(),
        safariProfileRouter: safariProfilesFixture?.router,
        permissionGuidePresenter: permissionGuide,
        onReturnFromPermissionGuide: onReturnFromPermissionGuide
      )
      if !isE2EMode {
        builtModel.onConfigSaved = { emitEvent(.configChanged(deniedBrowserIDs: $0)) }
        policySettings.onPoliciesSaved = { emitEvent(.policiesChanged) }
        builtModel.onPreferencesChanged = { emitEvent(.preferencesChanged) }
        builtModel.onPreviewChooser = { kind in emitEvent(.previewChooser(kind)) }
      }
      activity.model = builtModel
      if isE2EMode {
        builtModel.load()
      } else {
        builtModel.loadForFastLaunch()
        builtModel.ensureStartupDiscoveryCompleted()
      }
      self.model = builtModel
    #else
      self.isE2EMode = false
      let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "PickVia", directoryHint: .isDirectory)
      let preferences = UserDefaultsPreferences()
      let policyStore = RoutingPolicyStore(directory: directory)
      let fileCatalog = FileCatalog()
      let policySettings = RoutingPolicySettings(store: policyStore, fileCatalog: fileCatalog)
      navigation.menuBar.configure(preferences: preferences) {
        emitEvent(.preferencesChanged)
      }

      let ipcLoginItem = IPCSyncLoginItemService(
        initialStatus: parsed.loginItemStatus,
        sendSetEnabled: { enabled in emitEvent(.setLoginItem(enabled: enabled)) },
        sendOpenLoginItems: { emitEvent(.openLoginItems) }
      )
      self.loginItemService = ipcLoginItem

      let permissionGuide = PermissionGuidePanelController(
        usesLiquidGlassProvider: { preferences.bool(forKey: PreferenceKey.usesLiquidGlass) ?? true },
        reducesMotionProvider: { preferences.bool(forKey: PreferenceKey.reducesPickerMotion) ?? false }
      )
      self.permissionGuide = permissionGuide
      activity.permissionGuide = permissionGuide

      let openSettings: @MainActor () -> Void = { openSettingsRef?() }
      let onReturnFromPermissionGuide = AppComposition.makePermissionGuideReturnHandler(
        activity: activity,
        navigation: navigation,
        openSettings: openSettings,
        focusWelcome: { openWelcomeRef?() }
      )

      let bundleID = Bundle.main.bundleIdentifier ?? "dev.bozhenpeng.PickVia"
      let launcher = NoopRouteLauncher()
      let builtModel = AppComposition.makeModel(
        configStore: JSONConfigStore(directory: directory),
        browserCatalog: AppComposition.makeBrowserCatalog(owner: .settings),
        mailCatalog: MailCatalog(pickViaBundleIdentifier: bundleID),
        preferences: preferences,
        defaultBrowser: MacOSDefaultHandlerService(),
        loginItem: ipcLoginItem,
        chooser: NoopChooserPresenter(),
        launcher: launcher,
        routingPolicySettings: policySettings,
        routingPolicyEnabled: true,
        permissionGuidePresenter: permissionGuide,
        onReturnFromPermissionGuide: onReturnFromPermissionGuide
      )
      builtModel.onConfigSaved = { emitEvent(.configChanged(deniedBrowserIDs: $0)) }
      policySettings.onPoliciesSaved = { emitEvent(.policiesChanged) }
      builtModel.onPreferencesChanged = { emitEvent(.preferencesChanged) }
      builtModel.onPreviewChooser = { kind in emitEvent(.previewChooser(kind)) }
      activity.model = builtModel
      builtModel.loadForFastLaunch()
      builtModel.ensureStartupDiscoveryCompleted()
      self.model = builtModel
    #endif

    super.init()
    if !isE2EMode {
      model.onProfileFolderChanged = { [weak self] id, transfer in
        guard let self, isInteractiveIPC, Self.hasSignedResidentParent() else { throw CocoaError(.fileWriteNoPermission) }
        let event = SettingsHelperEvent.profileFolderChanged(id: id, transfer: transfer)
        try FileHandle.standardOutput.write(contentsOf: SettingsIPCLineCodec.encodeLine(event))
        let success = await withCheckedContinuation { self.folderReply = $0 }
        if !success { throw CocoaError(.fileWriteUnknown) }
      }
    }
    // A system consent alert can open behind either window after the sheet detaches.
    permissionGuide.onVisibilityChange = { [weak self] showing in
      guard let self else { return }
      let reduced = model.reducesPickerMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      for case let window? in [settingsWindow, welcomeWindow] {
        guard showing ? window.isVisible : window.ignoresMouseEvents else { continue }
        if !showing { window.orderFront(nil) }
        window.ignoresMouseEvents = showing
        let alpha: CGFloat = showing ? 0 : 1
        if reduced {
          window.alphaValue = alpha
          if showing { window.orderOut(nil) }
        } else {
          NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            window.animator().alphaValue = alpha
          } completionHandler: { [weak window] in
            MainActor.assumeIsolated {
              if window?.ignoresMouseEvents == true { window?.orderOut(nil) }
            }
          }
        }
      }
    }
    terminationWatcher = SettingsHelperTerminationWatcher(
      permissionGuide: model.permissionGuide,
      isEnabled: !isE2EMode,
      hasVisibleWindows: { [weak self] in
        self?.settingsWindow?.isVisible == true || self?.welcomeWindow?.isVisible == true
      },
      isRescanning: { [weak model] in
        let browsers = model?.isRescanningBrowsers ?? false
        let mail = model?.isRescanningMail ?? false
        let requestingDefault = model?.isRequestingDefault ?? false
        let updatingFileDefault = model?.routingPolicySettings.isUpdatingFileDefault ?? false
        return browsers || mail || requestingDefault || updatingFileDefault
      },
      terminate: { NSApp.terminate(nil) }
    )
    terminationWatcher.start()
    windowReactivator = SettingsWindowReactivator(
      isEnabled: !isE2EMode,
      isModalActive: { [weak model] in
        let requestingDefault = model?.isRequestingDefault ?? false
        let updatingFileDefault = model?.routingPolicySettings.isUpdatingFileDefault ?? false
        return requestingDefault || updatingFileDefault
      },
      hasVisibleWindow: { [weak self] in
        self?.settingsWindow?.isVisible == true || self?.welcomeWindow?.isVisible == true
      },
      reactivate: { [weak self] in
        self?.reactivateVisibleWindow()
      }
    )
    windowReactivator.start()
    openSettingsRef = { [weak self] in self?.showSettingsWindow() }
    openWelcomeRef = { [weak self] in self?.showWelcomeWindow() }
    dismissWelcomeRef = { [weak self] in self?.closeWelcomeWindow() }
    activity.observeAppearanceChanges()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    installMainMenu()

    #if PICKVIA_E2E_AUTOMATION
      if let driverName = options.e2eDriverName {
        stdinReader = IPCStdinReader(
          onCommand: { _ in },
          onEOF: { NSApp.terminate(nil) }
        )
        launchE2EDriver(named: driverName)
        return
      }
    #endif

    if options.isInteractiveIPC {
      stdinReader = IPCStdinReader(
        onCommand: { [weak self] command in self?.handle(command: command) },
        onEOF: { [weak self] in
          self?.folderReply?.resume(returning: false)
          self?.folderReply = nil
          NSApp.terminate(nil)
        }
      )
    }

    if let destination = options.openDestination {
      handle(command: .open(
        destination: destination,
        contextualChooser: options.contextualChooser,
        configurationRecovery: options.configurationRecovery
      ))
    } else if options.openWelcome {
      showWelcomeWindow()
    } else if !options.isInteractiveIPC {
      showSettingsWindow()
    }

    emitIPCEvent(.ready)
  }

  // A command-line flag alone cannot authorize sending a transferable folder capability to stdout.
  private static func hasSignedResidentParent() -> Bool {
    func team(_ code: SecCode) -> String? {
      var diskCode: SecStaticCode?
      var information: CFDictionary?
      guard SecCodeCopyStaticCode(code, [], &diskCode) == errSecSuccess, let diskCode,
        SecCodeCopySigningInformation(
          diskCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information
        ) == errSecSuccess else { return nil }
      return (information as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    let pid = getppid()
    let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
    let rule = #"anchor apple generic and identifier "dev.bozhenpeng.PickVia""# as CFString
    var requirement: SecRequirement?
    var resident: SecCode?
    var helper: SecCode?
    guard SecRequirementCreateWithString(rule, [], &requirement) == errSecSuccess, let requirement,
      SecCodeCopyGuestWithAttributes(nil, attributes, [], &resident) == errSecSuccess, let resident,
      SecCodeCheckValidity(resident, [], requirement) == errSecSuccess,
      SecCodeCopySelf([], &helper) == errSecSuccess, let helper, let teamID = team(helper)
    else { return false }
    return team(resident) == teamID && getppid() == pid
  }

  private static func writeEvent(
    _ event: SettingsHelperEvent,
    isInteractiveIPC: Bool,
    to stdoutHandle: FileHandle = .standardOutput
  ) {
    guard isInteractiveIPC,
      let data = try? SettingsIPCLineCodec.encodeLine(event)
    else { return }
    try? stdoutHandle.write(contentsOf: data)
  }

  private func emitIPCEvent(_ event: SettingsHelperEvent) {
    Self.writeEvent(event, isInteractiveIPC: !isE2EMode && options.isInteractiveIPC)
  }

  func applicationWillTerminate(_ notification: Notification) {
    stdinReader?.stop()
  }

  func applicationWillBecomeActive(_ notification: Notification) {
    windowSpaceCoordinator.prepareVisibleWindowsForActivation()
  }

  func applicationDidBecomeActive(_ notification: Notification) {
    model.refreshDefaultStatus()
    model.recheckBlockedPermissionsOnActivation()
    emitIPCEvent(.refreshLoginItemStatus)
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }

  func windowWillClose(_ notification: Notification) {
    guard let closed = notification.object as? NSWindow else { return }
    let closedSettings = closed === settingsWindow
    if closedSettings {
      navigation.settingsWindow = nil
      settingsWindow = nil
      model.settingsDidClose()
    } else if closed === welcomeWindow {
      welcomeWindow = nil
    }

    guard !isE2EMode else { return }
    if closedSettings
      && (welcomeWindow?.isVisible == true
        || model.permissionGuide.session != nil
        || model.isRescanningBrowsers
        || model.isRescanningMail
        || model.isRequestingDefault
        || model.routingPolicySettings.isUpdatingFileDefault)
    {
      emitIPCEvent(.settingsClosed)
    }
    DispatchQueue.main.async { [weak self] in
      self?.terminationWatcher.evaluateTermination()
    }
  }

  private func handle(command: SettingsHostCommand) {
    switch command {
    case .open(
      let destination,
      let contextualChooser,
      let configurationRecovery
    ):
      navigation.destination = destination
      if contextualChooser {
        model.chooserSettingsDidOpen(for: destination == .mail ? .mail : .web)
      } else if model.isContextualChooserSettingsSessionActive {
        model.settingsDidClose()
      }
      model.applyConfigurationRecoveryFromHost(configurationRecovery)
      showSettingsWindow()
    case .openWelcome:
      showWelcomeWindow()
    case .loginItemStatus(let status, let errorMessage):
      loginItemService?.registrationStatus = status
      model.applyLoginItemStatusFromHost(status, errorMessage: errorMessage)
    case .profileFolderChangeResult(let success):
      folderReply?.resume(returning: success)
      folderReply = nil
    case .automaticUpdateChecks(let enabled):
      navigation.releaseUpdates.applyAutomaticChecksFromHost(enabled)
    case .reloadConfig:
      model.reloadPersistedConfigFromHelper()
    case .reloadPolicies:
      model.reloadPersistedPoliciesFromHelper()
    case .terminate:
      NSApp.terminate(nil)
    }
  }

  private func showSettingsWindow() {
    model.ensureStartupDiscoveryCompleted()
    if settingsWindow == nil {
      let rootView = SettingsRootView()
        .pickViaLocalization()
        .environment(model)
        .environment(navigation)
      let hostingController = NSHostingController(rootView: rootView)
      let window = NSWindow(contentViewController: hostingController)
      window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
      window.toolbarStyle = .unified
      window.title = L10n.tr("Settings")
      window.isReleasedWhenClosed = false
      window.delegate = self
      window.center()
      settingsWindow = window
    }
    guard let window = settingsWindow else { return }
    if window.ignoresMouseEvents { model.permissionGuide.dismiss() }
    let wasVisible = window.isVisible
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    if !wasVisible {
      InitialWindowFocus.scheduleClearNonTextFirstResponder(in: window)
    }
    windowSpaceCoordinator.prepareVisibleWindowsForActivation()
  }

  private func showWelcomeWindow() {
    model.ensureStartupDiscoveryCompleted()
    if welcomeWindow == nil {
      let rootView = WelcomeView(onDismiss: { [weak self] in
        self?.closeWelcomeWindow()
      })
      .pickViaLocalization()
      .environment(model)
      .environment(navigation)
      let hostingController = NSHostingController(rootView: rootView)
      hostingController.safeAreaRegions = []
      hostingController.sizingOptions = [.preferredContentSize]
      let window = NSWindow(contentViewController: hostingController)
      window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
      window.titleVisibility = .hidden
      window.titlebarAppearsTransparent = true
      window.titlebarSeparatorStyle = .none
      window.identifier = NSUserInterfaceItemIdentifier("welcome")
      window.title = L10n.tr("Welcome to PickVia")
      window.isReleasedWhenClosed = false
      window.delegate = self
      window.layoutIfNeeded()
      window.setContentSize(hostingController.view.fittingSize)
      window.center()
      welcomeWindow = window
    }
    guard let window = welcomeWindow else { return }
    if window.ignoresMouseEvents { model.permissionGuide.dismiss() }
    let wasVisible = window.isVisible
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    if !wasVisible {
      InitialWindowFocus.scheduleClearNonTextFirstResponder(in: window)
    }
    windowSpaceCoordinator.prepareVisibleWindowsForActivation()
  }

  private func closeWelcomeWindow() {
    welcomeWindow?.close()
  }

  private func reactivateVisibleWindow() {
    if let window = settingsWindow, window.isVisible {
      NSApp.activate(ignoringOtherApps: true)
      window.makeKeyAndOrderFront(nil)
      if let sheet = window.attachedSheet {
        sheet.makeKeyAndOrderFront(nil)
      }
    } else if let window = welcomeWindow, window.isVisible {
      NSApp.activate(ignoringOtherApps: true)
      window.makeKeyAndOrderFront(nil)
      if let sheet = window.attachedSheet {
        sheet.makeKeyAndOrderFront(nil)
      }
    }
  }

  #if PICKVIA_E2E_AUTOMATION
    private func launchE2EDriver(named driverName: String) {
      guard let control = e2eControl else {
        E2EControlFailure.terminateProcess()
        return
      }
      let directory = control.applicationSupportDirectory
      let action = SettingsNavigationAction(
        model: model,
        navigation: navigation,
        openSettings: { [weak self] in self?.showSettingsWindow() }
      )
      switch driverName {
      case "onboarding":
        guard let defaults = e2eDefaults,
          let driver = E2ECoreOnboarding(directory: directory, action: action, defaults: defaults)
        else {
          E2EControlFailure.terminateProcess()
          return
        }
        Task { await driver.run() }
      case "core-settings":
        let driver = E2ECoreSettings(directory: directory, action: action)
        Task { await driver.run() }
      case "safari-profiles":
        guard let picker = e2ePicker,
          let driver = e2eSafariProfiles
        else {
          E2EControlFailure.terminateProcess()
          return
        }
        Task { await driver.run(model: model, picker: picker, settingsAction: action) }
      default:
        E2EControlFailure.terminateProcess()
      }
    }
  #endif

  private func installMainMenu() {
    let mainMenu = NSMenu()

    let appMenuItem = NSMenuItem()
    let appMenu = NSMenu()
    appMenu.addItem(
      withTitle: L10n.tr("Settings…"),
      action: #selector(openGeneralSettingsAction),
      keyEquivalent: ","
    ).target = self
    appMenu.addItem(.separator())
    appMenu.addItem(
      withTitle: "Hide PickVia",
      action: #selector(NSApplication.hide(_:)),
      keyEquivalent: "h"
    )
    appMenu.addItem(.separator())
    appMenu.addItem(
      withTitle: L10n.tr("Quit PickVia"),
      action: #selector(quitPickViaAction),
      keyEquivalent: "q"
    ).target = self
    appMenuItem.submenu = appMenu
    mainMenu.addItem(appMenuItem)

    let fileMenuItem = NSMenuItem()
    let fileMenu = NSMenu(title: "File")
    fileMenu.addItem(
      withTitle: "Close Window",
      action: #selector(NSWindow.performClose(_:)),
      keyEquivalent: "w"
    )
    fileMenuItem.submenu = fileMenu
    mainMenu.addItem(fileMenuItem)

    let editMenuItem = NSMenuItem()
    let editMenu = NSMenu(title: "Edit")
    editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    let redoItem = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
    redoItem.keyEquivalentModifierMask = [.command, .shift]
    editMenu.addItem(.separator())
    editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editMenuItem.submenu = editMenu
    mainMenu.addItem(editMenuItem)

    let windowMenuItem = NSMenuItem()
    let windowMenu = NSMenu(title: "Window")
    windowMenu.addItem(
      withTitle: "Minimize",
      action: #selector(NSWindow.performMiniaturize(_:)),
      keyEquivalent: "m"
    )
    windowMenuItem.submenu = windowMenu
    mainMenu.addItem(windowMenuItem)

    NSApp.mainMenu = mainMenu
  }

  @objc private func openGeneralSettingsAction() {
    navigation.destination = .general
    showSettingsWindow()
  }

  @objc private func quitPickViaAction() {
    if !isE2EMode && options.isInteractiveIPC {
      emitIPCEvent(.quitApp)
    } else {
      NSApp.terminate(nil)
    }
  }
}

@MainActor
package final class SettingsHelperTerminationWatcher {
  private let permissionGuide: PermissionGuideCoordinator
  private let isEnabled: Bool
  private let hasVisibleWindows: @MainActor () -> Bool
  private let isRescanning: @MainActor () -> Bool
  private let terminate: @MainActor () -> Void
  private var isStarted = false

  package init(
    permissionGuide: PermissionGuideCoordinator,
    isEnabled: Bool = true,
    hasVisibleWindows: @escaping @MainActor () -> Bool,
    isRescanning: @escaping @MainActor () -> Bool = { false },
    terminate: @escaping @MainActor () -> Void
  ) {
    self.permissionGuide = permissionGuide
    self.isEnabled = isEnabled
    self.hasVisibleWindows = hasVisibleWindows
    self.isRescanning = isRescanning
    self.terminate = terminate
  }

  package func start() {
    guard isEnabled, !isStarted else { return }
    isStarted = true
    observeKeepAliveState()
  }

  package func evaluateTermination() {
    guard isEnabled else { return }
    if !hasVisibleWindows() && permissionGuide.session == nil && !isRescanning() {
      terminate()
    }
  }

  private func observeKeepAliveState() {
    withObservationTracking {
      _ = permissionGuide.session
      _ = isRescanning()
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in
        guard let self else { return }
        self.observeKeepAliveState()
        if self.permissionGuide.session == nil && !self.isRescanning() {
          self.evaluateTermination()
        }
      }
    }
  }
}

@MainActor
package final class SettingsWindowReactivator {
  private let isEnabled: Bool
  private let isModalActive: @MainActor () -> Bool
  private let hasVisibleWindow: @MainActor () -> Bool
  private let reactivate: @MainActor () -> Void
  private var isStarted = false
  private var wasModalActive = false

  package init(
    isEnabled: Bool = true,
    isModalActive: @escaping @MainActor () -> Bool,
    hasVisibleWindow: @escaping @MainActor () -> Bool,
    reactivate: @escaping @MainActor () -> Void
  ) {
    self.isEnabled = isEnabled
    self.isModalActive = isModalActive
    self.hasVisibleWindow = hasVisibleWindow
    self.reactivate = reactivate
  }

  package func start() {
    guard isEnabled, !isStarted else { return }
    isStarted = true
    wasModalActive = observeModalState()
  }

  @discardableResult
  private func observeModalState() -> Bool {
    withObservationTracking {
      isModalActive()
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in
        self?.handleObservedChange()
      }
    }
  }

  private func handleObservedChange() {
    let previouslyActive = wasModalActive
    let currentlyActive = observeModalState()
    wasModalActive = currentlyActive
    if previouslyActive && !currentlyActive && hasVisibleWindow() {
      reactivate()
    }
  }
}

@MainActor
public enum SettingsHelperRunner {
  private static var strongDelegate: SettingsHelperAppDelegate?

  public static func run() {
    let app = NSApplication.shared
    let delegate = SettingsHelperAppDelegate()
    strongDelegate = delegate
    app.delegate = delegate
    app.run()
  }
}
