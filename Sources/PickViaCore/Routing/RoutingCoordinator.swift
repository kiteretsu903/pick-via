import CoreGraphics
import Foundation

public struct ChooserAnchor: Equatable, Sendable {
  public let point: CGPoint
  public let displayID: UInt32?
  public let displayOrigin: CGPoint

  public init(point: CGPoint, displayID: UInt32? = nil, displayOrigin: CGPoint = .zero) {
    self.point = point
    self.displayID = displayID
    self.displayOrigin = displayOrigin
  }
}

public struct RoutingRequest: Equatable, Sendable {
  public let id: UUID
  public let kind: RouteKind
  public let url: URL
  public let context: RoutingContext
  public let intent: RoutingIntent
  public let isPreview: Bool
  public private(set) var trace: RoutingDecision.Trace?
  package var chooserAnchor: ChooserAnchor?

  public init(id: UUID = UUID(), kind: RouteKind, url: URL, context: RoutingContext = RoutingContext(),
    intent: RoutingIntent = .applyRules, isPreview: Bool = false) {
    self.id = id
    self.kind = kind
    self.url = url
    self.context = context
    self.intent = intent
    self.isPreview = isPreview
  }

  func explaining(_ trace: RoutingDecision.Trace) -> Self {
    var request = self
    request.trace = trace
    return request
  }
}

public struct RoutingTargetSnapshot: Equatable, Sendable {
  public let applications: [RoutedApplication]
  public let targets: [RouteTarget]

  public init(applications: [RoutedApplication], targets: [RouteTarget]) {
    self.applications = applications
    self.targets = targets
  }

  public func eligible(for request: RoutingRequest) -> Self {
    let availableApps = applications.filter { $0.isAvailable(for: request.kind) }
    var targets: [RouteTarget]
    if availableApps.count <= 16 {
      targets = self.targets.filter { target in
        target.routeKind == request.kind && target.isEnabled && target.availability == .available
          && availableApps.contains { $0.id == target.applicationID }
      }
    } else {
      let ids = Set(availableApps.map(\.id))
      targets = self.targets.filter {
        $0.routeKind == request.kind && $0.isEnabled && $0.availability == .available
          && ids.contains($0.applicationID)
      }
    }
    var isSorted = true
    if targets.count > 1 {
      for i in 1..<targets.count {
        let prev = targets[i - 1]
        let curr = targets[i]
        if prev.sortOrder > curr.sortOrder || (prev.sortOrder == curr.sortOrder && prev.id > curr.id) {
          isSorted = false
          break
        }
      }
    }
    if !isSorted {
      targets.sort {
        $0.sortOrder == $1.sortOrder ? $0.id < $1.id : $0.sortOrder < $1.sortOrder
      }
    }
    let retainedApps: [RoutedApplication]
    if availableApps.count <= 16 {
      retainedApps = availableApps.filter { app in
        targets.contains { $0.applicationID == app.id }
      }
    } else {
      let retained = Set(targets.map(\.applicationID))
      retainedApps = availableApps.filter { retained.contains($0.id) }
    }
    return Self(applications: retainedApps, targets: targets)
  }
}

public struct LaunchFailure: Error, Equatable, Sendable {
  public let message: String

  public init(message: String) { self.message = message }

  static let fileUnavailable = Self(message: FileRouteError.unavailable.userMessage)

  static func fileFailure(_ error: FileRouteError) -> Self {
    Self(message: error.userMessage)
  }
}

public protocol TargetProviding: Sendable {
  func availableSnapshot(for kind: RouteKind) -> RoutingTargetSnapshot
  func discoveredChromiumProfile(for target: RouteTarget) -> RouteTarget?
  func webmailBrowser(for target: RouteTarget) -> (RoutedApplication, RouteTarget)?
}

public final class MutableTargetSnapshot: TargetProviding, @unchecked Sendable {
  private let lock = NSLock()
  private var config: PickViaConfig = .initial
  private var webmailDestinations: [WebmailDestination]
  private let allowsWebmail: Bool

  public init(webmailDestinations: [WebmailDestination] = [], allowsWebmail: Bool = true) {
    self.webmailDestinations = webmailDestinations
    self.allowsWebmail = allowsWebmail
  }

  public func publish(_ config: PickViaConfig) {
    lock.withLock { self.config = config }
  }

  public func publishWebmail(_ destinations: [WebmailDestination]) {
    lock.withLock { webmailDestinations = destinations }
  }

  public func availableSnapshot(for kind: RouteKind) -> RoutingTargetSnapshot {
    lock.withLock {
      var applications = config.applications.filter { $0.isAvailable(for: kind) && $0.applicationURL.path != "/" }
      let ids = Set(applications.map(\.id))
      var targets = config.targets.filter {
        $0.routeKind == kind && $0.isEnabled && $0.availability == .available && ids.contains($0.applicationID)
      }
      if kind == .mail, allowsWebmail {
        let order = targets.map(\.sortOrder).max().map { $0 + 1 } ?? 0
        for (index, destination) in webmailDestinations.filter(\.isEnabled).enumerated() {
          guard let (browser, target) = resolveBrowser(for: destination), let options = target.browserOptions else { continue }
          let label = Self.webmailLabel(provider: destination.provider, browser: browser, target: target)
          applications.append(RoutedApplication(id: destination.id, displayName: label,
            bundleIdentifier: browser.bundleIdentifier, capabilities: [.mail(isAvailable: true)],
            applicationURL: browser.applicationURL))
          targets.append(RouteTarget(id: destination.id, applicationID: destination.id, label: label,
            isEnabled: true, sortOrder: order + index, origin: target.origin, availability: .available,
            capability: .webmail(destination, browserOptions: options)))
        }
      }
      return RoutingTargetSnapshot(applications: applications, targets: targets)
    }
  }

  public func discoveredChromiumProfile(for target: RouteTarget) -> RouteTarget? {
    lock.withLock { config.targets.first { $0.authorizesChromiumProfile(of: target) } }
  }

  public func webmailBrowser(for target: RouteTarget) -> (RoutedApplication, RouteTarget)? {
    lock.withLock {
      guard allowsWebmail, case .webmail(let destination, let options) = target.capability,
        destination.isEnabled, webmailDestinations.contains(destination),
        let (browser, browserTarget) = resolveBrowser(for: destination),
        options == browserTarget.browserOptions, browserTarget.origin == target.origin
      else { return nil }
      return (browser, browserTarget)
    }
  }

  private func resolveBrowser(for destination: WebmailDestination) -> (RoutedApplication, RouteTarget)? {
    guard let target = config.targets.first(where: { $0.id == destination.browserTargetID }),
      target.routeKind == .web, target.isEnabled, target.availability == .available,
      let browser = config.applications.first(where: {
        $0.id == target.applicationID && $0.isAvailable(for: .web) && $0.applicationURL.path != "/"
      })
    else { return nil }
    return (browser, target)
  }

  private static func webmailLabel(provider: WebmailProvider, browser: RoutedApplication, target: RouteTarget) -> String {
    let name = target.label == browser.displayName ? target.label : "\(browser.displayName) · \(target.label)"
    return "\(provider.name) · \(name)"
  }
}

@MainActor
public protocol ChooserPresenting: AnyObject {
  func captureChooserAnchor() -> ChooserAnchor?
  func present(request: RoutingRequest, applications: [RoutedApplication], targets: [RouteTarget], error: LaunchFailure?,
    onSelection: @escaping (RouteTarget.ID) -> Void, onCancel: @escaping () -> Void)
  func dismiss()
  func expectRoutedApplicationActivation(at applicationURL: URL)
}

public protocol RouteLaunching: Sendable {
  func launch(url: URL, application: RoutedApplication, target: RouteTarget,
    discoveredChromiumProfile: RouteTarget?) async throws
}

@MainActor
public final class RoutingCoordinator {
  public private(set) var currentRequest: RoutingRequest?
  public private(set) var currentError: LaunchFailure?
  private let targetProvider: any TargetProviding
  private let chooser: any ChooserPresenting
  private let launcher: any RouteLaunching
  private let policyForKind: (RouteKind) -> RoutingPolicy
  private let fileRouting: (RoutingRequest) -> (RoutingTargetSnapshot, RoutingPolicy)
  private let acceptsFile: (URL) -> Bool
  private var queue: [RoutingRequest] = []
  private var currentDecision: RoutingDecision?
  private var launchingRequestID: UUID?
  private var presentationID: UUID?
  private var pendingAutomaticLaunchRequestID: UUID?
  private var contextualChooserSettingsOpen = false
  private var explicitLaunchIsActive = false
  private var excludedCurrentRuleIDs: Set<RoutingRule.ID> = []
  private var activeLaunchFailure: LaunchFailure?
  public var onWorkStateChange: (@MainActor (Bool) -> Void)?
  private var lastReportedActiveWork = false

  public var hasActiveWork: Bool {
    currentRequest != nil || !queue.isEmpty || launchingRequestID != nil || explicitLaunchIsActive
  }

  private func notifyWorkStateIfChanged() {
    let active = hasActiveWork
    guard active != lastReportedActiveWork else { return }
    lastReportedActiveWork = active
    onWorkStateChange?(active)
  }

  public init(targetProvider: any TargetProviding, chooser: any ChooserPresenting, launcher: any RouteLaunching,
    policyForKind: @escaping (RouteKind) -> RoutingPolicy = { _ in RoutingPolicy() },
    fileRouting: @escaping (RoutingRequest) -> (RoutingTargetSnapshot, RoutingPolicy) = { _ in
      (.init(applications: [], targets: []), RoutingPolicy())
    }, acceptsFile: @escaping (URL) -> Bool = { _ in true }) {
    self.targetProvider = targetProvider
    self.chooser = chooser
    self.launcher = launcher
    self.policyForKind = policyForKind
    self.fileRouting = fileRouting
    self.acceptsFile = acceptsFile
  }

  public func enqueue(_ url: URL, context: RoutingContext = RoutingContext()) {
    guard let invocation = try? RouteInvocation(url: url) else { return }
    enqueue(invocation, context: context)
  }

  public func enqueue(_ invocation: RouteInvocation, context: RoutingContext = RoutingContext()) {
    admit(makeRequest(invocation, context: context))
  }

  public func preview(_ url: URL) {
    guard currentRequest == nil, let validated = try? URLValidator.validate(url) else { return }
    var request = RoutingRequest(kind: validated.kind, url: validated.url, isPreview: true)
    request.chooserAnchor = chooser.captureChooserAnchor()
    let snapshot = targetProvider.availableSnapshot(for: validated.kind)
    chooser.present(
      request: request,
      applications: snapshot.applications,
      targets: snapshot.targets,
      error: nil,
      onSelection: { [weak self] _ in self?.chooser.dismiss() },
      onCancel: { [weak self] in self?.chooser.dismiss() }
    )
  }

  private func makeRequest(_ invocation: RouteInvocation, context: RoutingContext) -> RoutingRequest {
    var request = RoutingRequest(kind: invocation.route.kind, url: invocation.route.url, context: context, intent: invocation.intent)
    request.chooserAnchor = chooser.captureChooserAnchor()
    return request
  }

  private func admit(_ request: RoutingRequest) {
    guard request.kind != .file || acceptsFile(request.url) else { return }
    queue.append(request)
    advanceToNextRequest()
    notifyWorkStateIfChanged()
  }

  private func advanceToNextRequest() {
    guard currentRequest == nil, !explicitLaunchIsActive, !queue.isEmpty else { return }
    currentRequest = queue.removeFirst()
    excludedCurrentRuleIDs = []
    let decision = evaluate(currentRequest!)
    currentDecision = decision
    if currentRequest?.kind == .file, RoutedFile(url: currentRequest!.url) == nil {
      presentFailure(.fileUnavailable)
    } else if case .open(let id) = decision.outcome {
      let requestID = decision.request.id
      pendingAutomaticLaunchRequestID = requestID
      Task { @MainActor [weak self] in
        // Once this request is shown in the chooser, only an explicit choice can send it.
        guard let self, self.currentRequest?.id == requestID, self.presentationID == nil else { return }
        self.pendingAutomaticLaunchRequestID = nil
        await self.select(id, automatically: true)
      }
    } else {
      present(decision, error: decisionFailure(decision))
    }
  }

  public func selected(targetID: RouteTarget.ID) async {
    await select(targetID, automatically: false)
  }

  private func select(_ id: RouteTarget.ID, automatically: Bool) async {
    guard !contextualChooserSettingsOpen, launchingRequestID == nil, let request = currentRequest, let previous = currentDecision,
      let previousTarget = previous.snapshot.targets.first(where: { $0.id == id }),
      let previousApp = previous.snapshot.applications.first(where: { $0.id == previousTarget.applicationID })
    else { return }
    if request.kind == .file, RoutedFile(url: request.url) == nil { presentFailure(.fileUnavailable); return }
    let latest = evaluate(request)
    guard (!automatically || latest.outcome == .open(id)),
      let target = latest.snapshot.targets.first(where: { $0.id == id }),
      Self.launchIdentityMatches(target, previousTarget),
      let application = latest.snapshot.applications.first(where: { $0.id == target.applicationID }),
      Self.launchIdentityMatches(application, previousApp)
    else {
      currentDecision = latest
      present(latest, error: LaunchFailure(message: "The destination changed. Choose where to open this request."))
      return
    }
    currentDecision = latest
    let receiver: (RoutedApplication, RouteTarget)
    if case .webmail = target.capability {
      guard let browser = targetProvider.webmailBrowser(for: target) else {
        presentFailure(LaunchFailure(message: "The browser for this webmail destination is unavailable.")); return
      }
      receiver = browser
    } else { receiver = (application, target) }
    let delivery: URL
    do {
      guard let url = try latest.deliveryURL(for: id) else { return }
      delivery = url
    } catch let error as WebmailComposeError {
      presentFailure(LaunchFailure(message: error.userMessage)); return
    } catch {
      presentFailure(Self.failure(for: request.kind)); return
    }
    launchingRequestID = request.id
    activeLaunchFailure = nil
    notifyWorkStateIfChanged()
    defer { notifyWorkStateIfChanged() }
    do {
      let profile = receiver.0.browserFamily == .chromium
        ? targetProvider.discoveredChromiumProfile(for: receiver.1) : nil
      try await launcher.launch(url: delivery, application: receiver.0,
        target: receiver.1, discoveredChromiumProfile: profile)
      guard currentRequest?.id == request.id else { return }
      chooser.expectRoutedApplicationActivation(at: receiver.0.applicationURL)
      finishCurrentRequest()
    } catch {
      guard currentRequest?.id == request.id else { return }
      launchingRequestID = nil
      let failure = Self.failure(error, for: request.kind)
      activeLaunchFailure = failure
      presentFailure(failure)
    }
  }

  public func cancelCurrent() {
    guard currentRequest != nil, launchingRequestID == nil else { return }
    finishCurrentRequest()
  }

  private func finishCurrentRequest() {
    chooser.dismiss()
    currentRequest = nil
    currentDecision = nil
    currentError = nil
    launchingRequestID = nil
    presentationID = nil
    pendingAutomaticLaunchRequestID = nil
    excludedCurrentRuleIDs = []
    activeLaunchFailure = nil
    advanceToNextRequest()
    notifyWorkStateIfChanged()
  }

  public func setContextualChooserSettingsOpen(_ isOpen: Bool) { contextualChooserSettingsOpen = isOpen }

  public func excludeNewChooserRule(_ ruleID: RoutingRule.ID, for requestID: UUID) {
    if currentRequest?.id == requestID { excludedCurrentRuleIDs.insert(ruleID) }
  }

  public func refreshCurrentPresentation() {
    guard let request = currentRequest, launchingRequestID == nil,
      pendingAutomaticLaunchRequestID != request.id
    else { return }
    let decision = evaluate(request)
    currentDecision = decision
    let missingFileFailure =
      request.kind == .file && RoutedFile(url: request.url) == nil
      ? LaunchFailure.fileUnavailable
      : nil
    present(decision, error: missingFileFailure ?? activeLaunchFailure ?? decisionFailure(decision))
  }

  public func launchFailed(_ failure: LaunchFailure) {
    activeLaunchFailure = failure
    presentFailure(failure)
  }

  private func evaluate(_ request: RoutingRequest) -> RoutingDecision {
    let (snapshot, configured): (RoutingTargetSnapshot, RoutingPolicy) = request.kind == .file
      ? fileRouting(request) : (targetProvider.availableSnapshot(for: request.kind), policyForKind(request.kind))
    var policy = configured
    policy.rules.removeAll { excludedCurrentRuleIDs.contains($0.id) }
    return RoutingPolicyEvaluator.decide(request, policy: policy, available: snapshot)
  }

  private func presentFailure(_ failure: LaunchFailure) {
    guard let request = currentRequest else { return }
    let decision = evaluate(request)
    currentDecision = decision
    present(decision, error: failure)
  }

  private func present(_ decision: RoutingDecision, error: LaunchFailure?) {
    currentError = error
    guard !contextualChooserSettingsOpen else { return }
    pendingAutomaticLaunchRequestID = nil
    let presentationID = UUID()
    self.presentationID = presentationID
    var request = decision.request.explaining(decision.trace)
    request.chooserAnchor = currentRequest?.chooserAnchor
    chooser.present(request: request, applications: decision.snapshot.applications, targets: decision.snapshot.targets,
      error: error, onSelection: { [weak self] id in
        Task { @MainActor in
          guard let self, self.presentationID == presentationID else { return }
          await self.selected(targetID: id)
        }
      }, onCancel: { [weak self] in
        guard let self, self.presentationID == presentationID else { return }
        self.cancelCurrent()
      })
  }

  private func decisionFailure(_ decision: RoutingDecision) -> LaunchFailure? {
    switch decision.explanation {
    case .targetUnavailable: LaunchFailure(message: "The configured app is unavailable. Choose another app or cancel.")
    case .webmailCannotCompose(let error): LaunchFailure(message: error.userMessage)
    case .configuredAction, .noEligibleTargets, .userRequestedChooser: nil
    }
  }

  public func shortcutDestinations(for kind: RouteKind) -> RoutingTargetSnapshot {
    guard kind == .web || kind == .mail else { return .init(applications: [], targets: []) }
    return targetProvider.availableSnapshot(for: kind)
  }

  public func openShortcutURL(_ url: URL, in targetID: RouteTarget.ID, kind: RouteKind) async throws {
    guard kind == .web || kind == .mail, let route = try? URLValidator.validate(url), route.kind == kind
    else { throw LaunchFailure(message: "Enter a valid URL for this Shortcut action.") }
    guard currentRequest == nil, !explicitLaunchIsActive else {
      throw LaunchFailure(message: "Finish the open request in PickVia, then try again.")
    }
    let request = RoutingRequest(kind: kind, url: route.url)
    let decision = RoutingPolicyEvaluator.decide(request, policy: .init(usualAction: .open(targetID)),
      available: shortcutDestinations(for: kind))
    guard decision.outcome == .open(targetID),
      let target = decision.snapshot.targets.first(where: { $0.id == targetID }),
      let app = decision.snapshot.applications.first(where: { $0.id == target.applicationID }),
      let delivery = try decision.deliveryURL(for: targetID)
    else { throw decisionFailure(decision) ?? LaunchFailure(message: "The selected destination is unavailable.") }
    let receiver: (RoutedApplication, RouteTarget)
    if case .webmail = target.capability {
      guard let browser = targetProvider.webmailBrowser(for: target) else {
        throw LaunchFailure(message: "The browser for this webmail destination is unavailable.")
      }
      receiver = browser
    } else { receiver = (app, target) }
    explicitLaunchIsActive = true
    notifyWorkStateIfChanged()
    defer {
      explicitLaunchIsActive = false
      advanceToNextRequest()
      notifyWorkStateIfChanged()
    }
    try Task.checkCancellation()
    do {
      let profile = receiver.0.browserFamily == .chromium ? targetProvider.discoveredChromiumProfile(for: receiver.1) : nil
      try await launcher.launch(url: delivery, application: receiver.0, target: receiver.1, discoveredChromiumProfile: profile)
    } catch { throw Self.failure(error, for: kind) }
  }

  private static func failure(for kind: RouteKind) -> LaunchFailure {
    LaunchFailure(message: kind == .mail ? "Could not open the selected mail app." : "Could not open the link in the selected app.")
  }

  private static func launchIdentityMatches(_ lhs: RouteTarget, _ rhs: RouteTarget) -> Bool {
    lhs.id == rhs.id
      && lhs.applicationID == rhs.applicationID
      && lhs.isEnabled == rhs.isEnabled
      && lhs.availability == rhs.availability
      && lhs.capability == rhs.capability
  }

  private static func launchIdentityMatches(_ lhs: RoutedApplication, _ rhs: RoutedApplication) -> Bool {
    lhs.id == rhs.id
      && lhs.bundleIdentifier == rhs.bundleIdentifier
      && lhs.applicationURL == rhs.applicationURL
      && lhs.browserExecutableURL == rhs.browserExecutableURL
      && lhs.capabilities == rhs.capabilities
  }

  private static func failure(_ error: any Error, for kind: RouteKind) -> LaunchFailure {
    switch error {
    case let failure as LaunchFailure: failure
    case let failure as FileRouteError: .fileFailure(failure)
    case let failure as DuckDuckGoRoutingError: LaunchFailure(message: failure.userMessage)
    case let failure as BrowserProfileError: LaunchFailure(message: failure.userMessage)
    case let failure as ChromiumProfileReceiverError: LaunchFailure(message: failure.userMessage)
    case let failure as SafariProfileError: LaunchFailure(message: failure.userMessage)
    default: Self.failure(for: kind)
    }
  }
}
