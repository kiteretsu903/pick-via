import PickViaCore
import PickViaRuntime
import SwiftUI

struct PickerApplicationOrderButtons: View {
  let app: RoutedApplication
  let canMoveEarlier: Bool
  let canMoveLater: Bool
  let move: (PickerApplicationOrder.Direction) -> Void

  var body: some View {
    HStack(spacing: 8) {
      button(.earlier, icon: "arrow.up", label: L10n.tr("Move {0} up", app.displayName), enabled: canMoveEarlier)
      button(.later, icon: "arrow.down", label: L10n.tr("Move {0} down", app.displayName), enabled: canMoveLater)
    }
  }

  private func button(_ direction: PickerApplicationOrder.Direction, icon: String, label: String, enabled: Bool) -> some View {
    Button { move(direction) } label: { Image(systemName: icon) }
      .buttonStyle(.borderless)
      .disabled(!enabled)
      .help(label)
      .accessibilityLabel(label)
      .accessibilityIdentifier("move-picker-app-\(direction == .earlier ? "up" : "down")-\(app.id)")
  }
}
