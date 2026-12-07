import AppKit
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

  @ViewBuilder
  func pickViaSoftScrollEdge() -> some View {
    if #available(macOS 26.0, *) {
      self.scrollEdgeEffectStyle(.soft, for: .all)
    } else {
      self
    }
  }

  @ViewBuilder
  func pickViaToolbarButtonStyle(glass: Bool) -> some View {
    if #available(macOS 26.0, *) {
      // macOS 26 toolbars natively render items inside system Liquid Glass capsules.
      self
    } else {
      self.pickViaSecondaryButtonStyle(glass: glass)
    }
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

/// System Settings-style rounded-square colorful SF Symbol badge.
struct PickViaSettingsIconBadge: View {
  let systemImage: String
  let color: Color
  var size: CGFloat = 22

  var body: some View {
    let cornerRadius = size * 0.27
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    Image(systemName: systemImage)
      .font(.system(size: size * 0.56, weight: .semibold))
      .foregroundStyle(.white)
      .frame(width: size, height: size)
      .background(
        LinearGradient(
          colors: [color.opacity(0.88), color],
          startPoint: .top,
          endPoint: .bottom
        ),
        in: shape
      )
      .overlay(
        shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.5)
      )
      .accessibilityHidden(true)
  }
}

/// Compact capsule badge for scheme ownership, target mode/profile tags, and permission states.
struct PickViaStatusBadge: View {
  enum Tone {
    case positive
    case warning
    case danger
    case accent
    case neutral

    var foreground: Color {
      switch self {
      case .positive: .green
      case .warning: .orange
      case .danger: .red
      case .accent: .accentColor
      case .neutral: .secondary
      }
    }

    var fill: Color {
      switch self {
      case .positive: .green.opacity(0.14)
      case .warning: .orange.opacity(0.15)
      case .danger: .red.opacity(0.14)
      case .accent: .accentColor.opacity(0.13)
      case .neutral: .primary.opacity(0.06)
      }
    }

    var border: Color {
      switch self {
      case .positive: .green.opacity(0.28)
      case .warning: .orange.opacity(0.32)
      case .danger: .red.opacity(0.28)
      case .accent: .accentColor.opacity(0.25)
      case .neutral: .primary.opacity(0.10)
      }
    }
  }

  let text: String
  var prefix: String? = nil
  var systemImage: String? = nil
  var tone: Tone = .neutral

  var body: some View {
    HStack(spacing: 4) {
      if let prefix {
        Text(prefix)
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
      }
      if let systemImage {
        Image(systemName: systemImage)
          .font(.caption.weight(.semibold))
          .foregroundStyle(tone.foreground)
      }
      Text(text)
        .font(.caption.weight(.medium))
        .foregroundStyle(tone == .neutral ? .secondary : tone.foreground)
        .lineLimit(1)
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 3.5)
    .background(tone.fill, in: Capsule())
    .overlay(Capsule().strokeBorder(tone.border, lineWidth: 0.5))
  }
}

struct PickViaAppIconImage: View {
  let size: CGFloat

  var body: some View {
    Group {
      if let app = NSApp, let icon = app.applicationIconImage {
        Image(nsImage: icon)
          .resizable()
          .scaledToFit()
      } else {
        Image(systemName: "app.badge.checkmark.fill")
          .resizable()
          .scaledToFit()
          .symbolRenderingMode(.hierarchical)
          .foregroundStyle(Color.accentColor)
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

struct PickViaSheetHeader: View {
  let title: String
  var subtitle: String? = nil

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(title)
        .font(.title3.weight(.semibold))
      if let subtitle {
        Text(subtitle)
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 20)
    .padding(.top, 18)
    .padding(.bottom, 10)
  }
}

struct PickViaSheetFooter<Content: View>: View {
  @Environment(AppModel.self) private var model
  @ViewBuilder let content: () -> Content

  var body: some View {
    PickViaGlassButtonGroup(glass: model.usesLiquidGlass, reducesMotion: model.reducesPickerMotion) {
      content()
    }
    .padding(.horizontal, 20)
    .padding(.top, 10)
    .padding(.bottom, 16)
  }
}
