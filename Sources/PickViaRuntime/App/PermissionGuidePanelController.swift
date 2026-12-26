import AppKit
import PickViaCore

/// Manages the single non-activating floating NSPanel for the permission guide HUD.
@MainActor
public final class PermissionGuidePanelController: NSObject, PermissionGuidePresenting {
  private static let screenInset: CGFloat = 24
  private static let contentWidth: CGFloat = PermissionGuideContentView.cardWidth

  private let usesLiquidGlassProvider: @MainActor () -> Bool
  private let reducesMotionProvider: @MainActor () -> Bool
  private let screenVisibleFrameProvider: @MainActor () -> NSRect
  private let orderPanelFront: @MainActor (NSPanel) -> Void

  package var onVisibilityChange: ((Bool) -> Void)?
  private var panel: PermissionGuidePanel?
  private var cue: NSPanel?
  private var contentView: PermissionGuideContentView?
  private weak var activeCoordinator: PermissionGuideCoordinator?
  nonisolated(unsafe) private var accessibilityObserver: NSObjectProtocol?

  var isPanelVisibleForTesting: Bool { panel?.isVisible == true }
  var panelFrameForTesting: NSRect { panel?.frame ?? .zero }
  var panelLevelForTesting: NSWindow.Level? { panel?.level }
  var panelHidesOnDeactivateForTesting: Bool? { panel?.hidesOnDeactivate }
  var panelCollectionBehaviorForTesting: NSWindow.CollectionBehavior? { panel?.collectionBehavior }

  public init(
    usesLiquidGlassProvider: @escaping @MainActor () -> Bool = { true },
    reducesMotionProvider: @escaping @MainActor () -> Bool = { false },
    screenVisibleFrameProvider: @escaping @MainActor () -> NSRect = {
      NSApp.keyWindow?.screen?.visibleFrame
        ?? NSScreen.main?.visibleFrame
        ?? NSScreen.screens.first?.visibleFrame
        ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
    },
    orderPanelFront: @escaping @MainActor (NSPanel) -> Void = { $0.orderFrontRegardless() }
  ) {
    self.usesLiquidGlassProvider = usesLiquidGlassProvider
    self.reducesMotionProvider = reducesMotionProvider
    self.screenVisibleFrameProvider = screenVisibleFrameProvider
    self.orderPanelFront = orderPanelFront
    super.init()
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(applicationActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
    accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.refreshAppearance()
      }
    }
  }

  deinit {
    NSWorkspace.shared.notificationCenter.removeObserver(self)
    if let accessibilityObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver)
    }
  }

  public func show(coordinator: PermissionGuideCoordinator) {
    activeCoordinator = coordinator
    contentView?.resetSteps()
    let wasVisible = panel?.isVisible == true
    let frame = layoutGuide(coordinator: coordinator)
    guard let panel else { return }
    let animate = !wasVisible && panel.animationBehavior != .none
    panel.setFrame(animate ? frame.offsetBy(dx: 0, dy: -10) : frame, display: true)
    panel.alphaValue = animate ? 0 : 1
    orderPanelFront(panel)
    onVisibilityChange?(true)
    if animate {
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.22
        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
        panel.animator().alphaValue = 1
        panel.animator().setFrame(frame, display: true)
      }
    }
  }

  @objc private func applicationActivated(_ notification: Notification) {
    guard let coordinator = activeCoordinator, coordinator.session?.phase == .waiting else { return }
    update(coordinator: coordinator)
  }

  // Use only the frontmost Settings window bounds. No AX permission or screenshot is needed.
  private func settingsPlacement(for app: NSRunningApplication) -> (window: NSRect, screen: NSRect)? {
    guard let main = NSScreen.screens.first,
      let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]]
    else { return nil }
    let frames = windows.compactMap { info -> CGRect? in
      guard info[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
        info[kCGWindowLayer as String] as? Int == 0,
        let bounds = info[kCGWindowBounds as String] as? NSDictionary,
        var frame = CGRect(dictionaryRepresentation: bounds), !frame.isEmpty
      else { return nil }
      frame.origin.y = main.frame.maxY - frame.maxY
      return frame
    }
    guard let settings = frames.max(by: { $0.width * $0.height < $1.width * $1.height }),
      let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: settings.midX, y: settings.midY)) })
    else { return nil }
    return (settings, screen.visibleFrame)
  }

  private func layoutGuide(coordinator: PermissionGuideCoordinator) -> NSRect {
    let app = NSWorkspace.shared.frontmostApplication
    let inSettings = app?.bundleIdentifier == "com.apple.systempreferences"
    let placement = inSettings && coordinator.session?.phase == .waiting ? app.flatMap(settingsPlacement) : nil
    let visible = placement?.screen ?? resolvedVisibleFrame(for: panel, preferCurrentScreen: panel?.isVisible == true)
    let size = configurePanel(coordinator: coordinator, visibleFrame: visible, inSettings: inSettings)
    if let settings = placement?.window {
      let frame = Self.companionFrame(
        beside: settings, size: size, within: visible, rightToLeft: L10n.isRightToLeft(L10n.currentCode))
      showCue(between: settings, and: frame)
      return frame
    }
    removeCue()
    if let panel, panel.isVisible {
      return resizedFramePreservingTopEdge(oldFrame: panel.frame, fittedSize: size, within: visible)
    }
    return initialTopRightFrame(fittedSize: size, within: visible)
  }

  static func companionFrame(beside settings: NSRect, size: NSSize, within screen: NSRect, rightToLeft: Bool) -> NSRect {
    let gap: CGFloat = 36
    let right = screen.maxX - settings.maxX
    let left = settings.minX - screen.minX
    let width = min(screen.width, size.width)
    let fits = width + gap
    // On narrow displays overlap the sidebar rather than the permission switches.
    let useLeft = max(left, right) < width
      ? !rightToLeft
      : (rightToLeft ? left >= fits || left > right && right < fits : right < fits && left > right)
    let x = useLeft ? max(screen.minX, settings.minX - fits) : min(screen.maxX - width, settings.maxX + gap)
    let height = min(size.height, screen.height)
    let y = max(screen.minY, min(screen.maxY - height, settings.midY - height / 2))
    return NSRect(x: x, y: y, width: width, height: height)
  }

  public func update(coordinator: PermissionGuideCoordinator) {
    activeCoordinator = coordinator
    guard let panel, panel.isVisible else { return }
    let nextFrame = layoutGuide(coordinator: coordinator)
    let changed = panel.frame.size != nextFrame.size
    panel.setFrame(nextFrame, display: true, animate: changed && panel.animationBehavior != .none)
    panel.invalidateShadow()
    if changed && panel.animationBehavior != .none {
      let fade = CATransition()
      fade.type = .fade
      fade.duration = 0.2
      contentView?.layer?.add(fade, forKey: "permissionPhase")
    }
  }

  public func dismiss() {
    activeCoordinator = nil
    removeCue()
    contentView?.stopAnimations()
    if panel?.isVisible == true {
      panel?.orderOut(nil)
      onVisibilityChange?(false)
    }
  }

  public func refreshAppearance() {
    guard let coordinator = activeCoordinator, let panel, panel.isVisible else { return }
    update(coordinator: coordinator)
  }

  private func configurePanel(
    coordinator: PermissionGuideCoordinator,
    visibleFrame: NSRect,
    inSettings: Bool
  ) -> NSSize {
    let usesLiquidGlass = LiquidGlassAppearance.isActive(preference: usesLiquidGlassProvider())
    let reducesMotion =
      reducesMotionProvider() || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let availableCardHeight = max(240, visibleFrame.height - Self.screenInset * 2)
    let maxChecklistHeight = max(84, min(240, availableCardHeight - 280))

    let view: PermissionGuideContentView
    let panel: PermissionGuidePanel
    if let existingView = self.contentView, let existingPanel = self.panel {
      existingView.update(
        coordinator: coordinator,
        usesLiquidGlass: usesLiquidGlass,
        reducesMotion: reducesMotion,
        maxChecklistHeight: maxChecklistHeight,
        maxCardHeight: availableCardHeight
      )
      view = existingView
      panel = existingPanel
    } else {
      let createdView = PermissionGuideContentView(
        coordinator: coordinator,
        usesLiquidGlass: usesLiquidGlass,
        reducesMotion: reducesMotion,
        maxChecklistHeight: maxChecklistHeight,
        maxCardHeight: availableCardHeight
      )
      createdView.onSizeChange = { [weak self] in self?.refreshAppearance() }
      self.contentView = createdView

      let createdPanel = PermissionGuidePanel(
        contentRect: NSRect(x: 0, y: 0, width: Self.contentWidth, height: 320),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
      )
      createdPanel.contentView = createdView
      createdPanel.isReleasedWhenClosed = false
      createdPanel.isFloatingPanel = true
      createdPanel.hidesOnDeactivate = false
      createdPanel.isMovableByWindowBackground = true
      createdPanel.level = .floating
      createdPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      createdPanel.backgroundColor = .clear
      createdPanel.isOpaque = false
      createdPanel.hasShadow = true
      self.panel = createdPanel
      view = createdView
      panel = createdPanel
    }

    view.isSettingsFrontmost = inSettings
    panel.animationBehavior = reducesMotion ? .none : .default
    let fittingHeight = view.requiredHeight(forWidth: Self.contentWidth)
    return NSSize(width: Self.contentWidth, height: max(1, min(availableCardHeight, fittingHeight)))
  }

  private func removeCue() {
    guard let cue else { return }
    cue.contentView?.layer?.removeAllAnimations()
    panel?.removeChildWindow(cue)
    cue.orderOut(nil)
    self.cue = nil
  }

  // The arrow is outside the glass surface, in the gap between windows. Never cover a Settings control.
  private func showCue(between settings: NSRect, and frame: NSRect) {
    let pointsRight = frame.maxX <= settings.minX
    let gap = pointsRight ? settings.minX - frame.maxX : frame.minX - settings.maxX
    guard let panel, gap >= 32 else {
      removeCue()
      return
    }
    let arrow = cue ?? NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 32, height: 32),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    if cue == nil {
      cue = arrow
      arrow.isOpaque = false
      arrow.backgroundColor = .clear
      arrow.hasShadow = false
      arrow.ignoresMouseEvents = true
      arrow.hidesOnDeactivate = false
      arrow.level = .floating
      arrow.isReleasedWhenClosed = false
      arrow.contentView = NSImageView(frame: NSRect(x: 0, y: 0, width: 32, height: 32))
      panel.addChildWindow(arrow, ordered: .above)
    }
    let x = pointsRight ? frame.width + 2 : -34
    arrow.setFrameOrigin(NSPoint(x: panel.frame.minX + x, y: panel.frame.maxY - 104))
    guard let icon = arrow.contentView as? NSImageView else { return }
    icon.image = NSImage(systemSymbolName: pointsRight ? "arrow.right" : "arrow.left", accessibilityDescription: nil)
    icon.symbolConfiguration = .init(pointSize: 19, weight: .bold)
    icon.contentTintColor = .systemBlue
    icon.wantsLayer = true
    icon.layer?.removeAnimation(forKey: "point")
    if panel.animationBehavior != .none {
      let drift = CABasicAnimation(keyPath: "transform.translation.x")
      drift.fromValue = 0
      drift.toValue = pointsRight ? 4 : -4
      drift.duration = 0.75
      drift.autoreverses = true
      drift.repeatCount = .infinity
      drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      icon.layer?.add(drift, forKey: "point")
    }
  }

  private func resolvedVisibleFrame(for panel: NSPanel?, preferCurrentScreen: Bool) -> NSRect {
    if preferCurrentScreen, let screenFrame = panel?.screen?.visibleFrame {
      return screenFrame
    }
    return screenVisibleFrameProvider()
  }

  private func initialTopRightFrame(fittedSize: NSSize, within visibleFrame: NSRect) -> NSRect {
    let rawOrigin = NSPoint(
      x: visibleFrame.maxX - fittedSize.width - Self.screenInset,
      y: visibleFrame.maxY - fittedSize.height - Self.screenInset
    )
    return clampedFrame(
      NSRect(origin: rawOrigin, size: fittedSize),
      within: visibleFrame
    )
  }

  private func resizedFramePreservingTopEdge(
    oldFrame: NSRect,
    fittedSize: NSSize,
    within visibleFrame: NSRect
  ) -> NSRect {
    let rawOrigin = NSPoint(
      x: oldFrame.minX,
      y: oldFrame.maxY - fittedSize.height
    )
    return clampedFrame(
      NSRect(origin: rawOrigin, size: fittedSize),
      within: visibleFrame
    )
  }

  private func clampedFrame(_ frame: NSRect, within visibleFrame: NSRect) -> NSRect {
    let width = min(frame.width, max(1, visibleFrame.width))
    let height = min(frame.height, max(1, visibleFrame.height))
    let maxX = max(visibleFrame.minX, visibleFrame.maxX - width)
    let maxY = max(visibleFrame.minY, visibleFrame.maxY - height)
    let x = min(max(frame.minX, visibleFrame.minX), maxX)
    let y = min(max(frame.minY, visibleFrame.minY), maxY)
    return NSRect(x: x, y: y, width: width, height: height)
  }
}

private final class PermissionGuidePanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}
