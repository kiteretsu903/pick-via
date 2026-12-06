import AppKit
import PickViaCore
import SwiftUI

enum PickViaMenuBarIcon {
  static let fallbackSystemName = "arrow.triangle.branch"
  static let compactSystemName = "link"
  static let displaySize = NSSize(width: 18, height: 18)

  static func load(bundle: Bundle = .main) -> NSImage? {
    load(from: bundle.url(forResource: "PickViaMenuBarTemplate", withExtension: "png"))
  }

  static func load(from url: URL?) -> NSImage? {
    guard let url, let image = NSImage(contentsOf: url) else { return nil }
    image.size = displaySize
    image.isTemplate = true
    return image
  }
}

struct PickViaMenuBarLabel: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  private let image: NSImage?
  let appearance: MenuBarAppearance

  init(appearance: MenuBarAppearance = .pickVia, bundle: Bundle = .main) {
    self.appearance = appearance
    image = PickViaMenuBarIcon.load(bundle: bundle)
  }

  var body: some View {
    let _ = localizationSelection
    Group {
      if appearance == .compact {
        Image(systemName: PickViaMenuBarIcon.compactSystemName)
      } else if let image {
        Image(nsImage: image)
      } else {
        Image(systemName: PickViaMenuBarIcon.fallbackSystemName)
      }
    }
    .accessibilityLabel("PickVia")
  }
}
