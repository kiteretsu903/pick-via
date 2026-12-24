import Foundation
import Testing

@testable import PickViaCore

@Suite("DuckDuckGo process coordinator")
struct DuckDuckGoProcessCoordinatorTests {
  @Test func ordinaryRoutingDoesNotRunPrivateCompatibilityChecks() async throws {
    let checker = SequenceDuckDuckGoCompatibility(values: [.unsupported])
    let fixture = try CoordinatorFixture(compatibilityChecker: checker, unmanagedPIDs: [6001])
    defer { fixture.removeRoot() }
    let link = URL(string: "https://example.com/ordinary")!

    try await fixture.coordinator.open(url: link, applicationURL: fixture.applicationURL, mode: .normal)

    #expect(checker.receivedURLs.isEmpty)
    #expect(await fixture.events.invocations == [.init(event: .openURL(link), processIdentifier: 6001)])
  }

  @Test func firstPrivateRouteLaunchesIsolatedHomeThenSendsURL() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    defer { fixture.removeRoot() }
    let link = URL(string: "https://example.com/fire?q=1#top")!

    let pid = try await fixture.coordinator.open(
      url: link,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(pid == fixture.nextLaunch.processIdentifier)
    let launch = try #require(await fixture.applications.launches.only)
    #expect(launch.createsNewApplicationInstance)
    #expect(launch.urls.isEmpty)
    #expect(launch.arguments == ["-ApplePersistenceIgnoreState", "YES"])
    #expect(!launch.activates)
    let customHome = try #require(launch.environment["CFFIXED_USER_HOME"])
    let sessionID = try #require(fixture.sessionDirectoryNames().only)
    #expect(customHome == fixture.root.appending(path: sessionID).appending(path: "Home").path)
    #expect(await fixture.events.invocations == [.init(event: .openURL(link), processIdentifier: pid)])
    #expect(await fixture.applications.activatedPIDs == [pid])

    let loaded = try fixture.realStore.sessions()
    let saved = try #require(loaded.only)
    guard case .valid(let record) = saved else {
      Issue.record("Expected valid saved Session.json v2 record")
      return
    }
    #expect(record.record.schemaVersion == 2)
    #expect(record.record.processIdentifier == pid)
    #expect(record.record.launchDate == fixture.nextLaunch.launchDate)
  }

  @Test func validManagedProcessIsReusedForPrivateMode() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire, existingManagedPIDs: [7001])
    defer { fixture.removeRoot() }
    let link = URL(string: "https://example.com/reuse")!

    let pid = try await fixture.coordinator.open(
      url: link,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(pid == 7001)
    #expect(await fixture.applications.launches.isEmpty)
    #expect(await fixture.events.invocations == [.init(event: .openURL(link), processIdentifier: 7001)])
    #expect(await fixture.applications.activatedPIDs == [7001])
  }

  @Test func newestManagedProcessIsReused() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire, existingManagedPIDs: [7001, 7002])
    defer { fixture.removeRoot() }

    let pid = try await fixture.coordinator.open(
      url: URL(string: "https://example.com/newest")!,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(pid == 7002)
    #expect(await fixture.events.invocations.map(\.processIdentifier) == [7002])
  }

  @Test func ordinaryRouteExcludesManagedPIDsAndUsesNewestUnmanaged() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      existingManagedPIDs: [7001, 7002],
      unmanagedPIDs: [8001, 8002]
    )
    defer { fixture.removeRoot() }
    let link = URL(string: "https://example.com/ordinary")!

    let pid = try await fixture.coordinator.open(
      url: link,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    #expect(pid == 8002)
    #expect(await fixture.applications.launches.isEmpty)
    #expect(await fixture.events.invocations == [.init(event: .openURL(link), processIdentifier: 8002)])
  }

  @Test func ordinaryStartsNewInstanceOnlyWhenEveryRunningProcessIsManaged() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire, existingManagedPIDs: [7001])
    defer { fixture.removeRoot() }
    let link = URL(string: "https://example.com/real-home")!

    let pid = try await fixture.coordinator.open(
      url: link,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    #expect(pid == fixture.nextLaunch.processIdentifier)
    let launch = try #require(await fixture.applications.launches.only)
    #expect(launch.createsNewApplicationInstance)
    #expect(launch.urls == [link])
    #expect(launch.environment.isEmpty)
    #expect(launch.activates)
    #expect(await fixture.events.invocations.isEmpty)
  }

  @Test func concurrentPrivateRoutesSerializeAroundFirstLaunch() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire, suspendsLaunch: true)
    defer { fixture.removeRoot() }
    let firstURL = URL(string: "https://example.com/first")!
    let secondURL = URL(string: "https://example.com/second")!

    let first = Task {
      try await fixture.coordinator.open(url: firstURL, applicationURL: fixture.applicationURL, mode: .private)
    }
    await fixture.applications.waitUntilLaunchCount(1)
    let second = Task {
      try await fixture.coordinator.open(url: secondURL, applicationURL: fixture.applicationURL, mode: .private)
    }
    for _ in 0..<20 { await Task.yield() }
    await fixture.applications.resumeSuspendedLaunches()

    let firstPID = try await first.value
    let secondPID = try await second.value
    #expect(firstPID == secondPID)
    #expect(await fixture.applications.launches.count == 1)
    #expect(
      await fixture.events.invocations == [
        .init(event: .openURL(firstURL), processIdentifier: firstPID),
        .init(event: .openURL(secondURL), processIdentifier: firstPID),
      ]
    )
  }

  @Test func cancelledQueuedRouteDoesNotLaunchOrSendEvents() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire, suspendsLaunch: true)
    defer { fixture.removeRoot() }
    let firstURL = URL(string: "https://example.com/first")!

    let first = Task {
      try await fixture.coordinator.open(url: firstURL, applicationURL: fixture.applicationURL, mode: .private)
    }
    await fixture.applications.waitUntilLaunchCount(1)
    let queued = Task {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/cancelled")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    for _ in 0..<20 { await Task.yield() }
    queued.cancel()
    await fixture.applications.resumeSuspendedLaunches()

    _ = try await first.value
    await #expect(throws: CancellationError.self) { try await queued.value }
    #expect(await fixture.applications.launches.count == 1)
    #expect(await fixture.events.invocations.map(\.event) == [.openURL(firstURL)])
  }

  @Test(arguments: [DuckDuckGoBuildCompatibility.ordinaryOnly, .unsupported])
  func nonFireBuildRejectsPrivateModeWithoutFallback(
    compatibility: DuckDuckGoBuildCompatibility
  ) async throws {
    let fixture = try CoordinatorFixture(compatibility: compatibility)
    defer { fixture.removeRoot() }
    let expectedError: DuckDuckGoRoutingError =
      compatibility == .unsupported ? .unsupportedBuild : .fireUnavailable

    await #expect(throws: expectedError) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/private")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(await fixture.applications.launches.isEmpty)
    #expect(fixture.sessionDirectoryNames().isEmpty)
  }

  @Test func staleCorruptAndExpiredPendingSessionsAreDeletedOnceNoUnclassifiedProcessRuns() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      existingManagedPIDs: [7001],
      unmanagedPIDs: [8001],
      managedSnapshotLaunchDateOffset: 5 // mismatched launchDate -> stale
    )
    defer { fixture.removeRoot() }

    let corruptSession = try fixture.realStore.prepareHome()
    try Data("corrupt-json".utf8).write(to: corruptSession.sessionURL)

    let expiredPendingSession = try fixture.realStore.prepareHome()
    try fixture.realStore.save(
      DuckDuckGoSessionRecord(
        identifier: expiredPendingSession.identifier,
        processIdentifier: nil,
        launchDate: nil,
        applicationPath: fixture.applicationURL.path,
        executablePath: fixture.executableURL.path
      ),
      for: expiredPendingSession
    )

    let legacyTerminatedSession = try fixture.realStore.prepareHome()
    try fixture.realStore.writeLegacyJournalV1Managed(
      identifier: legacyTerminatedSession.identifier,
      processIdentifier: 99_999,
      launchDate: Date(timeIntervalSince1970: 500),
      applicationPath: fixture.applicationURL.path,
      executablePath: fixture.executableURL.path,
      for: legacyTerminatedSession
    )

    // While an unclassified DuckDuckGo process (8001) is running, stale PID records are reaped
    // immediately, while unattributed corrupt/pending directories are preserved and ordinary routes
    // launch a fresh instance instead of reusing 8001.
    try await fixture.coordinator.waitForStartupCleanup()
    #expect(
      Set(fixture.sessionDirectoryNames()) == [
        corruptSession.identifier.uuidString,
        expiredPendingSession.identifier.uuidString,
      ]
    )
    #expect(await fixture.coordinator.hasActiveManagedSessions())

    let link = URL(string: "https://example.com/normal")!
    let launchedPID = try await fixture.coordinator.open(
      url: link,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )
    #expect(launchedPID == fixture.nextLaunch.processIdentifier)
    #expect(await fixture.applications.launches.count == 1)
    #expect(await fixture.events.invocations.isEmpty)

    // Once no unclassified DuckDuckGo process remains running, unattributed sessions are reaped.
    await fixture.applications.removeSnapshotWithoutNotifying(processIdentifier: 7001)
    await fixture.applications.removeSnapshotWithoutNotifying(processIdentifier: 8001)
    await fixture.applications.removeSnapshotWithoutNotifying(processIdentifier: launchedPID)
    try await fixture.coordinator.waitForStartupCleanup()
    #expect(fixture.sessionDirectoryNames().isEmpty)
    #expect(await !fixture.coordinator.hasActiveManagedSessions())
  }

  @Test func unreadableSessionRootLaunchesFreshOrdinaryInstanceWithoutReusingUnverifiedProcesses()
    async throws
  {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      unmanagedPIDs: [8001],
      storeFailure: .sessionsOnce
    )
    defer { fixture.removeRoot() }
    let link = URL(string: "https://example.com/ordinary")!

    let pid = try await fixture.coordinator.open(
      url: link,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    #expect(pid == fixture.nextLaunch.processIdentifier)
    #expect(await fixture.applications.launches.count == 1)
    #expect(await fixture.applications.launches.only?.urls == [link])
    #expect(await fixture.events.invocations.isEmpty)
  }

  @Test func restartWithPendingSessionPreservesLiveFireHomeAndExcludesUnclassifiedProcesses()
    async throws
  {
    let firstFixture = try CoordinatorFixture(
      compatibility: .fire,
      storeFailure: .saveAfterFirstPending
    )
    defer { firstFixture.removeRoot() }
    let privateLink = URL(string: "https://example.com/private-before-restart")!

    let firePID = try await firstFixture.coordinator.open(
      url: privateLink,
      applicationURL: firstFixture.applicationURL,
      mode: .private
    )
    let sessionID = try #require(firstFixture.sessionDirectoryNames().only)

    // Simulate PickVia restart while firePID is still running with only the pending PID-less record on disk.
    let freshOrdinaryLaunch = Self.makeSnapshot(
      processIdentifier: 9_101,
      applicationURL: firstFixture.applicationURL,
      executableURL: firstFixture.executableURL,
      launchDate: Date(timeIntervalSince1970: 2_000)
    )
    let restartedApps = RecordingDuckDuckGoApplicationManager(
      snapshots: [firePID: firstFixture.nextLaunch],
      nextLaunch: freshOrdinaryLaunch
    )
    let restartedEvents = RecordingDuckDuckGoAppleEventSender()
    let restartedCoordinator = DuckDuckGoProcessCoordinator(
      compatibilityChecker: StubDuckDuckGoCompatibility(value: .fire),
      applications: restartedApps,
      events: restartedEvents,
      stateStore: firstFixture.realStore,
      observesProcessExits: true
    )

    try await restartedCoordinator.waitForStartupCleanup()
    #expect(firstFixture.sessionDirectoryNames() == [sessionID])
    #expect(await restartedCoordinator.hasActiveManagedSessions())

    let ordinaryLink = URL(string: "https://example.com/ordinary-after-restart")!
    let ordinaryPID = try await restartedCoordinator.open(
      url: ordinaryLink,
      applicationURL: firstFixture.applicationURL,
      mode: .normal
    )
    #expect(ordinaryPID == 9_101)
    #expect(await restartedEvents.invocations.isEmpty)
    #expect(firstFixture.sessionDirectoryNames() == [sessionID])

    // Once running DuckDuckGo processes exit, cleanup removes the pending home directory.
    await restartedApps.removeSnapshotWithoutNotifying(processIdentifier: firePID)
    await restartedApps.removeSnapshotWithoutNotifying(processIdentifier: 9_101)
    try await restartedCoordinator.waitForStartupCleanup()
    #expect(firstFixture.sessionDirectoryNames().isEmpty)
  }

  @Test func deletedOrCorruptedSessionDirectoryStillExcludesLiveFireProcessFromOrdinaryRouting()
    async throws
  {
    // 1. Cache cleanup deletes the session directory while its Fire process is running.
    let deletedFixture = try CoordinatorFixture(compatibility: .fire, unmanagedPIDs: [8001])
    defer { deletedFixture.removeRoot() }
    let firePID = try await deletedFixture.coordinator.open(
      url: URL(string: "https://example.com/private-deleted")!,
      applicationURL: deletedFixture.applicationURL,
      mode: .private
    )
    for name in deletedFixture.sessionDirectoryNames() {
      if let id = UUID(uuidString: name) {
        try deletedFixture.realStore.removeSession(identifier: id)
      }
    }
    #expect(deletedFixture.sessionDirectoryNames().isEmpty)

    let normalLink1 = URL(string: "https://example.com/ordinary-after-delete")!
    let normalPID1 = try await deletedFixture.coordinator.open(
      url: normalLink1,
      applicationURL: deletedFixture.applicationURL,
      mode: .normal
    )
    #expect(normalPID1 == 8001)
    #expect(normalPID1 != firePID)
    #expect(await deletedFixture.coordinator.hasActiveManagedSessions())

    // 2. Session.json becomes corrupt/invalid while its Fire process is running.
    let corruptFixture = try CoordinatorFixture(compatibility: .fire, unmanagedPIDs: [8001])
    defer { corruptFixture.removeRoot() }
    let corruptFirePID = try await corruptFixture.coordinator.open(
      url: URL(string: "https://example.com/private-corrupt")!,
      applicationURL: corruptFixture.applicationURL,
      mode: .private
    )
    let corruptID = try #require(corruptFixture.sessionDirectoryNames().only)
    let corruptSessionURL = corruptFixture.root
      .appending(path: corruptID)
      .appending(path: "Session.json")
    try Data("corrupted-while-running".utf8).write(to: corruptSessionURL)

    let normalLink2 = URL(string: "https://example.com/ordinary-after-corrupt")!
    let normalPID2 = try await corruptFixture.coordinator.open(
      url: normalLink2,
      applicationURL: corruptFixture.applicationURL,
      mode: .normal
    )
    #expect(normalPID2 == 8001)
    #expect(normalPID2 != corruptFirePID)
    // Live Fire home directory must not be deleted while corruptFirePID is still running.
    #expect(corruptFixture.sessionDirectoryNames() == [corruptID])

    // Once corruptFirePID exits, the corrupted session directory is cleaned up.
    await corruptFixture.applications.removeSnapshotWithoutNotifying(processIdentifier: corruptFirePID)
    try await corruptFixture.coordinator.waitForStartupCleanup()
    #expect(corruptFixture.sessionDirectoryNames().isEmpty)
  }

  @Test func restartedCoordinatorCachesRecoveredFireProcessAndProtectsItOnSubsequentStoreReadError()
    async throws
  {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      existingManagedPIDs: [7001],
      unmanagedPIDs: [8001]
    )
    defer { fixture.removeRoot() }

    // First reconcile succeeds and recovers live Fire PID 7001 from disk into in-memory tracking.
    try await fixture.coordinator.waitForStartupCleanup()
    #expect(fixture.sessionDirectoryNames().count == 1)

    // Subsequent sessions() read fails: ordinary routing must NOT send the link to Fire PID 7001
    // (or any unverified running DuckDuckGo process).
    fixture.store.setFailSessions(true)
    let ordinaryLink = URL(string: "https://example.com/ordinary-after-read-error")!
    let ordinaryPID = try await fixture.coordinator.open(
      url: ordinaryLink,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )
    #expect(ordinaryPID == fixture.nextLaunch.processIdentifier)
    #expect(ordinaryPID != 7001)
    #expect(await fixture.events.invocations.isEmpty)
    #expect(await fixture.applications.launches.count == 1)
    #expect(await fixture.applications.launches.only?.urls == [ordinaryLink])

    // Even if disk reads later recover with the session directory gone (cache cleanup), the
    // restarted coordinator still cached Fire PID 7001 in memory and keeps excluding it.
    fixture.store.setFailSessions(false)
    for name in fixture.sessionDirectoryNames() {
      if let id = UUID(uuidString: name) {
        try fixture.realStore.removeSession(identifier: id)
      }
    }
    let secondNormalLink = URL(string: "https://example.com/ordinary-after-cache-wipe")!
    let secondNormalPID = try await fixture.coordinator.open(
      url: secondNormalLink,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )
    #expect(secondNormalPID != 7001)
    #expect(await fixture.events.invocations.allSatisfy { $0.processIdentifier != 7001 })
  }

  @Test func postLaunchJournalSaveFailureDoesNotTerminateDuckDuckGoAndRetainsInMemoryIsolation()
    async throws
  {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      unmanagedPIDs: [8001],
      storeFailure: .saveAfterFirstPending
    )
    defer { fixture.removeRoot() }
    let privateLink = URL(string: "https://example.com/private")!

    let firePID = try await fixture.coordinator.open(
      url: privateLink,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(firePID == fixture.nextLaunch.processIdentifier)
    #expect(await fixture.events.invocations == [.init(event: .openURL(privateLink), processIdentifier: firePID)])

    // Normal route still excludes firePID (via in-memory record) and uses unmanaged 8001.
    let normalLink = URL(string: "https://example.com/normal")!
    let normalPID = try await fixture.coordinator.open(
      url: normalLink,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )
    #expect(normalPID == 8001)
    // And second private route reuses firePID rather than launching another Fire process or deleting its home.
    let secondPrivateLink = URL(string: "https://example.com/private-2")!
    let reusedPID = try await fixture.coordinator.open(
      url: secondPrivateLink,
      applicationURL: fixture.applicationURL,
      mode: .private
    )
    #expect(reusedPID == firePID)
    #expect(await fixture.applications.launches.count == 1)
    #expect(fixture.sessionDirectoryNames().count == 1)
  }

  @Test func launchFailureCleansUpFreshSessionAndPreLaunchSaveFailurePreventsLaunch() async throws {
    let failingLaunchFixture = try CoordinatorFixture(compatibility: .fire, launchError: .launch)
    defer { failingLaunchFixture.removeRoot() }
    await #expect(throws: TestFailure.launch) {
      try await failingLaunchFixture.coordinator.open(
        url: URL(string: "https://example.com/fail-launch")!,
        applicationURL: failingLaunchFixture.applicationURL,
        mode: .private
      )
    }
    #expect(failingLaunchFixture.sessionDirectoryNames().isEmpty)

    let failingPreLaunchFixture = try CoordinatorFixture(compatibility: .fire, storeFailure: .save)
    defer { failingPreLaunchFixture.removeRoot() }
    await #expect(throws: TestFailure.save) {
      try await failingPreLaunchFixture.coordinator.open(
        url: URL(string: "https://example.com/fail-save")!,
        applicationURL: failingPreLaunchFixture.applicationURL,
        mode: .private
      )
    }
    #expect(await failingPreLaunchFixture.applications.launches.isEmpty)
    #expect(failingPreLaunchFixture.sessionDirectoryNames().isEmpty)
  }

  @Test func processExitNotificationCleansTerminatedSessionWithoutAnotherRoute() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire, existingManagedPIDs: [7001])
    defer { fixture.removeRoot() }

    for _ in 0..<100 {
      if await fixture.applications.observesTerminations { break }
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await fixture.applications.observesTerminations)
    await fixture.applications.emitTermination(processIdentifier: 7001)
    for _ in 0..<100 {
      if await !fixture.applications.observesTerminations && fixture.sessionDirectoryNames().isEmpty {
        break
      }
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(fixture.sessionDirectoryNames().isEmpty)
  }

  @Test func processExitObserverStaysInactiveWithoutManagedSessionsAndDetachesAfterCleanup()
    async throws
  {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    defer { fixture.removeRoot() }
    for _ in 0..<20 { await Task.yield() }
    #expect(await !fixture.applications.observesTerminations)

    let pid = try await fixture.coordinator.open(
      url: URL(string: "https://example.com/private")!,
      applicationURL: fixture.applicationURL,
      mode: .private
    )
    for _ in 0..<100 {
      if await fixture.applications.observesTerminations { break }
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await fixture.applications.observesTerminations)

    await fixture.applications.emitTermination(processIdentifier: pid)
    for _ in 0..<100 {
      if await !fixture.applications.observesTerminations && fixture.sessionDirectoryNames().isEmpty {
        break
      }
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(fixture.sessionDirectoryNames().isEmpty)
    #expect(await !fixture.applications.observesTerminations)
  }

  @Test func exitingBeforeTerminationObserverSubscribesStillCleansUpSession() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire, existingManagedPIDs: [7001])
    defer { fixture.removeRoot() }
    await fixture.applications.removeSnapshotWithoutNotifying(processIdentifier: 7001)

    for _ in 0..<100 {
      if await !fixture.applications.observesTerminations && fixture.sessionDirectoryNames().isEmpty {
        break
      }
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(fixture.sessionDirectoryNames().isEmpty)
    #expect(await !fixture.applications.observesTerminations)
  }

  @Test func hasActiveManagedSessionsCleansStaleCachedRecordsAndDetachesObserver() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    defer { fixture.removeRoot() }
    for _ in 0..<20 { await Task.yield() }

    let pid = try await fixture.coordinator.open(
      url: URL(string: "https://example.com/private-stale")!,
      applicationURL: fixture.applicationURL,
      mode: .private
    )
    for _ in 0..<100 {
      if await fixture.applications.observesTerminations { break }
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await fixture.applications.observesTerminations)
    #expect(await fixture.coordinator.hasActiveManagedSessions())

    // Simulate process exit without delivering a termination notification.
    await fixture.applications.setSnapshot(
      Self.makeSnapshot(
        processIdentifier: pid,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: fixture.nextLaunch.launchDate,
        isTerminated: true
      )
    )
    #expect(await !fixture.coordinator.hasActiveManagedSessions())
    #expect(fixture.sessionDirectoryNames().isEmpty)
    for _ in 0..<100 {
      if await !fixture.applications.observesTerminations { break }
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await !fixture.applications.observesTerminations)

    // Also verify when persistence failed so only in-memory record existed (empty disk store).
    let noStoreFixture = try CoordinatorFixture(
      compatibility: .fire,
      storeFailure: .saveAfterFirstPending
    )
    defer { noStoreFixture.removeRoot() }
    let memPID = try await noStoreFixture.coordinator.open(
      url: URL(string: "https://example.com/private-mem")!,
      applicationURL: noStoreFixture.applicationURL,
      mode: .private
    )
    #expect(await noStoreFixture.coordinator.hasActiveManagedSessions())
    await noStoreFixture.applications.setSnapshot(
      Self.makeSnapshot(
        processIdentifier: memPID,
        applicationURL: noStoreFixture.applicationURL,
        executableURL: noStoreFixture.executableURL,
        launchDate: noStoreFixture.nextLaunch.launchDate,
        isTerminated: true
      )
    )
    // Remove pending record so disk sessions are empty while in-memory cache still holds exited PID.
    for name in noStoreFixture.sessionDirectoryNames() {
      if let id = UUID(uuidString: name) {
        try? noStoreFixture.realStore.removeSession(identifier: id)
      }
    }
    #expect(await !noStoreFixture.coordinator.hasActiveManagedSessions())
    for _ in 0..<100 {
      if await !noStoreFixture.applications.observesTerminations { break }
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await !noStoreFixture.applications.observesTerminations)
  }

  @Test func zeroPIDOrIdentityMismatchThrowsWithoutTerminatingProcess() async throws {
    let zeroSnapshot = Self.makeSnapshot(
      processIdentifier: 0,
      applicationURL: URL(fileURLWithPath: "/Applications/DuckDuckGo.app"),
      executableURL: URL(fileURLWithPath: "/Applications/DuckDuckGo.app/Contents/MacOS/DuckDuckGo"),
      launchDate: Date(timeIntervalSince1970: 1_234)
    )
    let fixture = try CoordinatorFixture(compatibility: .fire, nextLaunch: zeroSnapshot)
    defer { fixture.removeRoot() }

    await #expect(throws: DuckDuckGoRoutingError.processIdentityMismatch) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/zero")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(fixture.sessionDirectoryNames().isEmpty)
  }

  @Test func ambiguousLiveManagedProcessIsExcludedFromNormalAndNotReusedInPrivate() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire, unmanagedPIDs: [8001])
    defer { fixture.removeRoot() }
    let session = try fixture.realStore.prepareHome()
    let ambiguousPID: Int32 = 7_555
    try fixture.realStore.save(
      DuckDuckGoSessionRecord(
        identifier: session.identifier,
        processIdentifier: ambiguousPID,
        launchDate: Date(timeIntervalSince1970: 1_234),
        applicationPath: fixture.applicationURL.path,
        executablePath: fixture.executableURL.path
      ),
      for: session
    )
    // Snapshot lacks bundleURL and launchDate while running as DuckDuckGo -> ambiguous.
    await fixture.applications.setSnapshot(
      DuckDuckGoApplicationSnapshot(
        processIdentifier: ambiguousPID,
        bundleIdentifier: DuckDuckGoBuildCompatibilityChecker.bundleIdentifier,
        bundleURL: nil,
        executableURL: nil,
        launchDate: nil,
        isFinishedLaunching: true,
        isTerminated: false
      )
    )

    // Ordinary picks 8001 (excludes 7555), does not delete ambiguous session while PID is alive.
    let normalLink = URL(string: "https://example.com/normal")!
    let normalPID = try await fixture.coordinator.open(
      url: normalLink,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )
    #expect(normalPID == 8001)
    #expect(fixture.sessionDirectoryNames().contains(session.identifier.uuidString))

    // Private launches a fresh session rather than reusing ambiguous 7555.
    let privateLink = URL(string: "https://example.com/private")!
    let privatePID = try await fixture.coordinator.open(
      url: privateLink,
      applicationURL: fixture.applicationURL,
      mode: .private
    )
    #expect(privatePID == fixture.nextLaunch.processIdentifier)
  }

  fileprivate static func makeSnapshot(
    processIdentifier: Int32,
    applicationURL: URL,
    executableURL: URL,
    launchDate: Date?,
    isTerminated: Bool = false,
    bundleIdentifier: String? = DuckDuckGoBuildCompatibilityChecker.bundleIdentifier
  ) -> DuckDuckGoApplicationSnapshot {
    DuckDuckGoApplicationSnapshot(
      processIdentifier: processIdentifier,
      bundleIdentifier: bundleIdentifier,
      bundleURL: applicationURL,
      executableURL: executableURL,
      launchDate: launchDate,
      isFinishedLaunching: true,
      isTerminated: isTerminated
    )
  }
}

private actor RecordingDuckDuckGoApplicationManager: DuckDuckGoApplicationManaging {
  var snapshots: [Int32: DuckDuckGoApplicationSnapshot]
  var nextLaunch: DuckDuckGoApplicationSnapshot
  private(set) var launches: [DuckDuckGoApplicationLaunchRequest] = []
  private(set) var activatedPIDs: [Int32] = []
  let activationSucceeds: Bool
  let launchError: TestFailure?
  let suspendsLaunch: Bool
  private var suspendedLaunches: [CheckedContinuation<Void, Never>] = []
  private var terminationContinuation: AsyncStream<Void>.Continuation?
  var observesTerminations: Bool { terminationContinuation != nil }

  init(
    snapshots: [Int32: DuckDuckGoApplicationSnapshot],
    nextLaunch: DuckDuckGoApplicationSnapshot,
    activationSucceeds: Bool = true,
    launchError: TestFailure? = nil,
    suspendsLaunch: Bool = false
  ) {
    self.snapshots = snapshots
    self.nextLaunch = nextLaunch
    self.activationSucceeds = activationSucceeds
    self.launchError = launchError
    self.suspendsLaunch = suspendsLaunch
  }

  func terminationEvents() async -> AsyncStream<Void> {
    let (stream, continuation) = AsyncStream<Void>.makeStream()
    terminationContinuation = continuation
    continuation.onTermination = { [weak self] _ in
      Task { await self?.clearTerminationContinuation() }
    }
    return stream
  }

  private func clearTerminationContinuation() {
    terminationContinuation = nil
  }

  func emitTermination(processIdentifier: Int32) {
    snapshots.removeValue(forKey: processIdentifier)
    terminationContinuation?.yield(())
  }

  func removeSnapshotWithoutNotifying(processIdentifier: Int32) {
    snapshots.removeValue(forKey: processIdentifier)
  }

  func runningApplications(bundleIdentifier: String) async -> [DuckDuckGoApplicationSnapshot] {
    snapshots.values.filter { $0.bundleIdentifier == bundleIdentifier }
  }

  func launch(_ request: DuckDuckGoApplicationLaunchRequest) async throws -> DuckDuckGoApplicationSnapshot {
    launches.append(request)
    if let launchError { throw launchError }
    if suspendsLaunch && launches.count == 1 {
      await withCheckedContinuation { continuation in
        suspendedLaunches.append(continuation)
      }
    }
    if nextLaunch.processIdentifier > 0 {
      snapshots[nextLaunch.processIdentifier] = nextLaunch
    }
    return nextLaunch
  }

  func waitUntilLaunchCount(_ expectedCount: Int) async {
    while launches.count < expectedCount { await Task.yield() }
  }

  func resumeSuspendedLaunches() {
    let values = suspendedLaunches
    suspendedLaunches.removeAll()
    for value in values { value.resume() }
  }

  func snapshot(processIdentifier: Int32) async -> DuckDuckGoApplicationSnapshot? {
    snapshots[processIdentifier]
  }

  func waitUntilFinishedLaunching(
    processIdentifier: Int32,
    timeout: Duration
  ) async throws -> DuckDuckGoApplicationSnapshot {
    guard let value = snapshots[processIdentifier], !value.isTerminated else {
      throw DuckDuckGoApplicationManagerError.launchTimedOut(processIdentifier: processIdentifier)
    }
    return value
  }

  func activate(processIdentifier: Int32) async -> Bool {
    activatedPIDs.append(processIdentifier)
    return activationSucceeds && snapshots[processIdentifier]?.isTerminated == false
  }

  func setSnapshot(_ snapshot: DuckDuckGoApplicationSnapshot) {
    snapshots[snapshot.processIdentifier] = snapshot
  }
}

private actor RecordingDuckDuckGoAppleEventSender: DuckDuckGoAppleEventSending {
  struct Invocation: Equatable, Sendable {
    let event: DuckDuckGoAppleEvent
    let processIdentifier: Int32
  }

  private(set) var invocations: [Invocation] = []

  func send(_ event: DuckDuckGoAppleEvent, processIdentifier: Int32) async throws {
    invocations.append(.init(event: event, processIdentifier: processIdentifier))
  }
}

private struct StubDuckDuckGoCompatibility: DuckDuckGoBuildCompatibilityChecking {
  let value: DuckDuckGoBuildCompatibility

  func compatibility(of applicationURL: URL) -> DuckDuckGoBuildCompatibility { value }
}

private final class SequenceDuckDuckGoCompatibility: DuckDuckGoBuildCompatibilityChecking, @unchecked Sendable {
  private let lock = NSLock()
  private var values: [DuckDuckGoBuildCompatibility]
  private(set) var receivedURLs: [URL] = []

  init(values: [DuckDuckGoBuildCompatibility]) { self.values = values }

  func compatibility(of applicationURL: URL) -> DuckDuckGoBuildCompatibility {
    lock.withLock {
      receivedURLs.append(applicationURL)
      return values.removeFirst()
    }
  }
}

private final class FailingDuckDuckGoManagedStateStore: DuckDuckGoManagedStateStoring, @unchecked Sendable {
  enum Failure {
    case save
    case saveAfterFirstPending
    case sessionsOnce
  }

  let underlying: DuckDuckGoManagedStateStore
  let failure: Failure?
  private let lock = NSLock()
  private var failedSessionsOnce = false
  private var failSessionsAlways = false

  init(underlying: DuckDuckGoManagedStateStore, failure: Failure?) {
    self.underlying = underlying
    self.failure = failure
  }

  func setFailSessions(_ shouldFail: Bool) {
    lock.withLock {
      failSessionsAlways = shouldFail
    }
  }

  func prepareHome(identifier: UUID) throws -> DuckDuckGoManagedSession {
    try underlying.prepareHome(identifier: identifier)
  }

  func save(_ record: DuckDuckGoSessionRecord, for session: DuckDuckGoManagedSession) throws {
    if failure == .save { throw TestFailure.save }
    if failure == .saveAfterFirstPending, record.processIdentifier != nil {
      throw TestFailure.save
    }
    try underlying.save(record, for: session)
  }

  func sessions() throws -> [DuckDuckGoLoadedSession] {
    if lock.withLock({ failSessionsAlways }) {
      throw TestFailure.startup
    }
    if failure == .sessionsOnce {
      let shouldFail = lock.withLock {
        guard !failedSessionsOnce else { return false }
        failedSessionsOnce = true
        return true
      }
      if shouldFail { throw TestFailure.startup }
    }
    return try underlying.sessions()
  }

  func removeSession(identifier: UUID) throws {
    try underlying.removeSession(identifier: identifier)
  }
}

private final class CoordinatorFixture: @unchecked Sendable {
  let root: URL
  let applicationURL = URL(fileURLWithPath: "/Applications/DuckDuckGo.app", isDirectory: true)
  let executableURL: URL
  let nextLaunch: DuckDuckGoApplicationSnapshot
  let realStore: DuckDuckGoManagedStateStore
  let store: FailingDuckDuckGoManagedStateStore
  let applications: RecordingDuckDuckGoApplicationManager
  let events: RecordingDuckDuckGoAppleEventSender
  let coordinator: DuckDuckGoProcessCoordinator

  init(
    compatibility: DuckDuckGoBuildCompatibility = .fire,
    compatibilityChecker: (any DuckDuckGoBuildCompatibilityChecking)? = nil,
    existingManagedPIDs: [Int32] = [],
    unmanagedPIDs: [Int32] = [],
    managedSnapshotLaunchDateOffset: TimeInterval = 0,
    nextLaunch: DuckDuckGoApplicationSnapshot? = nil,
    storeFailure: FailingDuckDuckGoManagedStateStore.Failure? = nil,
    launchError: TestFailure? = nil,
    suspendsLaunch: Bool = false
  ) throws {
    root = makeTemporaryDirectoryURL(prefix: "PickVia-DuckDuckGo")
    executableURL = applicationURL.appending(path: "Contents/MacOS/DuckDuckGo")
    let launchDate = Date(timeIntervalSince1970: 1_234)
    var snapshots: [Int32: DuckDuckGoApplicationSnapshot] = [:]
    realStore = DuckDuckGoManagedStateStore(rootDirectory: root)

    for (index, pid) in existingManagedPIDs.enumerated() {
      let session = try realStore.prepareHome()
      let markerDate = launchDate.addingTimeInterval(Double(index))
      try realStore.save(
        DuckDuckGoSessionRecord(
          identifier: session.identifier,
          processIdentifier: pid,
          launchDate: markerDate,
          applicationPath: applicationURL.path,
          executablePath: executableURL.path
        ),
        for: session
      )
      snapshots[pid] = DuckDuckGoProcessCoordinatorTests.makeSnapshot(
        processIdentifier: pid,
        applicationURL: applicationURL,
        executableURL: executableURL,
        launchDate: markerDate.addingTimeInterval(managedSnapshotLaunchDateOffset)
      )
    }

    for (index, pid) in unmanagedPIDs.enumerated() {
      snapshots[pid] = DuckDuckGoProcessCoordinatorTests.makeSnapshot(
        processIdentifier: pid,
        applicationURL: applicationURL,
        executableURL: executableURL,
        launchDate: launchDate.addingTimeInterval(Double(index) + 10)
      )
    }

    let nextPID: Int32 = existingManagedPIDs.isEmpty ? 7001 : 9001
    self.nextLaunch = nextLaunch ?? DuckDuckGoProcessCoordinatorTests.makeSnapshot(
      processIdentifier: nextPID,
      applicationURL: applicationURL,
      executableURL: executableURL,
      launchDate: launchDate.addingTimeInterval(20)
    )
    applications = RecordingDuckDuckGoApplicationManager(
      snapshots: snapshots,
      nextLaunch: self.nextLaunch,
      launchError: launchError,
      suspendsLaunch: suspendsLaunch
    )
    events = RecordingDuckDuckGoAppleEventSender()
    let store = FailingDuckDuckGoManagedStateStore(underlying: realStore, failure: storeFailure)
    self.store = store
    coordinator = DuckDuckGoProcessCoordinator(
      compatibilityChecker: compatibilityChecker ?? StubDuckDuckGoCompatibility(value: compatibility),
      applications: applications,
      events: events,
      stateStore: store,
      observesProcessExits: true
    )
  }

  func sessionDirectoryNames() -> [String] {
    (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
  }

  func removeRoot() {
    try? FileManager.default.removeItem(at: root)
  }
}

private enum TestFailure: Error, Equatable, Sendable {
  case launch
  case save
  case startup
}

extension Collection {
  fileprivate var only: Element? { count == 1 ? first : nil }
}
