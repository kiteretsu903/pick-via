import Foundation
import Observation
import PickViaCore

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
  public let accessDeniedIDs: Set<String>
  public let damagedMetadataIDs: Set<String>
  public let removedCount: Int
  public let autoCleanEnabled: Bool

  public init(
    accessDeniedIDs: Set<String>,
    damagedMetadataIDs: Set<String>,
    removedCount: Int,
    autoCleanEnabled: Bool
  ) {
    self.accessDeniedIDs = accessDeniedIDs
    self.damagedMetadataIDs = damagedMetadataIDs
    self.removedCount = removedCount
    self.autoCleanEnabled = autoCleanEnabled
  }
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

  var probeBrowserAccess: @Sendable ([String]) async -> [String: ProfileMetadataStatus] = { ids in
    Dictionary(uniqueKeysWithValues: ids.map { ($0, ProfileMetadataStatus.accessDenied) })
  }
  var recoverFilesAndFolders: @MainActor () -> FilesAndFoldersRecoveryResult? = { nil }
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
  public func presentFilesAndFolders(
    browsers: [RoutedApplication],
    prioritizingBrowserID: RoutedApplication.ID? = nil
  ) {
    openURL(PermissionGuideKind.filesAndFolders.systemSettingsURL)
    guard !browsers.isEmpty else {
      dismiss()
      return
    }

    let ordered: [RoutedApplication]
    if let prioritizingBrowserID,
      let prioritized = browsers.first(where: { $0.id == prioritizingBrowserID })
    {
      ordered = [prioritized] + browsers.filter { $0.id != prioritizingBrowserID }
    } else {
      ordered = browsers
    }

    startSession(
      kind: .filesAndFolders,
      items: ordered.map {
        PermissionGuideItem(
          id: $0.id,
          title: $0.displayName,
          applicationURL: $0.applicationURL,
          status: .waiting
        )
      }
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
    presenter.update(coordinator: self)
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

  /// Manually triggers an immediate permission check.
  public func checkNow() {
    guard session != nil else { return }
    Task { @MainActor [weak self] in
      await self?.checkNowAsync()
    }
  }

  /// Awaits a manual permission check; exposed internally for deterministic tests.
  func checkNowAsync() async {
    guard let session, !session.isChecking else { return }
    let generation = sessionGeneration

    switch session.kind {
    case .filesAndFolders:
      guard session.phase == .waiting else { return }
      self.session?.isChecking = true
      presenter.update(coordinator: self)
      defer {
        if generation == sessionGeneration {
          self.session?.isChecking = false
          presenter.update(coordinator: self)
        }
      }
      _ = performFilesAndFoldersRecovery(generation: generation)

    case .safariAccessibility:
      guard session.phase != .completed, session.phase != .explaining else { return }
      self.session?.isChecking = true
      presenter.update(coordinator: self)
      defer {
        if generation == sessionGeneration {
          self.session?.isChecking = false
          presenter.update(coordinator: self)
        }
      }
      guard hasSafariAccessibility() else { return }
      stopPolling()
      updateSafariItemStatus(.granted)
      presenter.update(coordinator: self)
      _ = await performSafariRecovery(
        generation: generation,
        restartPollingIfStillDenied: true
      )
    }
  }

  /// Updates an open Files & Folders session after an external browser scan/rescan.
  public func syncExternalFilesAndFoldersState(
    accessDeniedIDs: Set<String>,
    damagedMetadataIDs: Set<String>,
    removedCount: Int,
    autoCleanEnabled: Bool
  ) {
    guard let current = session, current.kind == .filesAndFolders, current.phase == .waiting else {
      return
    }
    let result = FilesAndFoldersRecoveryResult(
      accessDeniedIDs: accessDeniedIDs,
      damagedMetadataIDs: damagedMetadataIDs,
      removedCount: removedCount,
      autoCleanEnabled: autoCleanEnabled
    )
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
    phase: PermissionGuidePhase = .waiting
  ) {
    stopPolling()
    sessionGeneration &+= 1
    session = PermissionGuideSession(kind: kind, items: items, phase: phase)
    presenter.show(coordinator: self)
    startPollingIfNeeded()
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

    let statuses = await probeBrowserAccess(waitingIDs)
    guard !Task.isCancelled, generation == sessionGeneration else { return }

    let anyChanged = waitingIDs.contains { id in
      statuses[id] != .accessDenied
    }
    guard anyChanged else { return }

    self.session?.isChecking = true
    presenter.update(coordinator: self)
    defer {
      if generation == sessionGeneration {
        self.session?.isChecking = false
        presenter.update(coordinator: self)
      }
    }
    _ = performFilesAndFoldersRecovery(generation: generation)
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

  @discardableResult
  private func performFilesAndFoldersRecovery(generation: UInt64) -> Bool {
    guard generation == sessionGeneration,
      let result = recoverFilesAndFolders()
    else { return false }
    applyFilesAndFoldersResult(result, generation: generation)
    return true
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
      if result.accessDeniedIDs.contains(item.id) {
        nextStatus = .waiting
      } else if result.damagedMetadataIDs.contains(item.id) {
        nextStatus = .metadataUnreadable
      } else {
        nextStatus = .granted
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
      if pollTask == nil {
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
