#if PICKVIA_E2E_AUTOMATION
  import AppKit
  import PickViaCore

  @MainActor
  struct E2EFirefoxChooser {
    nonisolated private static let bundleID = "org.mozilla.firefox"
    private static let markerName = "run-firefox-browser-level-picker"
    private static let numberKeyCodes: [UInt16] = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25]
    private static let letterKeyCodes: [UInt16] = [
      0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6,
    ]

    private struct Case {
      let name: String
      let value: String
      var mode: BrowserMode { name.hasPrefix("private-") ? .private : .normal }
      var targetID: String { "\(E2EFirefoxChooser.bundleID)||\(mode.rawValue)" }

      func address(port: UInt16) -> String {
        let page = name == "private-reopen" ? "private-cold" : name
        return "http://127.0.0.1:\(port)/\(page)/guide%2Fsample?value=\(value)%2Btest&tag=x&tag=y#\(name)%23exact"
      }
    }

    private let control: E2EControl
    private let port: UInt16
    private let requiresKeyWindow: Bool
    private var root: URL { control.applicationSupportDirectory }

    init?(control: E2EControl, environment: [String: String]) {
      let root = control.applicationSupportDirectory
      guard root.lastPathComponent.hasPrefix("pickvia-e2e-browser-fixture-"),
        environment["CFFIXED_USER_HOME"] == root.path,
        control.expectedBundleIdentifier == Self.bundleID,
        control.targetID == "\(Self.bundleID)||\(control.expectedMode.rawValue)",
        Self.isMarker(root.appending(path: Self.markerName)) else { return nil }
      let file = root.appending(path: "private-port")
      let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
      guard values?.isRegularFile == true, values?.isSymbolicLink == false, let size = values?.fileSize,
        (4...5).contains(size), let text = try? String(contentsOf: file, encoding: .utf8),
        let port = UInt16(text), port >= 1024, String(port) == text else { return nil }
      self.control = control
      self.port = port
      requiresKeyWindow = Self.isMarker(root.appending(path: "firefox-chooser-requires-key"))
    }

    func run(_ picker: ChooserPanelController, requestSettled: @MainActor (UUID) -> Bool) async {
      let cases = control.expectedMode == .normal
        ? [Case(name: "normal-cold", value: "five"), Case(name: "normal-warm", value: "six"),
           Case(name: "normal-reopen", value: "seven")]
        : [Case(name: "private-cold", value: "one"), Case(name: "private-warm", value: "two"),
           Case(name: "normal", value: "three"), Case(name: "private-reopen", value: "four")]
      do {
        for scenario in cases {
          try await select(scenario, in: picker, requestSettled: requestSettled)
        }
        try write("settled")
      } catch is CancellationError {
        try? write("settled")
      } catch let error as UnsettledRoute {
        try? write("failed", error: "routing did not settle for \(error.scenario)")
      } catch {
        try? write("failed", error: (error as? Failure)?.stage ?? "write result")
        try? write("settled")
      }
    }

    private func select(_ scenario: Case, in picker: ChooserPanelController,
      requestSettled: @MainActor (UUID) -> Bool
    ) async throws {
      let address = scenario.address(port: port)
      let active = try await waitFor("pending \(scenario.name)") { () -> ChooserPanelController.E2EPickerState? in
        guard let active = picker.activePickerForFixture,
          active.presentation.request.url.absoluteString == address else { return nil }
        return active
      }
      let presentation = active.presentation
      let firefox = presentation.rows.filter { $0.targetID.hasPrefix(Self.bundleID + "||") }
      let distinctLabels = presentation.distinctLabels(styles: active.styles)
      let labels = firefox.compactMap { row -> String? in
        guard let target = presentation.target(for: row), let options = target.browserOptions,
          options.profileIdentifier == nil, options.profileDisplayName == nil, options.profileIdentity == nil,
          options.profileLaunchPath == nil,
          let app = presentation.application(for: target.applicationID),
          app.bundleIdentifier == Self.bundleID, app.applicationURL.path == "/Applications/Firefox.app"
        else { return nil }
        return distinctLabels[row.targetID] ?? ChooserPresentation.label(for: target,
          applicationName: app.displayName, style: active.styles[target.id])
      }
      let targets = firefox.map(\.targetID)
      let expectedTargets = Set(["\(Self.bundleID)||normal", "\(Self.bundleID)||private"])
      guard presentation.kind == .web, !presentation.request.isPreview, presentation.request.intent == .applyRules,
        presentation.selectedIndex == nil, presentation.errorMessage == nil, presentation.displayURL == address,
        targets.count == 2, Set(targets) == expectedTargets, labels.count == 2,
        let row = firefox.first(where: { $0.targetID == scenario.targetID }), let shortcut = row.shortcut,
        let keyCode = Self.keyCode(for: shortcut) else { throw Failure(stage: "Firefox rows for \(scenario.name)") }
      let pending = Pending(requestID: presentation.request.id, url: address, targets: targets, labels: labels,
        selectedTarget: row.targetID, shortcut: shortcut.label, keyWindow: active.window.isKeyWindow && NSApp.keyWindow === active.window)
      try write("ready-\(scenario.name)", pending: pending)
      _ = try await waitFor("approval for \(scenario.name)") {
        Self.isMarker(root.appending(path: "firefox-chooser-continue-\(scenario.name)")) ? true : nil
      }
      guard let current = picker.activePickerForFixture, current.window === active.window,
        current.presentation == presentation, current.styles == active.styles
      else { throw Failure(stage: "unchanged picker for \(scenario.name)") }
      let keyWindowAtDispatch = current.window.isKeyWindow && NSApp.keyWindow === current.window
      guard !requiresKeyWindow || keyWindowAtDispatch else { throw Failure(stage: "keyboard focus at selection") }
      let character = shortcut.label.lowercased()
      guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: active.window.windowNumber, context: nil,
        characters: character, charactersIgnoringModifiers: character, isARepeat: false,
        keyCode: keyCode), event.window === active.window
      else { throw Failure(stage: "scoped AppKit key for \(scenario.name)") }
      NSApp.sendEvent(event)
      // Once a key has been sent, let the selected route settle even if the driver aborts.
      do {
        _ = try await waitFor("settle \(scenario.name)", requiresMarker: false) {
          requestSettled(presentation.request.id) ? true : nil
        }
      } catch { throw UnsettledRoute(scenario: scenario.name) }
      guard !active.window.isVisible else { throw Failure(stage: "close after selecting \(scenario.name)") }
      try write("selected-\(scenario.name)", pending: pending, keyWindowAtDispatch: keyWindowAtDispatch)
    }

    private static func keyCode(for shortcut: ChooserShortcut) -> UInt16? {
      switch shortcut {
      case .number(let value):
        return numberKeyCodes.indices.contains(value) ? numberKeyCodes[value] : nil
      case .letter(let value):
        guard let ascii = value.asciiValue, (65...90).contains(ascii) else { return nil }
        return letterKeyCodes[Int(ascii) - 65]
      }
    }

    private static func isMarker(_ url: URL) -> Bool {
      let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
      return values?.isRegularFile == true && values?.isSymbolicLink == false && values?.fileSize == 0
    }

    private func waitFor<Value>(_ stage: String, requiresMarker: Bool = true, _ read: () -> Value?) async throws -> Value {
      let deadline: ContinuousClock.Instant = .now + .seconds(30)
      while .now < deadline {
        guard !requiresMarker || Self.isMarker(root.appending(path: Self.markerName)) else { throw CancellationError() }
        if let value = read() { return value }
        try await Task.sleep(for: .milliseconds(50))
      }
      throw Failure(stage: stage)
    }

    private func write(_ stage: String, pending: Pending? = nil, keyWindowAtDispatch: Bool? = nil,
      error: String? = nil
    ) throws {
      let report = Report(pid: ProcessInfo.processInfo.processIdentifier, session: control.sessionNonce,
        pending: pending, keyWindowAtDispatch: keyWindowAtDispatch, error: error)
      try JSONEncoder().encode(report).write(to: root.appending(path: "firefox-chooser-\(stage).json"), options: .atomic)
    }

    private struct Pending: Encodable {
      let requestID: UUID
      let url: String
      let targets: [String]
      let labels: [String]
      let selectedTarget: String
      let shortcut: String
      let keyWindow: Bool
    }

    private struct Report: Encodable {
      let pid: Int32
      let session: String
      let pending: Pending?
      let keyWindowAtDispatch: Bool?
      let error: String?
    }

    private struct Failure: Error { let stage: String }
    private struct UnsettledRoute: Error { let scenario: String }
  }
#endif
