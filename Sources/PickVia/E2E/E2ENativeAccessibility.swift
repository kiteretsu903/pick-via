#if PICKVIA_E2E_AUTOMATION
  import ApplicationServices
  import Foundation

  @MainActor
  enum E2ENativeAccessibility {
    static func elements() -> [AXUIElement] {
      let application = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
      let windows = attribute(application, kAXWindowsAttribute) as? [AXUIElement] ?? []
      var visited: Set<AXUIElement> = []
      return windows.flatMap { descendants(of: $0, depth: 0, visited: &visited) }
    }

    static func element(_ id: String) -> AXUIElement? {
      elements().first { attribute($0, kAXIdentifierAttribute) as? String == id }
    }

    static func elements(in window: AXUIElement) -> [AXUIElement] {
      var visited: Set<AXUIElement> = []
      return descendants(of: window, depth: 0, visited: &visited)
    }

    static func text(of element: AXUIElement) -> String? {
      for name in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
        if let text = attribute(element, name) as? String, !text.isEmpty { return text }
      }
      return nil
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
      var value: CFTypeRef?
      guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
      return value
    }

    private static func descendants(of element: AXUIElement, depth: Int, visited: inout Set<AXUIElement>) -> [AXUIElement] {
      guard depth < 18, visited.insert(element).inserted else { return [] }
      let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
      let sheets = attribute(element, "AXSheets") as? [AXUIElement] ?? []
      return [element] + (children + sheets).flatMap { descendants(of: $0, depth: depth + 1, visited: &visited) }
    }
  }
#endif
