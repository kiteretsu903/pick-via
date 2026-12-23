import PickViaCore
import PickViaRuntime
import SwiftUI

public struct AboutView: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(SettingsNavigation.self) private var navigation
  @Environment(AppModel.self) private var model
  public init() {}

  public var body: some View {
    let _ = localizationSelection
    let version =
      Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
      ?? L10n.tr("Unknown")
    let build =
      Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? L10n.tr("Unknown")

    let updates = navigation.releaseUpdates
    Form {
      Section {
        VStack(spacing: 10) {
          PickViaAppIconImage(size: 72)
            .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
          VStack(spacing: 4) {
            Text("PickVia")
              .font(.title2.bold())
            Text(L10n.tr("Version {0} ({1})", version, build))
              .font(.subheadline)
              .foregroundStyle(.secondary)
          }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
      }
      .listRowBackground(Color.clear)

      Section(L10n.tr("Updates")) {
        Toggle(
          L10n.tr("Automatically check for updates"),
          isOn: Binding(
            get: { updates.automaticallyChecksForUpdates },
            set: { updates.setAutomaticChecks($0) }
          )
        )
        .accessibilityIdentifier("release-auto-check")

        Button(L10n.tr("Check for Updates…")) {
          guard navigation.canShowReleaseControls(model: model) else { return }
          updates.checkForUpdates()
        }
        .disabled(updates.installed == nil)
        .accessibilityIdentifier("release-check")
      }

      Section(L10n.tr("Release Notes")) {
        if let notes = updates.installedNotes {
          Link(destination: notes) {
            externalLinkRow(L10n.tr("What's New in {0}", version), systemImage: "sparkles")
          }
          .accessibilityIdentifier("installed-release-notes")
        }
        if updates.hasUnreadNotes {
          Button(L10n.tr("Mark Release Notes as Read")) { updates.markNotesRead() }
            .accessibilityIdentifier("release-notes-mark-read")
        }
        Link(destination: PickViaRelease.releasesPage) {
          externalLinkRow(L10n.tr("All Releases"), systemImage: "tag")
        }
      }

      Section(L10n.tr("Support")) {
        Link(destination: URL(string: "https://github.com/kiteretsu903/pick-via#readme")!) {
          externalLinkRow(L10n.tr("PickVia Help"), systemImage: "book")
        }
        Link(destination: URL(string: "https://github.com/kiteretsu903/pick-via/issues")!) {
          externalLinkRow(L10n.tr("Report an Issue"), systemImage: "ladybug")
        }
      }
    }
    .formStyle(.grouped)
    .pickViaSoftScrollEdge()
    .pickViaSettingsAppearance()
    .pickViaUnifiedToolbarPlaceholder()
    .disabled(!navigation.canShowReleaseControls(model: model))
    .navigationTitle(L10n.tr("About"))
  }

  private func externalLinkRow(_ title: String, systemImage: String) -> some View {
    HStack {
      Label(title, systemImage: systemImage)
      Spacer()
      Image(systemName: "arrow.up.right")
        .font(.caption.weight(.semibold))
        .foregroundStyle(.tertiary)
    }
  }
}
