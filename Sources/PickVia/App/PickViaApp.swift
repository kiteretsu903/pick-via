import PickViaCore
import SwiftUI

@main
enum PickViaMain {
  @MainActor
  static func main() {
    PickViaApp.main()
  }
}

struct PickViaApp: App {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

  var body: some Scene {
    let _ = localizationSelection
    @Bindable var menuBar = delegate.navigation.menuBar
    MenuBarExtra(isInserted: $menuBar.isInserted) {
      StatusMenuView(openClipboardLinks: delegate.openClipboardLinks)
        .pickViaLocalization()
        .environment(delegate.model)
        .environment(delegate.navigation)
        .environment(\.profileAccessPresenter, delegate.profileAccessPresenter)
    } label: {
      PickViaMenuBarLabel(appearance: menuBar.appearance)
        .background {
          SettingsActionInstaller(opener: delegate.settingsSceneOpener, menuBar: menuBar)
        }
    }

    Settings {
      SettingsRootView()
        .pickViaLocalization()
        .environment(delegate.model)
        .environment(delegate.navigation)
        .environment(\.profileAccessPresenter, delegate.profileAccessPresenter)
    }
    .commands {
      CommandGroup(replacing: .appSettings) {
        Button(L10n.tr("Settings…")) {
          delegate.settingsNavigationAction.open(.general)
        }
        .keyboardShortcut(",", modifiers: .command)
        .disabled(!delegate.settingsNavigationAction.isEnabled)
        Button(L10n.tr("Open Links from Clipboard")) { delegate.openClipboardLinks() }
          .disabled(!delegate.model.canPresentOrdinaryAppSurface)
        #if PICKVIA_E2E_AUTOMATION
          if ProcessInfo.processInfo.environment["PICKVIA_E2E_POLICY_FIXTURES"] == "1" {
            Button("Continue Handoff Fixture") { delegate.continueHandoffFixture() }
          }
          if ProcessInfo.processInfo.environment["PICKVIA_E2E_MANUAL_UI"] == "1",
            let rawURL = ProcessInfo.processInfo.environment["PICKVIA_E2E_MANUAL_URL"],
            let url = URL(string: rawURL),
            url.scheme == "http", url.host == "127.0.0.1"
          {
            Button("Open Local E2E Test Page") {
              delegate.model.accept(
                url: url.appending(queryItems: [
                  URLQueryItem(name: "request", value: UUID().uuidString)
                ])
              )
            }
            .keyboardShortcut("e", modifiers: [.command, .option])
          }
        #endif

      }

      CommandGroup(replacing: .appInfo) {
        Button(L10n.tr("About PickVia")) {
          delegate.aboutAction.show()
        }
        .disabled(!delegate.aboutAction.isEnabled)
        ReleaseMenuItems(action: delegate.settingsNavigationAction)
      }
    }

    Window(L10n.tr("Welcome to PickVia"), id: "welcome") {
      WelcomeView()
        .pickViaLocalization()
        .environment(delegate.model)
        .environment(\.profileAccessPresenter, delegate.profileAccessPresenter)
    }
    .windowResizability(.contentSize)
  }
}
