import Foundation
import Observation
import PickViaCore

@MainActor
@Observable
package final class ReleaseUpdates {
  package enum Status: Equatable {
    case idle, checking, upToDate, available(PickViaRelease), failed(PickViaRelease.CheckError)
  }

  package private(set) var status: Status = .idle
  package private(set) var hasUnreadNotes = false
  package let installed: PickViaReleaseVersion?
  package let installedVersionLabel: String?
  package let installedNotes: URL?

  @ObservationIgnored private var load: @Sendable () async throws -> PickViaRelease
  @ObservationIgnored private var storeReadVersion: ((String) -> Bool)?

  package init(
    installedVersion: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
    load: @escaping @Sendable () async throws -> PickViaRelease = PickViaRelease.latest
  ) {
    let installed = installedVersion.flatMap(PickViaReleaseVersion.init)
    self.installed = installed
    self.installedVersionLabel = installed == nil ? nil : installedVersion
    self.installedNotes = installedVersion.flatMap(PickViaRelease.notes(forInstalledVersion:))
    self.load = load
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

  package func check() async {
    guard status != .checking, let installed else { return }
    status = .checking
    do {
      let latest = try await load()
      try Task.checkCancellation()
      status = latest.version > installed ? .available(latest) : .upToDate
    } catch is CancellationError {
      status = .idle
    } catch let error as PickViaRelease.CheckError {
      status = .failed(error)
    } catch {
      status = .failed(.connection)
    }
  }

  #if PICKVIA_E2E_AUTOMATION
    func configureFixture(directory: URL, port: UInt16, existingSetup: Bool) {
      if port > 0 { load = { try await PickViaRelease.fixtureLatest(port: port) } }
      let path = directory.appending(path: "release-notes-read.txt")
      let previousVersion = try? String(contentsOf: path, encoding: .utf8)
      configureNotes(previousVersion: previousVersion, existingSetup: existingSetup) { version in
        do {
          try Data(version.utf8).write(to: path, options: .atomic)
          return true
        } catch { return false }
      }
    }
  #endif
}
