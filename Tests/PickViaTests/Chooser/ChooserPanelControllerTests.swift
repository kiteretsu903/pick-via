import AppKit
import SwiftUI
import XCTest

@testable import PickVia
@testable import PickViaCore

@MainActor
final class ChooserPanelControllerTests: XCTestCase {
  func testLiquidGlassPreferenceRefreshesBetweenPrewarmAndEveryPresentation() throws {
    @MainActor final class Preference { var enabled = false }
    let preference = Preference()
    var panel: NSPanel?
    let controller = ChooserPanelController(usesLiquidGlassProvider: { preference.enabled }, orderPanelFront: { panel = $0 })
    defer { controller.dismiss() }
    controller.prepare(applications: [Fixtures.chrome], targets: [Fixtures.work])
    XCTAssertFalse(controller.usesLiquidGlassForCurrentPresentation)
    let preparedPanel = controller.panelIdentifierForTesting
    for value in [true, false, true] {
      preference.enabled = value
      controller.present(request: Fixtures.request, applications: [Fixtures.chrome], targets: [Fixtures.work],
        error: nil, onSelection: { _ in }, onCancel: {})
      XCTAssertEqual(controller.usesLiquidGlassForCurrentPresentation, value)
      XCTAssertEqual(controller.panelIdentifierForTesting, preparedPanel)
      let view = try XCTUnwrap(panel?.contentView as? NSHostingView<ChooserView>).rootView
      XCTAssertEqual(view.usesLiquidGlass, LiquidGlassAppearance.isActive(preference: value))
      controller.dismiss()
    }
  }

  func testCallbacksFromAnOlderViewCannotActOnTheNextRequest() throws {
    var panel: NSPanel?
    var selected: [String] = []
    var cancelled = 0
    var settings: [RouteKind] = []
    let controller = ChooserPanelController(openSettings: { settings.append($0) }, orderPanelFront: {
      panel = $0
      $0.orderFrontRegardless()
    })
    defer { controller.dismiss() }
    let first = RoutingRequest(kind: .web, url: URL(string: "https://first.fixture.invalid")!)
    controller.present(request: first, applications: [Fixtures.chrome], targets: [Fixtures.work], error: nil,
      onSelection: { _ in XCTFail("The first request is no longer active") }, onCancel: { XCTFail("Stale cancel") })
    let stale = try XCTUnwrap(panel?.contentView as? NSHostingView<ChooserView>).rootView
    let second = RoutingRequest(kind: .web, url: URL(string: "https://second.fixture.invalid")!)
    controller.present(request: second, applications: [Fixtures.chrome], targets: [Fixtures.work], error: nil,
      onSelection: { selected.append($0) }, onCancel: { cancelled += 1 })
    stale.onSelection(Fixtures.work.id)
    stale.onCancel()
    stale.onOpenSettings(.web)
    XCTAssertTrue(selected.isEmpty)
    XCTAssertTrue(settings.isEmpty)
    XCTAssertEqual(cancelled, 0)
    XCTAssertEqual(controller.currentRequestURLForTesting, second.url)
    let current = try XCTUnwrap(panel?.contentView as? NSHostingView<ChooserView>).rootView
    current.onSelection(Fixtures.work.id)
    XCTAssertEqual(selected, [Fixtures.work.id])
  }

  func testPrepareCreatesAnInactiveReusablePanelWithoutPresentationSideEffects() {
    var showsURLReadCount = 0
    var densityReadCount = 0
    var pointerReadCount = 0
    var lifecycleEvents: [String] = []
    var presentationChanges: [Bool] = []
    let controller = ChooserPanelController(
      showsURLProvider: {
        showsURLReadCount += 1
        return false
      },
      densityProvider: {
        densityReadCount += 1
        return .balanced
      },
      onPresentationChange: { presentationChanges.append($0) },
      pointerLocationProvider: {
        pointerReadCount += 1
        return .zero
      },
      orderPanelFront: { _ in lifecycleEvents.append("order") },
      makePanelKey: { _ in lifecycleEvents.append("key") }
    )

    controller.prepare(applications: [Fixtures.chrome], targets: [Fixtures.work])

    XCTAssertTrue(controller.isPanelPreparedForTesting)
    XCTAssertFalse(controller.isPanelVisibleForTesting)
    XCTAssertFalse(controller.hasActivePresentation)
    XCTAssertFalse(controller.isKeyboardMonitorInstalled)
    XCTAssertNil(controller.pointerAnchorForCurrentPresentation)
    XCTAssertNil(controller.currentRequestURLForTesting)
    XCTAssertEqual(showsURLReadCount, 1)
    XCTAssertEqual(densityReadCount, 1)
    XCTAssertEqual(pointerReadCount, 0)
    XCTAssertTrue(lifecycleEvents.isEmpty)
    XCTAssertTrue(presentationChanges.isEmpty)
  }

  func testPrepareIsIdempotentAndFirstPresentationReusesPanelWithCurrentPreferences() throws {
    var showsURLReadCount = 0
    var densityReadCount = 0
    var lifecycleEvents: [String] = []
    var selectedTargetIDs: [RouteTarget.ID] = []
    let controller = ChooserPanelController(
      showsURLProvider: {
        showsURLReadCount += 1
        return showsURLReadCount.isMultiple(of: 2)
      },
      densityProvider: {
        densityReadCount += 1
        return densityReadCount.isMultiple(of: 2) ? .spacious : .compact
      },
      orderPanelFront: { _ in lifecycleEvents.append("order") },
      makePanelKey: { _ in lifecycleEvents.append("key") }
    )

    controller.prepare(applications: [Fixtures.chrome], targets: [Fixtures.work])
    let preparedPanelIdentifier = try XCTUnwrap(controller.panelIdentifierForTesting)
    controller.prepare(applications: [Fixtures.chrome], targets: [Fixtures.work])

    XCTAssertEqual(controller.panelIdentifierForTesting, preparedPanelIdentifier)
    XCTAssertEqual(showsURLReadCount, 1)
    XCTAssertEqual(densityReadCount, 1)

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { selectedTargetIDs.append($0) },
      onCancel: {}
    )
    defer { controller.dismiss() }

    XCTAssertEqual(controller.panelIdentifierForTesting, preparedPanelIdentifier)
    XCTAssertEqual(controller.currentRequestURLForTesting, Fixtures.request.url)
    XCTAssertTrue(controller.showsURLForCurrentPresentation)
    XCTAssertEqual(controller.densityForCurrentPresentation, .spacious)
    XCTAssertEqual(showsURLReadCount, 2)
    XCTAssertEqual(densityReadCount, 2)
    XCTAssertEqual(lifecycleEvents, ["order", "key"])
    XCTAssertTrue(controller.isKeyboardMonitorInstalled)

    NSApp.sendEvent(try makeKeyEvent(keyCode: 125, characters: ""))
    NSApp.sendEvent(try makeKeyEvent(keyCode: 36, characters: "\r"))
    XCTAssertEqual(selectedTargetIDs, [Fixtures.work.id])
  }

  func testPrepareWithNoApplicationsOrTargetsCreatesUsableInactivePanel() {
    let controller = ChooserPanelController()

    controller.prepare(applications: [], targets: [])

    XCTAssertTrue(controller.isPanelPreparedForTesting)
    XCTAssertGreaterThan(controller.panelContentSizeForTesting.height, 0)
    XCTAssertFalse(controller.hasActivePresentation)
    XCTAssertFalse(controller.isPanelVisibleForTesting)
  }

  func testPrepareDoesNotReplaceAnAlreadyPresentedRealRequest() throws {
    var showsURLReadCount = 0
    var densityReadCount = 0
    var lifecycleEvents: [String] = []
    var presentationChanges: [Bool] = []
    var selectedTargetIDs: [RouteTarget.ID] = []
    let realPointer = NSPoint(x: 100, y: 700)
    let controller = ChooserPanelController(
      showsURLProvider: {
        showsURLReadCount += 1
        return showsURLReadCount == 1
      },
      densityProvider: {
        densityReadCount += 1
        return densityReadCount == 1 ? .balanced : .compact
      },
      onPresentationChange: { presentationChanges.append($0) },
      pointerLocationProvider: { realPointer },
      orderPanelFront: { _ in lifecycleEvents.append("order") },
      makePanelKey: { _ in lifecycleEvents.append("key") }
    )

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { selectedTargetIDs.append($0) },
      onCancel: {}
    )
    defer { controller.dismiss() }
    let panelIdentifier = try XCTUnwrap(controller.panelIdentifierForTesting)
    let requestURL = try XCTUnwrap(controller.currentRequestURLForTesting)
    let pointerAnchor = controller.pointerAnchorForCurrentPresentation
    let isKeyboardMonitorInstalled = controller.isKeyboardMonitorInstalled
    let showsURL = controller.showsURLForCurrentPresentation
    let density = controller.densityForCurrentPresentation
    let initialShowsURLReadCount = showsURLReadCount
    let initialDensityReadCount = densityReadCount
    let initialLifecycleEvents = lifecycleEvents
    let initialPresentationChanges = presentationChanges

    controller.prepare(applications: [], targets: [])

    XCTAssertEqual(controller.panelIdentifierForTesting, panelIdentifier)
    XCTAssertEqual(controller.currentRequestURLForTesting, requestURL)
    XCTAssertTrue(controller.hasActivePresentation)
    XCTAssertEqual(controller.pointerAnchorForCurrentPresentation, pointerAnchor)
    XCTAssertEqual(controller.isKeyboardMonitorInstalled, isKeyboardMonitorInstalled)
    XCTAssertEqual(controller.showsURLForCurrentPresentation, showsURL)
    XCTAssertEqual(controller.densityForCurrentPresentation, density)
    XCTAssertEqual(showsURLReadCount, initialShowsURLReadCount)
    XCTAssertEqual(densityReadCount, initialDensityReadCount)
    XCTAssertEqual(lifecycleEvents, initialLifecycleEvents)
    XCTAssertEqual(presentationChanges, initialPresentationChanges)

    NSApp.sendEvent(try makeKeyEvent(keyCode: 125, characters: ""))
    NSApp.sendEvent(try makeKeyEvent(keyCode: 36, characters: "\r"))
    XCTAssertEqual(selectedTargetIDs, [Fixtures.work.id])
  }

  func testPresentationOrdersPanelBeforeKeyRequestWithoutActivatingApplication() {
    var lifecycleEvents: [String] = []
    let controller = ChooserPanelController(
      orderPanelFront: { panel in
        lifecycleEvents.append("order")
        panel.orderFrontRegardless()
      },
      makePanelKey: { panel in
        lifecycleEvents.append("key")
        panel.makeKey()
      }
    )

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { _ in },
      onCancel: {}
    )
    defer { controller.dismiss() }

    XCTAssertEqual(lifecycleEvents, ["order", "key"])
  }

  func testChooserPanelIsNonactivatingAndCannotBecomeMain() throws {
    var presentedPanel: NSPanel?
    let controller = ChooserPanelController(
      orderPanelFront: { panel in
        presentedPanel = panel
        panel.orderFrontRegardless()
      },
      makePanelKey: { _ in }
    )

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { _ in },
      onCancel: {}
    )
    defer { controller.dismiss() }

    let panel = try XCTUnwrap(presentedPanel)
    XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
    XCTAssertFalse(panel.canBecomeMain)
  }

  func testSettingsCallbackUsesCurrentRouteKind() {
    var openedKinds: [RouteKind] = []
    let controller = ChooserPanelController(openSettings: { openedKinds.append($0) })

    controller.showSettings(for: .web)
    controller.showSettings(for: .mail)

    XCTAssertEqual(openedKinds, [.web, .mail])
  }

  func testPointerOutsideScreensCentersPanelOnMainVisibleFrame() throws {
    let mainScreen = try XCTUnwrap(NSScreen.main)
    let frames = NSScreen.screens.map(\.frame)
    let outside = NSPoint(
      x: (frames.map(\.minX).min() ?? 0) - 10_000,
      y: (frames.map(\.maxY).max() ?? 0) + 10_000
    )
    let controller = ChooserPanelController(pointerLocationProvider: { outside })

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { _ in },
      onCancel: {}
    )
    let panelFrame = controller.panelFrameForTesting

    let expectedOrigin = ChooserPanelLayout.centeredOrigin(
      panelSize: panelFrame.size,
      visibleFrame: mainScreen.visibleFrame
    )
    XCTAssertEqual(panelFrame.origin.x, expectedOrigin.x, accuracy: 0.5)
    XCTAssertEqual(panelFrame.origin.y, expectedOrigin.y, accuracy: 0.5)
    controller.dismiss()
  }

  func testPresentationCapturesPointerOnceAndKeepsItAcrossRerender() {
    var points = [NSPoint(x: 100, y: 700), NSPoint(x: 900, y: 100)]
    let controller = ChooserPanelController(pointerLocationProvider: { points.removeFirst() })

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work, Fixtures.personal],
      error: nil,
      onSelection: { _ in },
      onCancel: {}
    )
    XCTAssertEqual(controller.pointerAnchorForCurrentPresentation, NSPoint(x: 100, y: 700))

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work, Fixtures.personal],
      error: LaunchFailure(message: "Safe launch error"),
      onSelection: { _ in },
      onCancel: {}
    )

    XCTAssertEqual(controller.pointerAnchorForCurrentPresentation, NSPoint(x: 100, y: 700))
    XCTAssertEqual(points.count, 1)
    XCTAssertEqual(
      controller.panelContentSizeForTesting.width,
      ChooserDensity.compact.metrics.contentWidth
    )
    controller.dismiss()
    XCTAssertNil(controller.pointerAnchorForCurrentPresentation)
  }

  func testSameRequestRerenderPreservesSelectedRowForReturn() throws {
    var selectedTargetIDs: [RouteTarget.ID] = []
    let controller = ChooserPanelController()

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work, Fixtures.personal],
      error: nil,
      onSelection: { selectedTargetIDs.append($0) },
      onCancel: {}
    )
    NSApp.sendEvent(try makeKeyEvent(keyCode: 125, characters: ""))

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work, Fixtures.personal],
      error: LaunchFailure(message: "Safe launch error"),
      onSelection: { selectedTargetIDs.append($0) },
      onCancel: {}
    )
    NSApp.sendEvent(try makeKeyEvent(keyCode: 36, characters: "\r"))

    XCTAssertEqual(selectedTargetIDs, ["work"])
    controller.dismiss()
  }

  func testSameRequestRerenderKeepsNeutralStateAndReturnInert() throws {
    var selectedTargetIDs: [RouteTarget.ID] = []
    let controller = ChooserPanelController()

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work, Fixtures.personal],
      error: nil,
      onSelection: { selectedTargetIDs.append($0) },
      onCancel: {}
    )

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work, Fixtures.personal],
      error: LaunchFailure(message: "Safe launch error"),
      onSelection: { selectedTargetIDs.append($0) },
      onCancel: {}
    )
    NSApp.sendEvent(try makeKeyEvent(keyCode: 36, characters: "\r"))

    XCTAssertTrue(selectedTargetIDs.isEmpty)
    controller.dismiss()
  }

  func testDensityMetricsMatchEveryApprovedPresetValue() {
    let expected: [(ChooserDensity, ChooserMetrics)] = [
      (
        .compact,
        ChooserMetrics(
          contentWidth: 340,
          outerPadding: 12,
          mainSpacing: 8,
          groupSpacing: 3,
          rowHorizontalPadding: 8,
          rowVerticalPadding: 3,
          headerHorizontalPadding: 8,
          headerVerticalPadding: 1
        )
      ),
      (
        .balanced,
        ChooserMetrics(
          contentWidth: 380,
          outerPadding: 14,
          mainSpacing: 10,
          groupSpacing: 6,
          rowHorizontalPadding: 10,
          rowVerticalPadding: 5,
          headerHorizontalPadding: 10,
          headerVerticalPadding: 2
        )
      ),
      (
        .spacious,
        ChooserMetrics(
          contentWidth: 420,
          outerPadding: 18,
          mainSpacing: 14,
          groupSpacing: 9,
          rowHorizontalPadding: 12,
          rowVerticalPadding: 8,
          headerHorizontalPadding: 12,
          headerVerticalPadding: 4
        )
      ),
    ]

    for (density, metrics) in expected {
      XCTAssertEqual(density.metrics.contentWidth, metrics.contentWidth, density.title)
      XCTAssertEqual(density.metrics.outerPadding, metrics.outerPadding, density.title)
      XCTAssertEqual(density.metrics.mainSpacing, metrics.mainSpacing, density.title)
      XCTAssertEqual(density.metrics.groupSpacing, metrics.groupSpacing, density.title)
      XCTAssertEqual(
        density.metrics.rowHorizontalPadding,
        metrics.rowHorizontalPadding,
        density.title
      )
      XCTAssertEqual(density.metrics.rowVerticalPadding, metrics.rowVerticalPadding, density.title)
      XCTAssertEqual(
        density.metrics.headerHorizontalPadding,
        metrics.headerHorizontalPadding,
        density.title
      )
      XCTAssertEqual(
        density.metrics.headerVerticalPadding,
        metrics.headerVerticalPadding,
        density.title
      )
    }
  }

  func testEveryDensityWidthIsResolvedForNewRequestsAndRetainedForRerender() {
    let preference = DensityPreference(value: .compact)
    let controller = ChooserPanelController(densityProvider: { preference.value })

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { _ in },
      onCancel: {}
    )
    XCTAssertEqual(controller.densityForCurrentPresentation, .compact)
    XCTAssertEqual(controller.panelContentSizeForTesting.width, 340)

    preference.value = .balanced
    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: LaunchFailure(message: "Safe launch error"),
      onSelection: { _ in },
      onCancel: {}
    )
    XCTAssertEqual(controller.densityForCurrentPresentation, .compact)

    controller.dismiss()
    controller.present(
      request: RoutingRequest(
        kind: .web,
        url: URL(string: "https://example.com/new")!
      ),
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { _ in },
      onCancel: {}
    )
    XCTAssertEqual(controller.densityForCurrentPresentation, .balanced)
    XCTAssertEqual(controller.panelContentSizeForTesting.width, 380)
    controller.dismiss()

    preference.value = .spacious
    controller.present(
      request: RoutingRequest(
        kind: .web,
        url: URL(string: "https://example.com/spacious")!
      ),
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { _ in },
      onCancel: {}
    )
    XCTAssertEqual(controller.densityForCurrentPresentation, .spacious)
    XCTAssertEqual(controller.panelContentSizeForTesting.width, 420)
    controller.dismiss()
  }

  func testSameRequestErrorRerenderKeepsExistingPanelOrigin() throws {
    let screen = try XCTUnwrap(NSScreen.main)
    let pointer = NSPoint(
      x: screen.visibleFrame.midX,
      y: screen.visibleFrame.minY + 250
    )
    let controller = ChooserPanelController(pointerLocationProvider: { pointer })

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { _ in },
      onCancel: {}
    )
    let initialOrigin = controller.panelFrameForTesting.origin

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: LaunchFailure(
        message: String(repeating: "The browser could not open this link safely. ", count: 12)
      ),
      onSelection: { _ in },
      onCancel: {}
    )

    XCTAssertEqual(controller.panelFrameForTesting.origin, initialOrigin)
    controller.dismiss()
  }

  func testSameRequestErrorRerenderStaysWithinTopScreenEdge() throws {
    let screen = try XCTUnwrap(NSScreen.main)
    let pointer = NSPoint(
      x: screen.visibleFrame.midX,
      y: screen.visibleFrame.maxY - 30
    )
    let controller = ChooserPanelController(pointerLocationProvider: { pointer })

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { _ in },
      onCancel: {}
    )
    let initialOrigin = controller.panelFrameForTesting.origin

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: LaunchFailure(
        message: String(repeating: "The browser could not open this link safely. ", count: 30)
      ),
      onSelection: { _ in },
      onCancel: {}
    )
    let rerenderedFrame = controller.panelFrameForTesting

    XCTAssertEqual(rerenderedFrame.origin, initialOrigin)
    XCTAssertLessThanOrEqual(
      rerenderedFrame.maxY,
      screen.visibleFrame.maxY - ChooserPanelLayout.screenMargin + 1
    )
    controller.dismiss()
  }

  func testHostedChooserGrowsForFittingRowsAndCapsOversizedTargetList() throws {
    let screen = try XCTUnwrap(NSScreen.main)
    let controller = ChooserPanelController(
      pointerLocationProvider: { NSPoint(x: screen.frame.midX, y: screen.frame.midY) }
    )

    func presentedHeight(targetCount: Int) -> CGFloat {
      let targets = (0..<targetCount).map {
        Fixtures.target(id: "target-\($0)", sortOrder: $0)
      }
      controller.present(
        request: Fixtures.request,
        applications: [Fixtures.chrome],
        targets: targets,
        error: nil,
        onSelection: { _ in },
        onCancel: {}
      )
      let height = controller.panelContentSizeForTesting.height
      controller.dismiss()
      return height
    }

    let oneRowHeight = presentedHeight(targetCount: 1)
    let sixRowHeight = presentedHeight(targetCount: 6)
    let oversizedHeight = presentedHeight(targetCount: 80)
    let maximumHeight = ChooserPanelLayout.maximumPanelHeight(in: screen.visibleFrame)

    XCTAssertGreaterThan(sixRowHeight, oneRowHeight)
    XCTAssertGreaterThan(oversizedHeight, sixRowHeight)
    XCTAssertEqual(oversizedHeight, maximumHeight, accuracy: 1)
  }

  func testNewRequestCapturesANewPointerAnchor() {
    var points = [NSPoint(x: 100, y: 700), NSPoint(x: 900, y: 100)]
    let controller = ChooserPanelController(pointerLocationProvider: { points.removeFirst() })

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { _ in },
      onCancel: {}
    )
    let nextRequest = RoutingRequest(
      kind: .web,
      url: URL(string: "https://example.com/next")!
    )
    controller.present(
      request: nextRequest,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { _ in },
      onCancel: {}
    )

    XCTAssertEqual(controller.pointerAnchorForCurrentPresentation, NSPoint(x: 900, y: 100))
    XCTAssertTrue(points.isEmpty)
    controller.dismiss()
  }

  func testPresentationUsesSavedArrivalPointAfterDismissAndReopen() {
    let arrival = CGPoint(x: 160, y: 220)
    let controller = ChooserPanelController(pointerLocationProvider: { CGPoint(x: 840, y: 430) })
    var request = Fixtures.request
    request.chooserAnchor = ChooserAnchor(point: arrival)
    defer { controller.dismiss() }

    for _ in 0..<2 {
      controller.present(request: request, applications: [Fixtures.chrome], targets: [Fixtures.work],
        error: nil, onSelection: { _ in }, onCancel: {})
      XCTAssertEqual(controller.pointerAnchorForCurrentPresentation, arrival)
      controller.dismiss()
    }
  }

  func testQueuedRoutingRequestCoalescesChooserLifecycle() async throws {
    let ended = expectation(description: "presentation ended")
    let retryObserver = ChooserLifecycleObserver(
      onDismiss: { ended.fulfill() }
    )
    let controller = ChooserPanelController(
      onPresentationChange: { isPresented in
        retryObserver.chooserPresentationDidChange(isPresented)
      }
    )
    let coordinator = RoutingCoordinator(
      targetProvider: ChooserTargetProviderStub(),
      chooser: controller,
      launcher: ChooserLauncherStub()
    )
    coordinator.enqueue(URL(string: "https://example.com/first")!)
    coordinator.enqueue(URL(string: "https://example.com/second")!)

    NSApp.sendEvent(try makeKeyEvent(keyCode: 53, characters: "\u{1b}"))
    await Task.yield()

    XCTAssertEqual(retryObserver.presentationChanges, [true])
    XCTAssertEqual(retryObserver.dismissCount, 0)
    XCTAssertEqual(coordinator.currentRequest?.url, URL(string: "https://example.com/second"))

    NSApp.sendEvent(try makeKeyEvent(keyCode: 53, characters: "\u{1b}"))
    await fulfillment(of: [ended], timeout: 1)

    XCTAssertEqual(retryObserver.presentationChanges, [true, false])
    XCTAssertEqual(retryObserver.dismissCount, 1)
    XCTAssertNil(coordinator.currentRequest)
  }

  func testPresentationLifecycleReportsOnlyActualPresentationTransition() async {
    var changes: [Bool] = []
    let presentationEnded = expectation(description: "presentation ended")
    let controller = ChooserPanelController(
      onPresentationChange: {
        changes.append($0)
        if !$0 { presentationEnded.fulfill() }
      }
    )

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { _ in },
      onCancel: {}
    )
    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { _ in },
      onCancel: {}
    )
    controller.dismiss()
    controller.dismiss()

    XCTAssertEqual(changes, [true])
    await fulfillment(of: [presentationEnded], timeout: 1)
    XCTAssertEqual(changes, [true, false])
  }

  func testWindowCloseCancelsAndReportsPresentationEnded() async {
    var cancelCount = 0
    var changes: [Bool] = []
    let presentationEnded = expectation(description: "presentation ended")
    let controller = ChooserPanelController(
      onPresentationChange: {
        changes.append($0)
        if !$0 { presentationEnded.fulfill() }
      }
    )
    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { _ in },
      onCancel: { cancelCount += 1 }
    )

    controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
    await fulfillment(of: [presentationEnded], timeout: 1)

    XCTAssertEqual(cancelCount, 1)
    XCTAssertEqual(changes, [true, false])
  }

  func testSuccessfulSelectionDismissReportsPresentationEnded() async throws {
    var changes: [Bool] = []
    let presentationEnded = expectation(description: "presentation ended")
    var controller: ChooserPanelController!
    controller = ChooserPanelController(
      onPresentationChange: {
        changes.append($0)
        if !$0 { presentationEnded.fulfill() }
      }
    )
    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { _ in controller.dismiss() },
      onCancel: {}
    )
    NSApp.sendEvent(try makeKeyEvent(keyCode: 125, characters: ""))
    NSApp.sendEvent(try makeKeyEvent(keyCode: 36, characters: "\r"))
    await fulfillment(of: [presentationEnded], timeout: 1)

    XCTAssertEqual(changes, [true, false])
  }

  private func makeKeyEvent(
    keyCode: UInt16, characters: String, isARepeat: Bool = false,
    modifiers: NSEvent.ModifierFlags = [], windowNumber: Int = 0, charactersIgnoringModifiers: String? = nil
  ) throws -> NSEvent {
    try XCTUnwrap(
      NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: modifiers,
        timestamp: 0,
        windowNumber: windowNumber,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: charactersIgnoringModifiers ?? characters,
        isARepeat: isARepeat,
        keyCode: keyCode
      )
    )
  }

  func testOpeningContextualSettingsHidesPickerAndRetainsPresentation() {
    var cancelCount = 0
    let controller = ChooserPanelController(openSettings: { _ in })
    controller.present(
      request: Fixtures.request,
      applications: [],
      targets: [],
      error: nil,
      onSelection: { _ in },
      onCancel: { cancelCount += 1 }
    )

    controller.showSettings(for: .mail)

    XCTAssertEqual(cancelCount, 0)
    XCTAssertTrue(controller.hasActivePresentation)
    XCTAssertFalse(controller.isPanelVisibleForTesting)
    controller.dismiss()
  }

  func testEmptyMailPickerTabCanReachSettingsWithoutRevealingLink() throws {
    var openedKind: RouteKind?
    let controller = ChooserPanelController(openSettings: { openedKind = $0 })
    defer { controller.dismiss() }
    controller.present(
      request: RoutingRequest(
        kind: .mail, url: URL(string: "mailto:sample@example.invalid")!),
      applications: [],
      targets: [],
      error: nil,
      onSelection: { _ in XCTFail("No target is available") },
      onCancel: { XCTFail("Settings retains the request") }
    )

    for _ in 0..<2 { NSApp.sendEvent(try makeKeyEvent(keyCode: 48, characters: "\t")) }
    NSApp.sendEvent(try makeKeyEvent(keyCode: 49, characters: " "))

    XCTAssertEqual(openedKind, .mail)
    XCTAssertTrue(controller.hasActivePresentation)
  }

  func testRepeatedPresentDismissRemovesKeyboardMonitor() {
    let controller = ChooserPanelController()

    for _ in 0..<2 {
      controller.present(
        request: Fixtures.request,
        applications: [Fixtures.chrome],
        targets: [Fixtures.work],
        error: nil,
        onSelection: { _ in },
        onCancel: {}
      )
      XCTAssertTrue(controller.isKeyboardMonitorInstalled)
      controller.dismiss()
      XCTAssertFalse(controller.isKeyboardMonitorInstalled)
    }
  }

  func testShortcutParserAcceptsNumbersAndCaseInsensitiveLetters() {
    XCTAssertEqual(
      ChooserPanelController.shortcutKey(character: "1", modifiers: [], keyCode: 18),
      .shortcut(.number(1))
    )
    XCTAssertEqual(
      ChooserPanelController.shortcutKey(character: "a", modifiers: [], keyCode: 0),
      .shortcut(.letter("A"))
    )
    XCTAssertEqual(
      ChooserPanelController.shortcutKey(character: "A", modifiers: [], keyCode: 0),
      .shortcut(.letter("A"))
    )
  }

  func testNumericKeypadUsesPhysicalDigitsAndPreservesModifierGuards() {
    let keypadCodes: [UInt16] = [82, 83, 84, 85, 86, 87, 88, 89, 91, 92]
    for (digit, code) in keypadCodes.enumerated() {
      XCTAssertEqual(ChooserPanelController.shortcutKey(character: nil, modifiers: .numericPad, keyCode: code),
        .shortcut(.number(digit)))
    }
    for modifier: NSEvent.ModifierFlags in [.command, .option, .control] {
      XCTAssertNil(ChooserPanelController.shortcutKey(character: "1", modifiers: [.numericPad, modifier], keyCode: 83))
    }
    XCTAssertNil(ChooserPanelController.shortcutKey(character: "١", modifiers: [], keyCode: 83))
    XCTAssertNil(ChooserPanelController.shortcutKey(character: "1", modifiers: .numericPad, keyCode: 69))
    XCTAssertEqual(ChooserPanelController.navigationKey(keyCode: 76, modifiers: .numericPad), .returnKey)
    XCTAssertEqual(ChooserPanelController.navigationKey(keyCode: 125, modifiers: .numericPad), .down)
  }

  func testChooserNavigationTreatsShiftTabAsPreviousAndSpaceAsActivation() {
    XCTAssertEqual(ChooserPanelController.navigationKey(keyCode: 48, modifiers: []), .down)
    XCTAssertEqual(ChooserPanelController.navigationKey(keyCode: 48, modifiers: .shift), .up)
    XCTAssertEqual(ChooserPanelController.navigationKey(keyCode: 49, modifiers: []), .returnKey)
    XCTAssertNil(ChooserPanelController.navigationKey(keyCode: 48, modifiers: .command))
    XCTAssertNil(ChooserPanelController.navigationKey(keyCode: 49, modifiers: .option))
    XCTAssertNil(ChooserPanelController.navigationKey(keyCode: 36, modifiers: .control))
  }

  func testTabHighlightsBeforeSpaceAndRepeatedKeyDoesNotSelectAgain() throws {
    var opened: [RouteTarget.ID] = []
    let controller = ChooserPanelController()
    defer { controller.dismiss() }
    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work, Fixtures.personal],
      error: nil,
      onSelection: { opened.append($0) },
      onCancel: {}
    )

    NSApp.sendEvent(try makeKeyEvent(keyCode: 49, characters: " "))
    XCTAssertTrue(opened.isEmpty)
    NSApp.sendEvent(try makeKeyEvent(keyCode: 48, characters: "\t"))
    NSApp.sendEvent(try makeKeyEvent(keyCode: 49, characters: " "))
    NSApp.sendEvent(try makeKeyEvent(keyCode: 49, characters: " ", isARepeat: true))
    XCTAssertEqual(opened, ["work"])
  }

  func testShortcutParserAllowsShiftAndCapsLockForLetters() {
    XCTAssertEqual(
      ChooserPanelController.shortcutKey(character: "A", modifiers: .shift, keyCode: 0),
      .shortcut(.letter("A"))
    )
    XCTAssertEqual(
      ChooserPanelController.shortcutKey(character: "A", modifiers: .capsLock, keyCode: 0),
      .shortcut(.letter("A"))
    )
  }

  func testShortcutParserRejectsCommandOptionControlAndUnsupportedCharacters() {
    for modifier in [NSEvent.ModifierFlags.command, .option, .control] {
      XCTAssertNil(
        ChooserPanelController.shortcutKey(character: "A", modifiers: modifier, keyCode: 0)
      )
    }
    XCTAssertEqual(ChooserPanelController.shortcutKey(character: "0", modifiers: [], keyCode: 29),
      .shortcut(.number(0)))
    XCTAssertNil(ChooserPanelController.shortcutKey(character: "-", modifiers: [], keyCode: 27))
    XCTAssertNil(ChooserPanelController.shortcutKey(character: nil, modifiers: [], keyCode: 27))
  }

  func testCommandCCopiesOriginalFromWebPickerAndIgnoresOtherWindowsAndDetails() throws {
    let clipboard = ClipboardSpy()
    var selections: [RouteTarget.ID] = []
    let controller = ChooserPanelController(clipboard: clipboard)
    defer { controller.dismiss() }
    let request = RoutingRequest(kind: .web, url: Fixtures.request.url)
    controller.present(
      request: request, applications: [Fixtures.chrome], targets: [Fixtures.work], error: nil,
      onSelection: { selections.append($0) }, onCancel: { XCTFail("Copy unexpectedly dismissed the picker") }
    )
    let panel = try XCTUnwrap(NSApp.windows.first { ObjectIdentifier($0) == controller.panelIdentifierForTesting })
    let otherWindow = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
    otherWindow.isReleasedWhenClosed = false
    defer { otherWindow.close() }
    NSApp.sendEvent(try makeKeyEvent(keyCode: 8, characters: "c", modifiers: .command,
      windowNumber: otherWindow.windowNumber))
    NSApp.sendEvent(try makeKeyEvent(keyCode: 8, characters: "c", modifiers: [.command, .option],
      windowNumber: panel.windowNumber))
    NSApp.sendEvent(try makeKeyEvent(keyCode: 8, characters: "j", modifiers: .command,
      windowNumber: panel.windowNumber, charactersIgnoringModifiers: "c"))
    XCTAssertTrue(clipboard.strings.isEmpty)

    let copy = try makeKeyEvent(keyCode: 8, characters: "c", modifiers: .command,
      windowNumber: panel.windowNumber, charactersIgnoringModifiers: "j")
    NSApp.sendEvent(copy)
    NSApp.sendEvent(try makeKeyEvent(keyCode: 8, characters: "c", isARepeat: true, modifiers: .command,
      windowNumber: panel.windowNumber))
    XCTAssertEqual(clipboard.strings, [request.url.absoluteString])

    NSApp.sendEvent(try makeKeyEvent(keyCode: 34, characters: "i", modifiers: .command, windowNumber: panel.windowNumber))
    NSApp.sendEvent(copy)
    XCTAssertEqual(clipboard.strings, [request.url.absoluteString])
    XCTAssertTrue(selections.isEmpty)
    XCTAssertTrue(controller.hasActivePresentation)

    controller.dismiss()
    controller.present(
      request: RoutingRequest(kind: .web, url: request.url, isPreview: true),
      applications: [Fixtures.chrome], targets: [Fixtures.work], error: nil,
      onSelection: { selections.append($0) }, onCancel: { XCTFail("Copy unexpectedly dismissed the preview") }
    )
    let preview = try XCTUnwrap(NSApp.windows.first { ObjectIdentifier($0) == controller.panelIdentifierForTesting })
    NSApp.sendEvent(try makeKeyEvent(keyCode: 8, characters: "c", modifiers: .command, windowNumber: preview.windowNumber))
    XCTAssertEqual(clipboard.strings, [request.url.absoluteString])
    XCTAssertTrue(selections.isEmpty)
  }

  func testMailPresentationDoesNotCopyRequestURL() throws {
    let clipboard = ClipboardSpy()
    let controller = ChooserPanelController(clipboard: clipboard)
    controller.present(
      request: Fixtures.mailRequest,
      applications: [Fixtures.appleMail, Fixtures.outlook],
      targets: [Fixtures.appleMailTarget, Fixtures.outlookTarget],
      error: nil,
      onSelection: { _ in },
      onCancel: {}
    )

    let panel = try XCTUnwrap(NSApp.windows.first { ObjectIdentifier($0) == controller.panelIdentifierForTesting })
    NSApp.sendEvent(try makeKeyEvent(keyCode: 8, characters: "c", modifiers: .command, windowNumber: panel.windowNumber))
    controller.copyCurrentURL()

    XCTAssertTrue(clipboard.strings.isEmpty)
    controller.dismiss()
  }

  func testURLVisibilityIsResolvedForEachPresentation() {
    let preference = URLVisibilityPreference(value: true)
    let controller = ChooserPanelController(showsURLProvider: { preference.value })

    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { _ in },
      onCancel: {}
    )
    XCTAssertTrue(controller.showsURLForCurrentPresentation)
    controller.dismiss()

    preference.value = false
    controller.present(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work],
      error: nil,
      onSelection: { _ in },
      onCancel: {}
    )
    XCTAssertFalse(controller.showsURLForCurrentPresentation)
    controller.dismiss()
  }

  func testBrowserRecoverySelectsBrowserSettingsBeforeOpeningSettings() {
    let navigation = SettingsNavigation()
    var destinationWhenOpened: SettingsDestination?
    let recovery = BrowserSettingsRecovery(
      navigation: navigation,
      openSettings: { destinationWhenOpened = navigation.destination }
    )
    let controller = ChooserPanelController(openSettings: { _ in recovery.open() })

    controller.showSettings(for: .web)

    XCTAssertEqual(navigation.destination, .browsers)
    XCTAssertEqual(destinationWhenOpened, .browsers)
  }
}

@MainActor
private final class ChooserLifecycleObserver {
  private(set) var presentationChanges: [Bool] = []
  private(set) var dismissCount = 0
  private let onDismiss: @MainActor () -> Void

  init(onDismiss: @escaping @MainActor () -> Void) {
    self.onDismiss = onDismiss
  }

  func chooserPresentationDidChange(_ isPresented: Bool) {
    presentationChanges.append(isPresented)
    if !isPresented {
      dismissCount += 1
      onDismiss()
    }
  }
}

private struct ChooserTargetProviderStub: TargetProviding {
  func availableSnapshot(for kind: RouteKind) -> RoutingTargetSnapshot {
    RoutingTargetSnapshot(
      applications: [Fixtures.chrome],
      targets: [Fixtures.work]
    )
  }
  func discoveredChromiumProfile(for target: RouteTarget) -> RouteTarget? { nil }
  func webmailBrowser(for target: RouteTarget) -> (RoutedApplication, RouteTarget)? { nil }
}

private struct ChooserLauncherStub: RouteLaunching {
  func launch(
    url: URL,
    application: RoutedApplication,
    target: RouteTarget,
    discoveredChromiumProfile: RouteTarget?
  ) async throws {}
}

@MainActor
private final class URLVisibilityPreference {
  var value: Bool

  init(value: Bool) {
    self.value = value
  }
}

@MainActor
private final class DensityPreference {
  var value: ChooserDensity

  init(value: ChooserDensity) {
    self.value = value
  }
}

@MainActor
private final class ClipboardSpy: ClipboardWriting {
  private(set) var strings: [String] = []

  func write(_ string: String) {
    strings.append(string)
  }
}

private enum Fixtures {
  static let request = RoutingRequest(
    kind: .web,
    url: URL(string: "https://example.com/a")!
  )

  static let mailRequest = RoutingRequest(
    kind: .mail,
    url: URL(string: "mailto:person@example.com")!
  )

  static let chrome = RoutedApplication(
    id: "chrome",
    family: .chromium,
    displayName: "Google Chrome",
    bundleIdentifier: "com.google.Chrome",
    applicationURL: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
    executableURL: nil,
    isAvailable: true
  )

  static let appleMail = RoutedApplication(
    id: "apple-mail",
    displayName: "Mail",
    bundleIdentifier: "com.apple.mail",
    capabilities: [.mail(isAvailable: true)],
    applicationURL: URL(fileURLWithPath: "/System/Applications/Mail.app")
  )

  static let outlook = RoutedApplication(
    id: "outlook",
    displayName: "Microsoft Outlook",
    bundleIdentifier: "com.microsoft.Outlook",
    capabilities: [.mail(isAvailable: true)],
    applicationURL: URL(fileURLWithPath: "/Applications/Microsoft Outlook.app")
  )

  static let appleMailTarget = RouteTarget(
    id: RouteTarget.mailID(bundleIdentifier: appleMail.bundleIdentifier),
    applicationID: appleMail.id,
    label: appleMail.displayName,
    isEnabled: true,
    sortOrder: 0,
    origin: .detected,
    availability: .available,
    capability: .mail
  )

  static let outlookTarget = RouteTarget(
    id: RouteTarget.mailID(bundleIdentifier: outlook.bundleIdentifier),
    applicationID: outlook.id,
    label: outlook.displayName,
    isEnabled: true,
    sortOrder: 1,
    origin: .detected,
    availability: .available,
    capability: .mail
  )

  static let dualCapabilityChrome = RoutedApplication(
    id: chrome.id,
    displayName: chrome.displayName,
    bundleIdentifier: chrome.bundleIdentifier,
    capabilities: [
      .browser(family: .chromium, isAvailable: true),
      .mail(isAvailable: true),
    ],
    applicationURL: chrome.applicationURL
  )

  static let missingBrowser = RoutedApplication(
    id: "missing-browser",
    family: .firefox,
    displayName: "Missing Browser",
    bundleIdentifier: "example.missing",
    applicationURL: URL(fileURLWithPath: "/Applications/Missing.app"),
    executableURL: nil,
    isAvailable: false
  )

  static let work = target(id: "work", label: "Work", sortOrder: 0)
  static let personal = target(id: "personal", label: "Personal", sortOrder: 1)
  static let mail = RouteTarget(
    id: RouteTarget.mailID(bundleIdentifier: dualCapabilityChrome.bundleIdentifier),
    applicationID: dualCapabilityChrome.id,
    label: "Google Chrome Mail",
    isEnabled: true,
    sortOrder: 2,
    origin: .detected,
    availability: .available,
    capability: .mail
  )

  static func mailPresentation(_ url: String) -> ChooserPresentation {
    ChooserPresentation.make(
      request: RoutingRequest(kind: .mail, url: URL(string: url)!),
      applications: [appleMail, outlook],
      targets: [appleMailTarget, outlookTarget]
    )
  }

  static func target(
    id: String,
    browserID: String = "chrome",
    label: String? = nil,
    isEnabled: Bool = true,
    sortOrder: Int = 0,
    availability: TargetAvailability = .available
  ) -> RouteTarget {
    RouteTarget(
      id: id,
      browserID: browserID,
      label: label ?? id,
      profileIdentifier: id,
      profileDisplayName: label ?? id,
      mode: .normal,
      isEnabled: isEnabled,
      sortOrder: sortOrder,
      origin: .detected,
      availability: availability
    )
  }
}
