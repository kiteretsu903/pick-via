import AppKit
import CoreServices
import Foundation
@testable import PickViaCore
import SwiftUI
import UniformTypeIdentifiers
import XCTest

@testable import PickViaRuntime

@MainActor
final class AppDelegateTests: XCTestCase {
  #if !PICKVIA_E2E_AUTOMATION
    func testAutoInstallOnlyOnOrdinaryInteractiveLaunch() {
      func open(reason: FourCharCode? = nil) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass),
          eventID: AEEventID(kAEOpenApplication), targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
          transactionID: AETransactionID(kAnyTransactionID))
        if let reason {
          event.setParam(NSAppleEventDescriptor(enumCode: reason), forKeyword: AEKeyword(keyAEPropData))
        }
        return event
      }
      let cases: [(event: NSAppleEventDescriptor?, defaultLaunch: Bool, routing: Bool, picker: Bool, installs: Bool)] = [
        (open(), true, false, false, true),
        (open(), false, false, false, false),
        (nil, true, false, false, false),
        (open(reason: FourCharCode(keyAELaunchedAsLogInItem)), true, false, false, false),
        (open(reason: FourCharCode(keyAELaunchedAsServiceItem)), true, false, false, false),
        (open(), true, true, false, false),
        (open(), true, false, true, false),
      ]
      for item in cases {
        let installer = StubApplicationInstaller()
        let scheduler = AppDelegateLaunchSchedulerSpy()
        let routing = AppDelegateRoutingSpy()
        routing.hasActiveWork = item.routing
        let navigation = SettingsNavigation()
        navigation.isRoutingPickerPresented = item.picker
        var quits = 0
        let delegate = AppDelegate(
          model: makeModel(routing: routing), navigation: navigation,
          launchScheduler: scheduler, launchEventProvider: { item.event },
          applicationInstaller: installer, openSettings: {}, quitApplication: { quits += 1 }
        )
        delegate.applicationDidFinishLaunching(Notification(
          name: NSApplication.didFinishLaunchingNotification, object: nil,
          userInfo: [NSApplication.launchIsDefaultUserInfoKey: item.defaultLaunch]))
        XCTAssertEqual(installer.callCount, item.installs ? 1 : 0, "\(item)")
        XCTAssertEqual(quits, item.installs ? 1 : 0, "\(item)")
        XCTAssertEqual(scheduler.scheduleCallCount, item.installs ? 0 : 1, "\(item)")
      }
    }

    func testAutoInstallSkipsLaunchWithURLOrFile() throws {
      let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".txt")
      try Data("payload".utf8).write(to: file, options: .withoutOverwriting)
      defer { try? FileManager.default.removeItem(at: file) }
      for payload in [URL(string: "https://example.invalid/keep-me")!, file] {
        let routing = AppDelegateRoutingSpy()
        let installer = StubApplicationInstaller()
        let delegate = AppDelegate(
          model: makeModel(routing: routing), launchScheduler: AppDelegateLaunchSchedulerSpy(),
          launchEventProvider: {
            NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass),
              eventID: AEEventID(kAEOpenApplication), targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
              transactionID: AETransactionID(kAnyTransactionID))
          },
          applicationInstaller: installer, openSettings: {}, quitApplication: { XCTFail("Unexpected quit") }
        )
        delegate.application(.shared, open: [payload])
        delegate.applicationDidFinishLaunching(Notification(
          name: NSApplication.didFinishLaunchingNotification, object: nil,
          userInfo: [NSApplication.launchIsDefaultUserInfoKey: true]))
        XCTAssertEqual(installer.callCount, 0)
        XCTAssertEqual(routing.acceptedURLs, [payload])
      }
    }
  #endif

  func testWebContinuationDispatchesExactLinkWithHandoffOrigin() {
    let routing = AppDelegateRoutingSpy()
    let delegate = AppDelegate(model: makeModel(routing: routing), openSettings: {})
    let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
    let url = URL(string: "https://handoff.fixture.invalid/page?q=a%2Bb&tag=x&tag=y#exact")!
    activity.webpageURL = url
    XCTAssertTrue(delegate.application(.shared, continue: activity) { views in XCTAssertTrue(views.isEmpty) })
    XCTAssertEqual(routing.acceptedURLs.map(\.absoluteString), [url.absoluteString])
    XCTAssertEqual(routing.acceptedIntents, [.applyRules])
    XCTAssertEqual(routing.acceptedContexts, [RoutingContext()])

    activity.webpageURL = URL(string: "https://handoff.fixture.invalid:99999/path")
    XCTAssertFalse(delegate.application(.shared, continue: activity) { _ in XCTFail("Unexpected restoration") })
    activity.webpageURL = nil
    XCTAssertFalse(delegate.application(.shared, continue: activity) { _ in XCTFail("Unexpected restoration") })
    let unrelated = NSUserActivity(activityType: "dev.bozhenpeng.PickVia.fixture.unrelated")
    unrelated.webpageURL = url
    XCTAssertFalse(delegate.application(.shared, continue: unrelated) { _ in XCTFail("Unexpected restoration") })
    XCTAssertEqual(routing.acceptedURLs, [url])
  }

  func testBecomingActiveRefreshesDefaultHandlerStatus() throws {
    let defaults = AppModelTestDefaultBrowserSpy()
    let model = makeModel(defaultBrowser: defaults)
    model.load()
    let delegate = AppDelegate(
      model: model,
      openSettings: {}
    )

    delegate.applicationDidBecomeActive(
      Notification(name: NSApplication.didBecomeActiveNotification))

    XCTAssertEqual(defaults.statusCallCount, 2)
  }

  func testWillBecomeActivePreparesVisibleWindowsForCurrentSpace() {
    let windowSpaceCoordinator = AppWindowSpaceCoordinatorSpy()
    let delegate = AppDelegate(
      model: makeModel(),
      windowSpaceCoordinator: windowSpaceCoordinator,
      openSettings: {}
    )

    delegate.applicationWillBecomeActive(
      Notification(name: NSApplication.willBecomeActiveNotification)
    )

    XCTAssertEqual(windowSpaceCoordinator.prepareVisibleWindowsForActivationCallCount, 1)
  }

  func testClosingRecoveredSettingsClearsRecoveryState() {
    let model = makeModel(configStore: AppDelegateConfigStoreStub(outcome: .recoveredCorruption(.initial)))
    model.load()

    model.settingsDidClose()

    XCTAssertEqual(model.configurationRecovery, .none)
  }

  func testOpenURLsPassesNativeFilesMissingFilesAndLinksInOrder() throws {
    let routing = AppDelegateRoutingSpy()
    let model = makeModel(routing: routing)
    let delegate = AppDelegate(model: model, openSettings: {})
    let http = try XCTUnwrap(URL(string: "http://example.com/one"))
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "native file.txt")
    try Data("Synthetic native file".utf8).write(to: file)
    let missing = directory.appending(path: "Missing.txt")
    let https = try XCTUnwrap(URL(string: "https://example.com/two"))
    let mailto = try XCTUnwrap(URL(string: "mailto:person@example.com"))

    delegate.application(NSApplication.shared, open: [http, file, missing, https, mailto])

    XCTAssertEqual(routing.acceptedURLs, [http, file, missing, https, mailto])
  }

  func testInfoPlistRegistersExactlySupportedSchemes() throws {
    let schemes = try infoPlistURLSchemes()
    XCTAssertEqual(schemes.sorted(), ["http", "https", "mailto", "pickvia"].sorted())
  }

  func testInfoPlistDeclaresNonWildcardDocumentTypesForOpenWith() throws {
    let documentTypes = try XCTUnwrap(infoPlist()["CFBundleDocumentTypes"] as? [[String: Any]])
    XCTAssertFalse(documentTypes.isEmpty)

    let forbiddenNonWildcardUTIs: Set<String> = [
      "public.item", "public.content", "public.folder",
      "com.apple.package", "public.executable", "public.composite-content",
    ]
    var nonWildcardUTIs: [UTType] = []
    var sawIsolatedPublicData = false

    for entry in documentTypes {
      XCTAssertEqual(entry["CFBundleTypeRole"] as? String, "Viewer")
      XCTAssertEqual(entry["LSHandlerRank"] as? String, "Alternate")
      let contentTypes = try XCTUnwrap(entry["LSItemContentTypes"] as? [String])
      XCTAssertFalse(contentTypes.isEmpty)
      if contentTypes.contains("public.data") {
        XCTAssertEqual(contentTypes, ["public.data"])
        sawIsolatedPublicData = true
      } else {
        for identifier in contentTypes {
          XCTAssertFalse(forbiddenNonWildcardUTIs.contains(identifier), "Unexpected broad/package UTI: \(identifier)")
          nonWildcardUTIs.append(try XCTUnwrap(UTType(identifier), "Unknown UTI: \(identifier)"))
        }
      }
    }

    XCTAssertTrue(sawIsolatedPublicData)
    var expectedTypes: [UTType] = [
      .pdf, .plainText, .rtf, .json, .html, .png, .jpeg, .mp3, .mpeg4Movie, .zip, .epub,
    ]
    for ext in ["md", "docx", "doc", "xlsx", "pptx", "odt", "pages", "eml"] {
      expectedTypes.append(try XCTUnwrap(UTType(filenameExtension: ext), "Missing UTType for .\(ext)"))
    }
    for type in expectedTypes {
      XCTAssertTrue(
        nonWildcardUTIs.contains(where: { type.conforms(to: $0) }),
        "\(type.identifier) is not covered by any non-wildcard CFBundleDocumentTypes entry"
      )
    }
  }

  func testOpenURLInvocationReachesRoutingWithExactDestinationAndIntent() throws {
    let routing = AppDelegateRoutingSpy()
    let delegate = AppDelegate(model: makeModel(routing: routing), openSettings: {})
    let invocation = try XCTUnwrap(URL(string:
      "pickvia://choose?url=mailto%3Afixture%40example.invalid%3Fbody%3DLine%2520with%2520spaces"))
    delegate.application(NSApplication.shared, open: [invocation])
    XCTAssertEqual(routing.acceptedURLs.map(\.absoluteString), [
      "mailto:fixture@example.invalid?body=Line%20with%20spaces"
    ])
    XCTAssertEqual(routing.acceptedIntents, [.choose])
  }

  func testReopenOpensSettingsAndReportsHandled() {
    var openSettingsCallCount = 0
    let navigation = SettingsNavigation(destination: .browsers)
    var destinationWhenOpened: SettingsDestination?
    let delegate = AppDelegate(
      model: makeModel(),
      navigation: navigation,
      openSettings: {
        openSettingsCallCount += 1
        destinationWhenOpened = navigation.destination
      }
    )

    let handled = delegate.applicationShouldHandleReopen(
      NSApplication.shared,
      hasVisibleWindows: false
    )

    XCTAssertTrue(handled)
    XCTAssertEqual(openSettingsCallCount, 1)
    XCTAssertEqual(destinationWhenOpened, .general)
  }

  func testSettingsNavigationActionLaunchesAndReusesSettingsHelperForBrowsers() {
    let navigation = SettingsNavigation()
    let handle = StubSettingsHelperHandle()
    var requests: [SettingsHelperLaunchRequest] = []
    let coordinator = SettingsProcessCoordinator(
      executableURL: { URL(filePath: "/Applications/PickVia.app/Contents/MacOS/PickViaSettings") },
      loginItemStatusProvider: { .enabled },
      spawner: { request, _, _ in
        requests.append(request)
        return handle
      }
    )
    let delegate = AppDelegate(
      model: makeModel(),
      navigation: navigation,
      settingsProcessCoordinator: coordinator,
      openSettings: { coordinator.open(destination: navigation.destination, contextualChooser: false) }
    )

    XCTAssertTrue(delegate.settingsNavigationAction.open(.browsers))
    XCTAssertEqual(navigation.destination, .browsers)
    XCTAssertEqual(requests.count, 1)
    XCTAssertEqual(
      requests.first?.mode,
      .interactive(.open(destination: .browsers, contextualChooser: false))
    )
    XCTAssertEqual(requests.first?.loginItemStatus, .enabled)
    XCTAssertTrue(coordinator.isRunning)

    XCTAssertTrue(delegate.settingsNavigationAction.open(.about))
    XCTAssertEqual(requests.count, 1)
    XCTAssertEqual(
      handle.commands,
      [.open(destination: .about, contextualChooser: false)]
    )

    delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    XCTAssertEqual(handle.terminatedCount, 1)
    XCTAssertFalse(coordinator.isRunning)
  }

  func testSettingsIPCLineCodecRoundTripsMessagesAndPartialBuffers() throws {
    let line1 = try SettingsIPCLineCodec.encodeLine(SettingsHelperEvent.configChanged(deniedBrowserIDs: ["com.google.Chrome"]))
    let line2 = try SettingsIPCLineCodec.encodeLine(SettingsHelperEvent.setLoginItem(enabled: true))
    let combined = line1 + line2
    let splitIndex = line1.count + 4
    var buffer = Data(combined.prefix(splitIndex))

    let firstBatch: [SettingsHelperEvent] = SettingsIPCLineCodec.drainJSONLines(from: &buffer)
    XCTAssertEqual(firstBatch, [.configChanged(deniedBrowserIDs: ["com.google.Chrome"])])

    buffer.append(contentsOf: combined.suffix(from: splitIndex).dropLast())
    let emptyMidBatch: [SettingsHelperEvent] = SettingsIPCLineCodec.drainJSONLines(from: &buffer)
    XCTAssertEqual(emptyMidBatch, [])

    let flushed: [SettingsHelperEvent] = SettingsIPCLineCodec.drainJSONLines(
      from: &buffer,
      flushRemainder: true
    )
    XCTAssertEqual(flushed, [.setLoginItem(enabled: true)])
    XCTAssertTrue(buffer.isEmpty)

    let expected: [SettingsHostCommand] = [
      .reloadConfig, .reloadPolicies,
      .loginItemStatus(.off, errorMessage: AppModel.loginItemChangeError),
      .open(destination: .browsers, contextualChooser: false, configurationRecovery: .recoveredCorruption),
      .automaticUpdateChecks(false),
    ]
    var commands = Data()
    for command in expected { commands.append(try SettingsIPCLineCodec.encodeLine(command)) }
    XCTAssertEqual(SettingsIPCLineCodec.drainJSONLines(from: &commands), expected)
    XCTAssertTrue(commands.isEmpty)

    let recoveryRequest = SettingsHelperLaunchRequest(
      executableURL: URL(filePath: "/Applications/PickVia.app/Contents/MacOS/PickViaSettings"),
      mode: .interactive(
        .open(
          destination: .browsers,
          contextualChooser: false,
          configurationRecovery: .recoveredCorruption
        )
      ),
      loginItemStatus: .off
    )
    XCTAssertEqual(
      recoveryRequest.arguments,
      ["--ipc-stdio", "--login-item-status", "off", "--open", "browsers", "--recovery", "recoveredCorruption"]
    )
  }

  func testProfileFolderReplyReflectsImportAndForgetImmediatelyClearsResidentIssue() throws {
    struct Locator: ApplicationLocating {
      func applicationURL(forBundleIdentifier id: String) -> URL? { URL(filePath: "/synthetic/\(id).app") }
    }
    let id = "com.google.Chrome"
    let suite = "PickViaTests." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let key = PreferenceKey.profileDiscoveryKey(for: id)
    defaults.set(true, forKey: key)
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let folders = ProfileFolderAccess(defaults: defaults, owner: .resident, home: home)
    let root = try XCTUnwrap(folders.folder(for: id))
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    try Data("invalid".utf8).write(to: root.appending(path: "Local State"))
    var catalog = BrowserCatalog(
      descriptors: [try XCTUnwrap(BrowserDescriptor.descriptor(forBundleIdentifier: id))],
      applicationLocator: Locator(), homeDirectory: home,
      shouldReadProfileFiles: { _ in UserDefaults(suiteName: suite)?.bool(forKey: key) == true })
    catalog.profileFolders = folders
    let model = AppModel(
      configStore: AppDelegateConfigStoreStub(), browserCatalog: catalog, preferences: UserDefaultsPreferences(defaults: defaults),
      defaultBrowser: AppModelTestDefaultBrowserSpy(), loginItem: AppDelegateLoginItemStub(), routing: AppDelegateRoutingSpy())
    model.load()
    XCTAssertEqual(model.metadataStatus(for: id), .metadataDamaged)

    var emit: (@MainActor @Sendable (SettingsHelperEvent) -> Void)?
    let handle = StubSettingsHelperHandle()
    let coordinator = SettingsProcessCoordinator(spawner: { _, onEvent, _ in
      emit = onEvent
      return handle
    })
    let delegate = AppDelegate(model: model, settingsProcessCoordinator: coordinator, openSettings: {})
    delegate.wireSettingsProcessCoordinator()
    defer { withExtendedLifetime(delegate) {} }
    coordinator.open(destination: .browsers, contextualChooser: false)
    emit?(.profileFolderChanged(id: id, transfer: try home.bookmarkData(options: [])))
    XCTAssertEqual(handle.commands.last, .profileFolderChangeResult(success: false))
    XCTAssertFalse(folders.hasBookmark(for: id))
    emit?(.profileFolderChanged(id: id, transfer: try root.bookmarkData(options: [])))
    XCTAssertEqual(handle.commands.last, .profileFolderChangeResult(success: true))
    XCTAssertTrue(folders.hasBookmark(for: id))
    emit?(.profileFolderChanged(id: id, transfer: nil))
    XCTAssertEqual(handle.commands.count, 3)
    XCTAssertEqual(handle.commands.last, .profileFolderChangeResult(success: true))
    XCTAssertFalse(folders.hasBookmark(for: id))
    XCTAssertEqual(model.metadataStatus(for: id), .notRequested)
    XCTAssertFalse(model.hasBrowserScanIssues)
  }

  func testLoginItemFailureRefreshAndQuitForwardAcrossSettingsIPC() {
    let loginItem = AppDelegateLoginItemStub()
    enum StubFailure: Error { case denied }
    loginItem.setError = StubFailure.denied
    let model = makeModel(loginItem: loginItem)

    var emitEvent: (@MainActor @Sendable (SettingsHelperEvent) -> Void)?
    let handle = StubSettingsHelperHandle()
    let coordinator = SettingsProcessCoordinator(
      executableURL: { URL(filePath: "/Applications/PickVia.app/Contents/MacOS/PickViaSettings") },
      spawner: { _, onEvent, _ in
        emitEvent = onEvent
        return handle
      }
    )
    var quitCount = 0
    let delegate = AppDelegate(
      model: model,
      settingsProcessCoordinator: coordinator,
      openSettings: {},
      quitApplication: { quitCount += 1 }
    )
    delegate.wireSettingsProcessCoordinator()

    coordinator.open(destination: .general, contextualChooser: false)
    emitEvent?(.setLoginItem(enabled: true))
    XCTAssertEqual(
      handle.commands.last,
      .loginItemStatus(.off, errorMessage: AppModel.loginItemChangeError)
    )

    loginItem.statusValue = .enabled
    emitEvent?(.refreshLoginItemStatus)
    XCTAssertEqual(handle.commands.last, .loginItemStatus(.enabled, errorMessage: nil))

    emitEvent?(.quitApp)
    XCTAssertEqual(quitCount, 1)

    let helperModel = makeModel()
    helperModel.applyConfigurationRecoveryFromHost(.recoveredCorruption)
    XCTAssertEqual(helperModel.configurationRecovery, .recoveredCorruption)
    XCTAssertNotNil(helperModel.configurationRecoveryMessage)
    helperModel.applyLoginItemStatusFromHost(.off, errorMessage: AppModel.loginItemChangeError)
    XCTAssertEqual(helperModel.errorMessage, AppModel.loginItemChangeError)
  }

  func testUpdaterBridgeSyncsAutomaticChecksTerminatesSettingsAndBlocksIdleExit() {
    let model = makeModel()
    let navigation = SettingsNavigation()
    var emitEvent: (@MainActor @Sendable (SettingsHelperEvent) -> Void)?
    let handle = StubSettingsHelperHandle()
    let coordinator = SettingsProcessCoordinator(
      executableURL: { URL(filePath: "/Applications/PickVia.app/Contents/MacOS/PickViaSettings") },
      spawner: { _, onEvent, _ in
        emitEvent = onEvent
        return handle
      }
    )
    let updater = NoopAppUpdater()
    var checkCount = 0
    let delegate = AppDelegate(
      model: model,
      navigation: navigation,
      settingsProcessCoordinator: coordinator,
      updater: updater,
      openSettings: {},
      checkForUpdates: { checkCount += 1 }
    )
    delegate.wireSettingsProcessCoordinator()
    delegate.wireUpdater()

    coordinator.open(destination: .about, contextualChooser: false)
    emitEvent?(.ready)
    XCTAssertTrue(handle.commands.contains(.automaticUpdateChecks(true)))

    emitEvent?(.setAutomaticUpdateChecks(false))
    XCTAssertFalse(updater.automaticallyChecksForUpdates)
    XCTAssertFalse(navigation.releaseUpdates.automaticallyChecksForUpdates)
    XCTAssertEqual(handle.commands.last, .automaticUpdateChecks(false))

    navigation.isRoutingPickerPresented = true
    emitEvent?(.checkForUpdates)
    XCTAssertEqual(checkCount, 0)
    navigation.isRoutingPickerPresented = false
    emitEvent?(.checkForUpdates)
    XCTAssertEqual(checkCount, 1)

    updater.onWillInstallOrRelaunch?()
    XCTAssertEqual(handle.terminatedCount, 1)
    XCTAssertFalse(coordinator.isRunning)

    #if !PICKVIA_E2E_AUTOMATION
      navigation.menuBar.setShown(false)
      model.loadForFastLaunch()
      model.ensureStartupDiscoveryCompleted()
      XCTAssertTrue(delegate.isIdleForTermination)
      updater.isSessionInProgress = true
      XCTAssertFalse(delegate.isIdleForTermination)
      updater.isSessionInProgress = false
      XCTAssertTrue(delegate.isIdleForTermination)
    #endif
  }

  func testSettingsClosedEventResumesContextualChooserWhileHelperRemainsRunning() {
    let routing = AppDelegateRoutingSpy()
    let model = makeModel(routing: routing)
    model.loadForFastLaunch()

    var emitEvent: (@MainActor @Sendable (SettingsHelperEvent) -> Void)?
    var emitTerminated: (@MainActor @Sendable () -> Void)?
    let handle = StubSettingsHelperHandle()
    let coordinator = SettingsProcessCoordinator(
      executableURL: { URL(filePath: "/Applications/PickVia.app/Contents/MacOS/PickViaSettings") },
      spawner: { _, onEvent, onTerminated in
        emitEvent = onEvent
        emitTerminated = onTerminated
        return handle
      }
    )
    let delegate = AppDelegate(
      model: model,
      settingsProcessCoordinator: coordinator,
      openSettings: { coordinator.open(destination: .browsers, contextualChooser: true) }
    )
    delegate.wireSettingsProcessCoordinator()

    coordinator.open(destination: .browsers, contextualChooser: true)
    model.chooserSettingsDidOpen(for: .web)
    XCTAssertTrue(model.isContextualChooserSettingsSessionActive)
    XCTAssertEqual(routing.contextualSettingsStates, [true])

    emitEvent?(.settingsClosed)
    XCTAssertTrue(coordinator.isRunning)
    XCTAssertFalse(model.isContextualChooserSettingsSessionActive)
    XCTAssertEqual(routing.contextualSettingsStates, [true, false])
    XCTAssertGreaterThanOrEqual(routing.refreshCurrentCallCount, 1)

    // Subsequent helper termination must not spuriously re-run settingsDidClose.
    emitTerminated?()
    XCTAssertFalse(coordinator.isRunning)
    XCTAssertEqual(routing.contextualSettingsStates, [true, false])

    // Fallback still resumes contextual routing if the helper exits without .settingsClosed.
    handle.isRunning = true
    coordinator.open(destination: .browsers, contextualChooser: true)
    model.chooserSettingsDidOpen(for: .web)
    emitTerminated?()
    XCTAssertEqual(routing.contextualSettingsStates, [true, false, true, false])
  }

  func testHostConfigAndPolicySavesForwardReloadCommandsToRunningHelper() {
    let model = makeModel()
    let handle = StubSettingsHelperHandle()
    let coordinator = SettingsProcessCoordinator(
      executableURL: { URL(filePath: "/Applications/PickVia.app/Contents/MacOS/PickViaSettings") },
      spawner: { _, _, _ in handle }
    )
    let delegate = AppDelegate(
      model: model,
      settingsProcessCoordinator: coordinator,
      openSettings: {}
    )
    delegate.wireSettingsProcessCoordinator()

    model.onConfigSaved?([])
    model.routingPolicySettings.onPoliciesSaved?()
    XCTAssertTrue(handle.commands.isEmpty)

    coordinator.open(destination: .browsers, contextualChooser: false)
    model.onConfigSaved?([])
    model.routingPolicySettings.onPoliciesSaved?()
    XCTAssertEqual(handle.commands, [.reloadConfig, .reloadPolicies])

    handle.isRunning = false
    model.onConfigSaved?([])
    model.routingPolicySettings.onPoliciesSaved?()
    XCTAssertEqual(handle.commands, [.reloadConfig, .reloadPolicies])
  }

  func testStatusBarMenuShowsBundleVersionAndOpensAbout() throws {
    let model = makeModel()
    var opened = 0
    let baseTitle = L10n.tr("About PickVia")
    let cases: [(String?, String)] = [
      ("1.5", "\(baseTitle) (1.5)"),
      ("1.5.1", "\(baseTitle) (1.5.1)"),
      (nil, baseTitle),
      ("invalid", baseTitle),
    ]
    for (version, expected) in cases {
      let loopNav = SettingsNavigation(releaseUpdates: ReleaseUpdates(installedVersion: version))
      let settings = SettingsNavigationAction(model: model, navigation: loopNav) { opened += 1 }
      let about = AboutAction(model: model, navigation: loopNav) { settings.open(.about) }
      let statusBar = StatusBarController(
        model: model,
        navigation: loopNav,
        settingsNavigationAction: settings,
        aboutAction: about,
        openClipboardLinks: {},
        checkForUpdates: {}
      )
      let menu = statusBar.buildMenu()
      let index = try XCTUnwrap(menu.items.firstIndex { $0.title == expected })
      XCTAssertTrue(menu.items[index].isEnabled)
      menu.performActionForItem(at: index)
      XCTAssertEqual(loopNav.destination, .about)
    }
    XCTAssertEqual(opened, 4)

    let guardedNav = SettingsNavigation(releaseUpdates: ReleaseUpdates(installedVersion: "1.5.1"))
    let guardedSettings = SettingsNavigationAction(model: model, navigation: guardedNav) { opened += 1 }
    let guardedAbout = AboutAction(model: model, navigation: guardedNav) { guardedSettings.open(.about) }
    let guardedStatusBar = StatusBarController(
      model: model,
      navigation: guardedNav,
      settingsNavigationAction: guardedSettings,
      aboutAction: guardedAbout,
      openClipboardLinks: {},
      checkForUpdates: {}
    )
    guardedNav.isRoutingPickerPresented = true
    let guardedMenu = guardedStatusBar.buildMenu()
    let guardedIndex = try XCTUnwrap(guardedMenu.items.firstIndex { $0.title == "\(baseTitle) (1.5.1)" })
    let guardedItem = guardedMenu.items[guardedIndex]
    XCTAssertFalse(guardedItem.isEnabled)
    XCTAssertNotNil(guardedItem.target)
    XCTAssertEqual(guardedNav.destination, .general)
    XCTAssertEqual(opened, 4)
  }

  func testReleaseCommandsLeaveTheActiveChooserInControl() throws {
    let navigation = SettingsNavigation(destination: .browsers)
    let model = makeModel()
    var presentations = 0
    let delegate = AppDelegate(model: model, navigation: navigation, openSettings: { presentations += 1 },
      showAbout: { presentations += 1 })

    navigation.isRoutingPickerPresented = true
    XCTAssertFalse(delegate.aboutAction.show())
    XCTAssertFalse(delegate.settingsNavigationAction.open(.about))
    XCTAssertEqual(navigation.destination, .browsers)
    XCTAssertEqual(presentations, 0)
    XCTAssertTrue(delegate.settingsNavigationAction.open(.browsers))

    navigation.isRoutingPickerPresented = false
    XCTAssertTrue(delegate.settingsNavigationAction.open(.about))
    XCTAssertEqual(presentations, 2)

    model.chooserSettingsDidOpen(for: .web)
    XCTAssertFalse(navigation.canShowReleaseControls(model: model))
    XCTAssertFalse(delegate.aboutAction.show())
    XCTAssertFalse(delegate.settingsNavigationAction.open(.about))
    XCTAssertEqual(presentations, 2)

    model.settingsDidClose()
    XCTAssertTrue(navigation.canShowReleaseControls(model: model))
    XCTAssertTrue(delegate.settingsNavigationAction.open(.about))
    XCTAssertEqual(presentations, 3)
  }

  func testFoundationSettingsHelperProcessDeliversAllEventsBeforeTermination() async throws {
    let directory = FileManager.default.temporaryDirectory
      .appending(path: "pickvia-ipc-flush-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let line1 = String(decoding: try SettingsIPCLineCodec.encodeLine(SettingsHelperEvent.ready), as: UTF8.self)
      .trimmingCharacters(in: .newlines)
    let line2 = String(decoding: try SettingsIPCLineCodec.encodeLine(SettingsHelperEvent.configChanged(deniedBrowserIDs: ["com.google.Chrome"])), as: UTF8.self)
      .trimmingCharacters(in: .newlines)
    let line3 = String(decoding: try SettingsIPCLineCodec.encodeLine(SettingsHelperEvent.settingsClosed), as: UTF8.self)
      .trimmingCharacters(in: .newlines)

    let script = directory.appending(path: "emit.sh")
    try """
    #!/bin/sh
    printf '%s\n%s\n%s' '\(line1)' '\(line2)' '\(line3)'
    """.write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

    for _ in 0..<10 {
      var receivedEvents: [SettingsHelperEvent] = []
      var eventsAtTermination: [SettingsHelperEvent]?
      var terminated = false
      let request = SettingsHelperLaunchRequest(
        executableURL: script,
        mode: .e2eDriver("ipc-flush"),
        loginItemStatus: .off
      )
      let handle = try FoundationSettingsHelperProcess(
        request: request,
        onEvent: { event in
          XCTAssertFalse(terminated, "Event arrived after onTerminated")
          receivedEvents.append(event)
        },
        onTerminated: {
          terminated = true
          eventsAtTermination = receivedEvents
        }
      )
      _ = handle
      let deadline = ContinuousClock.now + .seconds(3)
      while !terminated && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
      }
      XCTAssertTrue(terminated)
      XCTAssertEqual(eventsAtTermination, [.ready, .configChanged(deniedBrowserIDs: ["com.google.Chrome"]), .settingsClosed])
    }
  }

  func testFoundationSettingsHelperProcessLaunchFailureDoesNotBlockOrInvokeCallbacks() async throws {
    let missingExecutable = URL(filePath: "/nonexistent/pickvia-missing-\(UUID().uuidString)")
    var eventCount = 0
    var terminatedCount = 0
    let request = SettingsHelperLaunchRequest(
      executableURL: missingExecutable,
      mode: .e2eDriver("ipc-missing"),
      loginItemStatus: .off
    )

    XCTAssertThrowsError(
      try FoundationSettingsHelperProcess(
        request: request,
        onEvent: { _ in eventCount += 1 },
        onTerminated: { terminatedCount += 1 }
      )
    )
    try await Task.sleep(for: .milliseconds(25))
    XCTAssertEqual(eventCount, 0)
    XCTAssertEqual(terminatedCount, 0)
  }

  func testActiveRoutingWorkUpdatesAppModelAndNotifiesActivityObserver() async throws {
    let routing = AppDelegateRoutingSpy()
    let model = makeModel(routing: routing)
    var activityCount = 0
    model.onRoutingActivity = { activityCount += 1 }

    XCTAssertFalse(model.hasActiveRoutingWork)

    model.accept(url: URL(string: "https://activity.fixture.invalid")!)
    XCTAssertEqual(activityCount, 1)

    routing.setActiveWork(true)
    XCTAssertTrue(model.hasActiveRoutingWork)
    XCTAssertEqual(activityCount, 2)

    routing.setActiveWork(false)
    XCTAssertFalse(model.hasActiveRoutingWork)
    XCTAssertEqual(activityCount, 3)

    try await model.openShortcutURL(
      URL(string: "https://shortcut-activity.fixture.invalid")!,
      in: "target",
      kind: .web
    )
    XCTAssertEqual(activityCount, 4)
  }

  #if !PICKVIA_E2E_AUTOMATION
    func testIdleTerminationStartsOnConfigurationRecoveryLaunch() throws {
      let stateRoot = FileManager.default.temporaryDirectory
        .appending(path: "pickvia-recovery-idle-\(UUID().uuidString)", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: stateRoot, withIntermediateDirectories: true)
      addTeardownBlock {
        try? FileManager.default.removeItem(at: stateRoot)
      }

      _ = NSApplication.shared
      let routing = AppDelegateRoutingSpy()
      let model = makeModel(
        configStore: AppDelegateConfigStoreStub(outcome: .recoveredCorruption(.initial)), routing: routing
      )
      model.loadForFastLaunch()
      XCTAssertEqual(model.configurationRecovery, .recoveredCorruption)

      let navigation = SettingsNavigation(destination: .general)
      navigation.menuBar.setShown(false)
      let launchScheduler = AppDelegateLaunchSchedulerSpy()
      var openedCount = 0
      let routeLauncher = RouteLauncher(
        browserLauncher: BrowserLauncher(
          trustedApplicationResolver: WorkspaceApplicationLocator(),
          processRunner: SystemProcessRunner(),
          workspace: SystemWorkspace(),
          executableValidator: FoundationExecutableValidator(),
          duckDuckGoRouter: DuckDuckGoProcessCoordinator(
            stateStore: DuckDuckGoManagedStateStore(rootDirectory: stateRoot),
            startsStartupCleanup: false,
            observesProcessExits: false
          )
        ),
        mailLauncher: MailLauncher(),
        fileLauncher: FileLauncher()
      )
      let delegate = AppDelegate(
        model: model,
        navigation: navigation,
        launchScheduler: launchScheduler,
        routeLauncher: routeLauncher,
        openSettings: { openedCount += 1 },
        startsIdleTermination: true
      )

      delegate.applicationDidFinishLaunching(
        Notification(name: NSApplication.didFinishLaunchingNotification)
      )
      XCTAssertEqual(openedCount, 0)
      launchScheduler.runNext()

      XCTAssertEqual(openedCount, 1)
      XCTAssertEqual(navigation.destination, .browsers)
      XCTAssertNotNil(model.onRoutingActivity)
      XCTAssertTrue(delegate.isIdleForTermination)
      routing.setActiveWork(true)
      XCTAssertFalse(delegate.isIdleForTermination)
      routing.setActiveWork(false)
      XCTAssertTrue(delegate.isIdleForTermination)
    }

    func testRecoveryLaunchDefersSettingsUntilActiveRoutingCompletesAndKeepsAppNonIdle() async throws {
      let routing = AppDelegateRoutingSpy()
      let model = makeModel(
        configStore: AppDelegateConfigStoreStub(outcome: .recoveredCorruption(.initial)),
        routing: routing
      )
      model.loadForFastLaunch()
      let navigation = SettingsNavigation(destination: .general)
      navigation.menuBar.setShown(false)
      let launchScheduler = AppDelegateLaunchSchedulerSpy()
      var openedCount = 0
      let delegate = AppDelegate(
        model: model,
        navigation: navigation,
        launchScheduler: launchScheduler,
        openSettings: { openedCount += 1 }
      )

      routing.setActiveWork(true)
      navigation.isRoutingPickerPresented = true
      delegate.applicationDidFinishLaunching(
        Notification(name: NSApplication.didFinishLaunchingNotification)
      )
      launchScheduler.runNext()

      XCTAssertEqual(openedCount, 0)
      XCTAssertFalse(delegate.isIdleForTermination)

      // Ending routing work while the chooser panel is still visible must keep Settings deferred.
      routing.setActiveWork(false)
      try await Task.sleep(for: .milliseconds(25))
      XCTAssertEqual(openedCount, 0)

      navigation.isRoutingPickerPresented = false
      let deadline = ContinuousClock.now + .seconds(2)
      while openedCount == 0 && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
      }

      XCTAssertEqual(openedCount, 1)
      XCTAssertEqual(navigation.destination, .browsers)
      XCTAssertTrue(delegate.isIdleForTermination)
    }

    func testRecoveryLaunchClearsDeferredSettingsWhenContextualSettingsOpens() async throws {
      let routing = AppDelegateRoutingSpy()
      let model = makeModel(
        configStore: AppDelegateConfigStoreStub(outcome: .failure(.readFailed)),
        routing: routing
      )
      model.loadForFastLaunch()
      let navigation = SettingsNavigation(destination: .general)
      let launchScheduler = AppDelegateLaunchSchedulerSpy()
      var openedCount = 0
      let delegate = AppDelegate(
        model: model,
        navigation: navigation,
        launchScheduler: launchScheduler,
        openSettings: { openedCount += 1 }
      )

      routing.setActiveWork(true)
      navigation.isRoutingPickerPresented = true
      delegate.applicationDidFinishLaunching(
        Notification(name: NSApplication.didFinishLaunchingNotification)
      )
      launchScheduler.runNext()
      XCTAssertEqual(openedCount, 0)

      model.chooserSettingsDidOpen(for: .web)
      try await Task.sleep(for: .milliseconds(25))

      routing.setActiveWork(false)
      navigation.isRoutingPickerPresented = false
      model.settingsDidClose()
      try await Task.sleep(for: .milliseconds(25))

      XCTAssertEqual(openedCount, 0)
    }

    func testColdURLLaunchDefersUpdaterStartUntilActiveRoutingAndChooserSettle() async throws {
      let routing = AppDelegateRoutingSpy()
      let model = makeModel(routing: routing)
      model.loadForFastLaunch()
      let navigation = SettingsNavigation()
      let scheduler = AppDelegateLaunchSchedulerSpy()
      let updater = AppDelegateUpdaterSpy()
      let delegate = AppDelegate(
        model: model,
        navigation: navigation,
        launchScheduler: scheduler,
        launchEventProvider: { nil },
        updater: updater,
        openSettings: {}
      )
      delegate.wireUpdater()

      let url = try XCTUnwrap(URL(string: "https://example.invalid/cold-launch"))
      routing.setActiveWork(true)
      navigation.isRoutingPickerPresented = true
      delegate.application(NSApplication.shared, open: [url])
      delegate.applicationDidFinishLaunching(
        Notification(name: NSApplication.didFinishLaunchingNotification)
      )
      scheduler.runNext()

      XCTAssertEqual(updater.startCallCount, 0)

      routing.setActiveWork(false)
      try await Task.sleep(for: .milliseconds(25))
      XCTAssertEqual(updater.startCallCount, 0)

      navigation.isRoutingPickerPresented = false
      let deadline = ContinuousClock.now + .seconds(2)
      while updater.startCallCount == 0 && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
      }
      XCTAssertEqual(updater.startCallCount, 1)
    }

    func testUpdaterPostponesRelaunchWhileRoutingOrChooserActiveAndResumesWhenIdle() async throws {
      let routing = AppDelegateRoutingSpy()
      let model = makeModel(routing: routing)
      model.loadForFastLaunch()
      model.ensureStartupDiscoveryCompleted()
      let navigation = SettingsNavigation()
      navigation.menuBar.setShown(false)
      let updater = AppDelegateUpdaterSpy()
      let delegate = AppDelegate(
        model: model,
        navigation: navigation,
        updater: updater,
        openSettings: {}
      )
      delegate.wireUpdater()

      var resumedCount = 0
      XCTAssertEqual(updater.onShouldPostponeRelaunch?({ resumedCount += 1 }), false)
      XCTAssertEqual(resumedCount, 0)

      routing.setActiveWork(true)
      navigation.isRoutingPickerPresented = true
      XCTAssertEqual(updater.onShouldPostponeRelaunch?({ resumedCount += 1 }), true)
      XCTAssertEqual(resumedCount, 0)
      XCTAssertFalse(delegate.isIdleForTermination)

      routing.setActiveWork(false)
      try await Task.sleep(for: .milliseconds(25))
      XCTAssertEqual(resumedCount, 0)

      navigation.isRoutingPickerPresented = false
      let deadline = ContinuousClock.now + .seconds(2)
      while resumedCount == 0 && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
      }
      XCTAssertEqual(resumedCount, 1)
      XCTAssertTrue(delegate.isIdleForTermination)
    }
  #endif

  private func makeModel(
    configStore: AppDelegateConfigStoreStub = AppDelegateConfigStoreStub(),
    routing: AppDelegateRoutingSpy = AppDelegateRoutingSpy(),
    defaultBrowser: AppModelTestDefaultBrowserSpy = AppModelTestDefaultBrowserSpy(),
    loginItem: AppDelegateLoginItemStub = AppDelegateLoginItemStub()
  ) -> AppModel {
    AppModel(
      configStore: configStore,
      browserCatalog: AppModelTestBrowserCatalogStub(),
      preferences: AppModelTestPreferencesStub(),
      defaultBrowser: defaultBrowser,
      loginItem: loginItem,
      routing: routing
    )
  }

  private func infoPlistURLSchemes() throws -> [String] {
    let urlTypes = try XCTUnwrap(infoPlist()["CFBundleURLTypes"] as? [[String: Any]])
    return urlTypes.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
  }

  private func infoPlist() throws -> [String: Any] {
    let data = try Data(contentsOf: repositoryRoot.appending(path: "Support/Info.plist"))
    return try XCTUnwrap(
      try PropertyListSerialization.propertyList(
        from: data,
        options: [],
        format: nil
      ) as? [String: Any]
    )
  }

  private var repositoryRoot: URL {
    URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
  }
}

private struct AppDelegateConfigStoreStub: ConfigStoring {
  let outcome: ConfigLoadOutcome

  init(outcome: ConfigLoadOutcome = .loaded(.initial)) {
    self.outcome = outcome
  }

  func load() throws -> PickViaConfig { .initial }
  func loadOutcome() -> ConfigLoadOutcome { outcome }
  func save(_ config: PickViaConfig) throws {}
}

#if !PICKVIA_E2E_AUTOMATION
  @MainActor
  private final class StubApplicationInstaller: ApplicationInstalling {
    private(set) var callCount = 0

    func installIfNeeded() -> Bool {
      callCount += 1
      return true
    }
  }
#endif

@MainActor
private final class StubSettingsHelperHandle: SettingsHelperProcessHandle {
  var isRunning = true
  var commands: [SettingsHostCommand] = []
  var terminatedCount = 0

  func send(_ command: SettingsHostCommand) {
    commands.append(command)
  }

  func terminate() {
    terminatedCount += 1
    isRunning = false
  }
}

@MainActor
private final class AppDelegateLoginItemStub: LoginItemServicing {
  var statusValue: LoginItemStatus = .off
  var setError: Error?
  var registrationStatus: LoginItemStatus { statusValue }
  var isEnabled: Bool { statusValue.isRegistered }
  func setEnabled(_ enabled: Bool) throws {
    if let setError { throw setError }
  }
}

@MainActor
private final class AppDelegateRoutingSpy: AppRouting {
  private(set) var acceptedURLs: [URL] = []
  private(set) var acceptedIntents: [RoutingIntent] = []
  private(set) var acceptedContexts: [RoutingContext] = []
  private(set) var contextualSettingsStates: [Bool] = []
  private(set) var refreshCurrentCallCount = 0
  var hasActiveWork = false
  var onWorkStateChange: (@MainActor (Bool) -> Void)?
  func setActiveWork(_ active: Bool) {
    hasActiveWork = active
    onWorkStateChange?(active)
  }
  func accept(_ invocation: RouteInvocation, context: RoutingContext) {
    acceptedURLs.append(invocation.route.url)
    acceptedIntents.append(invocation.intent)
    acceptedContexts.append(context)
  }
  func shortcutDestinations(for kind: RouteKind) -> RoutingTargetSnapshot { .init(applications: [], targets: []) }
  func openShortcutURL(_ url: URL, in targetID: RouteTarget.ID, kind: RouteKind) async throws {}
  func preview(_ url: URL) {}
  func refreshCurrent() { refreshCurrentCallCount += 1 }
  func setContextualChooserSettingsOpen(_ isOpen: Bool) {
    contextualSettingsStates.append(isOpen)
  }
  func excludeNewChooserRule(_ ruleID: RoutingRule.ID, for requestID: UUID) {}
}

@MainActor
private final class AppDelegateLaunchSchedulerSpy: AppLaunchScheduling {
  private(set) var scheduleCallCount = 0
  private var scheduledAction: (@MainActor @Sendable () -> Void)?

  func schedule(_ action: @escaping @MainActor @Sendable () -> Void) {
    scheduleCallCount += 1
    scheduledAction = action
  }

  func runNext() {
    let action = scheduledAction
    scheduledAction = nil
    action?()
  }
}

@MainActor
private final class AppWindowSpaceCoordinatorSpy: AppWindowSpaceCoordinating {
  private(set) var prepareVisibleWindowsForActivationCallCount = 0

  func prepareVisibleWindowsForActivation() {
    prepareVisibleWindowsForActivationCallCount += 1
  }
}

@MainActor
private final class AppDelegateUpdaterSpy: AppUpdating {
  var isSessionInProgress = false
  var automaticallyChecksForUpdates = true
  var onSessionStateChanged: (@MainActor () -> Void)?
  var onAutomaticChecksChanged: (@MainActor (Bool) -> Void)?
  var onWillInstallOrRelaunch: (@MainActor () -> Void)?
  var onShouldPostponeRelaunch: (@MainActor (@escaping @MainActor () -> Void) -> Bool)?
  private(set) var startCallCount = 0

  func startIfNeeded() {
    startCallCount += 1
  }

  func checkForUpdates() {}
}
