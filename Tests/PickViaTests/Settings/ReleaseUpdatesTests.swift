import Foundation
import Testing

@testable import PickViaRuntime
@testable import PickViaCore

@MainActor
struct ReleaseUpdatesTests {
  @Test func setupUpgradeDowngradeAndAcknowledgmentPreserveTheVersion() {
    var stored: String?
    let initial = ReleaseUpdates(installedVersion: "1.2.0")
    initial.configureNotes(previousVersion: nil, existingSetup: false) { stored = $0; return true }
    #expect(!initial.hasUnreadNotes)
    #expect(stored == "1.2.0")
    let upgrade = ReleaseUpdates(installedVersion: "1.10.0")
    upgrade.configureNotes(previousVersion: stored, existingSetup: true) { stored = $0; return true }
    #expect(upgrade.hasUnreadNotes)
    #expect(stored == "1.2.0")
    upgrade.markNotesRead()
    #expect(!upgrade.hasUnreadNotes)
    #expect(stored == "1.10.0")
    let downgrade = ReleaseUpdates(installedVersion: "1.2.0")
    downgrade.configureNotes(previousVersion: stored, existingSetup: true) { stored = $0; return true }
    downgrade.markNotesRead()
    #expect(!downgrade.hasUnreadNotes)
    #expect(stored == "1.10.0")
  }

  @Test func existingSetupGetsNotesAndAWriteFailureKeepsThemUnread() {
    let migrated = ReleaseUpdates(installedVersion: "1.5.1")
    migrated.configureNotes(previousVersion: nil, existingSetup: true) { _ in false }
    #expect(migrated.hasUnreadNotes)
    migrated.markNotesRead()
    #expect(migrated.hasUnreadNotes)
  }

  @Test func checkDistinguishesNewEqualOlderAndOffline() async throws {
    let release = try PickViaRelease.decode(Data(#"{"tag_name":"v1.10.0","draft":false,"prerelease":false}"#.utf8))
    let previous = ReleaseUpdates(installedVersion: "1.9.9", load: { release })
    #expect(previous.status == .idle)
    await previous.check()
    #expect(previous.status == .available(release))
    for version in ["1.10.0", "2.0.0"] {
      let current = ReleaseUpdates(installedVersion: version, load: { release })
      await current.check()
      #expect(current.status == .upToDate)
    }
    let offline = ReleaseUpdates(installedVersion: "1.9.9", load: { throw PickViaRelease.CheckError.connection })
    await offline.check()
    #expect(offline.status == .failed(.connection))
  }
}
