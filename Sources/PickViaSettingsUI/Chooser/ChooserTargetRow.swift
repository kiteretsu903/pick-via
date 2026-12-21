import AppKit
import PickViaCore
import PickViaRuntime
import SwiftUI

struct ChooserTargetRow: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  let label: String
  let shortcut: ChooserShortcut?
  let applicationURL: URL?
  let iconSize: CGFloat
  let isIndented: Bool
  let isSelected: Bool
  let metrics: ChooserMetrics
  var usesLiquidGlass = false
  let action: () -> Void

  @State private var isHovering = false

  var body: some View {
    let _ = localizationSelection
    let rowShape = RoundedRectangle(cornerRadius: usesLiquidGlass ? 11 : 8, style: .continuous)
    Button(action: action) {
      HStack(spacing: 10) {
        if let applicationURL {
          PickerTargetIcon(applicationURL: applicationURL, size: iconSize)
        } else if isIndented {
          Color.clear.frame(width: iconSize, height: 1)
        }

        Text(label)
          .fontWeight(.medium)
          .lineLimit(1)
          .truncationMode(.tail)
        Spacer()
        if let shortcut {
          Text(shortcut.label)
            .font(.caption.monospaced().weight(.medium))
            .foregroundStyle(isSelected ? .primary : .secondary)
            .frame(minWidth: 16)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(
              .primary.opacity(isSelected ? 0.12 : 0.07),
              in: RoundedRectangle(cornerRadius: usesLiquidGlass ? 7 : 5, style: .continuous)
            )
            .overlay(
              RoundedRectangle(cornerRadius: usesLiquidGlass ? 7 : 5, style: .continuous)
                .strokeBorder(.primary.opacity(0.10), lineWidth: 0.5)
            )
        }
      }
      .contentShape(Rectangle())
      .padding(.horizontal, metrics.rowHorizontalPadding)
      .padding(.vertical, metrics.rowVerticalPadding)
      .background(selectionFill, in: rowShape)
      .overlay {
        rowShape.strokeBorder(
          isSelected ? Color.accentColor.opacity(usesLiquidGlass ? 0.48 : 0.40) : .clear,
          lineWidth: 1
        )
      }
    }
    .buttonStyle(.plain)
    .focusEffectDisabled()
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .onHover { isHovering = $0 }
  }

  private var selectionFill: Color {
    if isSelected { return Color.accentColor.opacity(usesLiquidGlass ? 0.20 : 0.15) }
    if isHovering { return Color.primary.opacity(usesLiquidGlass ? 0.08 : 0.06) }
    return .clear
  }
}
