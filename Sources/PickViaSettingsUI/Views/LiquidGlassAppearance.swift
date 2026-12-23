import AppKit
import PickViaRuntime
import SwiftUI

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

  func pickViaProminentButtonStyle(glass: Bool) -> some View {
    buttonStyle(PickViaButtonStyle(glass: glass, prominent: true))
  }

  func pickViaSecondaryButtonStyle(glass: Bool) -> some View {
    buttonStyle(PickViaButtonStyle(glass: glass, prominent: false))
  }

  func pickViaReducedMotion(_ reducesMotion: Bool) -> some View {
    transaction { if reducesMotion { $0.disablesAnimations = true } }
  }

  func pickViaUnifiedToolbarPlaceholder() -> some View {
    toolbar {
      if #available(macOS 26.0, *) {
        ToolbarItem(placement: .primaryAction) {
          Color.clear
            .frame(width: 1, height: 1)
            .accessibilityHidden(true)
        }
        .sharedBackgroundVisibility(.hidden)
      } else {
        ToolbarItem(placement: .automatic) {
          Color.clear
            .frame(width: 1, height: 1)
            .accessibilityHidden(true)
        }
      }
    }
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

// Settings and sheets use standard macOS controls for legibility and follow motion preferences.
private struct PickViaSettingsAppearance: ViewModifier {
  @Environment(AppModel.self) private var model
  @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

  func body(content: Content) -> some View {
    content
      .pickViaReducedMotion(model.reducesPickerMotion || accessibilityReduceMotion)
      .pickViaClearInitialButtonFocus()
  }
}

extension View {
  func pickViaSettingsAppearance() -> some View {
    modifier(PickViaSettingsAppearance())
  }

  func pickViaClearInitialButtonFocus() -> some View {
    background {
      InitialWindowFocusObserver()
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
  }
}

/// Clears automatic initial first-responder focus on newly presented Settings, Welcome,
/// and sheet windows when AppKit assigns focus to a non-text control under macOS Keyboard
/// Navigation, while preserving active text input focus and leaving Tab navigation intact.
@MainActor
enum InitialWindowFocus {
  static func isTextInputResponder(_ responder: NSResponder) -> Bool {
    if responder is NSText { return true }
    if let textField = responder as? NSTextField, textField.isEditable { return true }
    return false
  }

  @discardableResult
  static func clearNonTextFirstResponder(
    in window: NSWindow,
    preservingTableSelection: Bool = false
  ) -> Bool {
    guard let responder = window.firstResponder, responder !== window else { return false }
    if isTextInputResponder(responder) { return false }
    if preservingTableSelection, responder is NSTableView { return false }
    window.makeFirstResponder(nil)
    return true
  }

  static func scheduleClearNonTextFirstResponder(
    in window: NSWindow,
    preservingTableSelection: Bool = false
  ) {
    clearNonTextFirstResponder(in: window, preservingTableSelection: preservingTableSelection)
    DispatchQueue.main.async { [weak window] in
      guard let window else { return }
      clearNonTextFirstResponder(in: window, preservingTableSelection: preservingTableSelection)
    }
  }
}

private struct InitialWindowFocusObserver: NSViewRepresentable {
  func makeNSView(context: Context) -> ObserverView {
    ObserverView()
  }

  func updateNSView(_ view: ObserverView, context: Context) {}

  final class ObserverView: NSView {
    private var pendingKeyClear = false

    deinit {
      NotificationCenter.default.removeObserver(self)
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      NotificationCenter.default.removeObserver(
        self,
        name: NSWindow.didBecomeKeyNotification,
        object: nil
      )
      pendingKeyClear = false
      guard let window else { return }

      let isSheet = window.isSheet || window.sheetParent != nil
      if window.isKeyWindow {
        // Window is already key (e.g., switching tabs inside Settings): clear newly
        // auto-focused controls while keeping sidebar table keyboard navigation intact.
        InitialWindowFocus.scheduleClearNonTextFirstResponder(
          in: window,
          preservingTableSelection: !isSheet
        )
      } else {
        pendingKeyClear = true
        NotificationCenter.default.addObserver(
          self,
          selector: #selector(windowDidBecomeKey(_:)),
          name: NSWindow.didBecomeKeyNotification,
          object: window
        )
        InitialWindowFocus.scheduleClearNonTextFirstResponder(in: window)
      }
    }

    @objc private func windowDidBecomeKey(_ notification: Notification) {
      guard pendingKeyClear, let window = notification.object as? NSWindow, window === self.window else {
        return
      }
      pendingKeyClear = false
      NotificationCenter.default.removeObserver(
        self,
        name: NSWindow.didBecomeKeyNotification,
        object: nil
      )
      InitialWindowFocus.scheduleClearNonTextFirstResponder(in: window)
    }
  }
}

/// System Settings-style 24pt continuous-squircle SF Symbol badge.
struct PickViaSettingsIconBadge: View {
  struct Style: Equatable {
    let top: Color
    let bottom: Color

    static let silver = Style(
      top: Color(.sRGB, red: 174 / 255, green: 176 / 255, blue: 182 / 255),
      bottom: Color(.sRGB, red: 132 / 255, green: 134 / 255, blue: 140 / 255)
    )
    static let systemBlue = Style(
      top: Color(.sRGB, red: 61 / 255, green: 165 / 255, blue: 255 / 255),
      bottom: Color(.sRGB, red: 10 / 255, green: 122 / 255, blue: 255 / 255)
    )
    static let warmAmber = Style(
      top: Color(.sRGB, red: 249 / 255, green: 196 / 255, blue: 54 / 255),
      bottom: Color(.sRGB, red: 230 / 255, green: 149 / 255, blue: 10 / 255)
    )
    static let graphite = Style(
      top: Color(.sRGB, red: 70 / 255, green: 72 / 255, blue: 78 / 255),
      bottom: Color(.sRGB, red: 30 / 255, green: 31 / 255, blue: 35 / 255)
    )
  }

  let systemImage: String
  let style: Style
  let isSelected: Bool
  @Environment(\.controlActiveState) private var controlActiveState

  private let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)

  var body: some View {
    ZStack {
      shape
        .fill(
          LinearGradient(
            colors: [style.top, style.bottom],
            startPoint: .top,
            endPoint: .bottom
          )
        )
        .overlay {
          shape.strokeBorder(
            LinearGradient(
              colors: [.white.opacity(0.32), .white.opacity(0.08)],
              startPoint: .top,
              endPoint: .bottom
            ),
            lineWidth: 0.5
          )
        }
        .overlay {
          if isSelected && controlActiveState == .key {
            shape.strokeBorder(.white.opacity(0.35), lineWidth: 0.75)
          }
        }

      Image(systemName: systemImage)
        .font(.system(size: 12.5, weight: .semibold))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.16), radius: 0.5, x: 0, y: 0.5)
    }
    .frame(width: 24, height: 24)
    .shadow(color: .black.opacity(0.14), radius: 1, x: 0, y: 0.5)
    .accessibilityHidden(true)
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
  @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
  @ViewBuilder let content: () -> Content

  var body: some View {
    HStack(spacing: 8, content: content)
      .pickViaReducedMotion(model.reducesPickerMotion || accessibilityReduceMotion)
      .padding(.horizontal, 20)
      .padding(.top, 10)
      .padding(.bottom, 16)
  }
}
