import AppKit
import PickViaCore
import SwiftUI

public enum SettingsDestination: String, CaseIterable, Identifiable {
  case general
  case browsers
  case mail
  case files
  case about

  public var id: Self { self }
  public var title: String {
    switch self {
    case .general: L10n.tr("General")
    case .browsers: L10n.tr("Browsers")
    case .mail: L10n.tr("Mail")
    case .files: L10n.tr("Files")
    case .about: L10n.tr("About")
    }
  }

  public var systemImage: String {
    switch self {
    case .general: "gear"
    case .browsers: "globe"
    case .mail: "envelope"
    case .files: "doc.on.doc"
    case .about: "info.circle"
    }
  }
}

public struct SettingsRootView: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(AppModel.self) private var model
  @Environment(SettingsNavigation.self) private var navigation
  @Environment(\.profileAccessPresenter) private var profileAccessPresenter
  @Environment(\.layoutDirection) private var layoutDirection
  @State private var columnVisibility: NavigationSplitViewVisibility = .automatic

  public init() {}

  public var body: some View {
    let _ = localizationSelection
    @Bindable var navigation = navigation
    NavigationSplitView(columnVisibility: $columnVisibility) {
      List(SettingsDestination.allCases,
        selection: $navigation.destination) { destination in
        Label {
          Text(destination.title)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
        } icon: {
          Image(systemName: destination.systemImage)
        }
        .tag(destination)
      }
      .navigationSplitViewColumnWidth(min: 150, ideal: 180)
    } detail: {
      switch navigation.destination {
      case .general: GeneralSettingsView()
      case .browsers: BrowserSettingsView()
      case .mail: MailSettingsView()
      case .files: FileSettingsView()
      case .about: AboutView()
      }
    }
    // The native split view places its sidebar when it is created. Recreate
    // only the split view when the reading direction changes.
    .id(layoutDirection)
    .environment(model)
    .frame(minWidth: LocalizationLayout.settingsWidth, minHeight: 480)
    .background {
      SettingsWindowCloseObserver(onWindowChange: { navigation.settingsWindow = $0 }) {
        settingsDidClose(model: model, profileAccessPresenter: profileAccessPresenter)
      }
    }
  }
}

/// SwiftUI retains the Settings scene after the native window closes. Observe
/// its AppKit window so a chooser put aside during Settings can be presented
/// again after the window leaves the screen.
private struct SettingsWindowCloseObserver: NSViewRepresentable {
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
  }

  final class ObserverView: NSView {
    var onWindowChange: (@MainActor (NSWindow?) -> Void)?
    var onClose: (@MainActor () -> Void)?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      NotificationCenter.default.removeObserver(
        self, name: NSWindow.willCloseNotification, object: nil)
      onWindowChange?(window)
      guard let window else { return }
      NotificationCenter.default.addObserver(
        self, selector: #selector(windowWillClose), name: NSWindow.willCloseNotification,
        object: window
      )
    }

    @objc private func windowWillClose(_ notification: Notification) {
      let completion = onClose
      DispatchQueue.main.async { completion?() }
    }
  }
}

@MainActor
func settingsDidClose(
  model: AppModel,
  profileAccessPresenter: any ProfileAccessPresenting
) {
  model.settingsDidClose()
  profileAccessPresenter.requestIfPending(model: model)
}
