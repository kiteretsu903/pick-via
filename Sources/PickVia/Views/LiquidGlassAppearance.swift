import SwiftUI

// Availability is separate from the persisted choice so older systems retain it.
enum LiquidGlassAppearance {
  static var isSupported: Bool {
    if #available(macOS 26.0, *) { return true }
    return false
  }

  static func isActive(preference: Bool) -> Bool { isSupported && preference }
}

extension View {
  @ViewBuilder
  func pickViaSurfaceCard(glass: Bool, cornerRadius: CGFloat = 16) -> some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    self.background {
      if #available(macOS 26.0, *), glass {
        Color.clear.glassEffect(.regular, in: shape)
      } else {
        shape.fill(.regularMaterial)
      }
    }
    .clipShape(shape)
  }

  func pickViaProminentButtonStyle(glass: Bool) -> some View {
    buttonStyle(PickViaButtonStyle(glass: glass, prominent: true))
  }

  func pickViaSecondaryButtonStyle(glass: Bool) -> some View {
    buttonStyle(PickViaButtonStyle(glass: glass, prominent: false))
  }

  func pickViaReducedMotion(_ reducesMotion: Bool) -> some View {
    transaction { if reducesMotion { $0.disablesAnimations = true } }
  }
}

private struct PickViaButtonStyle: PrimitiveButtonStyle {
  let glass: Bool
  let prominent: Bool

  @ViewBuilder
  func makeBody(configuration: Configuration) -> some View {
    if #available(macOS 26.0, *), glass {
      if prominent { Button(configuration).buttonStyle(.glassProminent) }
      else { Button(configuration).buttonStyle(.glass) }
    } else {
      if prominent { Button(configuration).buttonStyle(.borderedProminent) }
      else { Button(configuration).buttonStyle(.bordered) }
    }
  }
}

struct PickViaGlassButtonGroup<Content: View>: View {
  @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
  let glass: Bool
  var spacing: CGFloat = 8
  var reducesMotion = false
  @ViewBuilder let content: () -> Content

  var body: some View {
    Group {
      if #available(macOS 26.0, *), glass {
        GlassEffectContainer(spacing: spacing) {
          HStack(spacing: spacing, content: content)
        }
      } else {
        HStack(spacing: spacing, content: content)
      }
    }
    // Regular, noninteractive glass avoids adding bounce to surfaces. Disable
    // implicit control/container animations for either reduced-motion setting.
    .pickViaReducedMotion(reducesMotion || accessibilityReduceMotion)
  }
}

// Settings and sheets observe the same model, including already-open sheets.
private struct PickViaSettingsAppearance: ViewModifier {
  @Environment(AppModel.self) private var model
  @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

  func body(content: Content) -> some View {
    content
      .pickViaSecondaryButtonStyle(glass: model.usesLiquidGlass)
      .pickViaReducedMotion(model.reducesPickerMotion || accessibilityReduceMotion)
  }
}

extension View {
  func pickViaSettingsAppearance() -> some View {
    modifier(PickViaSettingsAppearance())
  }
}
