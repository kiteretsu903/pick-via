import AppKit
import PickViaCore
import PickViaRuntime
import SwiftUI

enum ProfilePermissionRequest: Identifiable {
  case folder(id: String, name: String, url: URL)
  case safari

  var id: String {
    switch self {
    case .folder(let id, _, _): id
    case .safari: MacOSControlPermission.safariBundleIdentifier
    }
  }
}

struct ProfileFolderButton: View {
  @Environment(AppModel.self) private var model
  @Binding var request: ProfilePermissionRequest?
  let id: String
  let name: String
  let url: URL

  var body: some View {
    let firstRead = model.metadataStatus(for: id) == .notRequested
    let choose = !firstRead && ProfileFolderRecovery.current == .chooseFolder
    Button(L10n.tr(firstRead ? "Find Profiles…" : choose ? "Choose Folder…" : "Allow Access…")) {
      if choose {
        Task { await model.chooseProfileFolder(for: id) }
      } else {
        request = .folder(id: id, name: name, url: url)
      }
    }
    .pickViaSecondaryButtonStyle(glass: model.usesLiquidGlass)
    .disabled(model.isRescanningBrowsers)
  }
}

struct ProfilePermissionSheet: ViewModifier {
  @Environment(AppModel.self) private var model
  @Binding var request: ProfilePermissionRequest?
  @State private var confirmed: ProfilePermissionRequest?

  func body(content: Content) -> some View {
    content.sheet(item: $request, onDismiss: finish) { item in
      let firstRead = model.metadataStatus(for: item.id) == .notRequested
      VStack(alignment: .leading, spacing: 16) {
        switch item {
        case .folder(_, let name, let url):
          PickerTargetIcon(applicationURL: url, size: 56)
          Text(L10n.tr("Use profiles from {0}", name)).font(.title2.bold())
          if firstRead {
            Text(ProfileFolderRecovery.current == .chooseFolder
              ? L10n.tr("macOS may ask for permission to access {0}’s data.", name)
              : L10n.tr("If access is blocked, we’ll show you where to enable it in System Settings."))
          } else {
            Text(L10n.tr("In System Settings, look for {0} under PickVia.", name))
          }
          GroupBox {
            VStack(alignment: .leading, spacing: 5) {
              Text(L10n.tr("What does PickVia read?")).fontWeight(.semibold)
              if !firstRead && ProfileFolderRecovery.current == .info {
                Text(L10n.tr("The macOS warning covers the entire browser data folder."))
              }
              Text(L10n.tr("PickVia looks up profile names and IDs in browser settings. It doesn’t read your history, passwords, or cookies."))
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
          }
        case .safari:
          if let url = model.browsers.first(where: { $0.id == item.id })?.applicationURL {
            PickerTargetIcon(applicationURL: url, size: 56)
          }
          Text(L10n.tr("Use Safari profiles")).font(.title2.bold())
          Text(L10n.tr("PickVia uses Safari’s menus to open links in the profile you choose."))
          GroupBox {
            VStack(alignment: .leading, spacing: 5) {
              Text(L10n.tr("Why does macOS ask for control?")).fontWeight(.semibold)
                .foregroundStyle(.primary)
              if MacOSControlPermission.currentEra == .systemAndAppProtectionOverride {
                Text(L10n.tr("Select “{0}” and add only Safari. PickVia doesn’t need control of your entire Mac.",
                  L10n.systemLabel("Choose Apps")))
              } else {
                Text(L10n.tr("This version of macOS grants control of your Mac, not just Safari."))
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.secondary)
            .padding(6)
          }
        }

        HStack(spacing: 10) {
          Button(L10n.tr("View source")) { model.permissionGuide.openSourceRepository() }
            .buttonStyle(.link)
            .controlSize(.small)
          Spacer()
          Button(L10n.tr("Cancel")) { request = nil }
            .pickViaSecondaryButtonStyle(glass: model.usesLiquidGlass)
            .keyboardShortcut(.cancelAction)
          let showsAlert = item.id == MacOSControlPermission.safariBundleIdentifier
            && MacOSControlPermission.currentEra != .systemAndAppProtectionOverride
          Button(L10n.tr(showsAlert ? "Continue" : firstRead ? "Find Profiles" : "Open Settings")) {
            confirmed = item
            request = nil
          }
          .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
          .keyboardShortcut(.defaultAction)
          .disabled(firstRead && model.isRescanningBrowsers)
          .accessibilityIdentifier("permission-guide-continue")
        }
        .controlSize(.large)
        .padding(.top, 4)
      }
      .font(.body)
      .fixedSize(horizontal: false, vertical: true)
      .padding(26)
      .frame(width: 440)
      .pickViaSettingsAppearance()
    }
  }

  // Let AppKit detach the sheet before a file read can bring up the system prompt.
  private func finish() {
    defer { confirmed = nil }
    switch confirmed {
    case .folder(let id, _, _):
      switch model.metadataStatus(for: id) {
      case .notRequested:
        Task { try? await model.findProfiles(for: id) }
      case .accessDenied:
        model.openFilesAndFoldersSettings(for: id)
      default:
        break
      }
    case .safari:
      model.permissionGuide.continueFromExplanation()
    case nil:
      if model.permissionGuide.session?.phase == .explaining { model.permissionGuide.dismiss() }
    }
  }
}
