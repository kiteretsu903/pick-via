import AppKit
import PickViaCore

@MainActor
package enum LocalizationLayout {
  package static var availableWidth: CGFloat {
    (NSApp?.keyWindow?.screen ?? NSScreen.main)?.visibleFrame.width ?? 1200
  }

  package static var availableHeight: CGFloat {
    (NSApp?.keyWindow?.screen ?? NSScreen.main)?.visibleFrame.height ?? 800
  }

  package static var settingsWidth: CGFloat {
    let font = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
    let labels = ChooserDensity.allCases.map {
      ($0.title as NSString).size(withAttributes: [.font: font]).width + 34
    }
    return min(max(720, labels.reduce(0, +) + 310), availableWidth - 32)
  }
}
