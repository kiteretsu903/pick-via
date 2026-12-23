import AppKit
import Carbon.HIToolbox
import PickViaCore

@MainActor
public protocol ClipboardWriting: AnyObject {
  func write(_ string: String)
}

@MainActor
public final class SystemClipboardWriter: ClipboardWriting {
  private let pasteboard: NSPasteboard

  public convenience init() { self.init(pasteboard: .general) }

  init(pasteboard: NSPasteboard) {
    self.pasteboard = pasteboard
  }

  public func write(_ string: String) {
    pasteboard.clearContents()
    pasteboard.setString(string, forType: .string)
  }
}

@MainActor
public final class ChooserPanelController: NSObject, ChooserPresenting, NSWindowDelegate {
  private let clipboard: any ClipboardWriting
  private let openSettings: @MainActor (RouteKind) -> Void
  private let showsURLProvider: @MainActor () -> Bool
  private let densityProvider: @MainActor () -> ChooserDensity
  private let assignedKeysProvider: @MainActor (RouteKind) -> [RouteTarget.ID: String]
  private let targetStylesProvider: @MainActor () -> [RouteTarget.ID: PickerTargetStyle]
  private let usesLiquidGlassProvider: @MainActor () -> Bool
  private let reduceMotionProvider: @MainActor () -> Bool
  private let onPresentationChange: @MainActor (Bool) -> Void
  private let pointerLocationProvider: @MainActor () -> NSPoint
  private let orderPanelFront: @MainActor (NSPanel) -> Void
  private let makePanelKey: @MainActor (NSPanel) -> Void
  private let isInternalApplication: @MainActor (NSRunningApplication) -> Bool

  private(set) var usesLiquidGlassForCurrentPresentation = true
  private(set) var showsURLForCurrentPresentation = true
  private(set) var densityForCurrentPresentation: ChooserDensity = .compact
  private var panel: ChooserPanel?
  private var contentView: ChooserContentView?
  private var pointerAnchor: ChooserAnchor?
  private var maximumContentHeightForCurrentPresentation: CGFloat?
  private var visibleFrameForCurrentPresentation: CGRect?
  private var displayIDForCurrentPresentation: UInt32?
  nonisolated(unsafe) private var keyMonitor: Any?
  nonisolated(unsafe) private var outsideClickMonitor: Any?
  private var presentation: ChooserPresentation?
  private var onSelection: ((RouteTarget.ID) -> Void)?
  private var onCancel: (() -> Void)?
  private var isDismissing = false
  private var isSuspendedForSettings = false
  private var showsDetails = false
  private var highlightedControl: ChooserControl?
  private var presentationTimestamp: TimeInterval = 0
  private var isObservingWorkspace = false
  private var expectedReceiverActivations: [String: ContinuousClock.Instant] = [:]
  private var hasReportedPresentation = false
  private var isPresentationEndReportScheduled = false

  var hasActivePresentation: Bool { presentation != nil }
  var isKeyboardMonitorInstalled: Bool { keyMonitor != nil }
  var pointerAnchorForCurrentPresentation: NSPoint? { pointerAnchor?.point }
  var isPanelPreparedForTesting: Bool { panel != nil && contentView != nil }
  var isObservingWorkspaceForTesting: Bool { isObservingWorkspace }
  var isPanelVisibleForTesting: Bool { panel?.isVisible == true }
  var panelIdentifierForTesting: ObjectIdentifier? { panel.map(ObjectIdentifier.init) }
  var currentRequestURLForTesting: URL? { presentation?.request.url }
  var panelContentSizeForTesting: NSSize {
    panel.map { $0.contentRect(forFrameRect: $0.frame).size } ?? .zero
  }
  var panelFrameForTesting: NSRect { panel?.frame ?? .zero }
  var listScrollHeightForTesting: CGFloat { contentView?.listScrollHeightForTesting ?? 0 }
  #if PICKVIA_E2E_AUTOMATION
    package typealias E2EPickerState = (window: NSWindow, presentation: ChooserPresentation, styles: [RouteTarget.ID: PickerTargetStyle])
    package var activePickerForFixture: E2EPickerState? {
      guard let presentation, let panel, panel.isVisible, keyMonitor != nil, !showsDetails else { return nil }
      return (panel, presentation, targetStylesProvider())
    }
    package var requestIDForFixture: UUID? { presentation?.request.id }
  #endif

  public init(
    showsURLProvider: @escaping @MainActor () -> Bool = { true },
    densityProvider: @escaping @MainActor () -> ChooserDensity = { .compact },
    assignedKeysProvider: @escaping @MainActor (RouteKind) -> [RouteTarget.ID: String] = { _ in [:] },
    targetStylesProvider: @escaping @MainActor () -> [RouteTarget.ID: PickerTargetStyle] = { [:] },
    usesLiquidGlassProvider: @escaping @MainActor () -> Bool = { true },
    reduceMotionProvider: @escaping @MainActor () -> Bool = { false },
    clipboard: any ClipboardWriting = SystemClipboardWriter(),
    openSettings: @escaping @MainActor (RouteKind) -> Void = { _ in },
    onPresentationChange: @escaping @MainActor (Bool) -> Void = { _ in },
    pointerLocationProvider: @escaping @MainActor () -> NSPoint = { NSEvent.mouseLocation },
    orderPanelFront: @escaping @MainActor (NSPanel) -> Void = { $0.orderFrontRegardless() },
    makePanelKey: @escaping @MainActor (NSPanel) -> Void = { $0.makeKey() },
    isInternalApplication: @escaping @MainActor (NSRunningApplication) -> Bool = { _ in false }
  ) {
    self.clipboard = clipboard
    self.openSettings = openSettings
    self.showsURLProvider = showsURLProvider
    self.densityProvider = densityProvider
    self.assignedKeysProvider = assignedKeysProvider
    self.targetStylesProvider = targetStylesProvider
    self.usesLiquidGlassProvider = usesLiquidGlassProvider
    self.reduceMotionProvider = reduceMotionProvider
    self.onPresentationChange = onPresentationChange
    self.pointerLocationProvider = pointerLocationProvider
    self.orderPanelFront = orderPanelFront
    self.makePanelKey = makePanelKey
    self.isInternalApplication = isInternalApplication
    super.init()
  }

  deinit {
    if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
    NSWorkspace.shared.notificationCenter.removeObserver(self)
  }

  func refreshAppearance() {
    let preference = usesLiquidGlassProvider()
    guard usesLiquidGlassForCurrentPresentation != preference else { return }
    usesLiquidGlassForCurrentPresentation = preference
    guard let presentation else { return }
    // Restyle the existing presentation without activating, moving or rerouting it.
    render(presentation: presentation, maximumContentHeight: maximumContentHeightForCurrentPresentation)
  }

  public func captureChooserAnchor() -> ChooserAnchor? {
    let point = pointerLocationProvider()
    let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
    return ChooserAnchor(point: point, displayID: screen?.chooserDisplayID, displayOrigin: screen?.frame.origin ?? .zero)
  }

  public func present(
    request: RoutingRequest, applications: [RoutedApplication], targets: [RouteTarget], error: LaunchFailure?,
    onSelection: @escaping (RouteTarget.ID) -> Void, onCancel: @escaping () -> Void
  ) {
    let isNewRequest = presentation?.request.id != request.id
    let selectedTarget: RouteTarget.ID? = !isNewRequest ? presentation?.selectedIndex.flatMap { index in
      presentation?.rows.indices.contains(index) == true ? presentation?.rows[index].targetID : nil
    } : nil
    if isNewRequest {
      showsDetails = false
      highlightedControl = nil
      pointerAnchor = request.chooserAnchor ?? captureChooserAnchor()
      densityForCurrentPresentation = densityProvider()
    }
    usesLiquidGlassForCurrentPresentation = usesLiquidGlassProvider()
    showsURLForCurrentPresentation = showsURLProvider()
    let presentation = ChooserPresentation.make(request: request, applications: applications, targets: targets,
      error: error, preservingSelection: selectedTarget, assignedKeys: assignedKeysProvider(request.kind))
    self.presentation = presentation
    self.onSelection = onSelection
    self.onCancel = onCancel
    isSuspendedForSettings = false
    let screens = NSScreen.screens
    let placement = ChooserPanelLayout.placement(
      anchor: pointerAnchor,
      screens: screens.map { .init(displayID: $0.chooserDisplayID, frame: $0.frame) }
    )
    let placementScreen: NSScreen?
    switch placement {
    case .pointerAnchored(let index, _): placementScreen = screens[index]
    case .centered: placementScreen = NSScreen.main
    }
    let visibleFrame = placementScreen?.visibleFrame
    let displayID = placementScreen?.chooserDisplayID
    let needsPlacement = isNewRequest || displayID != displayIDForCurrentPresentation
      || visibleFrame != visibleFrameForCurrentPresentation
    let retainedOrigin = needsPlacement ? nil : panel?.frame.origin
    visibleFrameForCurrentPresentation = visibleFrame
    displayIDForCurrentPresentation = displayID
    let maximumHeight: CGFloat?
    if let retainedOrigin, let visibleFrame {
      let remainingHeight = max(
        1,
        visibleFrame.maxY - ChooserPanelLayout.screenMargin - retainedOrigin.y
      )
      maximumHeight =
        maximumContentHeightForCurrentPresentation.map {
          min($0, remainingHeight)
        } ?? remainingHeight
    } else {
      maximumHeight = visibleFrame.map { ChooserPanelLayout.maximumPanelHeight(in: $0) }
    }
    maximumContentHeightForCurrentPresentation = maximumHeight
    render(presentation: presentation, maximumContentHeight: maximumHeight)
    if let retainedOrigin {
      panel?.setFrameOrigin(retainedOrigin)
    }
    installKeyMonitor()

    guard let panel else { return }
    if needsPlacement, let visibleFrame {
      switch placement {
      case .pointerAnchored(_, let point):
        panel.setFrameOrigin(
          ChooserPanelLayout.origin(
            pointer: point,
            panelSize: panel.frame.size,
            visibleFrame: visibleFrame
          )
        )
      case .centered:
        panel.setFrameOrigin(
          ChooserPanelLayout.centeredOrigin(
            panelSize: panel.frame.size,
            visibleFrame: visibleFrame
          )
        )
      }
    }
    orderPanelFront(panel)
    makeChooserPanelKey(panel)
    if !hasReportedPresentation {
      hasReportedPresentation = true
      onPresentationChange(true)
    }
  }

  public func dismiss() {
    guard !isDismissing else { return }
    isDismissing = true
    removeKeyMonitor()
    panel?.orderOut(nil)
    onSelection = nil
    onCancel = nil
    presentation = nil
    showsDetails = false
    highlightedControl = nil
    pointerAnchor = nil
    maximumContentHeightForCurrentPresentation = nil
    visibleFrameForCurrentPresentation = nil
    displayIDForCurrentPresentation = nil
    isSuspendedForSettings = false
    isDismissing = false
    schedulePresentationEndReport()
  }

  public func windowWillClose(_ notification: Notification) { cancelAndDismiss() }

  public func expectRoutedApplicationActivation(at applicationURL: URL) {
    let path = Self.canonicalPath(applicationURL)
    if NSWorkspace.shared.frontmostApplication?.bundleURL.map(Self.canonicalPath) == path { return }
    expectedReceiverActivations = expectedReceiverActivations.filter { $0.value > .now }
    expectedReceiverActivations[path] = .now + .seconds(15)
  }

  package func showSettings(for kind: RouteKind) {
    guard presentation?.request.isPreview != true else { return }
    isSuspendedForSettings = true
    removeKeyMonitor()
    panel?.orderOut(nil)
    openSettings(kind)
  }

  private var reducesMotion: Bool {
    reduceMotionProvider() || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  }

  private func render(presentation: ChooserPresentation, maximumContentHeight: CGFloat?) {
    let requestID = presentation.request.id
    let callbacks = ChooserContentView.Callbacks(
      onSelection: { [weak self] target in self?.select(target, for: requestID) },
      onCopyURL: { [weak self] in self?.copyCurrentURL(for: requestID) },
      onOpenSettings: { [weak self] kind in
        guard self?.presentation?.request.id == requestID else { return }
        self?.showSettings(for: kind)
      },
      onCancel: { [weak self] in self?.cancelAndDismiss(requestID: requestID) },
      onToggleDetails: { [weak self] in self?.toggleDetails(requestID: requestID) }
    )
    let isGlass = LiquidGlassAppearance.isActive(preference: usesLiquidGlassForCurrentPresentation)
    if let contentView {
      contentView.update(
        presentation: presentation,
        showsURL: showsURLForCurrentPresentation,
        density: densityForCurrentPresentation,
        maximumContentHeight: maximumContentHeight,
        styles: targetStylesProvider(),
        showsDetails: showsDetails,
        usesLiquidGlass: isGlass,
        highlightedControl: highlightedControl,
        callbacks: callbacks
      )
    } else {
      let contentWidth = densityForCurrentPresentation.localizedContentWidth
      let view = ChooserContentView(
        presentation: presentation,
        showsURL: showsURLForCurrentPresentation,
        density: densityForCurrentPresentation,
        maximumContentHeight: maximumContentHeight,
        styles: targetStylesProvider(),
        showsDetails: showsDetails,
        usesLiquidGlass: isGlass,
        highlightedControl: highlightedControl,
        callbacks: callbacks
      )
      self.contentView = view
      let panel = ChooserPanel(
        contentRect: NSRect(
          x: 0,
          y: 0,
          width: contentWidth,
          height: 300
        ),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
      )
      panel.delegate = self
      panel.contentView = view
      panel.initialFirstResponder = nil
      panel.autorecalculatesKeyViewLoop = false
      panel.isReleasedWhenClosed = false
      panel.isFloatingPanel = true
      panel.level = .floating
      panel.collectionBehavior = [.transient, .moveToActiveSpace]
      panel.backgroundColor = .clear
      panel.isOpaque = false
      panel.hasShadow = true
      self.panel = panel
    }

    guard let contentView, let panel else { return }
    panel.animationBehavior = reducesMotion ? .none : .default
    let contentWidth = densityForCurrentPresentation.localizedContentWidth
    let fittedHeight = contentView.requiredHeight(forWidth: contentWidth, maximumHeight: maximumContentHeight)
    let finalHeight = maximumContentHeight.map { min($0, fittedHeight) } ?? fittedHeight
    panel.setContentSize(
      NSSize(
        width: contentWidth,
        height: max(1, finalHeight)
      )
    )
    contentView.layoutContent()
    panel.invalidateShadow()
  }

  private func installKeyMonitor() {
    removeKeyMonitor()
    let mouseButtons: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    presentationTimestamp = ProcessInfo.processInfo.systemUptime
    if !isObservingWorkspace {
      isObservingWorkspace = true
      NSWorkspace.shared.notificationCenter.addObserver(self,
        selector: #selector(frontmostApplicationDidChange(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, mouseButtons]) { [weak self] event in
      guard let self else { return event }
      if event.type != .keyDown {
        handleOutsideClick(at: NSEvent.mouseLocation, timestamp: event.timestamp)
        return event
      }
      guard event.window == nil || event.window === panel else { return event }
      return handle(event) ? nil : event
    }
    outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseButtons) { [weak self] event in
      self?.handleOutsideClick(at: NSEvent.mouseLocation, timestamp: event.timestamp)
    }
  }

  private func removeKeyMonitor() {
    if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
    keyMonitor = nil
    outsideClickMonitor = nil
    if isObservingWorkspace {
      NSWorkspace.shared.notificationCenter.removeObserver(
        self,
        name: NSWorkspace.didActivateApplicationNotification,
        object: nil
      )
      isObservingWorkspace = false
    }
  }

  private func handle(_ event: NSEvent) -> Bool {
    guard let presentation else { return false }
    let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
    if event.keyCode == 48, modifiers.isEmpty || modifiers == .shift {
      moveTab(backward: modifiers == .shift)
      return true
    }
    if modifiers == .command, event.characters?.lowercased() == "i" {
      if !event.isARepeat { toggleDetails() }
      return true
    }
    if modifiers == .command, !event.modifierFlags.contains(.function),
      event.characters?.lowercased() == "c", !showsDetails, presentation.showsCopyAction, let panel,
      event.window === panel || (event.window == nil && NSApp.keyWindow === panel) {
      if !event.isARepeat { copyCurrentURL() }
      return true
    }
    guard let key = Self.navigationKey(keyCode: event.keyCode, modifiers: event.modifierFlags)
      ?? Self.shortcutKey(character: event.charactersIgnoringModifiers?.first,
        modifiers: event.modifierFlags, keyCode: event.keyCode) else { return false }
    if key == .escape && event.isARepeat { return true }
    if key == .returnKey, let highlightedControl {
      if !event.isARepeat { activate(highlightedControl) }
      return true
    }
    if showsDetails {
      if key == .escape { toggleDetails(); return true }
      return false
    }
    switch key {
    case .up, .down:
      highlightedControl = nil
      self.presentation?.moveSelection(key == .up ? .up : .down)
      renderCurrentPresentation()
    default:
      guard let action = self.presentation?.handle(key) else { return false }
      if event.isARepeat, case .select = action { return true }
      switch action {
      case .select(let target): select(target, for: presentation.request.id)
      case .cancel: cancelAndDismiss()
      case .none: break
      }
    }
    return true
  }

  private func moveTab(backward: Bool) {
    guard let current = presentation else { return }
    let rowCount = showsDetails ? 0 : current.rows.count
    let controls = current.controls(showingDetails: showsDetails)
    let count = rowCount + controls.count
    let index = highlightedControl.flatMap { controls.firstIndex(of: $0) }.map { rowCount + $0 }
      ?? (showsDetails ? nil : current.selectedIndex)
    let next = index.map { ($0 + (backward ? -1 : 1) + count) % count }
      ?? (backward ? (rowCount > 0 ? rowCount : count) - 1 : 0)
    highlightedControl = next < rowCount ? nil : controls[next - rowCount]
    presentation?.highlightRow(at: next < rowCount ? next : nil)
    renderCurrentPresentation()
  }

  private func activate(_ control: ChooserControl) {
    switch control {
    case .details: toggleDetails()
    case .copy: copyCurrentURL()
    case .settings: if let kind = presentation?.kind { showSettings(for: kind) }
    case .cancel: cancelAndDismiss()
    }
  }

  private func select(_ target: RouteTarget.ID, for requestID: UUID) {
    guard presentation?.request.id == requestID, !isSuspendedForSettings else { return }
    onSelection?(target)
  }

  func copyCurrentURL() {
    guard let requestID = presentation?.request.id else { return }
    copyCurrentURL(for: requestID)
  }

  private func copyCurrentURL(for requestID: UUID) {
    guard let presentation, presentation.request.id == requestID, !showsDetails,
      presentation.kind == .web, presentation.showsCopyAction else { return }
    clipboard.write(presentation.request.url.absoluteString)
  }

  private func toggleDetails(requestID: UUID? = nil) {
    guard let presentation, requestID == nil || presentation.request.id == requestID,
      presentation.allowsDetails, let panel else { return }
    let origin = panel.frame.origin
    showsDetails.toggle()
    highlightedControl = highlightedControl == .details ? .details : nil
    renderCurrentPresentation()
    panel.setFrameOrigin(visibleFrameForCurrentPresentation.map {
      ChooserPanelLayout.clampedOrigin(origin, panelSize: panel.frame.size, visibleFrame: $0)
    } ?? origin)
  }

  private func renderCurrentPresentation() {
    guard let presentation else { return }
    render(presentation: presentation, maximumContentHeight: maximumContentHeightForCurrentPresentation)
  }

  private func cancelAndDismiss(requestID: UUID? = nil) {
    guard !isDismissing, presentation != nil,
      requestID == nil || presentation?.request.id == requestID else { return }
    let callback = onCancel
    dismiss()
    callback?()
  }

  private func handleOutsideClick(at point: NSPoint, timestamp: TimeInterval) {
    guard timestamp >= presentationTimestamp, let panel, panel.isVisible, !panel.frame.contains(point),
      !isSuspendedForSettings else { return }
    cancelAndDismiss()
  }

  @objc private func frontmostApplicationDidChange(_ notification: Notification) {
    guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
      application != NSRunningApplication.current else { return }
    if isInternalApplication(application) {
      guard let panel, panel.isVisible, !isSuspendedForSettings else { return }
      makeChooserPanelKey(panel)
      return
    }
    let path = application.bundleURL.map(Self.canonicalPath)
    let isReceiver = path.flatMap { expectedReceiverActivations.removeValue(forKey: $0) }.map { $0 > .now } ?? false
    guard let panel, panel.isVisible, !isSuspendedForSettings else { return }
    if isReceiver { makeChooserPanelKey(panel) }
    else { cancelAndDismiss() }
  }

  private func makeChooserPanelKey(_ panel: ChooserPanel) {
    makePanelKey(panel)
    panel.makeFirstResponder(nil)
  }

  private static func canonicalPath(_ url: URL) -> String {
    url.resolvingSymlinksInPath().standardizedFileURL.path
  }

  private func schedulePresentationEndReport() {
    guard hasReportedPresentation, !isPresentationEndReportScheduled else { return }
    isPresentationEndReportScheduled = true
    Task { @MainActor [weak self] in
      guard let self else { return }
      isPresentationEndReportScheduled = false
      guard hasReportedPresentation, presentation == nil else { return }
      hasReportedPresentation = false
      onPresentationChange(false)
    }
  }

  private static let keypadDigitCodes = [
    UInt16(kVK_ANSI_Keypad0), UInt16(kVK_ANSI_Keypad1), UInt16(kVK_ANSI_Keypad2), UInt16(kVK_ANSI_Keypad3),
    UInt16(kVK_ANSI_Keypad4), UInt16(kVK_ANSI_Keypad5), UInt16(kVK_ANSI_Keypad6), UInt16(kVK_ANSI_Keypad7),
    UInt16(kVK_ANSI_Keypad8), UInt16(kVK_ANSI_Keypad9),
  ]

  static func shortcutKey(
    character: Character?, modifiers: NSEvent.ModifierFlags, keyCode: UInt16
  ) -> ChooserKey? {
    let disallowed: NSEvent.ModifierFlags = [.command, .option, .control]
    guard modifiers.intersection(disallowed).isEmpty else { return nil }
    if modifiers.contains(.numericPad) {
      return keypadDigitCodes.firstIndex(of: keyCode).map { .shortcut(.number($0)) }
    }
    return ChooserShortcut.parse(character).map(ChooserKey.shortcut)
  }

  static func navigationKey(
    keyCode: UInt16, modifiers: NSEvent.ModifierFlags
  ) -> ChooserKey? {
    let commandModifiers: NSEvent.ModifierFlags = [.command, .option, .control]
    guard modifiers.intersection(commandModifiers).isEmpty else { return nil }
    switch keyCode {
    case 126: return .up
    case 125: return .down
    case 48: return modifiers.contains(.shift) ? .up : .down
    case 36, 49, 76: return .returnKey
    case 53: return .escape
    default: return nil
    }
  }
}

private extension NSScreen {
  var chooserDisplayID: UInt32? { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 }
}

private final class ChooserPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  override func becomeKey() {
    super.becomeKey()
    // Chooser handles all keyboard navigation via its local event monitor and draws
    // its own Tab highlight; never leave AppKit focus on an internal control.
    makeFirstResponder(nil)
  }
}
