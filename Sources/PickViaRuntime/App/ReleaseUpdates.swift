import Foundation
import Observation
import PickViaCore

@MainActor
@Observable
package final class ReleaseUpdates {
  package private(set) var hasUnreadNotes = false
  package private(set) var automaticallyChecksForUpdates: Bool
  package let installed: PickViaReleaseVersion?
  package let installedVersionLabel: String?
  package let installedNotes: URL?

  @ObservationIgnored private var storeReadVersion: ((String) -> Bool)?
  @ObservationIgnored package var onCheckForUpdates: (@MainActor () -> Void)?
  @ObservationIgnored package var onSetAutomaticChecks: (@MainActor (Bool) -> Void)?

  package init(
    installedVersion: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
    automaticallyChecksForUpdates: Bool = true
  ) {
    let installed = installedVersion.flatMap(PickViaReleaseVersion.init)
    self.installed = installed
    self.installedVersionLabel = installed == nil ? nil : installedVersion
    self.installedNotes = installedVersion.flatMap(PickViaRelease.notes(forInstalledVersion:))
    self.automaticallyChecksForUpdates = automaticallyChecksForUpdates
  }

  static func hasPriorSetup(_ preferences: any PreferencesStoring) -> Bool {
    preferences.integer(forKey: PreferenceKey.onboardingStep) != nil
      || preferences.integer(forKey: PreferenceKey.onboardingVersion) != nil
  }

  func configureNotes(previousVersion: String?, existingSetup: Bool, store: @escaping (String) -> Bool) {
    guard let installed else { return }
    storeReadVersion = store
    if let previous = previousVersion.flatMap(PickViaReleaseVersion.init) {
      hasUnreadNotes = installed > previous
    } else if existingSetup {
      hasUnreadNotes = true
    } else {
      _ = store(installed.label)
    }
  }

  package func markNotesRead() {
    guard let installed, hasUnreadNotes, storeReadVersion?(installed.label) == true else { return }
    hasUnreadNotes = false
  }

  package func checkForUpdates() {
    onCheckForUpdates?()
  }

  package func setAutomaticChecks(_ enabled: Bool) {
    guard automaticallyChecksForUpdates != enabled else { return }
    automaticallyChecksForUpdates = enabled
    onSetAutomaticChecks?(enabled)
  }

  package func applyAutomaticChecksFromHost(_ enabled: Bool) {
    automaticallyChecksForUpdates = enabled
  }
}
