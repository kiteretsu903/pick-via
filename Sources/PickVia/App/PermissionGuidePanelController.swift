import AppKit
import PickViaCore
import SwiftUI

/// Manages the single non-activating floating NSPanel for the permission guide HUD.
@MainActor
public final class PermissionGuidePanelController: NSObject, PermissionGuidePresenting, NSWindowDelegate {
  private static let screenInset: CGFloat = 24
  private static let contentWidth: CGFloat = 392

  private let usesLiquidGlassProvider: @MainActor () -> Bool
  private let reducesMotionProvider: @MainActor () -> Bool
  private let screenVisibleFrameProvider: @MainActor () -> NSRect
  private let orderPanelFront: @MainActor (NSPanel) -> Void

  private var panel: PermissionGuidePanel?
  private var hostingView: NSHostingView<PermissionGuideView>?
  private weak var activeCoordinator: PermissionGuideCoordinator?
  private var isHandlingWindowClose = false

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
  }

  public func show(coordinator: PermissionGuideCoordinator) {
    activeCoordinator = coordinator
    let wasVisible = panel?.isVisible == true
    let visibleFrame = resolvedVisibleFrame(for: panel, preferCurrentScreen: wasVisible)
    let fittedSize = configurePanel(coordinator: coordinator, visibleFrame: visibleFrame)
    guard let panel else { return }
    let nextFrame: NSRect
    if wasVisible {
      nextFrame = resizedFramePreservingTopEdge(
        oldFrame: panel.frame,
        fittedSize: fittedSize,
        within: visibleFrame
      )
    } else {
      nextFrame = initialTopRightFrame(fittedSize: fittedSize, within: visibleFrame)
    }
    panel.setFrame(nextFrame, display: true)
    orderPanelFront(panel)
  }

  public func update(coordinator: PermissionGuideCoordinator) {
    activeCoordinator = coordinator
    guard let panel, panel.isVisible else { return }
    let visibleFrame = resolvedVisibleFrame(for: panel, preferCurrentScreen: true)
    let fittedSize = configurePanel(coordinator: coordinator, visibleFrame: visibleFrame)
    let nextFrame = resizedFramePreservingTopEdge(
      oldFrame: panel.frame,
      fittedSize: fittedSize,
      within: visibleFrame
    )
    panel.setFrame(nextFrame, display: true)
  }

  public func dismiss() {
    guard let panel else { return }
    if !isHandlingWindowClose {
      panel.orderOut(nil)
    }
  }

  public func refreshAppearance() {
    guard let coordinator = activeCoordinator, let panel, panel.isVisible else { return }
    update(coordinator: coordinator)
  }

  public func windowWillClose(_ notification: Notification) {
    guard let closingWindow = notification.object as? NSWindow, closingWindow === panel else { return }
    isHandlingWindowClose = true
    defer { isHandlingWindowClose = false }
    activeCoordinator?.dismiss()
  }

  private func configurePanel(
    coordinator: PermissionGuideCoordinator,
    visibleFrame: NSRect
  ) -> NSSize {
    let usesLiquidGlass = LiquidGlassAppearance.isActive(preference: usesLiquidGlassProvider())
    let reducesMotion = reducesMotionProvider()
    let availableCardHeight = max(240, visibleFrame.height - Self.screenInset * 2)
    let maxChecklistHeight = max(84, min(240, availableCardHeight - 280))
    let rootView = PermissionGuideView(
      coordinator: coordinator,
      usesLiquidGlass: usesLiquidGlass,
      reducesMotion: reducesMotion,
      maxChecklistHeight: maxChecklistHeight
    )

    if let hostingView {
      hostingView.rootView = rootView
    } else {
      let hostingView = NSHostingView(rootView: rootView)
      self.hostingView = hostingView

      let panel = PermissionGuidePanel(
        contentRect: NSRect(x: 0, y: 0, width: Self.contentWidth, height: 320),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
      )
      panel.delegate = self
      panel.contentView = hostingView
      panel.isReleasedWhenClosed = false
      panel.isFloatingPanel = true
      panel.hidesOnDeactivate = false
      panel.isMovableByWindowBackground = true
      panel.level = .floating
      panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      panel.backgroundColor = .clear
      panel.isOpaque = false
      panel.hasShadow = true
      self.panel = panel
    }

    guard let hostingView, let panel else {
      return NSSize(width: Self.contentWidth, height: 320)
    }
    panel.animationBehavior = reducesMotion ? .none : .default
    hostingView.layoutSubtreeIfNeeded()
    let fittingSize = hostingView.fittingSize
    return NSSize(width: Self.contentWidth, height: max(1, fittingSize.height))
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
