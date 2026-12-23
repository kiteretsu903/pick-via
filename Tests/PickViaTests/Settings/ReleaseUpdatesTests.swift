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

  @Test func checkAndAutomaticToggleForwardToHostWithoutEchoingHostUpdates() {
    let updates = ReleaseUpdates(installedVersion: "1.5.1", automaticallyChecksForUpdates: true)
    var checkCount = 0
    var toggledValues: [Bool] = []
    updates.onCheckForUpdates = { checkCount += 1 }
    updates.onSetAutomaticChecks = { toggledValues.append($0) }

    updates.checkForUpdates()
    #expect(checkCount == 1)

    updates.setAutomaticChecks(false)
    #expect(updates.automaticallyChecksForUpdates == false)
    #expect(toggledValues == [false])

    // Setting the same value is a no-op; host sync updates state without echoing back.
    updates.setAutomaticChecks(false)
    #expect(toggledValues == [false])
    updates.applyAutomaticChecksFromHost(true)
    #expect(updates.automaticallyChecksForUpdates == true)
    #expect(toggledValues == [false])
  }
}
