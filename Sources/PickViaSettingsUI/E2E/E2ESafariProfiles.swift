#if PICKVIA_E2E_AUTOMATION
  import AppKit
  import ApplicationServices
  import Foundation
  import PickViaCore
  import PickViaRuntime

  @MainActor
  final class E2ESafariProfiles {
    struct StubApplicationLocator: ApplicationLocating {
      let safariAppURL: URL

      func applicationURL(forBundleIdentifier bundleIdentifier: String) -> URL? {
        bundleIdentifier == "com.apple.Safari" ? safariAppURL : nil
      }

      func matchesBrowserInstallation(at application: URL, bundleIdentifier: String) -> Bool {
        bundleIdentifier == "com.apple.Safari"
          && installedBrowserBundleIdentifier(at: application) == "com.apple.Safari"
      }
    }

    struct BlockedWorkspace: WorkspaceOpening {
      func open(_ url: URL, withApplicationAt application: URL) async throws -> Int32 {
        throw LaunchFailure(message: "Unexpected ordinary workspace launch.")
      }
    }

    final class StubSafariProfileRouter: SafariProfileRouting, @unchecked Sendable {
      private let lock = NSLock()
      private let receiptsDirectory: URL
      private var items: [SafariProfileMenuItem]
      private(set) var openedProfileDeliveries: [(url: URL, menuIdentifier: String)] = []
      private(set) var unconfirmedAttempts = 0

      init(receiptsDirectory: URL, items: [SafariProfileMenuItem]) {
        self.receiptsDirectory = receiptsDirectory
        self.items = items
      }

      func refresh() async throws -> [SafariProfileMenuItem] {
        lock.withLock { items }
      }

      func removeProfile(_ identifier: String) {
        lock.withLock { items.removeAll { $0.identifier == identifier } }
      }

      func open(url: URL, applicationURL: URL, menuIdentifier: String) async throws -> Int32 {
        if url.host == "safari-unconfirmed.invalid" {
          lock.withLock { unconfirmedAttempts += 1 }
          throw SafariProfileError.deliveryUnconfirmed
        }
        guard url.host == "safari-profile.invalid" else {
          throw SafariProfileError.windowNotVerified
        }
        lock.withLock { openedProfileDeliveries.append((url: url, menuIdentifier: menuIdentifier)) }
        let record = [
          "receiver": ["com.apple.Safari|\(menuIdentifier)"],
          "urls": [url.absoluteString],
        ]
        try JSONEncoder().encode(record).write(
          to: receiptsDirectory.appending(path: UUID().uuidString + ".json"),
          options: .atomic
        )
        return ProcessInfo.processInfo.processIdentifier
      }
    }

    private let directory: URL
    private let suiteName: String
    private let defaults: UserDefaults
    let preferences: SafariProfilePreferences
    let router: StubSafariProfileRouter
    let catalog: BrowserCatalog
    let browserLauncher: BrowserLauncher

    init?(directory: URL, control: E2EControl) {
      guard Self.marker(directory.appending(path: "run-safari-profiles")) else { return nil }
      let stubApp = directory.appending(path: "SafariStub.app", directoryHint: .isDirectory)
      let contents = stubApp.appending(path: "Contents", directoryHint: .isDirectory)
      do {
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info: [String: Any] = [
          "CFBundleIdentifier": "com.apple.Safari",
          "CFBundleName": "Safari",
          "CFBundlePackageType": "APPL",
          "CFBundleExecutable": "Safari",
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plistData.write(to: contents.appending(path: "Info.plist"), options: .atomic)
      } catch {
        return nil
      }

      let suiteName = "dev.bozhenpeng.PickVia.E2E.Safari.\(directory.lastPathComponent)"
      guard let defaults = UserDefaults(suiteName: suiteName) else { return nil }
      defaults.removePersistentDomain(forName: suiteName)

      guard let work = SafariProfileMenuItem(identifier: "NewWorkWindow?isDefaultProfile=false"),
        let personal = SafariProfileMenuItem(identifier: "NewMy%20PersonalWindow?isDefaultProfile=false"),
        let safariDescriptor = BrowserDescriptor.descriptor(forBundleIdentifier: "com.apple.Safari")
      else { return nil }

      let preferences = SafariProfilePreferences(defaults: defaults, isAccessibilityTrusted: { true })
      let router = StubSafariProfileRouter(
        receiptsDirectory: directory.appending(path: "receipts", directoryHint: .isDirectory),
        items: [work, personal]
      )
      let locator = StubApplicationLocator(safariAppURL: stubApp)
      self.directory = directory
      self.suiteName = suiteName
      self.defaults = defaults
      self.preferences = preferences
      self.router = router
      self.catalog = BrowserCatalog(
        descriptors: [safariDescriptor],
        applicationLocator: locator,
        safariProfiles: { preferences.discoveredProfiles }
      )
      self.browserLauncher = BrowserLauncher(
        provenanceContext: E2EApplicationEnvironment.launchProvenanceContext(control: control),
        provenanceSink: E2ELaunchProvenanceWriter(fifo: control.provenanceFIFO),
        duckDuckGoStateDirectory: directory.appending(path: "DuckDuckGo", directoryHint: .isDirectory),
        workspace: BlockedWorkspace(),
        trustedApplicationResolver: locator,
        safariProfileRouter: router
      )
    }

    func run(
      model: AppModel,
      picker: ChooserPanelController,
      settingsAction: SettingsNavigationAction
    ) async {
      defer { defaults.removePersistentDomain(forName: suiteName) }
      let store = JSONConfigStore(directory: directory)
      let workID = "NewWorkWindow?isDefaultProfile=false"
      let personalID = "NewMy%20PersonalWindow?isDefaultProfile=false"

      do {
        guard settingsAction.open(.browsers) else {
          throw E2ENativeAccessibility.DriverError("open Browsers settings")
        }
        _ = try await E2ENativeAccessibility.wait("Settings window", stillActive: activeCheck) {
          settingsAction.navigation.settingsWindow.flatMap { $0.isVisible ? $0 : nil }
        }

        try await E2ENativeAccessibility.press("safari-find-profiles", stillActive: activeCheck)
        _ = try await E2ENativeAccessibility.wait("Safari profiles discovered", stillActive: activeCheck) { () -> Bool? in
          guard E2ENativeAccessibility.element("browsers-rescan") != nil,
            model.safariProfilesEnabled
          else { return nil }
          let hasWork = model.targets.contains { $0.profileIdentifier == workID && $0.availability == .available }
          let hasPersonal = model.targets.contains { $0.profileIdentifier == personalID && $0.availability == .available }
          return hasWork && hasPersonal ? true : nil
        }

        try await E2ENativeAccessibility.press("browsers-rescan", stillActive: activeCheck)
        _ = try await E2ENativeAccessibility.wait("Safari rescan completed", stillActive: activeCheck) {
          model.browserRescanSummary
        }
        let persistedAfterRescan = try store.load()
        guard persistedAfterRescan.targets.contains(where: { $0.profileIdentifier == workID && $0.availability == .available }),
          persistedAfterRescan.targets.contains(where: { $0.profileIdentifier == personalID && $0.availability == .available })
        else {
          throw E2ENativeAccessibility.DriverError("Safari profiles missing after rescan")
        }

        let manualID = try model.addManualTarget(
          browserID: "com.apple.Safari",
          profileIdentifier: workID,
          label: "Manual Safari Work",
          mode: .normal
        )
        _ = try await E2ENativeAccessibility.wait("manual Safari profile picker", stillActive: activeCheck) {
          E2ENativeAccessibility.element("manual-target-profile-\(manualID)") != nil ? true : nil
        }
        if E2ENativeAccessibility.element("manual-target-mode-\(manualID)") != nil {
          throw E2ENativeAccessibility.DriverError("Safari manual target unexpectedly showed mode picker")
        }
        try await E2ENativeAccessibility.selectPopupItem(
          id: "manual-target-profile-\(manualID)",
          optionTitle: "My Personal",
          stillActive: activeCheck
        )
        guard let manualTarget = model.targets.first(where: { $0.id == manualID }),
          manualTarget.profileIdentifier == personalID,
          manualTarget.profileDisplayName == "My Personal"
        else {
          throw E2ENativeAccessibility.DriverError("manual Safari target did not switch to My Personal")
        }

        // Route a valid URL through the real chooser -> BrowserLauncher -> StubSafariProfileRouter.
        let goodURL = URL(string: "https://safari-profile.invalid/path?a=one%20two&raw=%2F#frag%2B1")!
        model.accept(url: goodURL)
        let activeGood = try await E2ENativeAccessibility.wait("chooser for Safari profile", stillActive: activeCheck) {
          picker.activePickerForFixture.flatMap { $0.presentation.request.url == goodURL ? $0 : nil }
        }
        let goodRequestID = activeGood.presentation.request.id
        try await E2ENativeAccessibility.press("picker-target-\(manualID)", stillActive: activeCheck)
        _ = try await E2ENativeAccessibility.wait("Safari chooser settled", stillActive: activeCheck) {
          picker.requestIDForFixture != goodRequestID ? true : nil
        }

        // Route an unconfirmed URL: chooser must stay open with the error message and zero retries.
        let unconfirmedURL = URL(string: "https://safari-unconfirmed.invalid/test")!
        model.accept(url: unconfirmedURL)
        let activeBad = try await E2ENativeAccessibility.wait("chooser for unconfirmed Safari delivery", stillActive: activeCheck) {
          picker.activePickerForFixture.flatMap { $0.presentation.request.url == unconfirmedURL ? $0 : nil }
        }
        let badRequestID = activeBad.presentation.request.id
        try await E2ENativeAccessibility.press("picker-target-\(manualID)", stillActive: activeCheck)
        _ = try await E2ENativeAccessibility.wait("unconfirmed error displayed", stillActive: activeCheck) { () -> Bool? in
          guard let current = picker.activePickerForFixture,
            current.presentation.request.id == badRequestID,
            current.presentation.errorMessage == SafariProfileError.deliveryUnconfirmed.userMessage
          else { return nil }
          return true
        }
        if router.unconfirmedAttempts != 1 {
          throw E2ENativeAccessibility.DriverError("unexpected retry count \(router.unconfirmedAttempts)")
        }
        try sendEscape(to: activeBad.window)
        _ = try await E2ENativeAccessibility.wait("unconfirmed chooser cancelled", stillActive: activeCheck) {
          picker.requestIDForFixture != badRequestID ? true : nil
        }

        // Toggle Safari profiles OFF and verify discovered profiles become unavailable without collapsing to default.
        try await E2ENativeAccessibility.press("safari-profiles-toggle", stillActive: activeCheck)
        _ = try await E2ENativeAccessibility.wait("Safari profiles disabled", stillActive: activeCheck) { () -> Bool? in
          guard !model.safariProfilesEnabled else { return nil }
          let workDisabled = model.targets.contains {
            $0.profileIdentifier == workID && $0.origin == .detected && $0.availability == .unavailable
          }
          let defaultAvailable = model.targets.contains {
            $0.id == "com.apple.Safari||normal" && $0.availability == .available
          }
          return workDisabled && defaultAvailable ? true : nil
        }

        let disabledProfiles = model.targets.filter { $0.profileIdentifier != nil }
        _ = try await E2ENativeAccessibility.wait("disabled profile switch", stillActive: activeCheck) { () -> Bool? in
          guard let toggle = E2ENativeAccessibility.element("browser-show-target-\(manualID)"),
            E2ENativeAccessibility.attribute(toggle, kAXEnabledAttribute) as? Bool == false,
            E2ENativeAccessibility.attribute(toggle, kAXValueAttribute) as? Int == 1,
            let normal = E2ENativeAccessibility.element("browser-show-target-com.apple.Safari||normal"),
            E2ENativeAccessibility.attribute(normal, kAXEnabledAttribute) as? Bool == true
          else { return nil }
          return true
        }

        try await model.userRequestedRescan()
        let persistedAfterDisabledRescan = try store.load()
        guard persistedAfterDisabledRescan.targets.filter({ $0.profileIdentifier != nil }) == disabledProfiles else {
          throw E2ENativeAccessibility.DriverError("disabled Safari profiles changed after rescan")
        }

        try await E2ENativeAccessibility.press("safari-find-profiles", stillActive: activeCheck)
        _ = try await E2ENativeAccessibility.wait("Safari profiles restored", stillActive: activeCheck) { () -> Bool? in
          guard model.safariProfilesVerified,
            model.targets.first(where: { $0.id == manualID }) == manualTarget,
            let toggle = E2ENativeAccessibility.element("browser-show-target-\(manualID)"),
            E2ENativeAccessibility.attribute(toggle, kAXEnabledAttribute) as? Bool == true
          else { return nil }
          return true
        }

        try model.setTargetEnabled(id: manualID, isEnabled: false)
        router.removeProfile(personalID)
        _ = try await model.refreshSafariProfiles()
        // Rebuild from persisted choices without a live menu read, as on relaunch.
        model.setSafariProfilesEnabled(false)
        model.setSafariProfilesEnabled(true)
        guard !model.safariProfilesVerified,
          model.targets.first(where: { $0.id == manualID })?.availability == .unavailable
        else {
          throw E2ENativeAccessibility.DriverError("missing manual Safari profile")
        }
        _ = try await E2ENativeAccessibility.wait("unavailable profile name", stillActive: activeCheck) { () -> Bool? in
          guard let picker = E2ENativeAccessibility.element("manual-target-profile-\(manualID)"),
            let value = E2ENativeAccessibility.attribute(picker, kAXValueAttribute) as? String,
            value.contains("My Personal")
          else { return nil }
          return true
        }
        try await E2ENativeAccessibility.selectPopupItem(
          id: "manual-target-profile-\(manualID)", optionTitle: "Work", stillActive: activeCheck
        )
        guard let rebound = model.targets.first(where: { $0.id == manualID }),
          rebound.profileIdentifier == workID, rebound.availability == .available,
          !rebound.isEnabled, rebound.label == manualTarget.label
        else {
          throw E2ENativeAccessibility.DriverError("reassign hidden Safari target")
        }

        try writeReport(
          Report(
            pid: ProcessInfo.processInfo.processIdentifier,
            ok: true,
            unconfirmedAttempts: router.unconfirmedAttempts,
            error: nil
          ),
          stage: "complete"
        )
      } catch is CancellationError {
        return
      } catch {
        let message = (error as? E2ENativeAccessibility.DriverError)?.stage ?? String(describing: error)
        try? writeReport(
          Report(
            pid: ProcessInfo.processInfo.processIdentifier,
            ok: false,
            unconfirmedAttempts: router.unconfirmedAttempts,
            error: message
          ),
          stage: "failed"
        )
      }
    }

    private func sendEscape(to panel: NSWindow) throws {
      guard let event = NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: panel.windowNumber,
        context: nil,
        characters: "\u{1b}",
        charactersIgnoringModifiers: "\u{1b}",
        isARepeat: false,
        keyCode: 53
      ) else {
        throw E2ENativeAccessibility.DriverError("create Escape event")
      }
      NSApp.sendEvent(event)
    }

    private var activeCheck: () -> Bool {
      { Self.marker(self.directory.appending(path: "run-safari-profiles")) }
    }

    private static func marker(_ url: URL) -> Bool {
      let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
      return values?.isRegularFile == true && values?.isSymbolicLink == false && values?.fileSize == 0
    }

    private func writeReport(_ report: Report, stage: String) throws {
      try JSONEncoder().encode(report).write(
        to: directory.appending(path: "safari-profiles-\(stage).json"), options: .atomic)
    }

    private struct Report: Encodable {
      let pid: Int32
      let ok: Bool
      let unconfirmedAttempts: Int
      let error: String?
    }
  }
#endif
