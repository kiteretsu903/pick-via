#if PICKVIA_E2E_AUTOMATION
  import AppKit
  import ApplicationServices
  import Foundation
  import PickViaCore
  import PickViaRuntime

  /// A finite check of the shipping language menu and its existing Settings scene.
  @MainActor
  final class E2ECoreSettings {
    private let directory: URL
    private let action: SettingsNavigationAction

    init(directory: URL, action: SettingsNavigationAction) {
      self.directory = directory
      self.action = action
    }

    func run() async {
      let defaults = UserDefaults.standard
      let domain = Bundle.main.bundleIdentifier!
      let baseline = defaults.persistentDomain(forName: domain) ?? [:]
      let originalLanguage = action.model.languageSelection
      let originalPreferences = preferences
      do {
        try PropertyListSerialization.data(fromPropertyList: baseline, format: .binary, options: 0)
          .write(to: directory.appending(path: "core-settings-preferences-before.plist"), options: .atomic)
        guard L10n.languages.count == 80, action.open(.general) else { throw Failure("open localized Settings") }
        let window = try await wait("Settings window") {
          self.action.navigation.settingsWindow.flatMap { $0.isVisible ? $0 : nil }
        }
        _ = try await languagePopup()
        try write(Report(locales: L10n.languages.map(\.code)), stage: "ready")
        for language in L10n.languages {
          try await select(language.name, code: language.code)
          let expected = ["General", "Browsers", "Mail", "Files", "About"].map {
            L10n.translate($0, locale: language.code)
          }
          let controls = ["Make PickVia Default Again", "Refresh Status", "Show PickVia in the menu bar",
            "Launch PickVia at login", "Show URL in browser chooser", "Chooser size", "Reduce picker animation"].map {
            L10n.translate($0, locale: language.code)
          }
          _ = try await wait("localized sidebar \(language.code)") {
            let text = Set(E2ENativeAccessibility.elements().flatMap(self.text))
            return self.action.model.languageSelection == language.code
              && (expected + controls).allSatisfy(text.contains) ? true : nil
          }
          let popup = try await languagePopup()
          guard value(of: popup) == language.name, action.navigation.destination == .general,
            preferences == originalPreferences, let screen = window.screen,
            screen.visibleFrame.insetBy(dx: -1, dy: -1).contains(window.frame) else {
            throw Failure("selected language, controls and window bounds \(language.code)")
          }
          let capture: String?
          if ["de", "ar", "zh-Hant"].contains(language.code) {
            try verifySidebarDirection(language, popup: popup)
            capture = try captureContent(of: window, language: language.code)
          } else { capture = nil }
          try write(Report(locales: [language.code], sidebar: expected, controls: controls,
            selectedName: value(of: popup),
            rightToLeft: language.isRightToLeft, capture: capture), stage: "locale-\(language.code)")
        }
        let restoreName = L10n.languages.first { $0.code == originalLanguage }?.name ?? L10n.tr("System Default")
        try await select(restoreName, code: originalLanguage)
        _ = try await wait("restore original language") { self.action.model.languageSelection == originalLanguage ? true : nil }
        let after = defaults.persistentDomain(forName: domain) ?? [:]
        try PropertyListSerialization.data(fromPropertyList: after, format: .binary, options: 0)
          .write(to: directory.appending(path: "core-settings-preferences-after.plist"), options: .atomic)
        guard NSDictionary(dictionary: baseline).isEqual(to: after) else { throw Failure("persistent preferences changed") }
        window.close()
        try write(Report(locales: L10n.languages.map(\.code), persistentDomainUnchanged: true), stage: "complete")
      } catch {
        try? write(Report(error: (error as? Failure)?.stage ?? String(describing: error)), stage: "failed")
      }
    }

    private var preferences: [String] {
      [String(action.model.showsURLInChooser), String(action.model.chooserDensity.rawValue),
        String(action.model.reducesPickerMotion), String(action.model.usesLiquidGlass), String(action.navigation.menuBar.showsMenuBarItem)]
    }

    private func languagePopup() async throws -> AXUIElement {
      try await wait("native language popup") {
        E2ENativeAccessibility.element("app-language-picker")
      }
    }

    private func select(_ name: String, code: String) async throws {
      let popup = try await languagePopup()
      let selection = MenuSelection(popup: popup)
      let expected = Set(L10n.languages.map(\.name) + [L10n.tr("System Default")])
      let timer = Timer(timeInterval: 0.08, repeats: true) { timer in
        let finished = MainActor.assumeIsolated {
          selection.attempts += 1
          let menu = E2ENativeAccessibility.elements(in: selection.popup).first { node in
            self.role(of: node) == kAXMenuRole
              && Set(E2ENativeAccessibility.elements(in: node).filter { self.role(of: $0) == kAXMenuItemRole }
                .flatMap(self.text)).isSuperset(of: expected)
          }
          if let menu, let item = E2ENativeAccessibility.elements(in: menu).first(where: {
            self.role(of: $0) == kAXMenuItemRole && self.text($0).contains(name)
          }) {
            selection.succeeded = AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
            if selection.succeeded { return true }
          }
          if selection.attempts == 50 {
            try? self.write(Report(error: "native language menu item \(name)"), stage: "failed")
            return true
          }
          return false
        }
        if finished { timer.invalidate() }
      }
      RunLoop.main.add(timer, forMode: .common)
      defer { timer.invalidate() }
      let result = AXUIElementPerformAction(popup, kAXPressAction as CFString)
      guard result == .success else { throw Failure("open native language menu: AX error \(result.rawValue)") }
      _ = try await wait("press native language item \(name)") { selection.succeeded ? true : nil }
      _ = try await wait("closed native language menu \(name)") { () -> Bool? in
        let selectedTitle = code == L10n.system ? L10n.tr("System Default") : name
        guard self.action.model.languageSelection == code,
          let current = E2ENativeAccessibility.element("app-language-picker"), self.value(of: current) == selectedTitle else { return nil }
        return E2ENativeAccessibility.elements(in: current).contains { self.role(of: $0) == kAXMenuRole } ? nil : true
      }
      // The AX action completes before AppKit finishes dismissing its tracking menu.
      try await Task.sleep(for: .milliseconds(120))
    }

    private func verifySidebarDirection(_ language: AppLanguage, popup: AXUIElement) throws {
      let label = L10n.translate("Browsers", locale: language.code)
      guard let sidebar = E2ENativeAccessibility.elements().first(where: { text($0).contains(label) }) else {
        throw Failure("native sidebar geometry \(language.code)")
      }
      let side = try frame(of: sidebar)
      let control = try frame(of: popup)
      guard side.width > 0, control.width > 0,
        language.isRightToLeft ? side.midX > control.maxX : side.midX < control.minX else {
        throw Failure("native sidebar direction \(language.code)")
      }
    }

    private func captureContent(of window: NSWindow, language: String) throws -> String {
      guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
        throw Failure("Settings content bitmap \(language)")
      }
      view.cacheDisplay(in: view.bounds, to: bitmap)
      guard let png = bitmap.representation(using: .png, properties: [:]) else { throw Failure("Settings PNG \(language)") }
      let name = "core-settings-\(language).png"
      try png.write(to: directory.appending(path: name), options: .atomic)
      return name
    }

    private func role(of node: AXUIElement) -> String? {
      E2ENativeAccessibility.attribute(node, kAXRoleAttribute) as? String
    }

    private func value(of node: AXUIElement) -> String? {
      E2ENativeAccessibility.attribute(node, kAXValueAttribute) as? String
    }

    private func text(_ node: AXUIElement) -> [String] {
      [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute].compactMap {
        E2ENativeAccessibility.attribute(node, $0) as? String
      }
    }

    private func frame(of node: AXUIElement) throws -> CGRect {
      guard let position = E2ENativeAccessibility.attribute(node, kAXPositionAttribute),
        let size = E2ENativeAccessibility.attribute(node, kAXSizeAttribute),
        CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else {
        throw Failure("native control geometry")
      }
      var point = CGPoint.zero
      var extent = CGSize.zero
      guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &point),
        AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &extent) else {
        throw Failure("native control bounds")
      }
      return CGRect(origin: point, size: extent)
    }

    private func wait<Value>(_ stage: String, _ read: () -> Value?) async throws -> Value {
      let deadline = ContinuousClock.now + .seconds(12)
      while ContinuousClock.now < deadline {
        if let value = read() { return value }
        try await Task.sleep(for: .milliseconds(40))
      }
      throw Failure(stage)
    }

    private func write(_ report: Report, stage: String) throws {
      try JSONEncoder().encode(report).write(to: directory.appending(path: "core-settings-\(stage).json"), options: .atomic)
    }

    private struct Report: Encodable {
      let pid = ProcessInfo.processInfo.processIdentifier
      var locales: [String]? = nil
      var sidebar: [String]? = nil
      var controls: [String]? = nil
      var selectedName: String? = nil
      var rightToLeft: Bool? = nil
      var capture: String? = nil
      var persistentDomainUnchanged: Bool? = nil
      var error: String? = nil
    }

    @MainActor
    private final class MenuSelection {
      let popup: AXUIElement
      var succeeded = false
      var attempts = 0
      init(popup: AXUIElement) { self.popup = popup }
    }

    private struct Failure: Error { let stage: String; init(_ stage: String) { self.stage = stage } }
  }

#endif
