import AppKit
import PickViaCore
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
            .font(.callout.monospaced())
            .foregroundStyle(usesLiquidGlass ? .primary : .secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: usesLiquidGlass ? 12 : 5))
        }
      }
      .contentShape(Rectangle())
      .padding(.horizontal, metrics.rowHorizontalPadding)
      .padding(.vertical, metrics.rowVerticalPadding)
      .background(selectionFill, in: RoundedRectangle(cornerRadius: usesLiquidGlass ? 10 : 7, style: usesLiquidGlass ? .continuous : .circular))
      .overlay {
        RoundedRectangle(cornerRadius: usesLiquidGlass ? 10 : 7, style: usesLiquidGlass ? .continuous : .circular)
          .strokeBorder(
            isSelected ? Color.accentColor.opacity(0.55) : .clear,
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
    if isSelected { return Color.accentColor.opacity(usesLiquidGlass ? 0.22 : 0.16) }
    if isHovering { return Color.accentColor.opacity(usesLiquidGlass ? 0.12 : 0.07) }
    return .clear
  }

}
