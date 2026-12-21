import AppKit
import SwiftUI
import XCTest

@testable import PickViaRuntime
@testable import PickViaSettingsUI

@MainActor
final class LiquidGlassAppearanceTests: XCTestCase {
  func testGlassAvailabilityAndPreferenceAreBothRequired() {
    XCTAssertFalse(LiquidGlassAppearance.isActive(preference: false))
    XCTAssertEqual(LiquidGlassAppearance.isActive(preference: true), LiquidGlassAppearance.isSupported)
  }

  func testSurfaceAndActionGroupKeepTheSameLayoutWhenAppearanceChanges() {
    for controlSize in [ControlSize.small, .regular] {
      let classic = NSHostingView(rootView: actions(glass: false).controlSize(controlSize))
      let glass = NSHostingView(rootView: actions(glass: true).controlSize(controlSize))
      XCTAssertEqual(classic.fittingSize.width, glass.fittingSize.width, accuracy: 0.5)
      XCTAssertEqual(classic.fittingSize.height, glass.fittingSize.height, accuracy: 0.5)
    }
  }

  func testChangingAppearancePreservesDescendantIdentity() throws {
    guard NSScreen.main != nil else { throw XCTSkip("Requires a native window system to mount descendants") }
    let lifetime = Lifetime()
    let host = NSHostingView(rootView: descendant(glass: false, lifetime: lifetime))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFrontRegardless()
    defer { window.close() }
    host.layoutSubtreeIfNeeded()
    XCTAssertEqual(lifetime.creations, 1)
    for enabled in [true, false, true] {
      host.rootView = descendant(glass: enabled, lifetime: lifetime)
      host.layoutSubtreeIfNeeded()
      XCTAssertEqual(lifetime.creations, 1)
    }
  }

  private func descendant(glass: Bool, lifetime: Lifetime) -> some View {
    LifetimeProbe(lifetime: lifetime)
      .frame(width: 100, height: 30)
      .pickViaSurfaceCard(glass: glass)
      .pickViaSecondaryButtonStyle(glass: glass)
  }

  private final class Lifetime { var creations = 0 }

  private struct LifetimeProbe: NSViewRepresentable {
    let lifetime: Lifetime
    func makeNSView(context: Context) -> NSView {
      lifetime.creations += 1
      return NSView()
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
  }

  private func actions(glass: Bool) -> some View {
    PickViaGlassButtonGroup(glass: glass) {
      Button("Cancel") {}.pickViaSecondaryButtonStyle(glass: glass)
      Button("Save") {}.pickViaProminentButtonStyle(glass: glass)
    }
    .padding(16)
    .pickViaSurfaceCard(glass: glass)
  }
}
