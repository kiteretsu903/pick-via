import AppKit
import PickViaCore

enum ChooserPanelPlacement: Equatable {
  case pointerAnchored(screenIndex: Int, point: CGPoint)
  case centered
}

enum ChooserPanelLayout {
  struct ScreenGeometry {
    let displayID: UInt32?
    let frame: CGRect
  }

  static let gap: CGFloat = 10
  static let screenMargin: CGFloat = 12

  static func maximumPanelHeight(in visibleFrame: CGRect) -> CGFloat {
    max(1, visibleFrame.height - screenMargin * 2)
  }

  static func placement(
    anchor: ChooserAnchor?,
    screens: [ScreenGeometry]
  ) -> ChooserPanelPlacement {
    guard let anchor else { return .centered }
    if let displayID = anchor.displayID {
      guard let index = screens.firstIndex(where: { $0.displayID == displayID }) else { return .centered }
      let origin = screens[index].frame.origin
      let point = CGPoint(x: anchor.point.x - anchor.displayOrigin.x + origin.x,
        y: anchor.point.y - anchor.displayOrigin.y + origin.y)
      return .pointerAnchored(screenIndex: index, point: point)
    }
    guard let index = screens.firstIndex(where: { NSMouseInRect(anchor.point, $0.frame, false) }) else {
      return .centered
    }
    return .pointerAnchored(screenIndex: index, point: anchor.point)
  }

  static func origin(
    pointer: CGPoint,
    panelSize: CGSize,
    visibleFrame: CGRect
  ) -> CGPoint {
    var x = pointer.x + gap
    var y = pointer.y - gap - panelSize.height
    if x + panelSize.width > visibleFrame.maxX - screenMargin {
      x = pointer.x - gap - panelSize.width
    }
    if y < visibleFrame.minY + screenMargin {
      y = pointer.y + gap
    }

    return clampedOrigin(CGPoint(x: x, y: y), panelSize: panelSize, visibleFrame: visibleFrame)
  }

  static func clampedOrigin(
    _ proposed: CGPoint, panelSize: CGSize, visibleFrame: CGRect
  ) -> CGPoint {
    let minimumX = visibleFrame.minX + screenMargin
    let maximumX = max(minimumX, visibleFrame.maxX - screenMargin - panelSize.width)
    let minimumY = visibleFrame.minY + screenMargin
    let maximumY = max(minimumY, visibleFrame.maxY - screenMargin - panelSize.height)
    return CGPoint(
      x: min(max(proposed.x, minimumX), maximumX),
      y: min(max(proposed.y, minimumY), maximumY)
    )
  }

  static func centeredOrigin(
    panelSize: CGSize,
    visibleFrame: CGRect
  ) -> CGPoint {
    CGPoint(
      x: visibleFrame.midX - panelSize.width / 2,
      y: visibleFrame.midY - panelSize.height / 2
    )
  }
}
