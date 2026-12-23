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

  func testInitialWindowFocusClearsNonTextControlsWithoutClearingTextInput() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 320, height: 220),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    defer { window.close() }

    let container = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 220))
    let button = AlwaysFocusableButton(title: "Settings", target: nil, action: nil)
    let segmented = AlwaysFocusableSegmentedControl(labels: ["One", "Two"], trackingMode: .selectOne, target: nil, action: nil)
    let editableField = NSTextField(frame: NSRect(x: 10, y: 10, width: 120, height: 24))
    let readOnlyLabel = NSTextField(labelWithString: "Read only")
    let tableView = AlwaysFocusableTableView(frame: NSRect(x: 10, y: 50, width: 120, height: 80))
    for subview in [button, segmented, editableField, readOnlyLabel, tableView] {
      container.addSubview(subview)
    }
    window.contentView = container

    XCTAssertTrue(InitialWindowFocus.isTextInputResponder(editableField))
    XCTAssertFalse(InitialWindowFocus.isTextInputResponder(readOnlyLabel))
    XCTAssertFalse(InitialWindowFocus.isTextInputResponder(button))

    XCTAssertTrue(window.makeFirstResponder(button))
    XCTAssertTrue(window.firstResponder === button)
    XCTAssertTrue(InitialWindowFocus.clearNonTextFirstResponder(in: window))
    XCTAssertTrue(window.firstResponder === window)

    XCTAssertTrue(window.makeFirstResponder(segmented))
    XCTAssertTrue(window.firstResponder === segmented)
    XCTAssertTrue(InitialWindowFocus.clearNonTextFirstResponder(in: window))
    XCTAssertTrue(window.firstResponder === window)

    XCTAssertTrue(window.makeFirstResponder(editableField))
    let activeEditor = window.firstResponder
    XCTAssertTrue(activeEditor is NSText || activeEditor === editableField)
    XCTAssertFalse(InitialWindowFocus.clearNonTextFirstResponder(in: window))
    XCTAssertTrue(window.firstResponder === activeEditor)

    XCTAssertTrue(window.makeFirstResponder(tableView))
    XCTAssertFalse(InitialWindowFocus.clearNonTextFirstResponder(in: window, preservingTableSelection: true))
    XCTAssertTrue(window.firstResponder === tableView)
    XCTAssertTrue(InitialWindowFocus.clearNonTextFirstResponder(in: window, preservingTableSelection: false))
    XCTAssertTrue(window.firstResponder === window)
  }

  func testClearInitialButtonFocusModifierClearsInitialKeyFocusOnceAndPreservesLaterTabFocus() throws {
    guard NSScreen.main != nil else { throw XCTSkip("Requires a native window system to host views") }

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 280, height: 140),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    defer { window.close() }

    let container = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 140))
    let host = NSHostingView(
      rootView: Color.clear
        .frame(width: 100, height: 40)
        .pickViaClearInitialButtonFocus()
    )
    host.frame = NSRect(x: 0, y: 0, width: 100, height: 40)
    let button = AlwaysFocusableButton(title: "Cancel", target: nil, action: nil)
    button.frame = NSRect(x: 110, y: 20, width: 80, height: 24)
    container.addSubview(host)
    container.addSubview(button)
    window.contentView = container
    host.layoutSubtreeIfNeeded()

    // Simulate AppKit assigning initial focus to a button when the window becomes key.
    XCTAssertTrue(window.makeFirstResponder(button))
    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    XCTAssertTrue(window.firstResponder === window)

    // Subsequent focus (e.g. user pressing Tab) must remain intact even if key state cycles.
    XCTAssertTrue(window.makeFirstResponder(button))
    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    XCTAssertTrue(window.firstResponder === button)
  }
}

private final class AlwaysFocusableButton: NSButton {
  override var acceptsFirstResponder: Bool { true }
}

private final class AlwaysFocusableSegmentedControl: NSSegmentedControl {
  override var acceptsFirstResponder: Bool { true }
}

private final class AlwaysFocusableTableView: NSTableView {
  override var acceptsFirstResponder: Bool { true }
  override func becomeFirstResponder() -> Bool { true }
}
