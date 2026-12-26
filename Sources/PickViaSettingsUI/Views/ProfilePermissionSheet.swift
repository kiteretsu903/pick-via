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
          Text(L10n.tr(firstRead
            ? "macOS may ask for access to {0} data. You can still open links without it."
            : "Allow access to {0} in Files & Folders to find your profiles.", name))
          GroupBox {
            VStack(alignment: .leading, spacing: 5) {
              Text(L10n.tr("What does PickVia read?")).fontWeight(.semibold)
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
              Text(L10n.tr("Selecting a profile requires control of Safari. PickVia doesn’t read your browsing history."))
              Text(L10n.tr(MacOSControlPermission.currentEra == .systemAndAppProtectionOverride
                ? "In System Settings, select “Choose Apps” and add only Safari."
                : "This version of macOS grants control of your Mac, not just Safari."))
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
          Button(L10n.tr(firstRead ? "Find Profiles" : "Open Settings")) {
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
