import AppKit
import Foundation
import Observation
import PickViaCore

@MainActor
@Observable
public final class SettingsNavigation {
  public var destination: SettingsDestination {
    didSet { if destination != .files { selectedFileHandler = nil } }
  }
  var selectedFileHandler: FileHandler.ID?
  let releaseUpdates = ReleaseUpdates()
  let menuBar = MenuBarPresence()
  var isRoutingPickerPresented = false
  @ObservationIgnored weak var settingsWindow: NSWindow?

  public init(destination: SettingsDestination = .general) {
    self.destination = destination
  }

  func canShowReleaseControls(model: AppModel) -> Bool {
    model.canPresentOrdinaryAppSurface && !isRoutingPickerPresented
  }


}

@MainActor
struct SettingsNavigationAction {
  let model: AppModel
  let navigation: SettingsNavigation
  let openSettings: @MainActor () -> Void

  var isEnabled: Bool {
    model.canPresentOrdinaryAppSurface
  }

  var canOpenAbout: Bool { navigation.canShowReleaseControls(model: model) }

  @discardableResult
  func open(_ destination: SettingsDestination) -> Bool {
    guard (destination == .about ? canOpenAbout : isEnabled) else { return false }
    navigation.destination = destination
    openSettings()
    return true
  }


}

@MainActor
struct AboutAction {
  let model: AppModel
  let navigation: SettingsNavigation
  let showAboutPanel: @MainActor () -> Void

  var isEnabled: Bool {
    navigation.canShowReleaseControls(model: model)
  }

  @discardableResult
  func show() -> Bool {
    guard isEnabled else { return false }
    showAboutPanel()
    return true
  }
}

@MainActor
struct BrowserSettingsRecovery {
  let navigation: SettingsNavigation
  let openSettings: @MainActor () -> Void

  func open() {
    navigation.destination = .browsers
    openSettings()
  }
}
