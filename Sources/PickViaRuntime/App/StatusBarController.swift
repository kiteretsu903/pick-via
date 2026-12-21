import AppKit
import Foundation
import Observation
import PickViaCore

@MainActor
private final class StatusMenuActionBox: NSObject {
  let run: @MainActor () -> Void

  init(_ run: @escaping @MainActor () -> Void) {
    self.run = run
  }

  @objc func performAction(_ sender: Any?) {
    MainActor.assumeIsolated { run() }
  }
}

@MainActor
package final class StatusBarController: NSObject, NSMenuDelegate {
  private let model: AppModel
  private let navigation: SettingsNavigation
  private let settingsNavigationAction: SettingsNavigationAction
  private let aboutAction: AboutAction
  private let openClipboardLinks: @MainActor () -> Void
  private let checkForUpdates: @MainActor () -> Void
  private let continueHandoffFixture: (@MainActor () -> Void)?
  private let terminateApp: @MainActor () -> Void
  private let bundle: Bundle

  private var statusItem: NSStatusItem?
  private let menu = NSMenu()
  private var isStarted = false
  private var isStopped = false

  package init(
    model: AppModel,
    navigation: SettingsNavigation,
    settingsNavigationAction: SettingsNavigationAction,
    aboutAction: AboutAction,
    openClipboardLinks: @escaping @MainActor () -> Void,
    checkForUpdates: @escaping @MainActor () -> Void,
    continueHandoffFixture: (@MainActor () -> Void)? = nil,
    terminateApp: @escaping @MainActor () -> Void = { NSApp.terminate(nil) },
    bundle: Bundle = .main
  ) {
    self.model = model
    self.navigation = navigation
    self.settingsNavigationAction = settingsNavigationAction
    self.aboutAction = aboutAction
    self.openClipboardLinks = openClipboardLinks
    self.checkForUpdates = checkForUpdates
    self.continueHandoffFixture = continueHandoffFixture
    self.terminateApp = terminateApp
    self.bundle = bundle
    super.init()
    menu.autoenablesItems = false
    menu.delegate = self
  }

  package func start() {
    guard !isStarted, !isStopped else { return }
    isStarted = true
    syncStatusItem()
    observeMenuBarState()
  }

  package func stop() {
    isStopped = true
    if let statusItem {
      NSStatusBar.system.removeStatusItem(statusItem)
      self.statusItem = nil
    }
  }

  package func buildMenu() -> NSMenu {
    let testMenu = NSMenu()
    testMenu.autoenablesItems = false
    populateMenu(testMenu)
    return testMenu
  }

  public func menuNeedsUpdate(_ menu: NSMenu) {
    populateMenu(menu)
  }

  private func syncStatusItem() {
    guard !isStopped else { return }
    if navigation.menuBar.showsMenuBarItem {
      if statusItem == nil {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.menu = menu
        statusItem = item
      }
      if let button = statusItem?.button {
        button.image = PickViaMenuBarIcon.statusImage(
          for: navigation.menuBar.appearance, bundle: bundle)
        button.imageScaling = .scaleProportionallyDown
        button.setAccessibilityLabel("PickVia")
      }
    } else if let statusItem {
      NSStatusBar.system.removeStatusItem(statusItem)
      self.statusItem = nil
    }
  }

  private func observeMenuBarState() {
    guard !isStopped else { return }
    withObservationTracking {
      _ = navigation.menuBar.showsMenuBarItem
      _ = navigation.menuBar.appearance
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in
        guard let self, !self.isStopped else { return }
        self.syncStatusItem()
        self.observeMenuBarState()
      }
    }
  }

  private func populateMenu(_ targetMenu: NSMenu) {
    targetMenu.removeAllItems()

    #if PICKVIA_E2E_AUTOMATION
      if ProcessInfo.processInfo.environment["PICKVIA_E2E_MANUAL_UI"] == "1",
        let rawURL = ProcessInfo.processInfo.environment["PICKVIA_E2E_MANUAL_URL"],
        let url = URL(string: rawURL),
        url.scheme == "http", url.host == "127.0.0.1"
      {
        addItem(to: targetMenu, title: "Open Local E2E Test Page") { [model] in
          model.accept(
            url: url.appending(queryItems: [URLQueryItem(name: "request", value: UUID().uuidString)])
          )
        }
      }
      if ProcessInfo.processInfo.environment["PICKVIA_E2E_POLICY_FIXTURES"] == "1",
        let continueHandoffFixture
      {
        addItem(to: targetMenu, title: "Continue Handoff Fixture", run: continueHandoffFixture)
      }
    #endif

    if model.needsProfileAccessPermission {
      addItem(
        to: targetMenu,
        title: L10n.tr("Allow Profile Access…"),
        symbolName: "lock.shield",
        isEnabled: settingsNavigationAction.isEnabled
      ) { [settingsNavigationAction] in
        _ = settingsNavigationAction.open(.browsers)
      }
      targetMenu.addItem(.separator())
    }

    addItem(
      to: targetMenu,
      title: L10n.tr("Open Settings…"),
      symbolName: "gearshape",
      keyEquivalent: ",",
      isEnabled: settingsNavigationAction.isEnabled
    ) { [settingsNavigationAction] in
      _ = settingsNavigationAction.open(.general)
    }

    addItem(
      to: targetMenu,
      title: L10n.tr("Open Links from Clipboard"),
      symbolName: "doc.on.clipboard",
      run: openClipboardLinks
    )

    addItem(
      to: targetMenu,
      title: L10n.tr("Test Browser Chooser…"),
      symbolName: "globe"
    ) { [model] in
      model.previewChooser(kind: .web)
    }

    addItem(
      to: targetMenu,
      title: L10n.tr("Rescan Browsers"),
      symbolName: "arrow.clockwise",
      isEnabled: !model.isRescanningBrowsers
    ) { [model] in
      Task { _ = try? await model.userRequestedRescan() }
    }

    addItem(
      to: targetMenu,
      title: L10n.tr("Test Mail Chooser…"),
      symbolName: "envelope"
    ) { [model] in
      model.previewChooser(kind: .mail)
    }

    addItem(
      to: targetMenu,
      title: L10n.tr("Rescan Mail Apps"),
      symbolName: "arrow.clockwise",
      isEnabled: !model.isRescanningMail
    ) { [model] in
      _ = try? model.userRequestedMailRescan()
    }

    targetMenu.addItem(.separator())

    addItem(
      to: targetMenu,
      title: Self.aboutTitle(installedVersionLabel: navigation.releaseUpdates.installedVersionLabel),
      isEnabled: aboutAction.isEnabled
    ) { [aboutAction] in
      _ = aboutAction.show()
    }

    if navigation.releaseUpdates.hasUnreadNotes {
      addItem(
        to: targetMenu,
        title: L10n.tr("What's New…"),
        symbolName: "sparkles",
        isEnabled: settingsNavigationAction.canOpenAbout
      ) { [settingsNavigationAction] in
        _ = settingsNavigationAction.open(.about)
      }
    }

    addItem(
      to: targetMenu,
      title: L10n.tr("Check for Updates…"),
      symbolName: "arrow.down.circle",
      isEnabled: settingsNavigationAction.canOpenAbout && navigation.releaseUpdates.installed != nil,
      run: checkForUpdates
    )

    targetMenu.addItem(.separator())

    addItem(
      to: targetMenu,
      title: L10n.tr("Quit PickVia"),
      symbolName: "power",
      keyEquivalent: "q",
      run: terminateApp
    )
  }

  package static func aboutTitle(installedVersionLabel: String?) -> String {
    let about = L10n.tr("About PickVia")
    if let installedVersionLabel {
      return "\(about) (\(installedVersionLabel))"
    }
    return about
  }

  private func addItem(
    to targetMenu: NSMenu,
    title: String,
    symbolName: String? = nil,
    keyEquivalent: String = "",
    isEnabled: Bool = true,
    run: @escaping @MainActor () -> Void
  ) {
    let box = StatusMenuActionBox(run)
    let item = NSMenuItem(
      title: title,
      action: #selector(StatusMenuActionBox.performAction(_:)),
      keyEquivalent: keyEquivalent
    )
    item.target = box
    item.representedObject = box
    item.isEnabled = isEnabled
    if let symbolName {
      item.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
    }
    targetMenu.addItem(item)
  }
}
