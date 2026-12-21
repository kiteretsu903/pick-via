import AppKit
import PickViaRuntime
import SwiftUI

struct PickerTargetIcon: View {
  let applicationURL: URL
  let size: CGFloat

  var body: some View {
    Image(nsImage: AppIconCache.shared.icon(forFile: applicationURL.path, size: size))
      .resizable().scaledToFit().frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}
