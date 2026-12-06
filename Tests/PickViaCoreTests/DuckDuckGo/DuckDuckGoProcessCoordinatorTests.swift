import Foundation
import Testing

@testable import PickViaCore

@Suite("DuckDuckGo process coordinator")
struct DuckDuckGoProcessCoordinatorTests {
  @Test func ordinaryRoutingDoesNotRunPrivateCompatibilityChecks() async throws {
    let checker = SequenceDuckDuckGoCompatibility(values: [])
    let fixture = try CoordinatorFixture(
      compatibilityChecker: checker, existingManagedPIDs: [7001], unmanagedPIDs: [8001])
    defer { fixture.removeRoot() }
    let pid = try await fixture.coordinator.open(
      url: URL(string: "https://example.com/ordinary")!,
      applicationURL: fixture.applicationURL, mode: .normal)
    #expect(pid == 8001)
    #expect(checker.receivedURLs.isEmpty)
    #expect(await fixture.applications.launches.isEmpty)
  }

  @Test func unrelatedOpaqueSessionDoesNotPreventConfirmedPrivateReuse() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire, existingManagedPIDs: [7001])
    defer { fixture.removeRoot() }
    let opaque = try fixture.realStore.prepareHome()
    try Data("corrupt".utf8).write(to: opaque.journalURL)
    let pid = try await fixture.coordinator.open(
      url: URL(string: "https://example.com/private")!,
      applicationURL: fixture.applicationURL, mode: .private)
    #expect(pid == 7001)
    #expect(await fixture.applications.launches.isEmpty)
    #expect(FileManager.default.fileExists(atPath: opaque.sessionDirectory.path))
  }

  @Test func staleDirectoryDeletionFailureDoesNotBlockEitherRoute() async throws {
    for mode in [BrowserMode.normal, .private] {
      let fixture = try CoordinatorFixture(
        compatibility: .fire, existingManagedPIDs: [7001],
        unmanagedPIDs: [8001], managedProcessIsTerminated: true, storeFailure: .removal)
      defer { fixture.removeRoot() }
      let pid = try await fixture.coordinator.open(
        url: URL(string: "https://example.com/cleanup-failure")!,
        applicationURL: fixture.applicationURL, mode: mode)
      #expect(pid == (mode == .normal ? 8001 : 9001))
      #expect(try fixture.realStore.records().contains { $0.marker.processIdentifier == 7001 })
    }
  }

  @Test func processExitNotificationCleansPrivateHomeWithoutAnotherRoute() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire, existingManagedPIDs: [7001, 7002], unmanagedPIDs: [8001])
    defer { fixture.removeRoot() }
    let coordinator = DuckDuckGoProcessCoordinator(
      compatibilityChecker: StubDuckDuckGoCompatibility(value: .fire),
      applications: fixture.applications, events: fixture.events, stateStore: fixture.realStore,
      observesProcessExits: true)
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(3))
    while !(await fixture.applications.observesTerminations), clock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await fixture.applications.observesTerminations)
    await fixture.applications.emitTermination(processIdentifier: 7001)
    while try fixture.realStore.records().contains(where: { $0.marker.processIdentifier == 7001 }),
      clock.now < deadline
    {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(try fixture.realStore.records().map(\.marker.processIdentifier) == [7002])
    #expect(await fixture.applications.snapshot(processIdentifier: 8001) != nil)
    #expect(await fixture.applications.terminatedPIDs.isEmpty)
    #expect(await fixture.applications.launches.isEmpty)
    _ = coordinator
  }

  @Test func currentDiskOwnershipSupersedesPreviouslyCachedPID() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    defer { fixture.removeRoot() }
    let session = try fixture.realStore.prepareHome()
    for pid: Int32 in [7101, 7102] {
      let date = Date(timeIntervalSince1970: Double(pid))
      try fixture.realStore.saveQuarantine(
        DuckDuckGoLaunchQuarantineMarker(
          identifier: session.identifier,
          processIdentifier: pid, launchDate: date, applicationPath: fixture.applicationURL.path,
          executablePath: fixture.executableURL.path), for: session)
      await fixture.applications.setSnapshot(
        Self.makeSnapshot(
          processIdentifier: pid,
          applicationURL: fixture.applicationURL, executableURL: fixture.executableURL,
          launchDate: date))
      if pid == 7102 { await fixture.applications.emitTermination(processIdentifier: 7101) }
      try await fixture.coordinator.waitForStartupCleanup()
    }
    #expect(try fixture.realStore.quarantineRecords().map(\.marker.processIdentifier) == [7102])
    #expect(FileManager.default.fileExists(atPath: session.homeDirectory.path))
    #expect(await fixture.applications.terminatedPIDs.isEmpty)
  }

  @Test func firstPrivateRouteLaunchesIsolatedThenSendsURL() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    defer { fixture.removeRoot() }
    let url = URL(string: "https://example.com/fire")!

    let processIdentifier = try await fixture.coordinator.open(
      url: url,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(processIdentifier == 7001)

    let launches = await fixture.applications.launches
    #expect(launches.count == 1)
    #expect(launches[0].applicationURL == fixture.applicationURL)
    #expect(launches[0].urls.isEmpty)
    #expect(launches[0].createsNewApplicationInstance)
    #expect(launches[0].arguments == ["-ApplePersistenceIgnoreState", "YES"])
    #expect(
      launches[0].environment["CFFIXED_USER_HOME"]?
        .hasPrefix(fixture.root.path) == true
    )
    #expect(!launches[0].activates)
    #expect(await fixture.applications.waitTimeouts == [.seconds(5)])
    #expect(
      await fixture.events.invocations == [
        .init(event: .openURL(url), processIdentifier: 7001),
      ]
    )
    #expect(await fixture.applications.activatedPIDs == [7001])

    let record = try #require(fixture.realStore.records().only)
    #expect(record.marker.processIdentifier == 7001)
    #expect(record.marker.launchDate == fixture.nextLaunch.launchDate)
    #expect(record.marker.applicationPath == fixture.applicationURL.path)
    #expect(record.marker.executablePath == fixture.executableURL.path)
  }

  @Test func validManagedProcessIsReusedForTheSelectedURL() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      existingManagedPIDs: [7001]
    )
    defer { fixture.removeRoot() }
    let url = URL(string: "https://example.com/reopen")!

    let processIdentifier = try await fixture.coordinator.open(
      url: url,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(processIdentifier == 7001)

    #expect(await fixture.applications.launches.isEmpty)
    #expect(await fixture.applications.waitTimeouts.isEmpty)
    #expect(
      await fixture.events.invocations == [
        .init(event: .openURL(url), processIdentifier: 7001),
      ]
    )
    #expect(try fixture.realStore.records().count == 1)
  }

  @Test func zeroPIDFreshLaunchFailsClosedAndRollsBack() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    defer { fixture.removeRoot() }
    await fixture.applications.setNextLaunch(
      Self.makeSnapshot(
        processIdentifier: 0,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 1_300)
      )
    )

    await #expect(throws: DuckDuckGoRoutingError.processIdentityMismatch) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/zero-pid")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }

    #expect(await fixture.events.invocations.isEmpty)
    #expect(await fixture.applications.terminatedPIDs == [0])
    #expect(try fixture.realStore.records().isEmpty)
    #expect(fixture.sessionDirectoryNames().isEmpty)
  }

  @Test func unfinishedManagedProcessWaitsBeforeReuse() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      existingManagedPIDs: [7001]
    )
    defer { fixture.removeRoot() }
    await fixture.applications.mutateSnapshot(processIdentifier: 7001) { value in
      DuckDuckGoApplicationSnapshot(
        processIdentifier: value.processIdentifier,
        bundleIdentifier: value.bundleIdentifier,
        bundleURL: value.bundleURL,
        executableURL: value.executableURL,
        launchDate: value.launchDate,
        isFinishedLaunching: false,
        isTerminated: value.isTerminated
      )
    }

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/wait-before-reuse")!,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(await fixture.applications.waitTimeouts == [.seconds(5)])
    #expect(await fixture.events.invocations.map(\.processIdentifier) == [7001])
  }

  @Test func concurrentFireRoutesSerializeAroundTheFirstLaunch() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      suspendsLaunch: true
    )
    defer { fixture.removeRoot() }
    let first = Task {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/concurrent-first")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    await fixture.applications.waitUntilLaunchCount(1)

    let second = Task {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/concurrent-second")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    for _ in 0..<20 { await Task.yield() }

    #expect(await fixture.applications.launches.count == 1)
    await fixture.applications.resumeSuspendedLaunches()
    _ = try await first.value
    _ = try await second.value
    #expect(await fixture.applications.launches.count == 1)
  }

  @Test func cancelledQueuedRouteDoesNotLaunchOrDeliverEvents() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      suspendsLaunch: true
    )
    defer { fixture.removeRoot() }
    let firstURL = URL(string: "https://example.com/cancellation-first")!
    let first = Task {
      try await fixture.coordinator.open(
        url: firstURL,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    await fixture.applications.waitUntilLaunchCount(1)
    let cancelled = Task {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/cancelled")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    for _ in 0..<20 { await Task.yield() }
    cancelled.cancel()

    await fixture.applications.resumeSuspendedLaunches()
    _ = try await first.value
    await #expect(throws: CancellationError.self) {
      try await cancelled.value
    }
    #expect(await fixture.applications.launches.count == 1)
    #expect(
      await fixture.events.invocations.map(\.event) == [
        .openURL(firstURL),
      ]
    )
  }

  @Test func queuedRouteDoesNotFollowAReplacedSelectedApplication() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire, suspendsLaunch: true)
    defer { fixture.removeRoot() }
    let firstURL = URL(string: "https://example.com/first")!
    let first = Task {
      try await fixture.coordinator.open(url: firstURL,
        applicationURL: fixture.applicationURL, mode: .private)
    }
    await fixture.applications.waitUntilLaunchCount(1)
    let selected = fixture.root.appending(path: "Selected.app")
    let replacement = fixture.root.appending(path: "Replacement.app")
    try FileManager.default.createDirectory(at: selected, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: replacement, withIntermediateDirectories: false)
    let selectedPhysicalURL = selected.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
    let queued = Task {
      try await fixture.coordinator.open(url: URL(string: "https://example.com/queued")!,
        applicationURL: selectedPhysicalURL, mode: .private)
    }
    for _ in 0..<20 { await Task.yield() }
    try FileManager.default.removeItem(at: selected)
    try FileManager.default.createSymbolicLink(at: selected, withDestinationURL: replacement)
    await fixture.applications.resumeSuspendedLaunches()
    _ = try await first.value
    await #expect(throws: BrowserLauncher.selectedInstallationChanged) { try await queued.value }
    #expect(await fixture.applications.launches.count == 1)
    #expect(await fixture.events.invocations.map(\.event) == [.openURL(firstURL)])
  }

  @Test func newestManagedProcessIsReused() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      existingManagedPIDs: [7001, 7002]
    )
    defer { fixture.removeRoot() }

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/newest-managed")!,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(await fixture.events.invocations.map(\.processIdentifier) == [7002])
  }

  @Test func ordinaryRouteExcludesEveryManagedPIDAndUsesNewestUnmanaged() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      existingManagedPIDs: [7001, 7002],
      unmanagedPIDs: [8001, 8002]
    )
    defer { fixture.removeRoot() }
    let url = URL(string: "https://example.com/ordinary")!

    try await fixture.coordinator.open(
      url: url,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    #expect(await fixture.applications.launches.isEmpty)
    #expect(
      await fixture.events.invocations == [
        .init(event: .openURL(url), processIdentifier: 8002)
      ]
    )
    #expect(await fixture.applications.activatedPIDs == [8002])
  }

  @Test func liveManagedIdentityAtAnotherCanonicalAppPathIsPreserved() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    defer { fixture.removeRoot() }
    let otherApplicationURL = URL(
      fileURLWithPath: "/Volumes/Other/DuckDuckGo.app",
      isDirectory: true
    )
    let otherExecutableURL = otherApplicationURL.appending(
      path: "Contents/MacOS/DuckDuckGo"
    )
    let launchDate = Date(timeIntervalSince1970: 4_321)
    let session = try fixture.realStore.prepareHome()
    try fixture.realStore.writeLegacy(
      DuckDuckGoManagedProcessMarker(
        identifier: session.identifier,
        processIdentifier: 7101,
        launchDate: launchDate,
        applicationPath: otherApplicationURL.path,
        executablePath: otherExecutableURL.path
      ),
      for: session
    )
    await fixture.applications.setSnapshot(
      DuckDuckGoProcessCoordinatorTests.makeSnapshot(
        processIdentifier: 7101,
        applicationURL: otherApplicationURL,
        executableURL: otherExecutableURL,
        launchDate: launchDate
      )
    )

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/current-install")!,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    #expect(try fixture.realStore.records().map(\.marker.processIdentifier) == [7101])
    #expect(await fixture.applications.launches.count == 1)
    #expect(await fixture.events.invocations.isEmpty)
  }

  @Test func privateRoutePreservesButDoesNotReuseAnotherCanonicalAppPath() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    defer { fixture.removeRoot() }
    let otherApplicationURL = URL(
      fileURLWithPath: "/Volumes/Other/DuckDuckGo.app",
      isDirectory: true
    )
    let otherExecutableURL = otherApplicationURL.appending(
      path: "Contents/MacOS/DuckDuckGo"
    )
    let launchDate = Date(timeIntervalSince1970: 4_321)
    let session = try fixture.realStore.prepareHome()
    try fixture.realStore.writeLegacy(
      DuckDuckGoManagedProcessMarker(
        identifier: session.identifier,
        processIdentifier: 7101,
        launchDate: launchDate,
        applicationPath: otherApplicationURL.path,
        executablePath: otherExecutableURL.path
      ),
      for: session
    )
    await fixture.applications.setSnapshot(
      DuckDuckGoProcessCoordinatorTests.makeSnapshot(
        processIdentifier: 7101,
        applicationURL: otherApplicationURL,
        executableURL: otherExecutableURL,
        launchDate: launchDate
      )
    )

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/current-fire")!,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(await fixture.applications.launches.count == 1)
    #expect(
      !(await fixture.events.invocations).contains {
        $0.processIdentifier == 7101
      }
    )
    #expect(
      try fixture.realStore.records().map(\.marker.processIdentifier).sorted()
        == [7001, 7101]
    )
  }

  @Test func ordinaryStartsRealHomeInstanceWhenOnlyManagedProcessExists() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      existingManagedPIDs: [7001]
    )
    defer { fixture.removeRoot() }
    let url = URL(string: "https://example.com/ordinary-new")!

    try await fixture.coordinator.open(
      url: url,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    let launch = try #require(await fixture.applications.launches.first)
    #expect(launch.applicationURL == fixture.applicationURL)
    #expect(launch.urls == [url])
    #expect(launch.environment.isEmpty)
    #expect(launch.arguments.isEmpty)
    #expect(launch.createsNewApplicationInstance)
    #expect(launch.activates)
    #expect(await fixture.events.invocations.isEmpty)
  }

  @Test func ordinaryOnlyBuildRejectsFireWithoutFallback() async throws {
    let fixture = try CoordinatorFixture(compatibility: .ordinaryOnly)
    defer { fixture.removeRoot() }

    await #expect(throws: DuckDuckGoRoutingError.fireUnavailable) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/no-fire")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(await fixture.applications.launches.isEmpty)
    #expect(await fixture.events.invocations.isEmpty)
  }

  @Test func unsupportedBuildRejectsPrivateMode() async throws {
    let fixture = try CoordinatorFixture(compatibility: .unsupported)
    defer { fixture.removeRoot() }

    await #expect(throws: DuckDuckGoRoutingError.unsupportedBuild) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/unsupported")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(await fixture.applications.launches.isEmpty)
    #expect(await fixture.events.invocations.isEmpty)
  }

  @Test func compatibilityIsRecheckedForEveryOpen() async throws {
    let checker = SequenceDuckDuckGoCompatibility(values: [.fire, .unsupported])
    let fixture = try CoordinatorFixture(
      compatibilityChecker: checker,
      existingManagedPIDs: [7001]
    )
    defer { fixture.removeRoot() }

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/first")!,
      applicationURL: fixture.applicationURL,
      mode: .private
    )
    await #expect(throws: DuckDuckGoRoutingError.unsupportedBuild) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/second")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(checker.receivedURLs == [fixture.applicationURL, fixture.applicationURL])
  }

  @Test func reusedPIDWithDifferentLaunchDateIsNeverTargetedAndIsCleaned() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      existingManagedPIDs: [7001],
      managedSnapshotLaunchDateOffset: 60
    )
    defer { fixture.removeRoot() }

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/fresh")!,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(
      !(await fixture.events.invocations).contains {
        $0.processIdentifier == 7001
      }
    )
    #expect(await fixture.applications.launches.count == 1)
    #expect(try fixture.realStore.records().map(\.marker.processIdentifier) == [9001])
  }

  @Test func halfSecondLaunchDateDifferenceIsStaleAndNeverReused() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      existingManagedPIDs: [7001],
      managedSnapshotLaunchDateOffset: 0.5
    )
    defer { fixture.removeRoot() }

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/exact-launch-date")!,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(
      !(await fixture.events.invocations).contains {
        $0.processIdentifier == 7001
      }
    )
    #expect(await fixture.applications.launches.count == 1)
    #expect(try fixture.realStore.records().map(\.marker.processIdentifier) == [9001])
  }

  @Test func terminatedManagedProcessIsCleanedBeforeReuse() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      existingManagedPIDs: [7001],
      managedProcessIsTerminated: true
    )
    defer { fixture.removeRoot() }

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/replacement")!,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(
      !(await fixture.events.invocations).contains {
        $0.processIdentifier == 7001
      }
    )
    #expect(await fixture.applications.launches.count == 1)
    #expect(try fixture.realStore.records().map(\.marker.processIdentifier) == [9001])
  }

  @Test func missingManagedLaunchDateIsPreservedAndNotTargetedAsOrdinary() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      existingManagedPIDs: [7001],
      unmanagedPIDs: [8001]
    )
    defer { fixture.removeRoot() }
    await fixture.applications.mutateSnapshot(processIdentifier: 7001) { value in
      DuckDuckGoApplicationSnapshot(
        processIdentifier: value.processIdentifier,
        bundleIdentifier: value.bundleIdentifier,
        bundleURL: value.bundleURL,
        executableURL: value.executableURL,
        launchDate: nil,
        isFinishedLaunching: value.isFinishedLaunching,
        isTerminated: value.isTerminated
      )
    }

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/ambiguous-date")!,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    #expect(try fixture.realStore.records().map(\.marker.processIdentifier) == [7001])
    #expect(await fixture.events.invocations.map(\.processIdentifier) == [8001])
  }

  @Test func missingManagedBundlePathIsPreservedAndNotTargetedAsOrdinary() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      existingManagedPIDs: [7001],
      unmanagedPIDs: [8001]
    )
    defer { fixture.removeRoot() }
    await fixture.applications.mutateSnapshot(processIdentifier: 7001) { value in
      DuckDuckGoApplicationSnapshot(
        processIdentifier: value.processIdentifier,
        bundleIdentifier: value.bundleIdentifier,
        bundleURL: nil,
        executableURL: value.executableURL,
        launchDate: value.launchDate,
        isFinishedLaunching: value.isFinishedLaunching,
        isTerminated: value.isTerminated
      )
    }

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/ambiguous-path")!,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    #expect(try fixture.realStore.records().map(\.marker.processIdentifier) == [7001])
    #expect(await fixture.events.invocations.map(\.processIdentifier) == [8001])
  }

  @Test func mismatchedBundleAndExecutableManagedRecordsAreBothExcludedFromNormal()
    async throws
  {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      existingManagedPIDs: [7001, 7002],
      unmanagedPIDs: []
    )
    defer { fixture.removeRoot() }
    await fixture.applications.mutateSnapshot(processIdentifier: 7001) {
      snapshot in
      Self.snapshot(copying: snapshot, bundleIdentifier: "wrong.bundle")
    }
    await fixture.applications.mutateSnapshot(processIdentifier: 7002) {
      snapshot in
      Self.snapshot(
        copying: snapshot,
        executableURL: URL(fileURLWithPath: "/tmp/not-duckduckgo")
      )
    }

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/normal-mismatch")!,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    #expect(await fixture.applications.launches.count == 1)
    #expect(try fixture.realStore.records().count == 0)
  }

  @Test func consentRequiredAppleEventErrorPropagatesWithoutFallback() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      eventErrorCode: -1744
    )
    defer { fixture.removeRoot() }

    do {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/no-consent")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
      Issue.record("Expected the Apple-event error")
    } catch let error as NSError {
      #expect(error.domain == NSOSStatusErrorDomain)
      #expect(error.code == -1744)
    }
    #expect(await fixture.applications.launches.count == 1)
    #expect(await fixture.events.invocations.map(\.event) == [.openURL(URL(string: "https://example.com/no-consent")!)])
    #expect(await fixture.applications.terminatedPIDs.isEmpty)
    #expect(try fixture.realStore.records().count == 1)
  }

  @Test func activationFailureIsReportedWithoutTerminatingManagedProcess() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      activationSucceeds: false
    )
    defer { fixture.removeRoot() }
    let url = URL(string: "https://example.com/not-activated")!

    await #expect(throws: DuckDuckGoRoutingError.activationFailed) {
      try await fixture.coordinator.open(
        url: url,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(await fixture.events.invocations.map(\.event) == [.openURL(url)])
    #expect(await fixture.applications.terminatedPIDs.isEmpty)
    #expect(try fixture.realStore.records().count == 1)
  }

  @Test func ordinaryActivationFailureIsReported() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .ordinaryOnly,
      unmanagedPIDs: [8001],
      activationSucceeds: false
    )
    defer { fixture.removeRoot() }

    await #expect(throws: DuckDuckGoRoutingError.activationFailed) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/ordinary-activation")!,
        applicationURL: fixture.applicationURL,
        mode: .normal
      )
    }
    #expect(await fixture.events.invocations.count == 1)
    #expect(await fixture.applications.launches.isEmpty)
  }

  @Test func launchFailureRemovesFreshSession() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      launchError: TestFailure.launch
    )
    defer { fixture.removeRoot() }

    await #expect(throws: TestFailure.launch) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/launch-failure")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(await fixture.applications.terminatedPIDs.isEmpty)
    #expect(fixture.sessionDirectoryNames().isEmpty)
  }

  @Test func markerFailureTerminatesExactPIDThenRemovesSession() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      storeFailure: .save,
      terminationSucceeds: true
    )
    defer { fixture.removeRoot() }

    await #expect(throws: TestFailure.save) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/save-failure")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(await fixture.applications.terminatedPIDs == [7001])
    #expect(fixture.sessionDirectoryNames().isEmpty)
    #expect(await fixture.events.invocations.isEmpty)
  }

  @Test func markerFailurePreservesSessionUntilSuccessfulTerminationActuallyExits()
    async throws
  {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      storeFailure: .save,
      terminationSucceeds: true,
      keepsSnapshotAfterSuccessfulTermination: true
    )
    defer { fixture.removeRoot() }

    await #expect(throws: TestFailure.save) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/still-live")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(await fixture.applications.terminatedPIDs == [7001])
    #expect(fixture.sessionDirectoryNames().count == 1)
  }

  @Test func markerFailurePreservesSessionWhenTerminationFailsAndPIDStillExists()
    async throws
  {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      storeFailure: .save,
      terminationSucceeds: false,
      removesSnapshotWhenTerminationFails: false
    )
    defer { fixture.removeRoot() }

    await #expect(throws: TestFailure.save) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/keep-failed-save")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(await fixture.applications.terminatedPIDs == [7001])
    #expect(fixture.sessionDirectoryNames().count == 1)
  }

  @Test func markerFailureRemovesSessionWhenPIDDisappearsDespiteFailedTermination()
    async throws
  {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      storeFailure: .save,
      terminationSucceeds: false,
      removesSnapshotWhenTerminationFails: true
    )
    defer { fixture.removeRoot() }

    await #expect(throws: TestFailure.save) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/disappeared")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(await fixture.applications.terminatedPIDs == [7001])
    #expect(fixture.sessionDirectoryNames().isEmpty)
  }

  @Test func readinessFailurePreservesMarkerAndDoesNotTerminateProcess() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      waitError: TestFailure.wait
    )
    defer { fixture.removeRoot() }

    await #expect(throws: DuckDuckGoRoutingError.readinessTimeout) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/wait-failure")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(await fixture.applications.terminatedPIDs.isEmpty)
    #expect(try fixture.realStore.records().count == 1)
    #expect(await fixture.events.invocations.isEmpty)
  }

  @Test func launchedProcessIdentityMismatchFailsClosedBeforeMarkerPersistence() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      launchedBundleIdentifier: "not.duckduckgo"
    )
    defer { fixture.removeRoot() }

    await #expect(throws: DuckDuckGoRoutingError.processIdentityMismatch) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/bad-process")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(await fixture.events.invocations.isEmpty)
    #expect(await fixture.applications.terminatedPIDs == [7001])
    #expect(try fixture.realStore.records().isEmpty)
    #expect(fixture.sessionDirectoryNames().isEmpty)
  }

  @Test func identityMismatchPreservesSessionUntilRollbackExitIsConfirmed() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      terminationSucceeds: true,
      keepsSnapshotAfterSuccessfulTermination: true,
      launchedBundleIdentifier: "not.duckduckgo"
    )
    defer { fixture.removeRoot() }

    await #expect(throws: DuckDuckGoRoutingError.processIdentityMismatch) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/bad-process-still-live")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(await fixture.applications.terminatedPIDs == [7001])
    #expect(fixture.sessionDirectoryNames().count == 1)
  }

  @Test func identityMismatchDoesNotTerminateWhenReturnedIdentityIsAmbiguous() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      launchedBundleIdentifier: nil
    )
    defer { fixture.removeRoot() }

    await #expect(throws: DuckDuckGoRoutingError.processIdentityMismatch) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/ambiguous-returned-process")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(await fixture.applications.terminatedPIDs.isEmpty)
    #expect(fixture.sessionDirectoryNames().count == 1)
  }

  @Test func ambiguousFreshLaunchIsQuarantinedFromTheNextOrdinaryRoute() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      launchedHasLaunchDate: false
    )
    defer { fixture.removeRoot() }

    await #expect(throws: DuckDuckGoRoutingError.processIdentityMismatch) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/ambiguous-fire")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    await fixture.applications.setNextLaunch(
      DuckDuckGoProcessCoordinatorTests.makeSnapshot(
        processIdentifier: 8001,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 9_001)
      )
    )
    let ordinaryURL = URL(string: "https://example.com/ordinary-after-ambiguous")!
    try await fixture.coordinator.open(
      url: ordinaryURL,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    let launches = await fixture.applications.launches
    #expect(launches.count == 2)
    let ordinaryLaunch = try #require(launches.dropFirst().first)
    #expect(ordinaryLaunch.urls == [ordinaryURL])
    #expect(await fixture.events.invocations.isEmpty)
    #expect(await fixture.applications.snapshot(processIdentifier: 8001) != nil)
  }

  @Test func unresolvedSaveFailureIsQuarantinedFromTheNextOrdinaryRoute() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      storeFailure: .save,
      terminationSucceeds: true,
      keepsSnapshotAfterSuccessfulTermination: true
    )
    defer { fixture.removeRoot() }

    await #expect(throws: TestFailure.save) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/failed-save-fire")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    await fixture.applications.setNextLaunch(
      DuckDuckGoProcessCoordinatorTests.makeSnapshot(
        processIdentifier: 8001,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 9_002)
      )
    )
    let ordinaryURL = URL(string: "https://example.com/ordinary-after-failed-save")!
    try await fixture.coordinator.open(
      url: ordinaryURL,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    let launches = await fixture.applications.launches
    #expect(launches.count == 2)
    let ordinaryLaunch = try #require(launches.dropFirst().first)
    #expect(ordinaryLaunch.urls == [ordinaryURL])
    #expect(await fixture.events.invocations.isEmpty)
    #expect(await fixture.applications.snapshot(processIdentifier: 8001) != nil)
  }

  @Test(arguments: [false, true])
  func durableQuarantineSurvivesCoordinatorRestartAfterProcessSaveFailure(
    lateFailure: Bool
  ) async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      storeFailure: lateFailure ? .saveAfterPersistence : .save,
      terminationSucceeds: true,
      keepsSnapshotAfterSuccessfulTermination: true
    )
    defer { fixture.removeRoot() }
    await #expect(throws: TestFailure.save) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/fire-before-restart")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    let recoveredEvents = RecordingDuckDuckGoAppleEventSender()
    let recoveredCoordinator = DuckDuckGoProcessCoordinator(
      compatibilityChecker: StubDuckDuckGoCompatibility(value: .fire),
      applications: fixture.applications,
      events: recoveredEvents,
      stateStore: fixture.realStore,
      rollbackExitTimeout: .zero
    )
    await fixture.applications.setNextLaunch(
      DuckDuckGoProcessCoordinatorTests.makeSnapshot(
        processIdentifier: 8001,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 9_101)
      )
    )

    try await recoveredCoordinator.open(
      url: URL(string: "https://example.com/ordinary-after-restart")!,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )
    await fixture.applications.setNextLaunch(
      DuckDuckGoProcessCoordinatorTests.makeSnapshot(
        processIdentifier: 8002,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 9_102)
      )
    )
    try await recoveredCoordinator.open(
      url: URL(string: "https://example.com/private-after-restart")!,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(await fixture.applications.launches.count == 3)
    #expect(
      !(await recoveredEvents.invocations).contains {
        $0.processIdentifier == 7001
      }
    )
    #expect(await recoveredEvents.invocations.map(\.processIdentifier) == [8002])
  }

  @Test func nilDateDurableQuarantineSurvivesCoordinatorRestart() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      launchedHasLaunchDate: false
    )
    defer { fixture.removeRoot() }
    await #expect(throws: DuckDuckGoRoutingError.processIdentityMismatch) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/nil-date-fire")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    let recoveredEvents = RecordingDuckDuckGoAppleEventSender()
    let recoveredCoordinator = DuckDuckGoProcessCoordinator(
      compatibilityChecker: StubDuckDuckGoCompatibility(value: .fire),
      applications: fixture.applications,
      events: recoveredEvents,
      stateStore: fixture.realStore,
      rollbackExitTimeout: .zero
    )
    await fixture.applications.setNextLaunch(
      DuckDuckGoProcessCoordinatorTests.makeSnapshot(
        processIdentifier: 8001,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 9_103)
      )
    )

    try await recoveredCoordinator.open(
      url: URL(string: "https://example.com/ordinary-after-nil-date-restart")!,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    #expect(await fixture.applications.launches.count == 2)
    #expect(await recoveredEvents.invocations.isEmpty)
  }

  @Test func lateSaveFailureQuarantineIsNeverReusedForPrivateRouting() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      storeFailure: .saveAfterPersistence,
      terminationSucceeds: true,
      keepsSnapshotAfterSuccessfulTermination: true
    )
    defer { fixture.removeRoot() }

    await #expect(throws: TestFailure.save) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/late-save-fire")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(try fixture.realStore.quarantineRecords().map(\.marker.processIdentifier) == [7001])
    await fixture.applications.setNextLaunch(
      DuckDuckGoProcessCoordinatorTests.makeSnapshot(
        processIdentifier: 8001,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 9_003)
      )
    )

    await #expect(throws: TestFailure.save) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/private-after-late-save")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }

    #expect(await fixture.applications.launches.count == 2)
    #expect(
      !(await fixture.events.invocations).contains {
        $0.processIdentifier == 7001
      }
    )
  }

  @Test func pendingQuarantineFailurePreventsLaunchAndRemovesFreshSession() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      storeFailure: .quarantineSave,
      terminationSucceeds: true
    )
    defer { fixture.removeRoot() }

    await #expect(throws: TestFailure.quarantine) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/quarantine-save-failure")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(await fixture.applications.launches.isEmpty)
    #expect(await fixture.applications.terminatedPIDs.isEmpty)
    #expect(try fixture.realStore.quarantineRecords().isEmpty)
    #expect(fixture.sessionDirectoryNames().isEmpty)
  }

  @Test func failedPostlaunchQuarantineUpdateSurvivesRestartAsPending() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      storeFailure: .quarantineUpdate,
      terminationSucceeds: true,
      keepsSnapshotAfterSuccessfulTermination: true
    )
    defer { fixture.removeRoot() }

    await #expect(throws: TestFailure.quarantine) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/quarantine-update-failure")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }
    #expect(await fixture.applications.launches.count == 1)
    #expect(await fixture.applications.terminatedPIDs == [7001])
    let pending = try #require(fixture.realStore.quarantineRecords().only)
    #expect(pending.marker.processIdentifier == nil)
    let recoveredEvents = RecordingDuckDuckGoAppleEventSender()
    let recoveredCoordinator = DuckDuckGoProcessCoordinator(
      compatibilityChecker: StubDuckDuckGoCompatibility(value: .fire),
      applications: fixture.applications,
      events: recoveredEvents,
      stateStore: fixture.realStore,
      rollbackExitTimeout: .zero
    )
    await fixture.applications.setNextLaunch(
      Self.makeSnapshot(
        processIdentifier: 8001,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 9_201)
      )
    )

    try await recoveredCoordinator.open(
      url: URL(string: "https://example.com/ordinary-after-pending-restart")!,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    #expect(await fixture.applications.launches.count == 2)
    #expect(await recoveredEvents.invocations.isEmpty)
  }

  @Test func atomicManagedCommitDoesNotNeedASecondQuarantineRemoval() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire, storeFailure: .quarantineRemoval)
    defer { fixture.removeRoot() }
    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/atomic")!,
      applicationURL: fixture.applicationURL, mode: .private)
    #expect(try fixture.realStore.quarantineEntries().isEmpty)
    #expect(try fixture.realStore.records().map(\.marker.processIdentifier) == [7001])
    let events = RecordingDuckDuckGoAppleEventSender()
    let recovered = DuckDuckGoProcessCoordinator(
      compatibilityChecker: StubDuckDuckGoCompatibility(value: .fire),
      applications: fixture.applications, events: events, stateStore: fixture.realStore)
    try await recovered.open(
      url: URL(string: "https://example.com/restart")!,
      applicationURL: fixture.applicationURL, mode: .private)
    #expect(await fixture.applications.launches.count == 1)
    #expect(await events.invocations.map(\.processIdentifier) == [7001])
  }

  @Test func destructiveRollbackRequiresExactLaunchDate() async throws {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      storeFailure: .save,
      snapshotLaunchDateOffsetAfterLaunch: 0.5
    )
    defer { fixture.removeRoot() }

    await #expect(throws: TestFailure.save) {
      try await fixture.coordinator.open(
        url: URL(string: "https://example.com/not-exact-launch")!,
        applicationURL: fixture.applicationURL,
        mode: .private
      )
    }

    #expect(await fixture.applications.terminatedPIDs.isEmpty)
    #expect(fixture.sessionDirectoryNames().count == 1)
  }

  @Test func ordinaryLaunchUsesTheDiscoveredPhysicalApplicationWithoutPrivateCompatibilityCheck() async throws {
    let parent = FileManager.default.temporaryDirectory.appending(
      path: "PickVia-DuckDuckGo-Link-\(UUID())",
      directoryHint: .isDirectory
    )
    let realApplicationURL = parent.appending(path: "DuckDuckGo.app")
    let linkedApplicationURL = parent.appending(path: "DuckDuckGo Link.app")
    try FileManager.default.createDirectory(
      at: realApplicationURL,
      withIntermediateDirectories: true
    )
    try FileManager.default.createSymbolicLink(
      at: linkedApplicationURL,
      withDestinationURL: realApplicationURL
    )
    defer { try? FileManager.default.removeItem(at: parent) }
    let checker = SequenceDuckDuckGoCompatibility(values: [.ordinaryOnly])
    let executableURL = realApplicationURL.appending(
      path: "Contents/MacOS/DuckDuckGo"
    )
    let applications = RecordingDuckDuckGoApplicationManager(
      snapshots: [:],
      nextLaunch: Self.makeSnapshot(
        processIdentifier: 7001,
        applicationURL: realApplicationURL,
        executableURL: executableURL,
        launchDate: Date(timeIntervalSince1970: 1_234)
      )
    )
    let root = parent.appending(path: "State")
    let coordinator = DuckDuckGoProcessCoordinator(
      compatibilityChecker: checker,
      applications: applications,
      events: RecordingDuckDuckGoAppleEventSender(),
      stateStore: DuckDuckGoManagedStateStore(rootDirectory: root)
    )

    let resolvedApplicationURL = linkedApplicationURL.standardizedFileURL
      .resolvingSymlinksInPath().standardizedFileURL
    try await coordinator.open(
      url: URL(string: "https://example.com/resolved")!,
      applicationURL: resolvedApplicationURL,
      mode: .normal
    )

    #expect(checker.receivedURLs.isEmpty)
    #expect(
      await applications.launches.only?.applicationURL == resolvedApplicationURL
    )
  }

  @Test func startupCleanupRemovesTerminatedStateAndPreservesLiveQuarantine()
    async throws
  {
    let root = FileManager.default.temporaryDirectory.appending(
      path: "PickVia-DuckDuckGo-Startup-\(UUID())",
      directoryHint: .isDirectory
    )
    defer { try? FileManager.default.removeItem(at: root) }
    let applicationURL = URL(
      fileURLWithPath: "/Applications/DuckDuckGo.app",
      isDirectory: true
    )
    let executableURL = applicationURL.appending(path: "Contents/MacOS/DuckDuckGo")
    let store = DuckDuckGoManagedStateStore(rootDirectory: root)
    let terminatedSession = try store.prepareHome()
    let terminatedDate = Date(timeIntervalSince1970: 7_001)
    try store.save(
      DuckDuckGoManagedProcessMarker(
        identifier: terminatedSession.identifier,
        processIdentifier: 7001,
        launchDate: terminatedDate,
        applicationPath: applicationURL.path,
        executablePath: executableURL.path
      ),
      for: terminatedSession
    )
    let liveSession = try store.prepareHome()
    let liveDate = Date(timeIntervalSince1970: 7_101)
    try store.saveQuarantine(
      DuckDuckGoLaunchQuarantineMarker(
        identifier: liveSession.identifier,
        processIdentifier: 7101,
        launchDate: liveDate,
        applicationPath: applicationURL.path,
        executablePath: executableURL.path
      ),
      for: liveSession
    )
    let applications = RecordingDuckDuckGoApplicationManager(
      snapshots: [
        7001: Self.makeSnapshot(
          processIdentifier: 7001,
          applicationURL: applicationURL,
          executableURL: executableURL,
          launchDate: terminatedDate,
          isTerminated: true
        ),
        7101: Self.makeSnapshot(
          processIdentifier: 7101,
          applicationURL: applicationURL,
          executableURL: executableURL,
          launchDate: liveDate
        ),
      ],
      nextLaunch: Self.makeSnapshot(
        processIdentifier: 8001,
        applicationURL: applicationURL,
        executableURL: executableURL,
        launchDate: Date(timeIntervalSince1970: 8_001)
      )
    )
    let events = RecordingDuckDuckGoAppleEventSender()
    let coordinator = DuckDuckGoProcessCoordinator(
      compatibilityChecker: StubDuckDuckGoCompatibility(value: .fire),
      applications: applications,
      events: events,
      stateStore: store,
      rollbackExitTimeout: .zero,
      startsStartupCleanup: true
    )

    try await coordinator.waitForStartupCleanup()

    #expect(try store.records().isEmpty)
    #expect(try store.quarantineRecords().map(\.marker.processIdentifier) == [7101])
    #expect(await applications.launches.isEmpty)
    #expect(await events.invocations.isEmpty)
  }

  @Test func quarantineAuthorityAppliesToEveryProcessMarkerInItsSession() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    defer { fixture.removeRoot() }
    let session = try fixture.realStore.prepareHome()
    let quarantineDate = Date(timeIntervalSince1970: 7_101)
    let processDate = Date(timeIntervalSince1970: 7_201)
    try fixture.realStore.writeLegacy(
      DuckDuckGoLaunchQuarantineMarker(
        identifier: session.identifier,
        processIdentifier: 7101,
        launchDate: quarantineDate,
        applicationPath: fixture.applicationURL.path,
        executablePath: fixture.executableURL.path
      ),
      for: session
    )
    try fixture.realStore.writeLegacy(
      DuckDuckGoManagedProcessMarker(
        identifier: session.identifier,
        processIdentifier: 7201,
        launchDate: processDate,
        applicationPath: fixture.applicationURL.path,
        executablePath: fixture.executableURL.path
      ),
      for: session
    )
    await fixture.applications.setSnapshot(
      Self.makeSnapshot(
        processIdentifier: 7101,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: quarantineDate
      )
    )
    await fixture.applications.setSnapshot(
      Self.makeSnapshot(
        processIdentifier: 7201,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: processDate
      )
    )
    await fixture.applications.setNextLaunch(
      Self.makeSnapshot(
        processIdentifier: 8001,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 8_001)
      )
    )

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/session-wide-normal")!,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )
    await fixture.applications.setNextLaunch(
      Self.makeSnapshot(
        processIdentifier: 8002,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 8_002)
      )
    )
    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/session-wide-private")!,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(await fixture.applications.launches.count == 2)
    #expect(
      !(await fixture.events.invocations).contains {
        $0.processIdentifier == 7101 || $0.processIdentifier == 7201
      }
    )
    #expect(await fixture.events.invocations.map(\.processIdentifier) == [8002])
    #expect(FileManager.default.fileExists(atPath: session.sessionDirectory.path))
  }

  @Test func staleQuarantineRemovesOnlyMarkerWhenSameSessionProcessIsLive() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    defer { fixture.removeRoot() }
    let session = try fixture.realStore.prepareHome()
    let quarantineDate = Date(timeIntervalSince1970: 7_601)
    let processDate = Date(timeIntervalSince1970: 7_701)
    try fixture.realStore.writeLegacy(
      DuckDuckGoLaunchQuarantineMarker(
        identifier: session.identifier,
        processIdentifier: 7601,
        launchDate: quarantineDate,
        applicationPath: fixture.applicationURL.path,
        executablePath: fixture.executableURL.path
      ),
      for: session
    )
    try fixture.realStore.writeLegacy(
      DuckDuckGoManagedProcessMarker(
        identifier: session.identifier,
        processIdentifier: 7701,
        launchDate: processDate,
        applicationPath: fixture.applicationURL.path,
        executablePath: fixture.executableURL.path
      ),
      for: session
    )
    await fixture.applications.setSnapshot(
      Self.makeSnapshot(
        processIdentifier: 7601,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: quarantineDate.addingTimeInterval(1)
      )
    )
    await fixture.applications.setSnapshot(
      Self.makeSnapshot(
        processIdentifier: 7701,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: processDate
      )
    )

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/live-process-wins")!,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(await fixture.applications.launches.isEmpty)
    #expect(await fixture.events.invocations.map(\.processIdentifier) == [7701])
    #expect(!FileManager.default.fileExists(atPath: session.quarantineURL.path))
    #expect(try fixture.realStore.records().map(\.marker.processIdentifier) == [7701])
  }

  @Test func startupRemovesStaleQuarantineButPreservesSameSessionLiveProcess()
    async throws
  {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    defer { fixture.removeRoot() }
    let session = try fixture.realStore.prepareHome()
    let quarantineDate = Date(timeIntervalSince1970: 7_801)
    let processDate = Date(timeIntervalSince1970: 7_901)
    try fixture.realStore.writeLegacy(
      DuckDuckGoLaunchQuarantineMarker(
        identifier: session.identifier,
        processIdentifier: 7801,
        launchDate: quarantineDate,
        applicationPath: fixture.applicationURL.path,
        executablePath: fixture.executableURL.path
      ),
      for: session
    )
    try fixture.realStore.writeLegacy(
      DuckDuckGoManagedProcessMarker(
        identifier: session.identifier,
        processIdentifier: 7901,
        launchDate: processDate,
        applicationPath: fixture.applicationURL.path,
        executablePath: fixture.executableURL.path
      ),
      for: session
    )
    await fixture.applications.setSnapshot(
      Self.makeSnapshot(
        processIdentifier: 7801,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: quarantineDate.addingTimeInterval(1)
      )
    )
    await fixture.applications.setSnapshot(
      Self.makeSnapshot(
        processIdentifier: 7901,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: processDate
      )
    )
    let startupCoordinator = DuckDuckGoProcessCoordinator(
      compatibilityChecker: StubDuckDuckGoCompatibility(value: .fire),
      applications: fixture.applications,
      events: fixture.events,
      stateStore: fixture.realStore,
      rollbackExitTimeout: .zero,
      startsStartupCleanup: true
    )

    try await startupCoordinator.waitForStartupCleanup()

    #expect(!FileManager.default.fileExists(atPath: session.quarantineURL.path))
    #expect(try fixture.realStore.records().map(\.marker.processIdentifier) == [7901])
    #expect(FileManager.default.fileExists(atPath: session.sessionDirectory.path))
  }

  @Test func staleQuarantinePreservesSameSessionAmbiguousProcessAndExcludesBoth()
    async throws
  {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    defer { fixture.removeRoot() }
    let session = try fixture.realStore.prepareHome()
    let quarantineDate = Date(timeIntervalSince1970: 7_801)
    let processDate = Date(timeIntervalSince1970: 7_901)
    try fixture.realStore.writeLegacy(
      DuckDuckGoLaunchQuarantineMarker(
        identifier: session.identifier,
        processIdentifier: 7801,
        launchDate: quarantineDate,
        applicationPath: fixture.applicationURL.path,
        executablePath: fixture.executableURL.path
      ),
      for: session
    )
    try fixture.realStore.writeLegacy(
      DuckDuckGoManagedProcessMarker(
        identifier: session.identifier,
        processIdentifier: 7901,
        launchDate: processDate,
        applicationPath: fixture.applicationURL.path,
        executablePath: fixture.executableURL.path
      ),
      for: session
    )
    await fixture.applications.setSnapshot(
      Self.makeSnapshot(
        processIdentifier: 7801,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: quarantineDate.addingTimeInterval(1)
      )
    )
    await fixture.applications.setSnapshot(
      Self.makeSnapshot(
        processIdentifier: 7901,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: nil
      )
    )
    await fixture.applications.setNextLaunch(
      Self.makeSnapshot(
        processIdentifier: 8001,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 8_001)
      )
    )

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/ambiguous-process-wins")!,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    #expect(await fixture.applications.launches.count == 1)
    #expect(await fixture.events.invocations.isEmpty)
    #expect(FileManager.default.fileExists(atPath: session.quarantineURL.path))
    #expect(try fixture.realStore.records().map(\.marker.processIdentifier) == [7901])
  }

  @Test func unreadableOwnershipStateDoesNotBlockOrdinaryRouting() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    defer { fixture.removeRoot() }
    let failingStore = FailingDuckDuckGoManagedStateStore(
      underlying: fixture.realStore,
      failure: .startupEntriesOnce
    )
    let coordinator = DuckDuckGoProcessCoordinator(
      compatibilityChecker: StubDuckDuckGoCompatibility(value: .fire),
      applications: fixture.applications,
      events: fixture.events,
      stateStore: failingStore,
      rollbackExitTimeout: .zero,
      startsStartupCleanup: false
    )
    let url = URL(string: "https://example.com/startup-retry")!

    try await coordinator.open(
      url: url,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )
    #expect(await fixture.applications.launches.count == 1)

    try await coordinator.open(
      url: url,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    #expect(await fixture.applications.launches.count == 1)
  }

  @Test func duplicateQuarantinePIDStillProtectsEveryUUIDSession() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    defer { fixture.removeRoot() }
    let quarantineDate = Date(timeIntervalSince1970: 7_501)
    let identifiers = [
      UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
      UUID(uuidString: "22222222-3333-4444-5555-666666666666")!,
    ]
    for (index, identifier) in identifiers.enumerated() {
      let session = try fixture.realStore.prepareHome(identifier: identifier)
      try fixture.realStore.writeLegacy(
        DuckDuckGoLaunchQuarantineMarker(
          identifier: identifier,
          processIdentifier: 7501,
          launchDate: quarantineDate,
          applicationPath: fixture.applicationURL.path,
          executablePath: fixture.executableURL.path
        ),
        for: session
      )
      let processIdentifier = Int32(7601 + index)
      let processDate = Date(timeIntervalSince1970: 7_601 + Double(index))
      try fixture.realStore.writeLegacy(
        DuckDuckGoManagedProcessMarker(
          identifier: identifier,
          processIdentifier: processIdentifier,
          launchDate: processDate,
          applicationPath: fixture.applicationURL.path,
          executablePath: fixture.executableURL.path
        ),
        for: session
      )
      await fixture.applications.setSnapshot(
        Self.makeSnapshot(
          processIdentifier: processIdentifier,
          applicationURL: fixture.applicationURL,
          executableURL: fixture.executableURL,
          launchDate: processDate
        )
      )
    }
    await fixture.applications.setSnapshot(
      Self.makeSnapshot(
        processIdentifier: 7501,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: quarantineDate
      )
    )
    await fixture.applications.setNextLaunch(
      Self.makeSnapshot(
        processIdentifier: 8001,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 8_401)
      )
    )

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/duplicate-quarantine-pid")!,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(await fixture.applications.launches.count == 1)
    #expect(await fixture.events.invocations.map(\.processIdentifier) == [8001])
  }

  @Test func corruptQuarantineBlocksProcessReuseAndStartupDeletion() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    defer { fixture.removeRoot() }
    let session = try fixture.realStore.prepareHome()
    let processDate = Date(timeIntervalSince1970: 7_301)
    try Data("not json".utf8).write(to: session.quarantineURL)
    try fixture.realStore.writeLegacy(
      DuckDuckGoManagedProcessMarker(
        identifier: session.identifier,
        processIdentifier: 7301,
        launchDate: processDate,
        applicationPath: fixture.applicationURL.path,
        executablePath: fixture.executableURL.path
      ),
      for: session
    )
    await fixture.applications.setSnapshot(
      Self.makeSnapshot(
        processIdentifier: 7301,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: processDate,
        isTerminated: true
      )
    )
    let startupCoordinator = DuckDuckGoProcessCoordinator(
      compatibilityChecker: StubDuckDuckGoCompatibility(value: .fire),
      applications: fixture.applications,
      events: fixture.events,
      stateStore: fixture.realStore,
      rollbackExitTimeout: .zero,
      startsStartupCleanup: true
    )

    try await startupCoordinator.waitForStartupCleanup()
    #expect(FileManager.default.fileExists(atPath: session.sessionDirectory.path))
    #expect(try Data(contentsOf: session.quarantineURL) == Data("not json".utf8))
    await fixture.applications.setSnapshot(
      Self.makeSnapshot(
        processIdentifier: 7301,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: processDate
      )
    )
    await fixture.applications.setNextLaunch(
      Self.makeSnapshot(
        processIdentifier: 8001,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 8_101)
      )
    )

    try await startupCoordinator.open(
      url: URL(string: "https://example.com/corrupt-private")!,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(
      !(await fixture.events.invocations).contains {
        $0.processIdentifier == 7301
      }
    )
  }

  @Test func symlinkQuarantineBlocksProcessReuseWithoutTouchingTarget() async throws {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    let external = fixture.root.deletingLastPathComponent()
      .appending(path: "PickVia-Quarantine-Target-\(UUID()).json")
    defer {
      fixture.removeRoot()
      try? FileManager.default.removeItem(at: external)
    }
    let session = try fixture.realStore.prepareHome()
    let processDate = Date(timeIntervalSince1970: 7_401)
    try Data("external keep".utf8).write(to: external)
    try FileManager.default.createSymbolicLink(
      at: session.quarantineURL,
      withDestinationURL: external
    )
    try fixture.realStore.writeLegacy(
      DuckDuckGoManagedProcessMarker(
        identifier: session.identifier,
        processIdentifier: 7401,
        launchDate: processDate,
        applicationPath: fixture.applicationURL.path,
        executablePath: fixture.executableURL.path
      ),
      for: session
    )
    await fixture.applications.setSnapshot(
      Self.makeSnapshot(
        processIdentifier: 7401,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: processDate
      )
    )
    await fixture.applications.setNextLaunch(
      Self.makeSnapshot(
        processIdentifier: 8001,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 8_201)
      )
    )

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/symlink-private")!,
      applicationURL: fixture.applicationURL,
      mode: .private
    )

    #expect(
      !(await fixture.events.invocations).contains {
        $0.processIdentifier == 7401
      }
    )
    #expect(try Data(contentsOf: external) == Data("external keep".utf8))
    #expect(FileManager.default.fileExists(atPath: session.sessionDirectory.path))
  }

  @Test func opaqueQuarantineWithoutProcessPIDExcludesEveryAmbientDuckDuckGo()
    async throws
  {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      unmanagedPIDs: [7501]
    )
    defer { fixture.removeRoot() }
    let session = try fixture.realStore.prepareHome()
    try Data("opaque".utf8).write(to: session.quarantineURL)
    await fixture.applications.setNextLaunch(
      Self.makeSnapshot(
        processIdentifier: 8001,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 8_301)
      )
    )

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/opaque-normal")!,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    #expect(await fixture.applications.launches.count == 1)
    #expect(await fixture.events.invocations.isEmpty)
    #expect(FileManager.default.fileExists(atPath: session.sessionDirectory.path))
  }

  @Test func unattributedQuarantineSkipsOrdinaryProcessEnumeration()
    async throws
  {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    defer { fixture.removeRoot() }
    let session = try fixture.realStore.prepareHome()
    try Data("opaque".utf8).write(to: session.quarantineURL)
    let unresolvedFire = Self.makeSnapshot(
      processIdentifier: 7501,
      applicationURL: fixture.applicationURL,
      executableURL: fixture.executableURL,
      launchDate: Date(timeIntervalSince1970: 7_501)
    )
    await fixture.applications.setSnapshot(unresolvedFire)
    await fixture.applications.setRunningApplicationResponses([
      [],
      [unresolvedFire],
    ])
    await fixture.applications.setNextLaunch(
      Self.makeSnapshot(
        processIdentifier: 8001,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 8_001)
      )
    )
    let url = URL(string: "https://example.com/opaque-race")!

    try await fixture.coordinator.open(
      url: url,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    #expect(await fixture.applications.runningApplicationsCallCount == 0)
    let launch = try #require(await fixture.applications.launches.only)
    #expect(launch.urls == [url])
    #expect(launch.createsNewApplicationInstance)
    #expect(launch.arguments.isEmpty)
    #expect(launch.environment.isEmpty)
    #expect(launch.activates)
    #expect(await fixture.events.invocations.isEmpty)
    #expect(!(await fixture.applications.activatedPIDs).contains(7501))
  }

  @Test func opaqueQuarantineWithReadableStaleProcessStillExcludesAmbientDuckDuckGo()
    async throws
  {
    let fixture = try CoordinatorFixture(
      compatibility: .fire,
      unmanagedPIDs: [7501]
    )
    defer { fixture.removeRoot() }
    let session = try fixture.realStore.prepareHome()
    try Data("opaque".utf8).write(to: session.quarantineURL)
    let staleDate = Date(timeIntervalSince1970: 7_301)
    try fixture.realStore.writeLegacy(
      DuckDuckGoManagedProcessMarker(
        identifier: session.identifier,
        processIdentifier: 7301,
        launchDate: staleDate,
        applicationPath: fixture.applicationURL.path,
        executablePath: fixture.executableURL.path
      ),
      for: session
    )
    await fixture.applications.setSnapshot(
      Self.makeSnapshot(
        processIdentifier: 7301,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: staleDate,
        isTerminated: true
      )
    )
    await fixture.applications.setNextLaunch(
      Self.makeSnapshot(
        processIdentifier: 8001,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 8_401)
      )
    )

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/opaque-readable-normal")!,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    #expect(await fixture.applications.launches.count == 1)
    #expect(await fixture.events.invocations.isEmpty)
    #expect(FileManager.default.fileExists(atPath: session.sessionDirectory.path))
  }

  @Test func quarantineThatBecomesOpaqueOverridesPreviouslyLoadedInMemoryIdentity()
    async throws
  {
    let fixture = try CoordinatorFixture(compatibility: .fire)
    defer { fixture.removeRoot() }
    let session = try fixture.realStore.prepareHome()
    let quarantineDate = Date(timeIntervalSince1970: 7_501)
    try fixture.realStore.writeLegacy(
      DuckDuckGoLaunchQuarantineMarker(
        identifier: session.identifier,
        processIdentifier: 7501,
        launchDate: quarantineDate,
        applicationPath: fixture.applicationURL.path,
        executablePath: fixture.executableURL.path
      ),
      for: session
    )
    await fixture.applications.setSnapshot(
      Self.makeSnapshot(
        processIdentifier: 7501,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: quarantineDate
      )
    )

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/load-quarantine")!,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )
    try Data("became opaque".utf8).write(to: session.quarantineURL)
    await fixture.applications.setSnapshot(
      Self.makeSnapshot(
        processIdentifier: 7501,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: quarantineDate,
        isTerminated: true
      )
    )
    await fixture.applications.setNextLaunch(
      Self.makeSnapshot(
        processIdentifier: 8001,
        applicationURL: fixture.applicationURL,
        executableURL: fixture.executableURL,
        launchDate: Date(timeIntervalSince1970: 8_501)
      )
    )

    try await fixture.coordinator.open(
      url: URL(string: "https://example.com/opaque-wins")!,
      applicationURL: fixture.applicationURL,
      mode: .normal
    )

    #expect(FileManager.default.fileExists(atPath: session.sessionDirectory.path))
    #expect(try Data(contentsOf: session.quarantineURL) == Data("became opaque".utf8))
  }

  private static func snapshot(
    copying value: DuckDuckGoApplicationSnapshot,
    bundleIdentifier: String? = nil,
    executableURL: URL? = nil
  ) -> DuckDuckGoApplicationSnapshot {
    DuckDuckGoApplicationSnapshot(
      processIdentifier: value.processIdentifier,
      bundleIdentifier: bundleIdentifier ?? value.bundleIdentifier,
      bundleURL: value.bundleURL,
      executableURL: executableURL ?? value.executableURL,
      launchDate: value.launchDate,
      isFinishedLaunching: value.isFinishedLaunching,
      isTerminated: value.isTerminated
    )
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
  private(set) var terminatedPIDs: [Int32] = []
  private(set) var waitTimeouts: [Duration] = []
  private(set) var runningApplicationsCallCount = 0
  let activationSucceeds: Bool
  let terminationSucceeds: Bool
  let removesSnapshotOnTermination: Bool
  let launchError: TestFailure?
  let waitError: TestFailure?
  let suspendsLaunch: Bool
  let snapshotLaunchDateOffsetAfterLaunch: TimeInterval
  private var suspendedLaunches: [CheckedContinuation<Void, Never>] = []
  private var terminationContinuation: AsyncStream<Void>.Continuation?
  var observesTerminations: Bool { terminationContinuation != nil }

  func terminationEvents() async -> AsyncStream<Void> {
    let (stream, continuation) = AsyncStream<Void>.makeStream()
    terminationContinuation = continuation
    return stream
  }

  func emitTermination(processIdentifier: Int32) {
    snapshots.removeValue(forKey: processIdentifier)
    terminationContinuation?.yield(())
  }

  private var runningApplicationResponses: [[DuckDuckGoApplicationSnapshot]] = []

  init(
    snapshots: [Int32: DuckDuckGoApplicationSnapshot],
    nextLaunch: DuckDuckGoApplicationSnapshot,
    activationSucceeds: Bool = true,
    terminationSucceeds: Bool = true,
    removesSnapshotOnTermination: Bool = true,
    launchError: TestFailure? = nil,
    waitError: TestFailure? = nil,
    suspendsLaunch: Bool = false,
    snapshotLaunchDateOffsetAfterLaunch: TimeInterval = 0
  ) {
    self.snapshots = snapshots
    self.nextLaunch = nextLaunch
    self.activationSucceeds = activationSucceeds
    self.terminationSucceeds = terminationSucceeds
    self.removesSnapshotOnTermination = removesSnapshotOnTermination
    self.launchError = launchError
    self.waitError = waitError
    self.suspendsLaunch = suspendsLaunch
    self.snapshotLaunchDateOffsetAfterLaunch = snapshotLaunchDateOffsetAfterLaunch
  }

  func runningApplications(bundleIdentifier: String) async
    -> [DuckDuckGoApplicationSnapshot]
  {
    runningApplicationsCallCount += 1
    if !runningApplicationResponses.isEmpty {
      return runningApplicationResponses.removeFirst()
    }
    return snapshots.values.filter { $0.bundleIdentifier == bundleIdentifier }
  }

  func launch(_ request: DuckDuckGoApplicationLaunchRequest) async throws
    -> DuckDuckGoApplicationSnapshot
  {
    launches.append(request)
    if let launchError { throw launchError }
    if suspendsLaunch && launches.count == 1 {
      await withCheckedContinuation { continuation in
        suspendedLaunches.append(continuation)
      }
    }
    snapshots[nextLaunch.processIdentifier] = DuckDuckGoApplicationSnapshot(
      processIdentifier: nextLaunch.processIdentifier,
      bundleIdentifier: nextLaunch.bundleIdentifier,
      bundleURL: nextLaunch.bundleURL,
      executableURL: nextLaunch.executableURL,
      launchDate: nextLaunch.launchDate?.addingTimeInterval(
        snapshotLaunchDateOffsetAfterLaunch
      ),
      isFinishedLaunching: nextLaunch.isFinishedLaunching,
      isTerminated: nextLaunch.isTerminated
    )
    return nextLaunch
  }

  func waitUntilLaunchCount(_ expectedCount: Int) async {
    while launches.count < expectedCount {
      await Task.yield()
    }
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
    waitTimeouts.append(timeout)
    if let waitError { throw waitError }
    guard let value = snapshots[processIdentifier], !value.isTerminated else {
      throw DuckDuckGoApplicationManagerError.launchTimedOut(
        processIdentifier: processIdentifier)
    }
    return value
  }

  func activate(processIdentifier: Int32) async -> Bool {
    activatedPIDs.append(processIdentifier)
    return activationSucceeds
      && snapshots[processIdentifier]?.isTerminated == false
  }

  func terminate(processIdentifier: Int32) async -> Bool {
    terminatedPIDs.append(processIdentifier)
    if removesSnapshotOnTermination {
      snapshots.removeValue(forKey: processIdentifier)
    }
    return terminationSucceeds
  }

  func mutateSnapshot(
    processIdentifier: Int32,
    transform: @Sendable (DuckDuckGoApplicationSnapshot) -> DuckDuckGoApplicationSnapshot
  ) {
    guard let value = snapshots[processIdentifier] else { return }
    snapshots[processIdentifier] = transform(value)
  }

  func setSnapshot(_ snapshot: DuckDuckGoApplicationSnapshot) {
    snapshots[snapshot.processIdentifier] = snapshot
  }

  func setNextLaunch(_ snapshot: DuckDuckGoApplicationSnapshot) {
    nextLaunch = snapshot
  }

  func setRunningApplicationResponses(
    _ responses: [[DuckDuckGoApplicationSnapshot]]
  ) {
    runningApplicationResponses = responses
  }
}

private actor RecordingDuckDuckGoAppleEventSender: DuckDuckGoAppleEventSending {
  struct Invocation: Equatable, Sendable {
    let event: DuckDuckGoAppleEvent
    let processIdentifier: Int32
  }

  private(set) var invocations: [Invocation] = []
  let errorCode: Int?

  init(errorCode: Int? = nil) {
    self.errorCode = errorCode
  }

  func send(
    _ event: DuckDuckGoAppleEvent,
    processIdentifier: Int32
  ) async throws {
    invocations.append(.init(event: event, processIdentifier: processIdentifier))
    if let errorCode {
      throw NSError(domain: NSOSStatusErrorDomain, code: errorCode)
    }
  }
}

private struct StubDuckDuckGoCompatibility: DuckDuckGoBuildCompatibilityChecking {
  let value: DuckDuckGoBuildCompatibility

  func compatibility(of applicationURL: URL) -> DuckDuckGoBuildCompatibility {
    value
  }
}

private final class SequenceDuckDuckGoCompatibility:
  DuckDuckGoBuildCompatibilityChecking, @unchecked Sendable
{
  private let lock = NSLock()
  private var values: [DuckDuckGoBuildCompatibility]
  private var urls: [URL] = []

  init(values: [DuckDuckGoBuildCompatibility]) {
    self.values = values
  }

  var receivedURLs: [URL] {
    lock.withLock { urls }
  }

  func compatibility(of applicationURL: URL) -> DuckDuckGoBuildCompatibility {
    lock.withLock {
      urls.append(applicationURL)
      return values.removeFirst()
    }
  }
}

private final class FailingDuckDuckGoManagedStateStore:
  DuckDuckGoManagedStateStoring, @unchecked Sendable
{
  enum Failure {
    case save
    case saveAfterPersistence
    case quarantineSave
    case quarantineUpdate
    case quarantineRemoval
    case startupEntriesOnce
    case removal
  }

  let underlying: DuckDuckGoManagedStateStore
  let failure: Failure?
  private let lock = NSLock()
  private var didFailStartupEntries = false

  init(underlying: DuckDuckGoManagedStateStore, failure: Failure?) {
    self.underlying = underlying
    self.failure = failure
  }

  func prepareHome(identifier: UUID) throws -> DuckDuckGoManagedSession {
    try underlying.prepareHome(identifier: identifier)
  }

  func save(
    _ marker: DuckDuckGoManagedProcessMarker,
    for session: DuckDuckGoManagedSession
  ) throws {
    if failure == .save { throw TestFailure.save }
    try underlying.save(marker, for: session)
    if failure == .saveAfterPersistence { throw TestFailure.save }
  }

  func records() throws -> [DuckDuckGoManagedSessionRecord] {
    try underlying.records()
  }

  func saveQuarantine(
    _ marker: DuckDuckGoLaunchQuarantineMarker,
    for session: DuckDuckGoManagedSession
  ) throws {
    if failure == .quarantineSave { throw TestFailure.quarantine }
    if failure == .quarantineUpdate, marker.processIdentifier != nil {
      throw TestFailure.quarantine
    }
    try underlying.saveQuarantine(marker, for: session)
  }

  func quarantineEntries() throws -> [DuckDuckGoLaunchQuarantineEntry] {
    if failure == .startupEntriesOnce {
      let shouldFail = lock.withLock {
        guard !didFailStartupEntries else { return false }
        didFailStartupEntries = true
        return true
      }
      if shouldFail { throw TestFailure.startup }
    }
    return try underlying.quarantineEntries()
  }

  func removeQuarantine(for session: DuckDuckGoManagedSession) throws {
    if failure == .quarantineRemoval { throw TestFailure.quarantine }
    try underlying.removeQuarantine(for: session)
  }

  func removeSession(identifier: UUID) throws {
    if failure == .removal { throw TestFailure.cleanup }
    try underlying.removeSession(identifier: identifier)
  }
}

private final class CoordinatorFixture: @unchecked Sendable {
  let root: URL
  let applicationURL = URL(
    fileURLWithPath: "/Applications/DuckDuckGo.app",
    isDirectory: true
  )
  let executableURL: URL
  let nextLaunch: DuckDuckGoApplicationSnapshot
  let realStore: DuckDuckGoManagedStateStore
  let applications: RecordingDuckDuckGoApplicationManager
  let events: RecordingDuckDuckGoAppleEventSender
  let coordinator: DuckDuckGoProcessCoordinator

  convenience init(
    compatibility: DuckDuckGoBuildCompatibility,
    existingManagedPIDs: [Int32] = [],
    unmanagedPIDs: [Int32] = [],
    managedSnapshotLaunchDateOffset: TimeInterval = 0,
    managedProcessIsTerminated: Bool = false,
    eventErrorCode: Int? = nil,
    activationSucceeds: Bool = true,
    launchError: TestFailure? = nil,
    waitError: TestFailure? = nil,
    storeFailure: FailingDuckDuckGoManagedStateStore.Failure? = nil,
    terminationSucceeds: Bool = true,
    removesSnapshotWhenTerminationFails: Bool = false,
    keepsSnapshotAfterSuccessfulTermination: Bool = false,
    launchedBundleIdentifier: String? = DuckDuckGoBuildCompatibilityChecker.bundleIdentifier,
    launchedHasLaunchDate: Bool = true,
    suspendsLaunch: Bool = false,
    snapshotLaunchDateOffsetAfterLaunch: TimeInterval = 0
  ) throws {
    try self.init(
      compatibilityChecker: StubDuckDuckGoCompatibility(value: compatibility),
      existingManagedPIDs: existingManagedPIDs,
      unmanagedPIDs: unmanagedPIDs,
      managedSnapshotLaunchDateOffset: managedSnapshotLaunchDateOffset,
      managedProcessIsTerminated: managedProcessIsTerminated,
      eventErrorCode: eventErrorCode,
      activationSucceeds: activationSucceeds,
      launchError: launchError,
      waitError: waitError,
      storeFailure: storeFailure,
      terminationSucceeds: terminationSucceeds,
      removesSnapshotWhenTerminationFails: removesSnapshotWhenTerminationFails,
      keepsSnapshotAfterSuccessfulTermination: keepsSnapshotAfterSuccessfulTermination,
      launchedBundleIdentifier: launchedBundleIdentifier,
      launchedHasLaunchDate: launchedHasLaunchDate,
      suspendsLaunch: suspendsLaunch,
      snapshotLaunchDateOffsetAfterLaunch: snapshotLaunchDateOffsetAfterLaunch
    )
  }

  init(
    compatibilityChecker: any DuckDuckGoBuildCompatibilityChecking,
    existingManagedPIDs: [Int32] = [],
    unmanagedPIDs: [Int32] = [],
    managedSnapshotLaunchDateOffset: TimeInterval = 0,
    managedProcessIsTerminated: Bool = false,
    eventErrorCode: Int? = nil,
    activationSucceeds: Bool = true,
    launchError: TestFailure? = nil,
    waitError: TestFailure? = nil,
    storeFailure: FailingDuckDuckGoManagedStateStore.Failure? = nil,
    terminationSucceeds: Bool = true,
    removesSnapshotWhenTerminationFails: Bool = false,
    keepsSnapshotAfterSuccessfulTermination: Bool = false,
    launchedBundleIdentifier: String? = DuckDuckGoBuildCompatibilityChecker.bundleIdentifier,
    launchedHasLaunchDate: Bool = true,
    suspendsLaunch: Bool = false,
    snapshotLaunchDateOffsetAfterLaunch: TimeInterval = 0
  ) throws {
    root = FileManager.default.temporaryDirectory.appending(
      path: "PickVia-DuckDuckGo-\(UUID().uuidString)",
      directoryHint: .isDirectory
    )
    executableURL = applicationURL.appending(path: "Contents/MacOS/DuckDuckGo")
    let launchDate = Date(timeIntervalSince1970: 1_234)
    var snapshots: [Int32: DuckDuckGoApplicationSnapshot] = [:]
    realStore = DuckDuckGoManagedStateStore(rootDirectory: root)

    for (index, existingManagedPID) in existingManagedPIDs.enumerated() {
      let session = try realStore.prepareHome()
      let markerLaunchDate = launchDate.addingTimeInterval(Double(index))
      try realStore.writeLegacy(
        DuckDuckGoManagedProcessMarker(
          identifier: session.identifier,
          processIdentifier: existingManagedPID,
          launchDate: markerLaunchDate,
          applicationPath: applicationURL.path,
          executablePath: executableURL.path
        ),
        for: session
      )
      snapshots[existingManagedPID] = DuckDuckGoProcessCoordinatorTests.makeSnapshot(
        processIdentifier: existingManagedPID,
        applicationURL: applicationURL,
        executableURL: executableURL,
        launchDate: markerLaunchDate.addingTimeInterval(
          managedSnapshotLaunchDateOffset
        ),
        isTerminated: managedProcessIsTerminated
      )
    }

    for (index, unmanagedPID) in unmanagedPIDs.enumerated() {
      snapshots[unmanagedPID] = DuckDuckGoProcessCoordinatorTests.makeSnapshot(
        processIdentifier: unmanagedPID,
        applicationURL: applicationURL,
        executableURL: executableURL,
        launchDate: launchDate.addingTimeInterval(Double(index) + 10)
      )
    }

    let nextPID: Int32 = existingManagedPIDs.isEmpty ? 7001 : 9001
    nextLaunch = DuckDuckGoProcessCoordinatorTests.makeSnapshot(
      processIdentifier: nextPID,
      applicationURL: applicationURL,
      executableURL: executableURL,
      launchDate: launchedHasLaunchDate ? launchDate.addingTimeInterval(20) : nil,
      bundleIdentifier: launchedBundleIdentifier
    )
    applications = RecordingDuckDuckGoApplicationManager(
      snapshots: snapshots,
      nextLaunch: nextLaunch,
      activationSucceeds: activationSucceeds,
      terminationSucceeds: terminationSucceeds,
      removesSnapshotOnTermination: !keepsSnapshotAfterSuccessfulTermination
        && (terminationSucceeds || removesSnapshotWhenTerminationFails),
      launchError: launchError,
      waitError: waitError,
      suspendsLaunch: suspendsLaunch,
      snapshotLaunchDateOffsetAfterLaunch: snapshotLaunchDateOffsetAfterLaunch
    )
    events = RecordingDuckDuckGoAppleEventSender(errorCode: eventErrorCode)
    let store = FailingDuckDuckGoManagedStateStore(
      underlying: realStore,
      failure: storeFailure
    )
    coordinator = DuckDuckGoProcessCoordinator(
      compatibilityChecker: compatibilityChecker,
      applications: applications,
      events: events,
      stateStore: store,
      rollbackExitTimeout: .zero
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
  case wait
  case quarantine
  case startup
  case cleanup
}

extension Collection {
  fileprivate var only: Element? {
    count == 1 ? first : nil
  }
}
