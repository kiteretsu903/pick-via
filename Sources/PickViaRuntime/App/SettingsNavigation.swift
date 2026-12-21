import AppKit
import Foundation
import Observation
import PickViaCore

public enum SettingsDestination: String, CaseIterable, Codable, Identifiable, Sendable {
  case general
  case browsers
  case mail
  case files
  case about

  public var id: Self { self }
  public var title: String {
    switch self {
    case .general: L10n.tr("General")
    case .browsers: L10n.tr("Browsers")
    case .mail: L10n.tr("Mail")
    case .files: L10n.tr("Files")
    case .about: L10n.tr("About")
    }
  }

  public var systemImage: String {
    switch self {
    case .general: "gearshape.fill"
    case .browsers: "globe"
    case .mail: "envelope.fill"
    case .files: "doc.on.doc.fill"
    case .about: "info.circle.fill"
    }
  }
}

@MainActor
@Observable
public final class SettingsNavigation {
  public var destination: SettingsDestination {
    didSet { if destination != .files { selectedFileHandler = nil } }
  }
  package var selectedFileHandler: FileHandler.ID?
  package let releaseUpdates: ReleaseUpdates
  package let menuBar = MenuBarPresence()
  package var isRoutingPickerPresented = false
  @ObservationIgnored package weak var settingsWindow: NSWindow?
  @ObservationIgnored package var openWelcome: @MainActor () -> Void = {}
  @ObservationIgnored package var dismissWelcome: @MainActor () -> Void = {}

  public convenience init(destination: SettingsDestination = .general) {
    self.init(destination: destination, releaseUpdates: ReleaseUpdates())
  }

  package init(
    destination: SettingsDestination = .general,
    releaseUpdates: ReleaseUpdates
  ) {
    self.destination = destination
    self.releaseUpdates = releaseUpdates
  }

  package func canShowReleaseControls(model: AppModel) -> Bool {
    !isRoutingPickerPresented && !model.isContextualChooserSettingsSessionActive
  }
}

@MainActor
package struct SettingsNavigationAction {
  package let model: AppModel
  package let navigation: SettingsNavigation
  package let openSettings: @MainActor () -> Void

  package init(
    model: AppModel,
    navigation: SettingsNavigation,
    openSettings: @escaping @MainActor () -> Void
  ) {
    self.model = model
    self.navigation = navigation
    self.openSettings = openSettings
  }

  package var isEnabled: Bool { true }

  package var canOpenAbout: Bool { navigation.canShowReleaseControls(model: model) }

  @discardableResult
  package func open(_ destination: SettingsDestination) -> Bool {
    guard (destination == .about ? canOpenAbout : isEnabled) else { return false }
    model.ensureStartupDiscoveryCompleted()
    navigation.destination = destination
    openSettings()
    return true
  }
}

@MainActor
package struct AboutAction {
  package let model: AppModel
  package let navigation: SettingsNavigation
  package let showAboutPanel: @MainActor () -> Void

  package init(
    model: AppModel,
    navigation: SettingsNavigation,
    showAboutPanel: @escaping @MainActor () -> Void
  ) {
    self.model = model
    self.navigation = navigation
    self.showAboutPanel = showAboutPanel
  }

  package var isEnabled: Bool {
    navigation.canShowReleaseControls(model: model)
  }

  @discardableResult
  package func show() -> Bool {
    guard isEnabled else { return false }
    model.ensureStartupDiscoveryCompleted()
    showAboutPanel()
    return true
  }
}

@MainActor
package struct BrowserSettingsRecovery {
  package let navigation: SettingsNavigation
  package let openSettings: @MainActor () -> Void

  package init(
    navigation: SettingsNavigation,
    openSettings: @escaping @MainActor () -> Void
  ) {
    self.navigation = navigation
    self.openSettings = openSettings
  }

  package func open() {
    navigation.destination = .browsers
    openSettings()
  }
}
