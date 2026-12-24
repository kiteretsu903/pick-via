import Foundation
import OSLog

public protocol DuckDuckGoRouting: Sendable {
  @discardableResult
  func open(
    url: URL,
    applicationURL: URL,
    mode: BrowserMode
  ) async throws -> Int32
}

enum DuckDuckGoRoutingError: Error, Equatable, Sendable {
  case unsupportedBuild
  case fireUnavailable
  case processIdentityMismatch
  case readinessTimeout
  case activationFailed
  case automationRequired
  case eventTimedOut
  case eventRejected

  // Fixed text only: never forward AppleEvent reply text, URLs, or local paths to the chooser.
  var userMessage: String {
    switch self {
    case .unsupportedBuild, .fireUnavailable:
      "This DuckDuckGo build cannot use private routing. Rescan browsers after updating PickVia, or choose another private browser."
    case .automationRequired:
      "Allow PickVia to control DuckDuckGo in System Settings → Privacy & Security → Automation, then retry."
    case .readinessTimeout:
      "DuckDuckGo did not finish starting in time. Finish any browser setup, then retry."
    case .eventTimedOut:
      "DuckDuckGo did not respond in time. Check the browser before retrying; the link may already have opened."
    case .activationFailed:
      "DuckDuckGo could not be brought forward. Check its windows before retrying; the link may already have opened."
    case .eventRejected:
      "DuckDuckGo could not complete the request. Check the browser and retry."
    case .processIdentityMismatch:
      "The selected DuckDuckGo process could not be identified. Retry or restart DuckDuckGo."
    }
  }
}

public actor DuckDuckGoProcessCoordinator: DuckDuckGoRouting {
  private enum IdentityEvaluation {
    case confirmed(DuckDuckGoApplicationSnapshot)
    case ambiguous
    case stale
  }

  private struct LiveManagedProcess: Sendable {
    let record: DuckDuckGoManagedSessionRecord
    let snapshot: DuckDuckGoApplicationSnapshot
  }

  private struct ReconciledSessions: Sendable {
    var live: [LiveManagedProcess] = []
    var excludedProcessIdentifiers: Set<Int32> = []
    var hasUnattributedSessions = false
  }

  private let compatibilityChecker: any DuckDuckGoBuildCompatibilityChecking
  private let applications: any DuckDuckGoApplicationManaging
  private let events: any DuckDuckGoAppleEventSending
  private let stateStore: any DuckDuckGoManagedStateStoring
  private let logger = Logger(
    subsystem: "com.pickvia.app",
    category: "DuckDuckGoRouting"
  )
  private var routeIsInProgress = false
  private var routeWaiters: [CheckedContinuation<Void, Never>] = []
  // Fallback identity cache when post-launch Session.json write fails; never triggers termination.
  private var inMemoryRecords: [UUID: DuckDuckGoSessionRecord] = [:]
  private let observesProcessExits: Bool
  private var startupTask: Task<Void, Never>?
  private var terminationObserverTask: Task<Void, Never>?

  public init() {
    self.init(startsStartupCleanup: true, observesProcessExits: true)
  }

  deinit {
    startupTask?.cancel()
    terminationObserverTask?.cancel()
  }

  init(
    compatibilityChecker: any DuckDuckGoBuildCompatibilityChecking =
      DuckDuckGoBuildCompatibilityChecker(),
    applications: any DuckDuckGoApplicationManaging =
      SystemDuckDuckGoApplicationManager(),
    events: any DuckDuckGoAppleEventSending =
      SystemDuckDuckGoAppleEventSender(),
    stateStore: any DuckDuckGoManagedStateStoring =
      DuckDuckGoManagedStateStore(),
    startsStartupCleanup: Bool = false,
    observesProcessExits: Bool = false
  ) {
    self.compatibilityChecker = compatibilityChecker
    self.applications = applications
    self.events = events
    self.stateStore = stateStore
    self.observesProcessExits = observesProcessExits
    if startsStartupCleanup || observesProcessExits {
      Task { [weak self] in
        await self?.startMaintenance(cleanup: startsStartupCleanup)
      }
    }
  }

  private func startMaintenance(cleanup: Bool) async {
    if cleanup {
      try? await waitForStartupCleanup()
    } else if observesProcessExits {
      let hasExisting = !inMemoryRecords.isEmpty || ((try? stateStore.sessions())?.isEmpty == false)
      syncTerminationObserver(hasManagedSessions: hasExisting)
    }
  }

  private func syncTerminationObserver(hasManagedSessions: Bool) {
    guard observesProcessExits else { return }
    if hasManagedSessions {
      guard terminationObserverTask == nil else { return }
      let applications = self.applications
      terminationObserverTask = Task { [weak self] in
        let terminations = await applications.terminationEvents()
        guard !Task.isCancelled else { return }
        try? await self?.waitForStartupCleanup()
        guard !Task.isCancelled else { return }
        for await _ in terminations {
          guard !Task.isCancelled else { break }
          try? await self?.waitForStartupCleanup()
        }
      }
    } else {
      terminationObserverTask?.cancel()
      terminationObserverTask = nil
    }
  }

  public func hasActiveManagedSessions() async -> Bool {
    await acquireRoute()
    defer { releaseRoute() }
    guard let loaded = try? stateStore.sessions() else { return true }
    if loaded.isEmpty {
      guard !inMemoryRecords.isEmpty else { return false }
      let live = await liveInMemoryExcludedPIDs()
      if live.isEmpty {
        syncTerminationObserver(hasManagedSessions: false)
      }
      return !live.isEmpty
    }
    guard let reconciled = try? await reconcileSessions() else { return true }
    return !reconciled.excludedProcessIdentifiers.isEmpty
      || !inMemoryRecords.isEmpty
      || reconciled.hasUnattributedSessions
  }

  @discardableResult
  public func open(
    url: URL,
    applicationURL: URL,
    mode: BrowserMode
  ) async throws -> Int32 {
    await acquireRoute()
    defer { releaseRoute() }
    try Task.checkCancellation()
    return try await openSerially(url: url, applicationURL: applicationURL, mode: mode)
  }

  // Startup, process-exit notifications, and routes share the same cleanup path.
  func waitForStartupCleanup() async throws {
    await acquireRoute()
    defer { releaseRoute() }
    do {
      _ = try await reconcileSessions()
    } catch {
      logger.error("DuckDuckGo session cleanup will retry on the next route or process exit")
      throw error
    }
  }

  private func openSerially(
    url: URL,
    applicationURL: URL,
    mode: BrowserMode
  ) async throws -> Int32 {
    let trustedApplicationURL = Self.canonicalFileURL(applicationURL)
    let expectedExecutableURL = Self.canonicalFileURL(
      trustedApplicationURL.appending(path: "Contents/MacOS/DuckDuckGo")
    )

    // Ordinary links do not depend on private-mode compatibility checks.
    if mode == .private {
      switch compatibilityChecker.compatibility(of: trustedApplicationURL) {
      case .unsupported: throw DuckDuckGoRoutingError.unsupportedBuild
      case .ordinaryOnly: throw DuckDuckGoRoutingError.fireUnavailable
      case .fire: break
      }
    }

    let inventory: ReconciledSessions
    do {
      inventory = try await reconcileSessions()
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      guard mode == .normal else { throw error }
      // Unreadable ownership state never blocks ordinary routing, but never reuses an
      // unverified running DuckDuckGo process that could be a live Fire session.
      logger.error("DuckDuckGo session state unavailable; launching ordinary instance without reusing running processes")
      return try await launchOrdinary(
        url: url,
        applicationURL: trustedApplicationURL,
        executableURL: expectedExecutableURL
      )
    }
    try Task.checkCancellation()

    switch mode {
    case .normal:
      if inventory.hasUnattributedSessions {
        return try await launchOrdinary(
          url: url,
          applicationURL: trustedApplicationURL,
          executableURL: expectedExecutableURL
        )
      }
      return try await openOrdinary(
        url: url,
        applicationURL: trustedApplicationURL,
        executableURL: expectedExecutableURL,
        excluding: inventory.excludedProcessIdentifiers
      )
    case .private:
      let reusable =
        inventory.hasUnattributedSessions
        ? []
        : inventory.live.filter {
          Self.recordMatchesApplication(
            $0.record.record,
            applicationURL: trustedApplicationURL,
            executableURL: expectedExecutableURL
          )
        }
      if let existing = Self.newestLiveManaged(reusable) {
        return try await reuseFireProcess(existing, url: url)
      } else {
        return try await launchFire(
          url: url,
          applicationURL: trustedApplicationURL,
          executableURL: expectedExecutableURL
        )
      }
    }
  }

  private func acquireRoute() async {
    guard routeIsInProgress else {
      routeIsInProgress = true
      return
    }
    await withCheckedContinuation { continuation in
      routeWaiters.append(continuation)
    }
  }

  private func releaseRoute() {
    guard !routeWaiters.isEmpty else {
      routeIsInProgress = false
      return
    }
    routeWaiters.removeFirst().resume()
  }

  private func reconcileSessions() async throws -> ReconciledSessions {
    let loaded = try stateStore.sessions()
    var result = ReconciledSessions()
    var seenIdentifiers: Set<UUID> = []
    var unattributedSessions: [DuckDuckGoManagedSession] = []

    for entry in loaded {
      let identifier = entry.session.identifier
      seenIdentifiers.insert(identifier)

      let record: DuckDuckGoSessionRecord
      let canReuseForPrivate: Bool
      switch entry {
      case .invalid(let session):
        if let cached = inMemoryRecords[identifier], cached.processIdentifier != nil {
          record = cached
          canReuseForPrivate = false
        } else {
          inMemoryRecords.removeValue(forKey: identifier)
          unattributedSessions.append(session)
          continue
        }
      case .valid(let sessionRecord):
        if sessionRecord.record.processIdentifier == nil,
          let cached = inMemoryRecords[identifier],
          cached.processIdentifier != nil
        {
          record = cached
          canReuseForPrivate = true
        } else {
          record = sessionRecord.record
          canReuseForPrivate = true
        }
      }

      guard let pid = record.processIdentifier else {
        inMemoryRecords.removeValue(forKey: identifier)
        unattributedSessions.append(entry.session)
        continue
      }

      let snapshot = await applications.snapshot(processIdentifier: pid)
      switch Self.evaluateIdentity(snapshot, record: record) {
      case .confirmed(let snapshot):
        inMemoryRecords[identifier] = record
        if canReuseForPrivate, record.launchDate != nil {
          result.live.append(
            LiveManagedProcess(
              record: DuckDuckGoManagedSessionRecord(session: entry.session, record: record),
              snapshot: snapshot
            )
          )
        }
        result.excludedProcessIdentifiers.insert(pid)
      case .ambiguous:
        inMemoryRecords[identifier] = record
        result.excludedProcessIdentifiers.insert(pid)
      case .stale:
        try Task.checkCancellation()
        inMemoryRecords.removeValue(forKey: identifier)
        try? stateStore.removeSession(identifier: identifier)
      }
    }

    // Preserve live Fire exclusions even if macOS cache cleanup removed the session directory.
    let cachedExcluded = await liveInMemoryExcludedPIDs(skipping: seenIdentifiers)
    result.excludedProcessIdentifiers.formUnion(cachedExcluded)

    if !unattributedSessions.isEmpty {
      let running = await applications.runningApplications(
        bundleIdentifier: DuckDuckGoBuildCompatibilityChecker.bundleIdentifier
      )
      let hasUnclassifiedRunning = running.contains {
        !$0.isTerminated && !result.excludedProcessIdentifiers.contains($0.processIdentifier)
      }
      if hasUnclassifiedRunning {
        result.hasUnattributedSessions = true
      } else {
        for session in unattributedSessions {
          try Task.checkCancellation()
          try? stateStore.removeSession(identifier: session.identifier)
        }
      }
    }

    syncTerminationObserver(
      hasManagedSessions: !result.excludedProcessIdentifiers.isEmpty
        || !inMemoryRecords.isEmpty
        || result.hasUnattributedSessions
    )
    return result
  }

  private func liveInMemoryExcludedPIDs(skipping seenIdentifiers: Set<UUID> = []) async -> Set<Int32> {
    var excluded: Set<Int32> = []
    for (identifier, record) in inMemoryRecords where !seenIdentifiers.contains(identifier) {
      guard let pid = record.processIdentifier else {
        inMemoryRecords.removeValue(forKey: identifier)
        continue
      }
      let snapshot = await applications.snapshot(processIdentifier: pid)
      switch Self.evaluateIdentity(snapshot, record: record) {
      case .confirmed, .ambiguous:
        excluded.insert(pid)
      case .stale:
        inMemoryRecords.removeValue(forKey: identifier)
      }
    }
    return excluded
  }

  private func openOrdinary(
    url: URL,
    applicationURL: URL,
    executableURL: URL,
    excluding managedProcessIdentifiers: Set<Int32>
  ) async throws -> Int32 {
    let running = await applications.runningApplications(
      bundleIdentifier: DuckDuckGoBuildCompatibilityChecker.bundleIdentifier
    )
    let existing =
      running
      .filter {
        !managedProcessIdentifiers.contains($0.processIdentifier)
          && Self.matchesApplicationIdentity(
            $0,
            applicationURL: applicationURL,
            executableURL: executableURL
          )
      }
      .max { ($0.launchDate ?? .distantPast) < ($1.launchDate ?? .distantPast) }

    guard let existing else {
      return try await launchOrdinary(
        url: url,
        applicationURL: applicationURL,
        executableURL: executableURL
      )
    }

    logger.debug("Opening selected DuckDuckGo process \(existing.processIdentifier, privacy: .public)")
    try Task.checkCancellation()
    try await events.send(.openURL(url), processIdentifier: existing.processIdentifier)
    try Task.checkCancellation()
    guard await applications.activate(processIdentifier: existing.processIdentifier) else {
      throw DuckDuckGoRoutingError.activationFailed
    }
    return existing.processIdentifier
  }

  private func launchOrdinary(
    url: URL,
    applicationURL: URL,
    executableURL: URL
  ) async throws -> Int32 {
    try Task.checkCancellation()
    let launched = try await applications.launch(
      DuckDuckGoApplicationLaunchRequest(
        applicationURL: applicationURL,
        urls: [url],
        createsNewApplicationInstance: true,
        arguments: [],
        environment: [:],
        activates: true
      )
    )
    guard
      Self.matchesApplicationIdentity(
        launched,
        applicationURL: applicationURL,
        executableURL: executableURL
      )
    else {
      throw DuckDuckGoRoutingError.processIdentityMismatch
    }
    return launched.processIdentifier
  }

  private func launchFire(
    url: URL,
    applicationURL: URL,
    executableURL: URL
  ) async throws -> Int32 {
    try Task.checkCancellation()
    let session = try stateStore.prepareHome(identifier: UUID())
    let pending = DuckDuckGoSessionRecord(
      identifier: session.identifier,
      processIdentifier: nil,
      launchDate: nil,
      applicationPath: applicationURL.path,
      executablePath: executableURL.path
    )
    do {
      try stateStore.save(pending, for: session)
    } catch {
      try? stateStore.removeSession(identifier: session.identifier)
      throw error
    }

    let launched: DuckDuckGoApplicationSnapshot
    do {
      try Task.checkCancellation()
      launched = try await applications.launch(
        DuckDuckGoApplicationLaunchRequest(
          applicationURL: applicationURL,
          urls: [],
          createsNewApplicationInstance: true,
          arguments: ["-ApplePersistenceIgnoreState", "YES"],
          environment: ["CFFIXED_USER_HOME": session.homeDirectory.path],
          activates: false
        )
      )
    } catch {
      try? stateStore.removeSession(identifier: session.identifier)
      throw error
    }

    let launchProcessIdentifier: Int32
    do {
      launchProcessIdentifier = try Self.positiveProcessIdentifier(launched.processIdentifier)
    } catch {
      try? stateStore.removeSession(identifier: session.identifier)
      throw error
    }

    let updated = DuckDuckGoSessionRecord(
      identifier: session.identifier,
      processIdentifier: launchProcessIdentifier,
      launchDate: launched.launchDate,
      applicationPath: applicationURL.path,
      executablePath: executableURL.path
    )
    inMemoryRecords[session.identifier] = updated
    syncTerminationObserver(hasManagedSessions: true)

    do {
      try stateStore.save(updated, for: session)
    } catch {
      // Never terminate the already-running DuckDuckGo process if post-launch persistence fails.
      logger.error("Failed to persist DuckDuckGo session metadata; retaining in-memory tracking")
    }

    guard
      Self.matchesApplicationIdentity(
        launched,
        applicationURL: applicationURL,
        executableURL: executableURL
      ),
      launched.launchDate != nil
    else {
      throw DuckDuckGoRoutingError.processIdentityMismatch
    }

    let ready: DuckDuckGoApplicationSnapshot
    do {
      ready = try await applications.waitUntilFinishedLaunching(
        processIdentifier: launchProcessIdentifier,
        timeout: .seconds(5)
      )
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw DuckDuckGoRoutingError.readinessTimeout
    }
    guard case .confirmed = Self.evaluateIdentity(ready, record: updated) else {
      throw DuckDuckGoRoutingError.processIdentityMismatch
    }

    try await sendPrivateURL(url: url, processIdentifier: ready.processIdentifier)
    return launchProcessIdentifier
  }

  private func sendPrivateURL(url: URL, processIdentifier: Int32) async throws {
    try Task.checkCancellation()
    logger.debug("Sending DuckDuckGo URL event to PID \(processIdentifier, privacy: .public)")
    try await events.send(.openURL(url), processIdentifier: processIdentifier)
    try Task.checkCancellation()
    guard await applications.activate(processIdentifier: processIdentifier) else {
      throw DuckDuckGoRoutingError.activationFailed
    }
  }

  private func reuseFireProcess(
    _ process: LiveManagedProcess,
    url: URL
  ) async throws -> Int32 {
    var snapshot = process.snapshot
    if !snapshot.isFinishedLaunching {
      try Task.checkCancellation()
      do {
        snapshot = try await applications.waitUntilFinishedLaunching(
          processIdentifier: snapshot.processIdentifier,
          timeout: .seconds(5)
        )
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        throw DuckDuckGoRoutingError.readinessTimeout
      }
      guard case .confirmed = Self.evaluateIdentity(snapshot, record: process.record.record) else {
        throw DuckDuckGoRoutingError.processIdentityMismatch
      }
    }
    try await sendPrivateURL(url: url, processIdentifier: snapshot.processIdentifier)
    return snapshot.processIdentifier
  }

  private static func newestLiveManaged(
    _ processes: [LiveManagedProcess]
  ) -> LiveManagedProcess? {
    processes.max {
      ($0.record.record.launchDate ?? .distantPast) < ($1.record.record.launchDate ?? .distantPast)
    }
  }

  private static func evaluateIdentity(
    _ snapshot: DuckDuckGoApplicationSnapshot?,
    record: DuckDuckGoSessionRecord
  ) -> IdentityEvaluation {
    guard let snapshot, !snapshot.isTerminated,
      let expectedPID = record.processIdentifier,
      snapshot.processIdentifier == expectedPID
    else { return .stale }
    guard let bundleIdentifier = snapshot.bundleIdentifier else { return .ambiguous }
    guard bundleIdentifier == DuckDuckGoBuildCompatibilityChecker.bundleIdentifier else {
      return .stale
    }
    guard let bundleURL = snapshot.bundleURL,
      let executableURL = snapshot.executableURL,
      let launchDate = snapshot.launchDate
    else {
      return .ambiguous
    }
    guard
      canonicalFileURL(bundleURL).path
        == canonicalFileURL(URL(fileURLWithPath: record.applicationPath)).path,
      canonicalFileURL(executableURL).path
        == canonicalFileURL(URL(fileURLWithPath: record.executablePath)).path
    else {
      return .stale
    }
    if let recordedDate = record.launchDate, launchDate != recordedDate {
      return .stale
    }
    return .confirmed(snapshot)
  }

  private static func recordMatchesApplication(
    _ record: DuckDuckGoSessionRecord,
    applicationURL: URL,
    executableURL: URL
  ) -> Bool {
    canonicalFileURL(URL(fileURLWithPath: record.applicationPath)).path == applicationURL.path
      && canonicalFileURL(URL(fileURLWithPath: record.executablePath)).path == executableURL.path
  }

  private static func matchesApplicationIdentity(
    _ snapshot: DuckDuckGoApplicationSnapshot,
    applicationURL: URL,
    executableURL: URL
  ) -> Bool {
    guard !snapshot.isTerminated,
      snapshot.bundleIdentifier == DuckDuckGoBuildCompatibilityChecker.bundleIdentifier,
      let bundleURL = snapshot.bundleURL,
      let runningExecutableURL = snapshot.executableURL
    else {
      return false
    }
    return canonicalFileURL(bundleURL).path == applicationURL.path
      && canonicalFileURL(runningExecutableURL).path == executableURL.path
  }

  private static func positiveProcessIdentifier(_ processIdentifier: Int32) throws -> Int32 {
    guard processIdentifier > 0 else {
      throw DuckDuckGoRoutingError.processIdentityMismatch
    }
    return processIdentifier
  }

  private static func canonicalFileURL(_ url: URL) -> URL {
    url.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
  }
}
