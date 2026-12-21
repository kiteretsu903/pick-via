package enum LiquidGlassAppearance {
  package static var isSupported: Bool {
    if #available(macOS 26.0, *) { return true }
    return false
  }

  package static func isActive(preference: Bool) -> Bool { isSupported && preference }
}
