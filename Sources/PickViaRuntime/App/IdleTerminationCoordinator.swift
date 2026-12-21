import AppKit

/// Terminates PickVia when the user hides the menu bar icon and no chooser, window,
/// discovery rescan, or managed DuckDuckGo Fire session remains active.
@MainActor
final class IdleTerminationCoordinator {
  private let idleDelay: Duration
  private let sleep: @Sendable (Duration) async throws -> Void
  private let isIdleNow: @MainActor () -> Bool
  private let hasBackgroundSessions: @MainActor () async -> Bool
  private let terminate: @MainActor () -> Void

  nonisolated(unsafe) private var countdownTask: Task<Void, Never>?
  private var countdownGeneration: UInt64 = 0

  init(
    idleDelay: Duration = .seconds(20),
    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
    isIdleNow: @escaping @MainActor () -> Bool,
    hasBackgroundSessions: @escaping @MainActor () async -> Bool,
    terminate: @escaping @MainActor () -> Void = { NSApp.terminate(nil) }
  ) {
    self.idleDelay = idleDelay
    self.sleep = sleep
    self.isIdleNow = isIdleNow
    self.hasBackgroundSessions = hasBackgroundSessions
    self.terminate = terminate
  }

  deinit {
    countdownTask?.cancel()
  }

  func noteActivity() {
    countdownGeneration &+= 1
    countdownTask?.cancel()
    countdownTask = nil
    scheduleEvaluation()
  }

  func scheduleEvaluation() {
    guard isIdleNow() else {
      countdownGeneration &+= 1
      countdownTask?.cancel()
      countdownTask = nil
      return
    }
    guard countdownTask == nil else { return }

    countdownGeneration &+= 1
    let generation = countdownGeneration
    let delay = idleDelay
    let sleep = self.sleep
    countdownTask = Task { @MainActor [weak self] in
      defer {
        if self?.countdownGeneration == generation {
          self?.countdownTask = nil
        }
      }
      while let self, !Task.isCancelled, self.countdownGeneration == generation, self.isIdleNow() {
        do {
          try await sleep(delay)
        } catch {
          return
        }
        guard !Task.isCancelled, self.countdownGeneration == generation, self.isIdleNow() else {
          return
        }
        let activeBackground = await self.hasBackgroundSessions()
        guard !Task.isCancelled, self.countdownGeneration == generation, self.isIdleNow() else {
          return
        }
        if !activeBackground {
          self.terminate()
          return
        }
      }
    }
  }
}
