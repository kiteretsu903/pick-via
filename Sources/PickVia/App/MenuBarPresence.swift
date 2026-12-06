import Foundation
import Observation

enum MenuBarAppearance: Int, CaseIterable {
  case pickVia, compact
}

@MainActor
@Observable
final class MenuBarPresence {
  private(set) var showsMenuBarItem = true
  private(set) var appearance = MenuBarAppearance.pickVia
  private(set) var isTemporarilyRevealed = false

  @ObservationIgnored private var preferences: (any PreferencesStoring)?
  @ObservationIgnored private var hideAfterRecovery: Task<Void, Never>?
  @ObservationIgnored private var recordScene: ((String, String) -> Void)?
  private let revealDuration: Duration

  init(revealDuration: Duration = .seconds(5)) {
    self.revealDuration = revealDuration
  }

  var isInserted: Bool {
    get { showsMenuBarItem || isTemporarilyRevealed }
    set {
      if !newValue { setShown(false) }
    }
  }

  func configure(preferences: any PreferencesStoring, recordScene: ((String, String) -> Void)? = nil) {
    self.preferences = preferences
    self.recordScene = recordScene
    showsMenuBarItem = preferences.bool(forKey: PreferenceKey.showsMenuBarItem) ?? true
    appearance = preferences.integer(forKey: PreferenceKey.menuBarAppearance).flatMap(MenuBarAppearance.init(rawValue:)) ?? .pickVia
  }

  func setShown(_ shown: Bool) {
    if showsMenuBarItem != shown {
      showsMenuBarItem = shown
      preferences?.set(shown, forKey: PreferenceKey.showsMenuBarItem)
    }
    endRecovery()
  }

  func setAppearance(_ appearance: MenuBarAppearance) {
    guard self.appearance != appearance else { return }
    self.appearance = appearance
    preferences?.set(appearance.rawValue, forKey: PreferenceKey.menuBarAppearance)
  }

  func prepareForSettings(using opener: SettingsSceneOpener) {
    if !isInserted { isTemporarilyRevealed = true }
    opener.open { [weak self] in self?.startRecoveryTimer() }
  }

  func sceneInstallationChanged(_ attached: Bool) {
    recordScene?("menu-bar-label", attached ? "attached" : "detached")
    if attached { sceneInsertionChanged(isInserted) }
  }

  func sceneInsertionChanged(_ inserted: Bool) { recordScene?("menu-bar-insertion", inserted ? "on" : "off") }

  private func startRecoveryTimer() {
    guard isTemporarilyRevealed else { return }
    hideAfterRecovery?.cancel()
    let duration = revealDuration
    hideAfterRecovery = Task { [weak self] in
      do { try await Task.sleep(for: duration) } catch { return }
      self?.endRecovery()
    }
  }

  private func endRecovery() {
    hideAfterRecovery?.cancel()
    hideAfterRecovery = nil
    isTemporarilyRevealed = false
  }
}
