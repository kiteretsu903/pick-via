#if PICKVIA_E2E_AUTOMATION
  import AppKit
  @preconcurrency import ApplicationServices
  import Foundation

  @MainActor
  package enum E2ENativeAccessibility {
    package struct DriverError: Error {
      package let stage: String
      package init(_ stage: String) { self.stage = stage }
    }

    package static func elements() -> [AXUIElement] {
      let application = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
      let windows = attribute(application, kAXWindowsAttribute) as? [AXUIElement] ?? []
      var visited: Set<AXUIElement> = []
      return windows.flatMap { descendants(of: $0, depth: 0, visited: &visited) }
    }

    package static func element(_ id: String) -> AXUIElement? {
      elements().first { attribute($0, kAXIdentifierAttribute) as? String == id }
    }

    package static func elements(in window: AXUIElement) -> [AXUIElement] {
      var visited: Set<AXUIElement> = []
      return descendants(of: window, depth: 0, visited: &visited)
    }

    package static func role(of element: AXUIElement) -> String? {
      attribute(element, kAXRoleAttribute) as? String
    }

    package static func value(of element: AXUIElement) -> String? {
      attribute(element, kAXValueAttribute) as? String
    }

    package static func textValues(of element: AXUIElement) -> [String] {
      [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute].compactMap {
        attribute(element, $0) as? String
      }
    }

    package static func text(of element: AXUIElement) -> String? {
      textValues(of: element).first { !$0.isEmpty }
    }

    package static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
      var value: CFTypeRef?
      guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
      return value
    }

    package static func wait<Value>(
      _ stage: String,
      timeout: Duration = .seconds(12),
      stillActive: () -> Bool = { true },
      _ read: () -> Value?
    ) async throws -> Value {
      let deadline = ContinuousClock.now + timeout
      while ContinuousClock.now < deadline {
        guard stillActive() else { throw CancellationError() }
        if let result = read() { return result }
        try await Task.sleep(for: .milliseconds(40))
      }
      throw DriverError(stage)
    }

    package static func press(_ id: String, stillActive: () -> Bool = { true }) async throws {
      let node = try await wait("native control \(id)", stillActive: stillActive) {
        element(id).flatMap {
          attribute($0, kAXEnabledAttribute) as? Bool == true ? $0 : nil
        }
      }
      guard AXUIElementPerformAction(node, kAXPressAction as CFString) == .success else {
        throw DriverError("press native control \(id)")
      }
    }

    private static func popupElement(id: String) -> AXUIElement? {
      element(id).flatMap { found in
        if role(of: found) == kAXPopUpButtonRole { return found }
        return elements(in: found).first { role(of: $0) == kAXPopUpButtonRole }
      }
    }

    package static func selectPopupItem(
      id: String,
      optionTitle: String,
      expectedValue: String? = nil,
      stillActive: () -> Bool = { true }
    ) async throws {
      let initialPopup = try await wait("native popup \(id)", stillActive: stillActive) {
        popupElement(id: id)
      }
      _ = AXUIElementPerformAction(initialPopup, "AXScrollToVisible" as CFString)
      try await Task.sleep(for: .milliseconds(100))
      let popup = try await wait("visible popup \(id)", stillActive: stillActive) {
        popupElement(id: id).flatMap {
          attribute($0, kAXEnabledAttribute) as? Bool == true ? $0 : nil
        }
      }
      final class SelectionState: @unchecked Sendable {
        var succeeded = false
        var attempts = 0
      }
      let state = SelectionState()
      let timer = Timer(timeInterval: 0.08, repeats: true) { timer in
        let done = MainActor.assumeIsolated {
          state.attempts += 1
          let popupNode = popupElement(id: id)
          let containers = (popupNode.map { elements(in: $0) } ?? []) + elements()
          let menus = containers.filter { role(of: $0) == kAXMenuRole }
          for menu in menus {
            if let item = elements(in: menu).first(where: {
              role(of: $0) == kAXMenuItemRole && textValues(of: $0).contains(optionTitle)
            }) {
              state.succeeded = AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
              if state.succeeded { return true }
            }
          }
          return state.attempts >= 50
        }
        if done { timer.invalidate() }
      }
      RunLoop.main.add(timer, forMode: .common)
      defer { timer.invalidate() }

      let result = AXUIElementPerformAction(popup, kAXPressAction as CFString)
      guard result == .success else {
        throw DriverError("open native popup \(id): AX error \(result.rawValue)")
      }
      _ = try await wait("press popup item \(optionTitle)", stillActive: stillActive) { () -> Bool? in
        state.succeeded ? true : nil
      }
      let expected = expectedValue ?? optionTitle
      _ = try await wait("closed popup \(id) -> \(expected)", stillActive: stillActive) { () -> Bool? in
        guard let current = popupElement(id: id), value(of: current) == expected else { return nil }
        return elements(in: current).contains { role(of: $0) == kAXMenuRole } ? nil : true
      }
      try await Task.sleep(for: .milliseconds(120))
    }

    private static func descendants(of element: AXUIElement, depth: Int, visited: inout Set<AXUIElement>) -> [AXUIElement] {
      guard depth < 18, visited.insert(element).inserted else { return [] }
      let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
      let sheets = attribute(element, "AXSheets") as? [AXUIElement] ?? []
      return [element] + (children + sheets).flatMap { descendants(of: $0, depth: depth + 1, visited: &visited) }
    }
  }
#endif
