import Foundation
import Observation
import PickViaCore

package enum ProfileFolderRecovery {
  case chooseFolder, expand, info

  package static var current: Self { route(for: ProcessInfo.processInfo.operatingSystemVersion) }

  static func route(for version: OperatingSystemVersion) -> Self {
    if version.majorVersion < 27 { return .chooseFolder }
    return version.majorVersion == 27 && version.minorVersion < 3 ? .expand : .info
  }
}

/// System Settings permission pane targeted by an interactive permission guide session.
public enum PermissionGuideKind: Equatable, Sendable {
  case filesAndFolders
  case safariAccessibility

  public var systemSettingsURL: URL {
    switch self {
    case .filesAndFolders:
      URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!
    case .safariAccessibility:
      URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
    }
  }
}

/// Live permission state for one entry in the guide checklist.
public enum PermissionGuideItemStatus: Equatable, Sendable {
  case waiting
  case granted
  case metadataUnreadable
}

/// Single browser or capability row displayed in the floating permission guide.
public struct PermissionGuideItem: Identifiable, Equatable, Sendable {
  public let id: String
  public let title: String
  public let applicationURL: URL?
  public var status: PermissionGuideItemStatus

  public init(
    id: String,
    title: String,
    applicationURL: URL? = nil,
    status: PermissionGuideItemStatus
  ) {
    self.id = id
    self.title = title
    self.applicationURL = applicationURL
    self.status = status
  }
}

/// Overall phase of the active permission guide HUD.
public enum PermissionGuidePhase: Equatable, Sendable {
  case explaining
  case waiting
  case completed
  case failed(String)
}

/// Summary shown in place when all guided permissions are resolved.
public enum PermissionGuideCompletionSummary: Equatable, Sendable {
  case filesAndFolders(
    recoveredBrowserNames: [String],
    removedCount: Int,
    unreadableBrowserNames: [String],
    autoCleanEnabled: Bool
  )
  case safariAccessibility(foundProfileCount: Int)
}

/// Snapshot of state rendered by the floating permission guide HUD.
public struct PermissionGuideSession: Equatable, Sendable {
  public let kind: PermissionGuideKind
  public var items: [PermissionGuideItem]
  public var phase: PermissionGuidePhase
  public var isChecking: Bool
  public var completionSummary: PermissionGuideCompletionSummary?
  public var accumulatedRemovedCount: Int
  var offersOtherBrowsers = false

  public init(
    kind: PermissionGuideKind,
    items: [PermissionGuideItem],
    phase: PermissionGuidePhase = .waiting,
    isChecking: Bool = false,
    completionSummary: PermissionGuideCompletionSummary? = nil,
    accumulatedRemovedCount: Int = 0
  ) {
    self.kind = kind
    self.items = items
    self.phase = phase
    self.isChecking = isChecking
    self.completionSummary = completionSummary
    self.accumulatedRemovedCount = accumulatedRemovedCount
  }
}

/// Outcome of an authoritative browser rescan/prune pass triggered by permission recovery.
public struct FilesAndFoldersRecoveryResult: Equatable, Sendable {
  public let statuses: [String: ProfileMetadataStatus]
  public let removedCount: Int
  public let autoCleanEnabled: Bool
}

/// Outcome of refreshing Safari profiles after control permission is granted.
public enum SafariPermissionRecoveryResult: Equatable, Sendable {
  case succeeded(foundProfileCount: Int)
  case stillDenied
  case failed(String)
}

/// Presentation boundary for the floating permission guide HUD.
@MainActor
public protocol PermissionGuidePresenting: AnyObject {
  func show(coordinator: PermissionGuideCoordinator)
  func update(coordinator: PermissionGuideCoordinator)
  func dismiss()
}

/// Default no-op presenter used when running headless unit tests without an NSPanel host.
@MainActor
public final class NoopPermissionGuidePresenter: PermissionGuidePresenting {
  public init() {}
  public func show(coordinator: PermissionGuideCoordinator) {}
  public func update(coordinator: PermissionGuideCoordinator) {}
  public func dismiss() {}
}

/// Coordinates opening System Settings, lightweight polling, live recovery, and guide dismissal.
@MainActor
@Observable
public final class PermissionGuideCoordinator {
  public static let sourceRepositoryURL = URL(string: "https://github.com/kiteretsu903/pick-via")!

  public private(set) var session: PermissionGuideSession?

  private let presenter: any PermissionGuidePresenting
  private let openURL: @MainActor (URL) -> Void
  private let pollInterval: Duration
  private let sleep: @Sendable (Duration) async throws -> Void
  private let onReturnToPickVia: @MainActor () -> Void

  var chooseFolder: @MainActor (String) async -> Void = { _ in }
  var probeBrowserAccess: @Sendable ([String]) async -> [DiscoveredBrowser] = { _ in [] }
  var recoverFilesAndFolders: @MainActor ([String], [DiscoveredBrowser]) -> FilesAndFoldersRecoveryResult? = { _, _ in nil }
  var hasSafariAccessibility: @MainActor () -> Bool = { false }
  var recoverSafariProfiles: @MainActor () async -> SafariPermissionRecoveryResult = { .stillDenied }
  var requestSafariAccessibilityPrompt: @MainActor () -> Void = {
    _ = MacOSControlPermission.requestSafariAccessibilityPrompt()
  }

  @ObservationIgnored private var sessionGeneration: UInt64 = 0
  @ObservationIgnored private var pollGeneration: UInt64 = 0
  @ObservationIgnored private var pollTask: Task<Void, Never>?

  public init(
    presenter: any PermissionGuidePresenting = NoopPermissionGuidePresenter(),
    openURL: @escaping @MainActor (URL) -> Void = { _ in },
    pollInterval: Duration = .seconds(1),
    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
    onReturnToPickVia: @escaping @MainActor () -> Void = {},
    requestSafariAccessibilityPrompt: @escaping @MainActor () -> Void = {
      _ = MacOSControlPermission.requestSafariAccessibilityPrompt()
    }
  ) {
    self.presenter = presenter
    self.openURL = openURL
    self.pollInterval = pollInterval
    self.sleep = sleep
    self.onReturnToPickVia = onReturnToPickVia
    self.requestSafariAccessibilityPrompt = requestSafariAccessibilityPrompt
  }

  /// Opens Files & Folders settings and shows the companion HUD if any browsers are denied.
  public func presentFilesAndFolders(browsers: [RoutedApplication], for browserID: String? = nil) {
    openURL(PermissionGuideKind.filesAndFolders.systemSettingsURL)
    let selected = browserID.map { id in browsers.filter { $0.id == id } } ?? browsers
    guard !selected.isEmpty else {
      dismiss()
      return
    }

    startSession(
      kind: .filesAndFolders,
      items: selected.map {
        PermissionGuideItem(
          id: $0.id,
          title: $0.displayName,
          applicationURL: $0.applicationURL,
          status: .waiting
        )
      },
      offersOtherBrowsers: selected.count < browsers.count
    )
  }

  /// Shows the calm Safari disclosure stage before opening System Settings when access is not yet granted.
  /// When access is already granted, opens System Settings directly without showing the HUD.
  public func presentSafariAccessibility(isAlreadyGranted: Bool) {
    guard !isAlreadyGranted else {
      openURL(PermissionGuideKind.safariAccessibility.systemSettingsURL)
      dismiss()
      return
    }

    if session != nil { dismiss() }
    startSession(
      kind: .safariAccessibility,
      items: [PermissionGuideItem(id: "com.apple.Safari", title: "Safari", status: .waiting)],
      phase: .explaining
    )
  }

  /// Continues from the Safari disclosure stage: triggers the targeted Safari Accessibility prompt,
  /// opens Privacy & Security settings, transitions to `.waiting`, and begins polling.
  public func continueFromExplanation() {
    guard let current = session,
      current.kind == .safariAccessibility,
      current.phase == .explaining
    else { return }

    requestSafariAccessibilityPrompt()
    openURL(PermissionGuideKind.safariAccessibility.systemSettingsURL)
    session?.phase = .waiting
    presenter.show(coordinator: self)
    startPollingIfNeeded()
  }

  /// Opens PickVia's public source repository from the Safari disclosure card.
  public func openSourceRepository() {
    openURL(Self.sourceRepositoryURL)
  }

  /// Re-opens the System Settings pane matching the active guide session.
  public func reopenSystemSettings() {
    guard let kind = session?.kind else { return }
    openURL(kind.systemSettingsURL)
  }

  /// Manually triggers an immediate retry for Safari recovery.
  public func checkNow() {
    guard session != nil else { return }
    Task { @MainActor [weak self] in
      await self?.checkNowAsync()
    }
  }

  /// Awaits a manual Safari retry check; exposed internally for deterministic tests.
  func checkNowAsync() async {
    guard let session,
      !session.isChecking,
      session.kind == .safariAccessibility,
      session.phase != .completed,
      session.phase != .explaining
    else { return }
    let generation = sessionGeneration

    self.session?.isChecking = true
    presenter.update(coordinator: self)
    defer {
      if generation == sessionGeneration {
        self.session?.isChecking = false
        presenter.update(coordinator: self)
      }
    }
    guard hasSafariAccessibility() else {
      updateSafariItemStatus(.waiting)
      self.session?.phase = .waiting
      startPollingIfNeeded()
      return
    }
    stopPolling()
    updateSafariItemStatus(.granted)
    presenter.update(coordinator: self)
    _ = await performSafariRecovery(
      generation: generation,
      restartPollingIfStillDenied: true
    )
  }

  func chooseProfileFolder(for id: String) async {
    guard let current = session, current.kind == .filesAndFolders, !current.isChecking,
      current.items.contains(where: { $0.id == id && $0.status == .waiting }) else { return }
    let generation = sessionGeneration
    stopPolling()
    session?.isChecking = true
    await chooseFolder(id)
    guard generation == sessionGeneration else { return }
    session?.isChecking = false
    // Recheck from the saved grant, including previous successes in a batch.
    startPollingIfNeeded()
  }

  /// Updates an open Files & Folders session after an external browser scan/rescan.
  public func syncExternalFilesAndFoldersState(_ result: FilesAndFoldersRecoveryResult) {
    guard let current = session, current.kind == .filesAndFolders, current.phase == .waiting else {
      return
    }
    applyFilesAndFoldersResult(result, generation: sessionGeneration)
  }

  /// Updates an open Safari guide session after an external Safari profile refresh.
  public func syncExternalSafariState(hasAccessibility: Bool, foundProfileCount: Int?) {
    guard let current = session, current.kind == .safariAccessibility else { return }
    guard current.phase != .completed else { return }
    guard hasAccessibility, let foundProfileCount else { return }

    stopPolling()
    updateSafariItemStatus(.granted)
    session?.phase = .completed
    session?.completionSummary = .safariAccessibility(foundProfileCount: foundProfileCount)
    presenter.update(coordinator: self)
  }

  /// Closes the HUD and cancels any active background polling.
  public func dismiss() {
    sessionGeneration &+= 1
    stopPolling()
    session = nil
    presenter.dismiss()
  }

  /// Dismisses the HUD and returns focus to PickVia.
  public func returnToPickVia() {
    dismiss()
    onReturnToPickVia()
  }

  private func startSession(
    kind: PermissionGuideKind,
    items: [PermissionGuideItem],
    phase: PermissionGuidePhase = .waiting,
    offersOtherBrowsers: Bool = false
  ) {
    stopPolling()
    sessionGeneration &+= 1
    session = PermissionGuideSession(kind: kind, items: items, phase: phase)
    session?.offersOtherBrowsers = offersOtherBrowsers
    if phase == .waiting {
      presenter.show(coordinator: self)
      startPollingIfNeeded()
    }
  }

  private func stopPolling() {
    pollGeneration &+= 1
    pollTask?.cancel()
    pollTask = nil
  }

  private func startPollingIfNeeded() {
    stopPolling()
    guard let session, session.phase == .waiting else { return }
    let generation = sessionGeneration
    let activePollGeneration = pollGeneration
    let kind = session.kind

    pollTask = Task { @MainActor [weak self] in
      defer {
        if let self, activePollGeneration == self.pollGeneration {
          self.pollTask = nil
        }
      }
      while !Task.isCancelled {
        guard let self, generation == self.sessionGeneration else { return }
        do {
          try await self.sleep(self.pollInterval)
        } catch {
          return
        }
        guard !Task.isCancelled, generation == self.sessionGeneration else { return }
        guard let current = self.session, current.kind == kind, current.phase == .waiting else {
          return
        }
        if current.isChecking { continue }

        switch kind {
        case .filesAndFolders:
          await self.runFilesAndFoldersPollTick(generation: generation)
        case .safariAccessibility:
          if await self.runSafariPollTick(generation: generation) {
            return
          }
        }
      }
    }
  }

  private func runFilesAndFoldersPollTick(generation: UInt64) async {
    guard let current = session, generation == sessionGeneration else { return }
    let waitingIDs = current.items.filter { $0.status == .waiting }.map(\.id)
    guard !waitingIDs.isEmpty else { return }

    var scanned = await probeBrowserAccess(waitingIDs)
    guard !Task.isCancelled, generation == sessionGeneration,
      scanned.count != waitingIDs.count || scanned.contains(where: { $0.metadataStatus != .accessDenied })
    else { return }

    self.session?.isChecking = true
    presenter.update(coordinator: self)
    defer {
      if generation == sessionGeneration {
        self.session?.isChecking = false
        presenter.update(coordinator: self)
      }
    }
    // Recheck earlier grants only on a transition, since the user can also turn them off.
    let resolvedIDs = current.items.filter { $0.status != .waiting }.map(\.id)
    if !resolvedIDs.isEmpty {
      scanned += await probeBrowserAccess(resolvedIDs)
      guard !Task.isCancelled, generation == sessionGeneration else { return }
    }
    if let result = recoverFilesAndFolders(waitingIDs + resolvedIDs, scanned) {
      applyFilesAndFoldersResult(result, generation: generation)
    }
  }

  private func runSafariPollTick(generation: UInt64) async -> Bool {
    guard generation == sessionGeneration, hasSafariAccessibility() else { return false }
    // Mark granted and finish recovery inside this task without self-cancelling mid-await.
    updateSafariItemStatus(.granted)
    session?.isChecking = true
    presenter.update(coordinator: self)
    defer {
      if generation == sessionGeneration {
        self.session?.isChecking = false
        presenter.update(coordinator: self)
      }
    }
    return await performSafariRecovery(
      generation: generation,
      restartPollingIfStillDenied: false
    )
  }

  private func applyFilesAndFoldersResult(
    _ result: FilesAndFoldersRecoveryResult,
    generation: UInt64
  ) {
    guard generation == sessionGeneration, var updated = session, updated.kind == .filesAndFolders
    else { return }

    var anyChanged = false
    for index in updated.items.indices {
      let item = updated.items[index]
      let nextStatus: PermissionGuideItemStatus
      switch result.statuses[item.id] {
      // A later scan without the panel's temporary scope must not restart a resolved read.
      case .accessDenied where item.status == .metadataUnreadable: continue
      case .accessDenied: nextStatus = .waiting
      case .loaded: nextStatus = .granted
      case .metadataAbsent, .metadataDamaged, .notRequested, .notApplicable, nil:
        nextStatus = .metadataUnreadable
      }
      if item.status != nextStatus {
        updated.items[index].status = nextStatus
        anyChanged = true
      }
    }

    updated.accumulatedRemovedCount += result.removedCount
    if result.removedCount > 0 { anyChanged = true }
    session = updated

    if !updated.items.contains(where: { $0.status == .waiting }) {
      finalizeFilesAndFoldersCompletionIfReady(
        autoCleanEnabled: result.autoCleanEnabled,
        generation: generation
      )
    } else {
      if pollTask == nil && !updated.isChecking {
        startPollingIfNeeded()
      }
      if anyChanged {
        presenter.update(coordinator: self)
      }
    }
  }

  private func finalizeFilesAndFoldersCompletionIfReady(
    autoCleanEnabled: Bool,
    generation: UInt64
  ) {
    guard generation == sessionGeneration, var updated = session else { return }
    stopPolling()
    let recoveredNames = updated.items.filter { $0.status == .granted }.map(\.title)
    let unreadableNames = updated.items.filter { $0.status == .metadataUnreadable }.map(\.title)
    updated.phase = .completed
    updated.completionSummary = .filesAndFolders(
      recoveredBrowserNames: recoveredNames,
      removedCount: updated.accumulatedRemovedCount,
      unreadableBrowserNames: unreadableNames,
      autoCleanEnabled: autoCleanEnabled
    )
    session = updated
    presenter.update(coordinator: self)
  }

  private func performSafariRecovery(
    generation: UInt64,
    restartPollingIfStillDenied: Bool
  ) async -> Bool {
    let outcome = await recoverSafariProfiles()
    guard !Task.isCancelled, generation == sessionGeneration else { return true }

    let resolved: Bool
    switch outcome {
    case .succeeded(let foundProfileCount):
      updateSafariItemStatus(.granted)
      session?.phase = .completed
      session?.completionSummary = .safariAccessibility(foundProfileCount: foundProfileCount)
      resolved = true
    case .stillDenied:
      updateSafariItemStatus(.waiting)
      session?.phase = .waiting
      session?.completionSummary = nil
      if restartPollingIfStillDenied {
        startPollingIfNeeded()
      }
      resolved = false
    case .failed(let message):
      updateSafariItemStatus(.granted)
      session?.phase = .failed(message)
      session?.completionSummary = nil
      resolved = true
    }
    presenter.update(coordinator: self)
    return resolved
  }

  private func updateSafariItemStatus(_ status: PermissionGuideItemStatus) {
    guard var updated = session, updated.kind == .safariAccessibility, !updated.items.isEmpty
    else { return }
    updated.items[0].status = status
    session = updated
  }
}
