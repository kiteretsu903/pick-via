import AppKit
import PickViaCore
import PickViaRuntime
import SwiftUI

private extension SettingsDestination {
  var badgeStyle: PickViaSettingsIconBadge.Style {
    switch self {
    case .general: .silver
    case .browsers: .systemBlue
    case .mail: .systemBlue
    case .files: .warmAmber
    case .about: .graphite
    }
  }
}

public struct SettingsRootView: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(AppModel.self) private var model
  @Environment(SettingsNavigation.self) private var navigation
  @Environment(\.layoutDirection) private var layoutDirection

  public init() {}

  public var body: some View {
    let _ = localizationSelection
    let activeLanguage = model.languageSelection
    @Bindable var navigation = navigation
    NavigationSplitView {
      List(SettingsDestination.allCases,
        selection: $navigation.destination) { destination in
        let isSelected = navigation.destination == destination
        HStack(spacing: 10) {
          PickViaSettingsIconBadge(
            systemImage: destination.systemImage,
            style: destination.badgeStyle,
            isSelected: isSelected
          )
          Text(destination.title)
            .font(.body.weight(isSelected ? .medium : .regular))
            .id("\(localizationSelection)-\(activeLanguage)")
            .lineLimit(1)
            .truncationMode(.tail)
          Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .tag(destination)
      }
      .listStyle(.sidebar)
      .navigationSplitViewColumnWidth(min: 196, ideal: 204, max: 224)
      .toolbar(removing: .sidebarToggle)
    } detail: {
      switch navigation.destination {
      case .general: GeneralSettingsView()
      case .browsers: BrowserSettingsView()
      case .mail: MailSettingsView()
      case .files: FileSettingsView()
      case .about: AboutView()
      }
    }
    .navigationSplitViewStyle(.balanced)
    // The native split view places its sidebar when it is created. Recreate
    // only the split view when the reading direction changes.
    .id(layoutDirection)
    .environment(model)
    .frame(minWidth: LocalizationLayout.settingsWidth, minHeight: 520)
    .background {
      SettingsWindowCloseObserver(
        destination: navigation.destination,
        onWindowChange: { navigation.settingsWindow = $0 }
      ) {
        model.settingsDidClose()
      }
    }
  }
}

/// SwiftUI retains the Settings scene after the native window closes. Observe
/// its AppKit window so a chooser put aside during Settings can be presented
/// again after the window leaves the screen, and keep unified toolbar chrome
/// consistent across tabs.
private struct SettingsWindowCloseObserver: NSViewRepresentable {
  let destination: SettingsDestination
  let onWindowChange: @MainActor (NSWindow?) -> Void
  let onClose: @MainActor () -> Void

  func makeNSView(context: Context) -> ObserverView {
    let view = ObserverView()
    view.onWindowChange = onWindowChange
    view.onClose = onClose
    return view
  }

  func updateNSView(_ view: ObserverView, context: Context) {
    view.onWindowChange = onWindowChange
    view.onClose = onClose
    view.ensureUnifiedToolbar()
    DispatchQueue.main.async { [weak view] in
      view?.ensureUnifiedToolbar()
    }
  }

  final class ObserverView: NSView {
    var onWindowChange: (@MainActor (NSWindow?) -> Void)?
    var onClose: (@MainActor () -> Void)?
    private var needsInitialFocusClear = false

    deinit {
      NotificationCenter.default.removeObserver(self)
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      NotificationCenter.default.removeObserver(
        self, name: NSWindow.willCloseNotification, object: nil)
      NotificationCenter.default.removeObserver(
        self, name: NSWindow.didBecomeKeyNotification, object: nil)
      needsInitialFocusClear = false
      onWindowChange?(window)
      guard let window else { return }
      ensureUnifiedToolbar()
      NotificationCenter.default.addObserver(
        self, selector: #selector(windowWillClose), name: NSWindow.willCloseNotification,
        object: window
      )
      NotificationCenter.default.addObserver(
        self, selector: #selector(windowDidBecomeKey), name: NSWindow.didBecomeKeyNotification,
        object: window
      )
      needsInitialFocusClear = !window.isKeyWindow
      InitialWindowFocus.scheduleClearNonTextFirstResponder(in: window)
    }

    func ensureUnifiedToolbar() {
      guard let window else { return }
      window.toolbarStyle = .unified
      window.titleVisibility = .visible
    }

    @objc private func windowDidBecomeKey(_ notification: Notification) {
      guard needsInitialFocusClear, let window = notification.object as? NSWindow,
        window === self.window
      else { return }
      needsInitialFocusClear = false
      InitialWindowFocus.scheduleClearNonTextFirstResponder(in: window)
    }

    @objc private func windowWillClose(_ notification: Notification) {
      needsInitialFocusClear = true
      let completion = onClose
      DispatchQueue.main.async { completion?() }
    }
  }
}
