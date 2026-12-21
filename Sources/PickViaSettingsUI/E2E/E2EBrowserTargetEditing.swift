#if PICKVIA_E2E_AUTOMATION
  import AppKit
  import ApplicationServices
  import Foundation
  import PickViaCore
  import PickViaRuntime

  @MainActor
  final class E2EBrowserTargetEditing {
    struct Fixture: BrowserDiscovering, MailDiscovering, RouteLaunching {
      private struct Receiver: Sendable {
        let fixtureBundleID: String
        let browserBundleID: String
        let name: String
        let appURL: URL
        let profiles: [DiscoveredProfile]
      }

      private let receivers: [Receiver]

      init?(control: E2EControl) {
        let specs: [(role: String, browserID: String, profiles: [DiscoveredProfile])] = [
          (
            "Work",
            "com.google.Chrome",
            [
              DiscoveredProfile(identifier: "Profile 1", displayName: "Work", directoryURL: nil),
              DiscoveredProfile(identifier: "Profile 2", displayName: "Personal", directoryURL: nil),
            ]
          ),
          (
            "Personal",
            "com.microsoft.edgemac",
            [
              DiscoveredProfile(identifier: "Profile 1", displayName: "Edge Work", directoryURL: nil)
            ]
          ),
        ]
        var receivers: [Receiver] = []
        for spec in specs {
          let identifier = "dev.bozhenpeng.PickVia.E2E.Receiver" + spec.role
          let name = spec.role + " Receiver"
          let app = control.applicationSupportDirectory.appending(
            path: name + ".app", directoryHint: .isDirectory)
          let executable = app.appending(path: "Contents/MacOS/Receiver")
          guard app.resolvingSymlinksInPath() == app.standardizedFileURL,
            let bundle = Bundle(url: app), bundle.bundleIdentifier == identifier,
            bundle.executableURL?.standardizedFileURL == executable.standardizedFileURL,
            executable.resolvingSymlinksInPath() == executable.standardizedFileURL,
            FileManager.default.isExecutableFile(atPath: executable.path)
          else { return nil }
          receivers.append(
            Receiver(
              fixtureBundleID: identifier,
              browserBundleID: spec.browserID,
              name: spec.browserID == "com.google.Chrome" ? "Google Chrome" : "Microsoft Edge",
              appURL: app,
              profiles: spec.profiles
            )
          )
        }
        self.receivers = receivers
      }

      func scanResult() -> BrowserScanResult {
        BrowserScanResult(
          browsers: receivers.map { receiver in
            DiscoveredBrowser(
              application: RoutedApplication(
                id: receiver.browserBundleID,
                displayName: receiver.name,
                bundleIdentifier: receiver.browserBundleID,
                capabilities: [.browser(family: .chromium, isAvailable: true)],
                applicationURL: receiver.appURL
              ),
              profiles: receiver.profiles,
              metadataStatus: .loaded,
              privateModeIsAvailable: true
            )
          }
        )
      }

      func reconcile(discovered: [DiscoveredBrowser], with config: PickViaConfig) -> PickViaConfig {
        BrowserCatalog.reconcile(discovered: discovered, with: config)
      }

      func scanResult() -> MailScanResult { MailScanResult(applications: []) }

      func reconcile(_ scan: MailScanResult, with config: PickViaConfig) -> PickViaConfig {
        MailCatalog.reconcile(scan, with: config)
      }

      func launch(
        url: URL,
        application: RoutedApplication,
        target: RouteTarget,
        discoveredChromiumProfile: RouteTarget?
      ) async throws {
        guard target.isEnabled,
          target.availability == .available,
          target.applicationID == application.id,
          let scheme = url.scheme?.lowercased(),
          scheme == "http" || scheme == "https",
          url.host == "manual-edit.invalid",
          let receiver = receivers.first(where: {
            $0.appURL.resolvingSymlinksInPath().standardizedFileURL.path
              == application.applicationURL.resolvingSymlinksInPath().standardizedFileURL.path
          })
        else {
          throw LaunchFailure(message: "Target outside the manual editing fixture.")
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.allowsRunningApplicationSubstitution = false
        let launched = try await NSWorkspace.shared.open(
          [url], withApplicationAt: receiver.appURL, configuration: configuration)
        guard launched.bundleIdentifier == receiver.fixtureBundleID else {
          throw LaunchFailure(message: "Unexpected manual editing fixture receiver.")
        }
      }
    }

    private let directory: URL
    let fixture: Fixture

    init?(directory: URL, control: E2EControl) {
      guard Self.marker(directory.appending(path: "run-browser-target-editing")),
        let fixture = Fixture(control: control)
      else { return nil }
      self.directory = directory
      self.fixture = fixture
    }

    func run(
      model: AppModel,
      picker: ChooserPanelController,
      settingsAction: SettingsNavigationAction
    ) async {
      let store = JSONConfigStore(directory: directory)
      do {
        let phase = try String(
          contentsOf: directory.appending(path: "browser-target-editing-phase"), encoding: .utf8
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        if phase == "first" {
          guard settingsAction.open(.browsers) else {
            throw E2ENativeAccessibility.DriverError("open Browsers settings")
          }
          _ = try await E2ENativeAccessibility.wait("Settings window", stillActive: activeCheck) {
            settingsAction.navigation.settingsWindow.flatMap { $0.isVisible ? $0 : nil }
          }

          let chromeID = try model.addManualTarget(
            browserID: "com.google.Chrome",
            profileIdentifier: "Profile 1",
            label: "Custom Chrome",
            mode: .normal
          )
          _ = try await E2ENativeAccessibility.wait("manual Chrome controls", stillActive: activeCheck) {
            E2ENativeAccessibility.element("manual-target-profile-\(chromeID)") != nil
              && E2ENativeAccessibility.element("manual-target-mode-\(chromeID)") != nil ? true : nil
          }

          for detected in model.targets where detected.origin == .detected {
            if E2ENativeAccessibility.element("manual-target-profile-\(detected.id)") != nil
              || E2ENativeAccessibility.element("manual-target-mode-\(detected.id)") != nil
            {
              throw E2ENativeAccessibility.DriverError("detected target exposed inline pickers")
            }
          }

          try await E2ENativeAccessibility.selectPopupItem(
            id: "manual-target-profile-\(chromeID)",
            optionTitle: "Personal",
            stillActive: activeCheck
          )
          try verifyTarget(
            id: chromeID, profileIdentifier: "Profile 2", profileDisplayName: "Personal",
            mode: .normal, model: model, store: store
          )

          try await E2ENativeAccessibility.selectPopupItem(
            id: "manual-target-profile-\(chromeID)",
            optionTitle: "Browser Default",
            stillActive: activeCheck
          )
          try verifyTarget(
            id: chromeID, profileIdentifier: nil, profileDisplayName: nil,
            mode: .normal, model: model, store: store
          )

          try await E2ENativeAccessibility.selectPopupItem(
            id: "manual-target-profile-\(chromeID)",
            optionTitle: "Personal",
            stillActive: activeCheck
          )
          try verifyTarget(
            id: chromeID, profileIdentifier: "Profile 2", profileDisplayName: "Personal",
            mode: .normal, model: model, store: store
          )

          try await E2ENativeAccessibility.selectPopupItem(
            id: "manual-target-mode-\(chromeID)",
            optionTitle: "Private",
            stillActive: activeCheck
          )
          try verifyTarget(
            id: chromeID, profileIdentifier: "Profile 2", profileDisplayName: "Personal",
            mode: .private, model: model, store: store
          )

          try await E2ENativeAccessibility.selectPopupItem(
            id: "manual-target-mode-\(chromeID)",
            optionTitle: "Normal",
            stillActive: activeCheck
          )
          try verifyTarget(
            id: chromeID, profileIdentifier: "Profile 2", profileDisplayName: "Personal",
            mode: .normal, model: model, store: store
          )

          let edgeID = try model.addManualTarget(
            browserID: "com.microsoft.edgemac",
            profileIdentifier: "Profile 1",
            label: "Custom Edge",
            mode: .normal
          )
          _ = try await E2ENativeAccessibility.wait("manual Edge profile control", stillActive: activeCheck) {
            E2ENativeAccessibility.element("manual-target-profile-\(edgeID)") != nil ? true : nil
          }
          if E2ENativeAccessibility.element("manual-target-mode-\(edgeID)") != nil {
            throw E2ENativeAccessibility.DriverError("Edge profile+Private mode picker unexpectedly shown")
          }

          try await E2ENativeAccessibility.selectPopupItem(
            id: "manual-target-profile-\(edgeID)",
            optionTitle: "Browser Default",
            stillActive: activeCheck
          )
          try verifyTarget(
            id: edgeID, profileIdentifier: nil, profileDisplayName: nil,
            mode: .normal, model: model, store: store
          )
          _ = try await E2ENativeAccessibility.wait("Edge mode picker after Browser Default", stillActive: activeCheck) {
            E2ENativeAccessibility.element("manual-target-mode-\(edgeID)") != nil ? true : nil
          }

          try writeReport(
            Report(
              pid: ProcessInfo.processInfo.processIdentifier,
              ok: true,
              chromeTargetID: chromeID,
              edgeTargetID: edgeID,
              error: nil
            ),
            stage: "first"
          )
        } else if phase == "restart" {
          guard let manualChrome = model.targets.first(where: {
            $0.origin == .manual && $0.applicationID == "com.google.Chrome" && $0.label == "Custom Chrome"
          }) else {
            throw E2ENativeAccessibility.DriverError("missing persisted manual Chrome target")
          }
          try verifyTarget(
            id: manualChrome.id,
            profileIdentifier: "Profile 2",
            profileDisplayName: "Personal",
            mode: .normal,
            model: model,
            store: store
          )

          let url = URL(string: "https://manual-edit.invalid/check?k=v#frag")!
          model.accept(url: url)
          let active = try await E2ENativeAccessibility.wait("chooser for manual target", stillActive: activeCheck) {
            picker.activePickerForFixture.flatMap { $0.presentation.request.url == url ? $0 : nil }
          }
          let requestID = active.presentation.request.id
          try await E2ENativeAccessibility.press("picker-target-\(manualChrome.id)", stillActive: activeCheck)
          _ = try await E2ENativeAccessibility.wait("chooser settled", stillActive: activeCheck) {
            picker.requestIDForFixture != requestID ? true : nil
          }

          try writeReport(
            Report(
              pid: ProcessInfo.processInfo.processIdentifier,
              ok: true,
              chromeTargetID: manualChrome.id,
              edgeTargetID: nil,
              error: nil
            ),
            stage: "restart"
          )
        } else {
          throw E2ENativeAccessibility.DriverError("unknown phase")
        }
      } catch is CancellationError {
        return
      } catch {
        let message = (error as? E2ENativeAccessibility.DriverError)?.stage ?? String(describing: error)
        try? writeReport(
          Report(pid: ProcessInfo.processInfo.processIdentifier, ok: false, chromeTargetID: nil, edgeTargetID: nil, error: message),
          stage: "failed"
        )
      }
    }

    private func verifyTarget(
      id: RouteTarget.ID,
      profileIdentifier: String?,
      profileDisplayName: String?,
      mode: BrowserMode,
      model: AppModel,
      store: JSONConfigStore
    ) throws {
      let persisted = try store.load()
      for candidate in [model.targets.first { $0.id == id }, persisted.targets.first { $0.id == id }] {
        guard let target = candidate,
          target.profileIdentifier == profileIdentifier,
          target.profileDisplayName == profileDisplayName,
          target.mode == mode,
          target.availability == .available
        else {
          throw E2ENativeAccessibility.DriverError("persisted manual target mismatch for \(id)")
        }
      }
    }

    private var activeCheck: () -> Bool {
      { Self.marker(self.directory.appending(path: "run-browser-target-editing")) }
    }

    private static func marker(_ url: URL) -> Bool {
      let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
      return values?.isRegularFile == true && values?.isSymbolicLink == false && values?.fileSize == 0
    }

    private func writeReport(_ report: Report, stage: String) throws {
      try JSONEncoder().encode(report).write(
        to: directory.appending(path: "browser-target-editing-\(stage).json"), options: .atomic)
    }

    private struct Report: Encodable {
      let pid: Int32
      let ok: Bool
      let chromeTargetID: String?
      let edgeTargetID: String?
      let error: String?
    }
  }
#endif
