import Foundation
import XCTest

@testable import PickViaRuntime

@MainActor
final class IdleTerminationCoordinatorTests: XCTestCase {
  func testVisibleMenuBarDoesNotScheduleOrTerminateWhenIdle() async {
    let sleepCount = LockedCounter()
    var terminateCount = 0
    let coordinator = IdleTerminationCoordinator(
      idleDelay: .milliseconds(5),
      sleep: { _ in sleepCount.increment() },
      isIdleNow: { false },
      hasBackgroundSessions: { false },
      terminate: { terminateCount += 1 }
    )

    coordinator.scheduleEvaluation()
    await Task.yield()
    await Task.yield()

    XCTAssertEqual(sleepCount.current, 0)
    XCTAssertEqual(terminateCount, 0)
  }

  func testHiddenMenuBarAndIdleTerminatesAfterDelay() async {
    let terminated = expectation(description: "Idle coordinator terminated app")
    let coordinator = IdleTerminationCoordinator(
      idleDelay: .milliseconds(5),
      sleep: { try await Task.sleep(for: $0) },
      isIdleNow: { true },
      hasBackgroundSessions: { false },
      terminate: { terminated.fulfill() }
    )

    coordinator.scheduleEvaluation()

    await fulfillment(of: [terminated], timeout: 1.0)
  }

  func testActivityCancelsPendingCountdownAndResetsTimer() async throws {
    let idleBox = FlagBox(true)
    let sleepStartCount = LockedCounter()
    var terminateCount = 0
    let gate = AsyncGate()

    let coordinator = IdleTerminationCoordinator(
      idleDelay: .seconds(20),
      sleep: { _ in
        sleepStartCount.increment()
        try await gate.wait()
      },
      isIdleNow: { idleBox.value },
      hasBackgroundSessions: { false },
      terminate: { terminateCount += 1 }
    )

    coordinator.scheduleEvaluation()
    for _ in 0..<20 where sleepStartCount.current == 0 {
      try await Task.sleep(for: .milliseconds(2))
    }
    XCTAssertEqual(sleepStartCount.current, 1)

    // New activity makes app busy before countdown finishes.
    idleBox.value = false
    coordinator.noteActivity()
    gate.resumeAll()
    await Task.yield()
    XCTAssertEqual(terminateCount, 0)

    // Becoming idle again restarts a fresh countdown and terminates once elapsed.
    idleBox.value = true
    coordinator.scheduleEvaluation()
    for _ in 0..<20 where sleepStartCount.current < 2 {
      try await Task.sleep(for: .milliseconds(2))
    }
    XCTAssertEqual(sleepStartCount.current, 2)
    gate.resumeAll()
    for _ in 0..<50 where terminateCount == 0 {
      try await Task.sleep(for: .milliseconds(2))
    }
    XCTAssertEqual(terminateCount, 1)
  }

  func testActiveDuckDuckGoManagedSessionBlocksTerminationUntilCleared() async {
    var hasActiveSession = true
    var backgroundChecks = 0
    let sleepCycles = LockedCounter()
    var terminateCount = 0
    let terminated = expectation(description: "Terminates after DuckDuckGo Fire session clears")

    let coordinator = IdleTerminationCoordinator(
      idleDelay: .milliseconds(2),
      sleep: { _ in
        sleepCycles.increment()
        await Task.yield()
      },
      isIdleNow: { true },
      hasBackgroundSessions: {
        backgroundChecks += 1
        let active = hasActiveSession
        if backgroundChecks >= 2 {
          hasActiveSession = false
        }
        return active
      },
      terminate: {
        terminateCount += 1
        terminated.fulfill()
      }
    )

    coordinator.scheduleEvaluation()

    await fulfillment(of: [terminated], timeout: 1.0)
    XCTAssertGreaterThanOrEqual(backgroundChecks, 3)
    XCTAssertGreaterThanOrEqual(sleepCycles.current, 3)
    XCTAssertEqual(terminateCount, 1)
  }

  func testCancelledCountdownDoesNotClearReplacementTaskReference() async throws {
    let idleBox = FlagBox(true)
    let sleepCount = LockedCounter()
    let gate1 = AsyncGate()
    let gate2 = AsyncGate()
    let gate3 = AsyncGate()
    var terminateCount = 0

    let coordinator = IdleTerminationCoordinator(
      idleDelay: .seconds(20),
      sleep: { _ in
        switch sleepCount.incrementAndReturn() {
        case 1: try await gate1.wait()
        case 2: try await gate2.wait()
        default: try await gate3.wait()
        }
      },
      isIdleNow: { idleBox.value },
      hasBackgroundSessions: { false },
      terminate: { terminateCount += 1 }
    )

    coordinator.scheduleEvaluation()
    for _ in 0..<40 where sleepCount.current < 1 {
      try await Task.sleep(for: .milliseconds(2))
    }
    XCTAssertEqual(sleepCount.current, 1)

    // While still idle, activity cancels task 1 and immediately creates task 2.
    coordinator.noteActivity()
    for _ in 0..<40 where sleepCount.current < 2 {
      try await Task.sleep(for: .milliseconds(2))
    }
    XCTAssertEqual(sleepCount.current, 2)

    // Allow cancelled task 1 to unwind and run its defer block; task 2 must stay trackable.
    gate1.resumeAll()
    await Task.yield()
    await Task.yield()

    coordinator.noteActivity()
    for _ in 0..<40 where sleepCount.current < 3 {
      try await Task.sleep(for: .milliseconds(2))
    }
    XCTAssertEqual(sleepCount.current, 3)

    // Unblock task 2 while still idle; it was cancelled by the second noteActivity().
    gate2.resumeAll()
    await Task.yield()
    await Task.yield()
    XCTAssertEqual(terminateCount, 0)

    idleBox.value = false
    coordinator.noteActivity()
    gate3.resumeAll()
    await Task.yield()
    await Task.yield()
    XCTAssertEqual(terminateCount, 0)
  }
}

@MainActor
private final class FlagBox {
  var value: Bool
  init(_ value: Bool) { self.value = value }
}

private final class LockedCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var value = 0

  func increment() {
    lock.withLock { value += 1 }
  }

  func incrementAndReturn() -> Int {
    lock.withLock {
      value += 1
      return value
    }
  }

  var current: Int {
    lock.withLock { value }
  }
}

private final class AsyncGate: @unchecked Sendable {
  private let lock = NSLock()
  private var waiters: [UUID: CheckedContinuation<Void, Error>] = [:]
  private var cancelledIDs: Set<UUID> = []

  func wait() async throws {
    let id = UUID()
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        lock.lock()
        let cancelled = Task.isCancelled || cancelledIDs.remove(id) != nil
        if !cancelled {
          waiters[id] = continuation
        }
        lock.unlock()
        if cancelled {
          continuation.resume(throwing: CancellationError())
        }
      }
    } onCancel: {
      self.cancel(id: id)
    }
  }

  func resumeAll() {
    lock.lock()
    let pending = Array(waiters.values)
    waiters.removeAll()
    lock.unlock()
    for waiter in pending {
      waiter.resume(returning: ())
    }
  }

  private func cancel(id: UUID) {
    lock.lock()
    let waiter = waiters.removeValue(forKey: id)
    if waiter == nil {
      cancelledIDs.insert(id)
    }
    lock.unlock()
    waiter?.resume(throwing: CancellationError())
  }
}
