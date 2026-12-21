import Foundation
import Observation

package enum MenuBarAppearance: Int, CaseIterable, Sendable {
  case pickVia, compact
}

@MainActor
@Observable
package final class MenuBarPresence {
  package private(set) var showsMenuBarItem = true
  package private(set) var appearance = MenuBarAppearance.pickVia

  @ObservationIgnored private var preferences: (any PreferencesStoring)?
  @ObservationIgnored private var onChanged: (@MainActor () -> Void)?

  package init() {}

  package func configure(
    preferences: any PreferencesStoring,
    onChanged: (@MainActor () -> Void)? = nil
  ) {
    self.preferences = preferences
    self.onChanged = onChanged
    reloadFromPreferences()
  }

  package func reloadFromPreferences() {
    guard let preferences else { return }
    showsMenuBarItem = preferences.bool(forKey: PreferenceKey.showsMenuBarItem) ?? true
    appearance =
      preferences.integer(forKey: PreferenceKey.menuBarAppearance).flatMap(
        MenuBarAppearance.init(rawValue:)) ?? .pickVia
  }

  package func setShown(_ shown: Bool) {
    guard showsMenuBarItem != shown else { return }
    showsMenuBarItem = shown
    preferences?.set(shown, forKey: PreferenceKey.showsMenuBarItem)
    onChanged?()
  }

  package func setAppearance(_ appearance: MenuBarAppearance) {
    guard self.appearance != appearance else { return }
    self.appearance = appearance
    preferences?.set(appearance.rawValue, forKey: PreferenceKey.menuBarAppearance)
    onChanged?()
  }
}
