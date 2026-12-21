import AppKit

package enum PickViaMenuBarIcon {
  package static let fallbackSystemName = "arrow.triangle.branch"
  package static let compactSystemName = "link"
  package static let displaySize = NSSize(width: 18, height: 18)

  package static func load(bundle: Bundle = .main) -> NSImage? {
    load(from: bundle.url(forResource: "PickViaMenuBarTemplate", withExtension: "png"))
  }

  package static func load(from url: URL?) -> NSImage? {
    guard let url, let image = NSImage(contentsOf: url) else { return nil }
    image.size = displaySize
    image.isTemplate = true
    return image
  }

  package static func statusImage(for appearance: MenuBarAppearance, bundle: Bundle = .main) -> NSImage? {
    let image: NSImage?
    switch appearance {
    case .compact:
      image = NSImage(systemSymbolName: compactSystemName, accessibilityDescription: nil)
    case .pickVia:
      image = load(bundle: bundle)
        ?? NSImage(systemSymbolName: fallbackSystemName, accessibilityDescription: nil)
    }
    image?.isTemplate = true
    return image
  }
}
