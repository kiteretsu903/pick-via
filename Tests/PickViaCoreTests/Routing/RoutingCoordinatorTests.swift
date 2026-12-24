import Foundation
import XCTest
@testable import PickViaCore

final class RoutingCoordinatorTests: XCTestCase {
  @MainActor
  func testChooserQueuesOriginalPayloadsAndSendsOnlyAfterSelection() async throws {
    let chooser = ChooserSpy(), launcher = LauncherSpy()
    let coordinator = RoutingCoordinator(targetProvider: Provider(), chooser: chooser, launcher: launcher)
    let first = URL(string: "https://fixture.invalid/a%2Fb?q=one%2Btwo&tag=x&tag=y#part%23one")!
    let second = URL(string: "mailto:fixture@example.invalid?subject=One%20two&body=one%2Btwo")!
    coordinator.enqueue(first)
    coordinator.enqueue(second)
    XCTAssertEqual(coordinator.currentRequest?.url, first)
    XCTAssertTrue(launcher.recorded().isEmpty)
    await coordinator.selected(targetID: Provider.webTarget.id)
    XCTAssertEqual(coordinator.currentRequest?.url, second)
    await coordinator.selected(targetID: Provider.mailTarget.id)
    XCTAssertEqual(launcher.recorded().map(\.url), [first, second])
    XCTAssertNil(coordinator.currentRequest)
  }

  @MainActor
  func testCancellationDoesNotDispatchAndStaleCallbacksCannotSelectTheNextRequest() async {
    let chooser = ChooserSpy(), launcher = LauncherSpy()
    let coordinator = RoutingCoordinator(targetProvider: Provider(), chooser: chooser, launcher: launcher)
    let first = URL(string: "https://first.fixture.invalid")!, second = URL(string: "https://second.fixture.invalid")!
    coordinator.enqueue(first)
    let staleSelect = chooser.select
    let staleCancel = chooser.cancel
    coordinator.enqueue(second)
    coordinator.cancelCurrent()
    staleSelect?(Provider.webTarget.id)
    staleCancel?()
    await Task.yield()
    XCTAssertEqual(coordinator.currentRequest?.url, second)
    XCTAssertTrue(launcher.recorded().isEmpty)
    await coordinator.selected(targetID: Provider.webTarget.id)
    XCTAssertEqual(launcher.recorded().map(\.url), [second])
  }

  @MainActor
  func testRepeatedSelectionWhileLaunchingDoesNotDispatchTwiceOrCancelTheQueue() async {
    let gate = LaunchGate()
    let launcher = LauncherSpy(gate: gate)
    let coordinator = RoutingCoordinator(targetProvider: Provider(), chooser: ChooserSpy(), launcher: launcher)
    let first = URL(string: "https://one.fixture.invalid")!, second = URL(string: "https://two.fixture.invalid")!
    coordinator.enqueue(first)
    coordinator.enqueue(second)
    let opening = Task { await coordinator.selected(targetID: Provider.webTarget.id) }
    await gate.waitUntilPaused()
    await coordinator.selected(targetID: Provider.webTarget.id)
    coordinator.cancelCurrent()
    XCTAssertEqual(coordinator.currentRequest?.url, first)
    await gate.release()
    await opening.value
    XCTAssertEqual(launcher.recorded().map(\.url), [first])
    XCTAssertEqual(coordinator.currentRequest?.url, second)
  }

  @MainActor
  func testFailureKeepsTheSameRequestAndExplicitRetryIsRequired() async {
    let chooser = ChooserSpy(), launcher = LauncherSpy(fails: true)
    let coordinator = RoutingCoordinator(targetProvider: Provider(), chooser: chooser, launcher: launcher)
    let url = URL(string: "https://retry.fixture.invalid/?q=private")!
    coordinator.enqueue(url)
    let id = coordinator.currentRequest?.id
    await coordinator.selected(targetID: Provider.webTarget.id)
    XCTAssertEqual(coordinator.currentRequest?.id, id)
    XCTAssertNotNil(coordinator.currentError)
    XCTAssertEqual(launcher.recorded().count, 1)
    coordinator.refreshCurrentPresentation()
    XCTAssertEqual(launcher.recorded().count, 1)
    launcher.allowSuccess()
    await coordinator.selected(targetID: Provider.webTarget.id)
    XCTAssertNil(coordinator.currentRequest)
    XCTAssertEqual(launcher.recorded().map(\.url), [url, url])
  }

  @MainActor
  func testChangedDestinationIsShownAgainBeforeAnyDispatch() async {
    let provider = Provider(), chooser = ChooserSpy(), launcher = LauncherSpy()
    let coordinator = RoutingCoordinator(targetProvider: provider, chooser: chooser, launcher: launcher)
    coordinator.enqueue(URL(string: "https://changed.fixture.invalid")!)
    provider.publish(.init(applications: [], targets: []))
    await coordinator.selected(targetID: Provider.webTarget.id)
    XCTAssertTrue(launcher.recorded().isEmpty)
    XCTAssertNotNil(coordinator.currentRequest)
    XCTAssertNotNil(coordinator.currentError)
    XCTAssertTrue(chooser.targets.isEmpty)
  }

  @MainActor
  func testAutomaticPolicyIsRecheckedBeforeDispatchAndDoesNotSelectAQueuedRequest() async {
    let gate = LaunchGate(), chooser = ChooserSpy()
    let launcher = LauncherSpy(gate: gate)
    var defaultAction = RoutingAction.open(Provider.webTarget.id)
    let coordinator = RoutingCoordinator(targetProvider: Provider(), chooser: chooser, launcher: launcher,
      policyForKind: { _ in .init(usualAction: defaultAction) })
    let first = URL(string: "https://auto.fixture.invalid")!, second = URL(string: "https://later.fixture.invalid")!
    coordinator.enqueue(first)
    await gate.waitUntilPaused()
    coordinator.enqueue(second)
    defaultAction = .ask
    await gate.release()
    for _ in 0..<100 where coordinator.currentRequest?.url != second { await Task.yield() }
    XCTAssertEqual(launcher.recorded().map(\.url), [first])
    XCTAssertEqual(coordinator.currentRequest?.url, second)
    XCTAssertEqual(chooser.targets.map(\.id), [Provider.webTarget.id])
  }

  @MainActor
  func testAutomaticTargetChangeWhileItsTaskIsPendingRequiresAnExplicitChoice() async {
    let launcher = LauncherSpy(), chooser = ChooserSpy()
    var policy = RoutingPolicy(usualAction: .open(Provider.webTarget.id))
    let coordinator = RoutingCoordinator(targetProvider: Provider(), chooser: chooser, launcher: launcher,
      policyForKind: { _ in policy })
    coordinator.enqueue(URL(string: "https://auto-changed.fixture.invalid")!)
    policy.usualAction = .ask
    for _ in 0..<100 where chooser.targets.isEmpty { await Task.yield() }
    XCTAssertNotNil(coordinator.currentError)
    XCTAssertTrue(launcher.recorded().isEmpty)
    XCTAssertNotNil(coordinator.currentRequest)
  }

  @MainActor
  func testRefreshingUnchangedPendingAutomaticLaunchDoesNotConvertItToChooser() async {
    let chooser = ChooserSpy(), launcher = LauncherSpy()
    let coordinator = RoutingCoordinator(
      targetProvider: Provider(),
      chooser: chooser,
      launcher: launcher,
      policyForKind: { _ in .init(usualAction: .open(Provider.webTarget.id)) }
    )
    let url = URL(string: "https://unchanged-auto.fixture.invalid/?q=1")!
    coordinator.enqueue(url)
    coordinator.refreshCurrentPresentation()
    for _ in 0..<100 where launcher.recorded().isEmpty || coordinator.currentRequest != nil {
      await Task.yield()
    }
    XCTAssertEqual(launcher.recorded().map(\.url), [url])
    XCTAssertTrue(chooser.targets.isEmpty)
    XCTAssertNil(coordinator.currentRequest)
  }

  @MainActor
  func testRefreshingAPendingAutomaticDestinationRequiresExplicitChoiceForTheReplacement() async {
    let original = RouteTarget(id: "selected-profile", browserID: Provider.webApp.id, label: "Work",
      profileIdentifier: "Profile 1", profileDisplayName: "Work", profileIdentity: "Profile 1",
      profileLaunchPath: "/private/tmp/Original Profile", mode: .normal, isEnabled: true, sortOrder: 0,
      origin: .manual, availability: .available)
    let changedProfile = RouteTarget(id: original.id, browserID: Provider.webApp.id, label: "Work",
      profileIdentifier: "Profile 1", profileDisplayName: "Work", profileIdentity: "Profile 1",
      profileLaunchPath: "/private/tmp/Replacement Profile", mode: .normal, isEnabled: true, sortOrder: 0,
      origin: .manual, availability: .available)
    let changedApp = RoutedApplication(id: Provider.webApp.id, displayName: "Web",
      bundleIdentifier: Provider.webApp.bundleIdentifier, capabilities: Provider.webApp.capabilities,
      applicationURL: URL(filePath: "/Applications/Replacement Web.app"))
    for (application, target) in [(Provider.webApp, changedProfile), (changedApp, original)] {
      let provider = Provider(), chooser = ChooserSpy(), launcher = LauncherSpy()
      provider.publish(.init(applications: [Provider.webApp], targets: [original]))
      let coordinator = RoutingCoordinator(targetProvider: provider, chooser: chooser, launcher: launcher,
        policyForKind: { _ in .init(usualAction: .open(original.id)) })
      let url = URL(string: "https://refresh.fixture.invalid/?q=one%2Btwo")!
      coordinator.enqueue(url)
      provider.publish(.init(applications: [application], targets: [target]))
      coordinator.refreshCurrentPresentation()
      for _ in 0..<100 { await Task.yield() }
      XCTAssertTrue(launcher.recorded().isEmpty)
      XCTAssertEqual(coordinator.currentRequest?.url, url)
      XCTAssertEqual(chooser.targets, [target])
      await coordinator.selected(targetID: original.id)
      XCTAssertEqual(launcher.recorded().map(\.url), [url])
      XCTAssertEqual(launcher.recorded().first?.applicationURL, application.applicationURL)
      XCTAssertEqual(launcher.recorded().first?.profileLaunchPath, target.profileLaunchPath)
    }
  }

  @MainActor
  func testOpeningSettingsKeepsTheCurrentRequestAndDoesNotApplyNewRulesToIt() async {
    let chooser = ChooserSpy(), launcher = LauncherSpy()
    var policy = RoutingPolicy()
    let coordinator = RoutingCoordinator(targetProvider: Provider(), chooser: chooser, launcher: launcher,
      policyForKind: { _ in policy })
    let url = URL(string: "https://settings.fixture.invalid")!
    coordinator.enqueue(url)
    let staleSelect = chooser.select
    coordinator.setContextualChooserSettingsOpen(true)
    staleSelect?(Provider.webTarget.id)
    await Task.yield()
    policy.usualAction = .open(Provider.webTarget.id)
    coordinator.setContextualChooserSettingsOpen(false)
    coordinator.refreshCurrentPresentation()
    XCTAssertEqual(coordinator.currentRequest?.url, url)
    XCTAssertTrue(launcher.recorded().isEmpty)
    await coordinator.selected(targetID: Provider.webTarget.id)
    XCTAssertEqual(launcher.recorded().map(\.url), [url])
  }

  @MainActor
  func testRequestKeepsItsArrivalAnchorAcrossQueueing() async throws {
    let chooser = ChooserSpy(), launcher = LauncherSpy()
    let coordinator = RoutingCoordinator(targetProvider: Provider(), chooser: chooser, launcher: launcher)
    let first = ChooserAnchor(point: .init(x: 100, y: 200)), second = ChooserAnchor(point: .init(x: 400, y: 300))
    chooser.anchor = first
    coordinator.enqueue(URL(string: "https://first.fixture.invalid")!)
    chooser.anchor = second
    coordinator.enqueue(URL(string: "mailto:test@fixture.invalid")!)
    XCTAssertEqual(chooser.anchors, [first])
    await coordinator.selected(targetID: Provider.webTarget.id)
    XCTAssertEqual(chooser.anchors, [first, second])
    coordinator.cancelCurrent()
    XCTAssertNil(coordinator.currentRequest)
    XCTAssertEqual(launcher.recorded().count, 1)
  }

  @MainActor
  func testMissingFileCanBeRestoredAndRefreshedWithoutAutomaticDelivery() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "Original #1.txt")
    let launcher = LauncherSpy(), chooser = ChooserSpy()
    let app = RoutedApplication(id: "dev.fixture.File", displayName: "File", bundleIdentifier: "dev.fixture.File",
      capabilities: [.file(isAvailable: true)], applicationURL: URL(filePath: "/Applications/File.app"))
    let target = RouteTarget(id: "file|\(UUID())|dev.fixture.File", applicationID: app.id, label: "File", isEnabled: true,
      sortOrder: 0, origin: .detected, availability: .available, capability: .file(handlerID: nil))
    let coordinator = RoutingCoordinator(targetProvider: Provider(), chooser: chooser, launcher: launcher,
      fileRouting: { _ in (.init(applications: [app], targets: [target]), .init(usualAction: .open(target.id))) })
    coordinator.enqueue(try RouteInvocation(nativeFileURL: file))
    XCTAssertEqual(coordinator.currentError?.message, FileRouteError.unavailable.userMessage)
    try Data("original".utf8).write(to: file)
    coordinator.refreshCurrentPresentation()
    XCTAssertNil(coordinator.currentError)
    XCTAssertTrue(launcher.recorded().isEmpty)
    await coordinator.selected(targetID: target.id)
    XCTAssertEqual(launcher.recorded().map(\.url), [file])
  }

  @MainActor
  func testCosmeticTargetAndApplicationChangesDoNotBlockLaunchSelection() async throws {
    let url = try XCTUnwrap(URL(string: "https://example.invalid/launch"))
    let launcher = LauncherSpy(), chooser = ChooserSpy()
    let provider = Provider()
    let coordinator = RoutingCoordinator(targetProvider: provider, chooser: chooser, launcher: launcher)
    coordinator.enqueue(try RouteInvocation(url: url))
    let renamedApp = RoutedApplication(
      id: Provider.webApp.id,
      displayName: "Renamed Web",
      bundleIdentifier: Provider.webApp.bundleIdentifier,
      capabilities: Provider.webApp.capabilities,
      applicationURL: Provider.webApp.applicationURL
    )
    let reorderedTarget = RouteTarget(
      id: Provider.webTarget.id,
      browserID: Provider.webApp.id,
      label: "Renamed Target",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 99,
      origin: .detected,
      availability: .available
    )
    provider.publish(.init(applications: [renamedApp], targets: [reorderedTarget]))

    await coordinator.selected(targetID: Provider.webTarget.id)
    XCTAssertNil(coordinator.currentError)
    XCTAssertEqual(launcher.recorded().map(\.url), [url])
  }

  @MainActor
  func testHasActiveWorkAndCallbacksCoverQueuedAutoLaunchAndShortcutLaunches() async throws {
    let gate = LaunchGate()
    let launcher = LauncherSpy(gate: gate)
    let coordinator = RoutingCoordinator(
      targetProvider: Provider(),
      chooser: ChooserSpy(),
      launcher: launcher,
      policyForKind: { _ in RoutingPolicy(usualAction: .open(Provider.webTarget.id)) }
    )
    var stateChanges: [Bool] = []
    coordinator.onWorkStateChange = { stateChanges.append($0) }

    XCTAssertFalse(coordinator.hasActiveWork)

    let first = URL(string: "https://queued-one.fixture.invalid")!
    let second = URL(string: "https://queued-two.fixture.invalid")!
    coordinator.enqueue(first)
    coordinator.enqueue(second)

    XCTAssertTrue(coordinator.hasActiveWork)
    XCTAssertEqual(stateChanges, [true])

    await gate.waitUntilPaused()
    XCTAssertTrue(coordinator.hasActiveWork)
    XCTAssertEqual(stateChanges, [true])

    await gate.release()
    await gate.waitUntilPaused()
    XCTAssertTrue(coordinator.hasActiveWork)
    XCTAssertEqual(stateChanges, [true])

    await gate.release()
    for _ in 0..<100 where coordinator.hasActiveWork {
      await Task.yield()
    }
    XCTAssertFalse(coordinator.hasActiveWork)
    XCTAssertEqual(stateChanges, [true, false])
    XCTAssertEqual(launcher.recorded().map(\.url), [first, second])

    stateChanges.removeAll()
    let shortcutURL = URL(string: "https://shortcut.fixture.invalid")!
    let shortcutTask = Task {
      try await coordinator.openShortcutURL(shortcutURL, in: Provider.webTarget.id, kind: .web)
    }
    await gate.waitUntilPaused()
    XCTAssertTrue(coordinator.hasActiveWork)
    XCTAssertEqual(stateChanges, [true])

    await gate.release()
    try await shortcutTask.value
    XCTAssertFalse(coordinator.hasActiveWork)
    XCTAssertEqual(stateChanges, [true, false])
  }

  @MainActor
  func testLaunchFailureSurvivesBackgroundPresentationRefreshUntilRetrySucceeds() async {
    let chooser = ChooserSpy(), launcher = LauncherSpy(fails: true)
    let coordinator = RoutingCoordinator(targetProvider: Provider(), chooser: chooser, launcher: launcher)
    let url = URL(string: "https://warning-survives.fixture.invalid")!
    coordinator.enqueue(url)
    await coordinator.selected(targetID: Provider.webTarget.id)
    let failureMessage = coordinator.currentError?.message
    XCTAssertNotNil(failureMessage)

    coordinator.refreshCurrentPresentation()
    XCTAssertEqual(coordinator.currentError?.message, failureMessage)

    launcher.allowSuccess()
    await coordinator.selected(targetID: Provider.webTarget.id)
    XCTAssertNil(coordinator.currentRequest)
    XCTAssertNil(coordinator.currentError)
  }

  @MainActor
  func testUncertainDeliveryWarningSurvivesConfiguredAppUnavailablePolicyRefresh() async {
    let chooser = ChooserSpy()
    let launcher = UnconfirmedDeliveryLauncherSpy()
    let coordinator = RoutingCoordinator(
      targetProvider: Provider(),
      chooser: chooser,
      launcher: launcher,
      policyForKind: { _ in RoutingPolicy(usualAction: .open("missing.target")) }
    )
    coordinator.enqueue(URL(string: "https://safari-warning.fixture.invalid")!)
    XCTAssertEqual(
      coordinator.currentError?.message,
      "The configured app is unavailable. Choose another app or cancel."
    )

    await coordinator.selected(targetID: Provider.webTarget.id)
    XCTAssertEqual(coordinator.currentError?.message, SafariProfileError.deliveryUnconfirmed.userMessage)

    coordinator.refreshCurrentPresentation()
    XCTAssertEqual(coordinator.currentError?.message, SafariProfileError.deliveryUnconfirmed.userMessage)
  }

  @MainActor
  func testMutableTargetSnapshotExcludesUnresolvedRootApplicationsAndWebmail() {
    let unresolvedWeb = RoutedApplication(
      id: "com.example.UnresolvedWeb",
      displayName: "Unresolved Web",
      bundleIdentifier: "com.example.UnresolvedWeb",
      capabilities: [.browser(family: .chromium, isAvailable: true)],
      applicationURL: URL(fileURLWithPath: "/", isDirectory: true)
    )
    let unresolvedWebTarget = RouteTarget(
      id: "unresolved-web-target",
      browserID: unresolvedWeb.id,
      label: "Unresolved",
      profileIdentifier: nil,
      profileDisplayName: nil,
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let unresolvedMail = RoutedApplication(
      id: "com.example.UnresolvedMail",
      displayName: "Unresolved Mail",
      bundleIdentifier: "com.example.UnresolvedMail",
      capabilities: [.mail(isAvailable: true)],
      applicationURL: URL(fileURLWithPath: "/", isDirectory: true)
    )
    let unresolvedMailTarget = RouteTarget(
      id: "unresolved-mail-target",
      applicationID: unresolvedMail.id,
      label: "Unresolved Mail",
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available,
      capability: .mail
    )
    let blockedWebmail = WebmailDestination(
      provider: .gmail,
      browserTargetID: unresolvedWebTarget.id,
      isEnabled: true
    )
    let allowedWebmail = WebmailDestination(
      provider: .fastmail,
      browserTargetID: Provider.webTarget.id,
      isEnabled: true
    )
    let snapshot = MutableTargetSnapshot(webmailDestinations: [blockedWebmail, allowedWebmail])
    snapshot.publish(
      PickViaConfig(
        schemaVersion: PickViaConfig.currentSchemaVersion,
        applications: [unresolvedWeb, Provider.webApp, unresolvedMail, Provider.mailApp],
        targets: [unresolvedWebTarget, Provider.webTarget, unresolvedMailTarget, Provider.mailTarget]
      )
    )

    let webSnapshot = snapshot.availableSnapshot(for: .web)
    XCTAssertEqual(webSnapshot.applications.map(\.id), [Provider.webApp.id])
    XCTAssertEqual(webSnapshot.targets.map(\.id), [Provider.webTarget.id])

    let mailSnapshot = snapshot.availableSnapshot(for: .mail)
    XCTAssertEqual(mailSnapshot.applications.map(\.id), [Provider.mailApp.id, allowedWebmail.id])
    XCTAssertEqual(mailSnapshot.targets.map(\.id), [Provider.mailTarget.id, allowedWebmail.id])
    let blockedTarget = RouteTarget(
      id: blockedWebmail.id,
      applicationID: blockedWebmail.id,
      label: "Gmail",
      isEnabled: true,
      sortOrder: 9,
      origin: .detected,
      availability: .available,
      capability: .webmail(blockedWebmail, browserOptions: unresolvedWebTarget.browserOptions!)
    )
    XCTAssertNil(snapshot.webmailBrowser(for: blockedTarget))
  }
}

private final class UnconfirmedDeliveryLauncherSpy: RouteLaunching, @unchecked Sendable {
  func launch(
    url: URL,
    application: RoutedApplication,
    target: RouteTarget,
    discoveredChromiumProfile: RouteTarget?
  ) async throws {
    throw SafariProfileError.deliveryUnconfirmed
  }
}

private final class Provider: TargetProviding, @unchecked Sendable {
  private let lock = NSLock()
  private var override: RoutingTargetSnapshot?
  static let webApp = RoutedApplication(id: "com.google.Chrome", displayName: "Web", bundleIdentifier: "com.google.Chrome",
    capabilities: [.browser(family: .chromium, isAvailable: true)], applicationURL: URL(filePath: "/Applications/Web.app"))
  static let mailApp = RoutedApplication(id: "dev.fixture.Mail", displayName: "Mail", bundleIdentifier: "dev.fixture.Mail",
    capabilities: [.mail(isAvailable: true)], applicationURL: URL(filePath: "/Applications/Mail.app"))
  static let webTarget = RouteTarget(id: "com.google.Chrome||normal", browserID: webApp.id, label: "Web",
    profileIdentifier: nil, profileDisplayName: nil, mode: .normal, isEnabled: true, sortOrder: 0, origin: .detected, availability: .available)
  static let mailTarget = RouteTarget(id: "mailto|dev.fixture.Mail", applicationID: mailApp.id, label: "Mail",
    isEnabled: true, sortOrder: 0, origin: .detected, availability: .available, capability: .mail)

  func publish(_ snapshot: RoutingTargetSnapshot) { lock.withLock { override = snapshot } }
  func availableSnapshot(for kind: RouteKind) -> RoutingTargetSnapshot {
    lock.withLock {
      if let override { return override }
      return kind == .web ? .init(applications: [Self.webApp], targets: [Self.webTarget])
        : .init(applications: [Self.mailApp], targets: [Self.mailTarget])
    }
  }
  func discoveredChromiumProfile(for target: RouteTarget) -> RouteTarget? { nil }
  func webmailBrowser(for target: RouteTarget) -> (RoutedApplication, RouteTarget)? { nil }
}

private final class LauncherSpy: RouteLaunching, @unchecked Sendable {
  private let lock = NSLock()
  struct Call: Sendable { let url: URL; let target: String; let applicationURL: URL; let profileLaunchPath: String? }
  private var calls: [Call] = []
  private var fails: Bool
  private let gate: LaunchGate?
  init(fails: Bool = false, gate: LaunchGate? = nil) { self.fails = fails; self.gate = gate }
  func launch(url: URL, application: RoutedApplication, target: RouteTarget,
    discoveredChromiumProfile: RouteTarget?) async throws {
    lock.withLock { calls.append(.init(url: url, target: target.id, applicationURL: application.applicationURL,
      profileLaunchPath: target.browserOptions?.profileLaunchPath)) }
    if let gate { await gate.pause() }
    if lock.withLock({ fails }) { throw LaunchFailure(message: "Fixture failure. It may already have opened.") }
  }
  func recorded() -> [Call] { lock.withLock { calls } }
  func allowSuccess() { lock.withLock { fails = false } }
}

private actor LaunchGate {
  private var paused = false
  private var startWaiter: CheckedContinuation<Void, Never>?
  private var work: CheckedContinuation<Void, Never>?
  func pause() async {
    await withCheckedContinuation { continuation in
      paused = true
      work = continuation
      startWaiter?.resume()
      startWaiter = nil
    }
  }
  func waitUntilPaused() async {
    if !paused { await withCheckedContinuation { startWaiter = $0 } }
  }
  func release() {
    paused = false
    work?.resume()
    work = nil
  }
}

@MainActor
private final class ChooserSpy: ChooserPresenting {
  var anchor: ChooserAnchor?
  var anchors: [ChooserAnchor?] = []
  var targets: [RouteTarget] = []
  var select: ((String) -> Void)?
  var cancel: (() -> Void)?
  func captureChooserAnchor() -> ChooserAnchor? { anchor }
  func present(request: RoutingRequest, applications: [RoutedApplication], targets: [RouteTarget], error: LaunchFailure?,
    onSelection: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
    anchors.append(request.chooserAnchor)
    self.targets = targets
    select = onSelection
    cancel = onCancel
  }
  func dismiss() {}
  func expectRoutedApplicationActivation(at applicationURL: URL) {}
}
