import AppKit
import PickViaCore
import PickViaRuntime
import SwiftUI

enum ProfilePermissionRequest: Identifiable {
  case folder(id: String, name: String, url: URL)
  case safari

  var isFolder: Bool {
    if case .folder = self { return true }
    return false
  }

  var actionTitle: String {
    if isFolder { return "Find Profiles" }
    return MacOSControlPermission.currentEra == .systemAndAppProtectionOverride ? "Open Settings" : "Continue"
  }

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
    Button(L10n.tr(firstRead ? "Find Profiles…" : choose ? "Choose Folder…" : "Allow Profile Access…")) {
      if firstRead {
        request = .folder(id: id, name: name, url: url)
      } else if choose {
        Task { await model.chooseProfileFolder(for: id) }
      } else {
        model.openFilesAndFoldersSettings(for: id)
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
      VStack(alignment: .leading, spacing: 16) {
        switch item {
        case .folder(_, let name, let url):
          PickerTargetIcon(applicationURL: url, size: 56)
          Text(L10n.tr("Open links with a {0} profile", name)).font(.title2.bold())
          switch ProfileFolderRecovery.current {
          case .chooseFolder:
            Text(L10n.tr("macOS may ask for permission to access {0}’s data.", name))
          case .expand:
            Text(L10n.tr("Allow access to find profiles in {0}.", name))
          case .info:
            Text(L10n.tr("In System Settings, macOS may ask for access to {0}’s entire data folder.", name))
          }
          GroupBox {
            VStack(alignment: .leading, spacing: 5) {
              Text(L10n.tr("Your profile list stays on your Mac.")).fontWeight(.semibold)
              Text(L10n.tr("We use browser settings to find your profiles. We never read your browsing history, saved passwords, or website cookies."))
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
          }
        case .safari:
          if let url = model.browsers.first(where: { $0.id == item.id })?.applicationURL {
            PickerTargetIcon(applicationURL: url, size: 56)
          }
          Text(L10n.tr("Open links with a Safari profile")).font(.title2.bold())
          Text(L10n.tr("We choose the profile you want from Safari’s menu and enter the link in the new window’s address bar."))
          GroupBox {
            VStack(alignment: .leading, spacing: 5) {
              Text(L10n.tr("We use this permission only to control Safari.")).fontWeight(.semibold)
                .foregroundStyle(.primary)
              if MacOSControlPermission.currentEra == .systemAndAppProtectionOverride {
                Text(L10n.tr("Select “{0}” and add only Safari. We never read your browsing history.",
                  L10n.systemLabel("Choose Apps")))
              } else {
                Text(L10n.tr("This version of macOS grants control of your entire Mac. We never read your browsing history."))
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
          Button(L10n.tr(item.actionTitle)) {
            confirmed = item
            request = nil
          }
          .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
          .keyboardShortcut(.defaultAction)
          .disabled(item.isFolder && model.isRescanningBrowsers)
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
      Task { try? await model.findProfiles(for: id) }
    case .safari:
      model.permissionGuide.continueFromExplanation()
    case nil:
      if model.permissionGuide.session?.phase == .explaining { model.permissionGuide.dismiss() }
    }
  }
}
