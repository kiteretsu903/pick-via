import AppKit
import SwiftUI

struct PickerTargetIcon: View {
  let applicationURL: URL
  let size: CGFloat

  var body: some View {
    Image(nsImage: NSWorkspace.shared.icon(forFile: applicationURL.path))
      .resizable().scaledToFit().frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}
