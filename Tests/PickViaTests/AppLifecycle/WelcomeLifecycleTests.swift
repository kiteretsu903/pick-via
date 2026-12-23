import AppKit
import XCTest

@testable import PickViaRuntime
@testable import PickViaSettingsUI

@MainActor
final class WelcomeLifecycleTests: XCTestCase {
  func testThreeOrientationStepsMapInOrder() {
    XCTAssertEqual(welcomeStep(for: 1), .defaultBrowser)
    XCTAssertEqual(welcomeStep(for: 1)?.stepIndex, 1)
    XCTAssertEqual(welcomeStep(for: 2), .browserSelection)
    XCTAssertEqual(welcomeStep(for: 2)?.stepIndex, 2)
    XCTAssertEqual(welcomeStep(for: 3), .ready)
    XCTAssertEqual(welcomeStep(for: 3)?.stepIndex, 3)
  }

  func testCompletedAndOutOfRangeStepsMapToNoWelcomeContent() {
    XCTAssertNil(welcomeStep(for: 0))
    XCTAssertNil(welcomeStep(for: 4))
    XCTAssertNil(welcomeStep(for: 6))
  }

  func testIncompleteOnboardingKeepsWelcomeVisible() {
    var dismissCallCount = 0
    let lifecycle = WelcomeLifecycle(dismiss: { dismissCallCount += 1 })

    lifecycle.synchronize(isOnboardingComplete: false)

    XCTAssertTrue(lifecycle.shouldShowContent(isOnboardingComplete: false))
    XCTAssertEqual(dismissCallCount, 0)
  }

  func testCompletedOnboardingHidesAndDismissesWelcome() {
    var dismissCallCount = 0
    let lifecycle = WelcomeLifecycle(dismiss: { dismissCallCount += 1 })

    lifecycle.synchronize(isOnboardingComplete: true)

    XCTAssertFalse(lifecycle.shouldShowContent(isOnboardingComplete: true))
    XCTAssertEqual(dismissCallCount, 1)
  }

  func testLateWelcomeCloseRechecksWhetherSetupIsComplete() async {
    _ = NSApplication.shared
    let window = RecordingWindow()
    let view = CompletedWelcomeWindow.ClosingView()
    @MainActor final class SetupState { var isComplete = true }
    let setup = SetupState()
    view.shouldClose = { setup.isComplete }
    window.identifier = .init("welcome")
    window.contentView = view

    setup.isComplete = false
    await nextMainQueueTurn()
    XCTAssertEqual(window.closeCount, 0)

    setup.isComplete = true
    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
    await nextMainQueueTurn()
    XCTAssertEqual(window.closeCount, 1)
  }

  private func nextMainQueueTurn() async {
    await withCheckedContinuation { continuation in
      DispatchQueue.main.async { continuation.resume() }
    }
  }

  private final class RecordingWindow: NSWindow {
    private(set) var closeCount = 0
    override var isVisible: Bool { true }
    override func close() { closeCount += 1 }
  }
}
