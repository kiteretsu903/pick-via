import PickViaCore
import SwiftUI

@MainActor
final class SettingsSceneOpener {
  private var action: (@MainActor () -> Void)?
  private var installer: UUID?
  private var hasPendingOpen = false
  private var pendingCompletion: (@MainActor () -> Void)?
  private var waitsForSurface = false
  var presentWhenAvailable: ((@escaping @MainActor () -> Void) -> Void)?

  func install(id: UUID? = nil, _ action: @escaping @MainActor () -> Void) {
    installer = id
    self.action = action
    replayIfInstalled()
  }

  private func invalidate() {
    installer = nil
    action = nil
  }

  func uninstall(id: UUID) {
    if installer == id { invalidate() }
  }

  func open(completion: (@MainActor () -> Void)? = nil) {
    hasPendingOpen = true
    if let completion { pendingCompletion = completion }
    replayIfInstalled()
  }

  private func replayIfInstalled() {
    guard hasPendingOpen, action != nil, !waitsForSurface else { return }
    if let presentWhenAvailable {
      waitsForSurface = true
      presentWhenAvailable { [weak self] in
        guard let self else { return }
        waitsForSurface = false
        deliverPendingOpen()
      }
    } else {
      deliverPendingOpen()
    }
  }

  private func deliverPendingOpen() {
    guard hasPendingOpen, let action else { return }
    hasPendingOpen = false
    let completion = pendingCompletion
    pendingCompletion = nil
    action()
    completion?()
  }
}

@MainActor
struct SettingsActionInstaller: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(\.openSettings) private var openSettings
  @State private var attachmentID = UUID()

  let opener: SettingsSceneOpener
  let menuBar: MenuBarPresence

  var body: some View {
    let _ = localizationSelection
    Color.clear
      .frame(width: 0, height: 0)
      .onAppear {
        let action = openSettings
        opener.install(id: attachmentID) {
          action()
        }
        menuBar.sceneInstallationChanged(true)
      }
      .onDisappear {
        opener.uninstall(id: attachmentID)
        menuBar.sceneInstallationChanged(false)
      }
      .onChange(of: menuBar.isInserted) { _, inserted in menuBar.sceneInsertionChanged(inserted) }
  }
}
